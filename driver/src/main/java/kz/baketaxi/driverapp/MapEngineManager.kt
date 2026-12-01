package kz.baketaxi.driverapp
import android.content.Context
import android.animation.ValueAnimator
import android.view.animation.LinearInterpolator
import android.graphics.Color
import android.graphics.RectF
import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.core.content.ContextCompat
import android.widget.ImageView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.*
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.*
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

// GPS vehicle marker uses a MapLibre symbol with interpolated heading.
class MapEngineManager(private val context: Context, private val scope: CoroutineScope) {
 companion object {
  const val STYLE_URL="https://styles.maptoolkit.org/street.json"
  fun initializeSdk(context:Context){MapLibre.getInstance(context)}
 }
 var map:MapLibreMap?=null;private set
 var onAlternativeRouteTap: ((Int)->Unit)? = null
 private val http=OkHttpClient.Builder().connectTimeout(12,TimeUnit.SECONDS).readTimeout(25,TimeUnit.SECONDS).build()
 private var lastPoiLoad=0L
 private var markerAnimator: ValueAnimator? = null
 private var displayedGps: LatLng? = null
 private var displayedBearing: Float = 0f
 private var styleReady: Boolean = false
 private var activeRouteCoordinates: List<Point> = emptyList()

 private data class SnapResult(
  val point: LatLng,
  val bearing: Float,
  val distanceMeters: Double
 )
 fun initialize(view:MapView,onLongPress:(LatLng)->Unit,onReady:()->Unit){
  view.getMapAsync{m->
   map=m;m.cameraPosition=CameraPosition.Builder().target(LatLng(42.3417,69.5901)).zoom(14.5).build()
   m.uiSettings.isLogoEnabled=false;m.uiSettings.setAttributionMargins(0,0,12,8)
   m.addOnMapLongClickListener{p->onLongPress(p);true}
   m.addOnMapClickListener { coordinate ->
    val screenPoint = m.projection.toScreenLocation(coordinate)
    val hit = m.queryRenderedFeatures(screenPoint, "route-alt-layer-0", "route-alt-layer-1")
    val routeIndex = hit.firstNotNullOfOrNull { feature ->
     if (feature.hasProperty("routeIndex")) feature.getNumberProperty("routeIndex").toInt() else null
    }
    if (routeIndex != null) {
     onAlternativeRouteTap?.invoke(routeIndex)
     true
    } else false
   }
   m.addOnCameraIdleListener{loadOsmFeaturesIfNeeded()}
   m.setStyle(Style.Builder().fromUri(STYLE_URL)){s->
    styleReady=false
    addLayers(s)
    styleReady=true
    displayedGps?.let { setGpsPoint(it,displayedBearing) }
    onReady()
   }
  }
 }
 fun updateRealLocation(location:android.location.Location,displayPosition:LatLng?=null){
  // Keep every rendered fix on a road segment; do not interpolate through buildings
  // between two fixes because that would move the marker off the road.
  val raw=displayPosition?:LatLng(location.latitude,location.longitude)
  val snapped=snapToRoad(location,raw)
  val target=snapped?.point?:raw
  val targetBearing=when {
   location.speed*3.6f>3f && snapped!=null -> snapped.bearing
   location.hasBearing() && location.speed>=0.8f -> location.bearing
   else -> displayedBearing
  }
  markerAnimator?.cancel()
  displayedGps=target
  displayedBearing=((targetBearing%360f)+360f)%360f
  setGpsPoint(target,displayedBearing)
 }

 private fun snapToRoad(location:android.location.Location,raw:LatLng):SnapResult? {
  // Prefer the selected route. A route match is accepted only within 35 m.
  val routeMatch=nearestOnLines(raw,activeRouteCoordinates,location.latitude)
  if(routeMatch!=null && routeMatch.distanceMeters<=35.0) return routeMatch

  val m=map?:return null
  if(!styleReady) return null
  return try {
   val center=m.projection.toScreenLocation(raw)
   val north=m.projection.toScreenLocation(LatLng(raw.latitude+40.0/111320.0,raw.longitude))
   val east=m.projection.toScreenLocation(LatLng(raw.latitude,raw.longitude+40.0/(111320.0*kotlin.math.cos(Math.toRadians(raw.latitude)).coerceAtLeast(0.01))))
   val radiusX=kotlin.math.abs(east.x-center.x).coerceAtLeast(8f)
   val radiusY=kotlin.math.abs(north.y-center.y).coerceAtLeast(8f)
   val searchRect=RectF(center.x-radiusX,center.y-radiusY,center.x+radiusX,center.y+radiusY)
   val features=m.queryRenderedFeatures(searchRect)
   var best:SnapResult?=null
   for(feature in features) {
    if(feature.hasProperty("routeIndex")) continue
    val isRoad= listOf("class","highway","type","kind").any { key ->
     if(!feature.hasProperty(key)) false else {
      val value=runCatching { feature.getStringProperty(key).lowercase() }.getOrDefault("")
      value in setOf("motorway","trunk","primary","secondary","tertiary","residential","service","unclassified","living_street","road","street","street_limited","track","pedestrian","cycleway","path")
     }
    }
    if(!isRoad) continue
    val geometry=feature.geometry()
    val candidateLines=when(geometry) {
     is LineString -> listOf(geometry.coordinates())
     is MultiLineString -> geometry.coordinates()
     else -> emptyList()
    }
    for(line in candidateLines) {
     val match=nearestOnLine(raw,line,location.latitude) ?: continue
     if(match.distanceMeters<=40.0 && (best==null || match.distanceMeters<best!!.distanceMeters)) best=match
    }
   }
   best
  } catch(_:Exception) { null }
 }

 private fun nearestOnLines(origin:LatLng,points:List<Point>,referenceLatitude:Double):SnapResult? {
  if(points.size<2) return null
  return nearestOnLine(origin,points,referenceLatitude)
 }

 private fun nearestOnLine(origin:LatLng,points:List<Point>,referenceLatitude:Double):SnapResult? {
  if(points.size<2) return null
  val metersPerLat=111320.0
  val metersPerLon=111320.0*kotlin.math.cos(Math.toRadians(referenceLatitude)).coerceAtLeast(0.01)
  var best:SnapResult?=null
  for(index in 0 until points.size-1) {
   val a=points[index]
   val b=points[index+1]
   val ax=(a.latitude()-origin.latitude)*metersPerLat
   val ay=(a.longitude()-origin.longitude)*metersPerLon
   val bx=(b.latitude()-origin.latitude)*metersPerLat
   val by=(b.longitude()-origin.longitude)*metersPerLon
   val dx=bx-ax
   val dy=by-ay
   val denominator=dx*dx+dy*dy
   if(denominator<0.0001) continue
   val t=(-(ax*dx+ay*dy)/denominator).coerceIn(0.0,1.0)
   val px=ax+t*dx
   val py=ay+t*dy
   val distance=kotlin.math.hypot(px,py)
   if(best==null || distance<best.distanceMeters) {
    val lat=origin.latitude+px/metersPerLat
    val lon=origin.longitude+py/metersPerLon
    val bearing=Math.toDegrees(kotlin.math.atan2(dx,dy)).toFloat().let { (it+360f)%360f }
    best=SnapResult(LatLng(lat,lon),bearing,distance)
   }
  }
  return best
 }
 private fun setGpsPoint(position:LatLng,bearing:Float){
  if(!styleReady) return
  val point=Point.fromLngLat(position.longitude,position.latitude)
  val feature=Feature.fromGeometry(point).apply { addNumberProperty("bearing",bearing.toDouble()) }
  map?.getStyle { style ->
   style.getSourceAs<GeoJsonSource>("gps-position-source")?.setGeoJson(feature)
  }
 }
 fun setSimulationMarker(point:LatLng){
  map?.getStyle{s->s.getSourceAs<GeoJsonSource>("sim-marker-source")?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(point.longitude,point.latitude)))}
 }
 fun clearSimulationMarker(){
  map?.getStyle{s->s.getSourceAs<GeoJsonSource>("sim-marker-source")?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))}
 }
 fun setRoute(points:List<Point>){
  activeRouteCoordinates=points
  map?.getStyle{s->val src=s.getSourceAs<GeoJsonSource>("route-source");if(points.isEmpty())src?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))else src?.setGeoJson(LineString.fromLngLats(points))}
 }
 fun setRouteAlternatives(
  routes:List<List<Point>>,
  selectedIndex:Int,
  labels:List<String> = emptyList()
 ){
  map?.getStyle { style ->
   val main=routes.getOrNull(selectedIndex).orEmpty()
   activeRouteCoordinates=main
   val mainSource=style.getSourceAs<GeoJsonSource>("route-source")
   if(main.size<2) {
    mainSource?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
    style.getSourceAs<GeoJsonSource>("destination-source")?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
   } else {
    mainSource?.setGeoJson(LineString.fromLngLats(main))
    // Finish marker is pinned to the final road-snapped route vertex, not the raw geocoder point.
    style.getSourceAs<GeoJsonSource>("destination-source")?.setGeoJson(Feature.fromGeometry(main.last()))
   }
   val alternativeIndices = routes.indices.filter { it != selectedIndex }
   for(i in 0..1){
    val source=style.getSourceAs<GeoJsonSource>("route-alt-source-$i")
    val routeIndex=alternativeIndices.getOrNull(i)
    val route=routeIndex?.let { routes.getOrNull(it) }.orEmpty()
    if(route.size<2 || routeIndex == null) {
     source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
    } else {
     val feature=Feature.fromGeometry(LineString.fromLngLats(route)).apply {
      addNumberProperty("routeIndex", routeIndex.toDouble())
      addStringProperty("label", labels.getOrNull(routeIndex).orEmpty())
     }
     source?.setGeoJson(feature)
    }
   }
  }
 }
 fun setDestination(p:LatLng?){map?.getStyle{s->val src=s.getSourceAs<GeoJsonSource>("destination-source");if(p==null)src?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))else src?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(p.longitude,p.latitude)))}}
 fun cameraTo(p:LatLng,zoom:Double=14.5){map?.animateCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(p).zoom(zoom).tilt(0.0).bearing(0.0).build()),500)}
 fun follow(p:LatLng,bearing:Double){map?.easeCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(p).zoom(18.0).tilt(48.0).bearing(bearing).build()),700)}
 fun loadLogo(image:ImageView){scope.launch(Dispatchers.IO){try{
  val bytes=http.newCall(Request.Builder().url("https://www.maptoolkit.org/assets/maptoolkit-attribution.png").header("User-Agent","BAKE-Navigator/1.0").build()).execute().use{if(!it.isSuccessful)return@launch;it.body?.bytes()?:return@launch}
  val bitmap=android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size)?:return@launch
  withContext(Dispatchers.Main){image.setImageBitmap(bitmap)}
 }catch(_:Exception){}}}
 private fun addLayers(s:Style){
  s.addSource(GeoJsonSource("route-alt-source-0"))
  s.addLayer(LineLayer("route-alt-layer-0","route-alt-source-0").withProperties(lineColor(Color.parseColor("#9DB4C8")),lineWidth(6f),lineOpacity(0.95f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(SymbolLayer("route-alt-label-0","route-alt-source-0").withProperties(
   textField(Expression.get("label")),textSize(11f),textColor(Color.parseColor("#526779")),
   textHaloColor(Color.WHITE),textHaloWidth(2f),symbolPlacement(Property.SYMBOL_PLACEMENT_LINE),
   textAllowOverlap(true),textIgnorePlacement(true)
  ))
  s.addSource(GeoJsonSource("route-alt-source-1"))
  s.addLayer(LineLayer("route-alt-layer-1","route-alt-source-1").withProperties(lineColor(Color.parseColor("#B4C4D1")),lineWidth(6f),lineOpacity(0.95f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(SymbolLayer("route-alt-label-1","route-alt-source-1").withProperties(
   textField(Expression.get("label")),textSize(11f),textColor(Color.parseColor("#526779")),
   textHaloColor(Color.WHITE),textHaloWidth(2f),symbolPlacement(Property.SYMBOL_PLACEMENT_LINE),
   textAllowOverlap(true),textIgnorePlacement(true)
  ))
  s.addSource(GeoJsonSource("route-source"))
  s.addLayer(LineLayer("route-outline-layer","route-source").withProperties(lineColor(Color.parseColor("#17324D")),lineWidth(14f),lineOpacity(0.88f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(LineLayer("route-layer","route-source").withProperties(lineColor(Color.parseColor("#1976D2")),lineWidth(9.5f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addSource(GeoJsonSource("destination-source"));s.addLayer(CircleLayer("destination-layer","destination-source").withProperties(circleColor(Color.parseColor("#E53935")),circleRadius(9f),circleStrokeColor(Color.WHITE),circleStrokeWidth(2.5f)))
  val arrowDrawable=ContextCompat.getDrawable(context,R.drawable.ic_navigation_arrow)
  if(arrowDrawable!=null){
   val arrowSize=(48f*context.resources.displayMetrics.density).toInt().coerceAtLeast(48)
   val arrowBitmap=Bitmap.createBitmap(arrowSize,arrowSize,Bitmap.Config.ARGB_8888)
   val canvas=Canvas(arrowBitmap);arrowDrawable.setBounds(0,0,arrowSize,arrowSize);arrowDrawable.draw(canvas)
   s.addImage("bake-navigation-arrow",arrowBitmap)
   s.addSource(GeoJsonSource("gps-position-source"))
   val gpsArrowLayer = SymbolLayer("gps-position-layer","gps-position-source").withProperties(
    iconImage("bake-navigation-arrow"),iconSize(1.0f),iconRotate(Expression.get("bearing")),
    iconRotationAlignment(Property.ICON_ROTATION_ALIGNMENT_MAP),iconAnchor(Property.ICON_ANCHOR_CENTER),
    iconAllowOverlap(true),iconIgnorePlacement(true)
   )
   if (s.getLayer("building-3d") != null) s.addLayerBelow(gpsArrowLayer, "building-3d")
   else s.addLayer(gpsArrowLayer)
  }
  s.addSource(GeoJsonSource("sim-marker-source"));s.addLayer(CircleLayer("sim-marker-layer","sim-marker-source").withProperties(circleColor(Color.parseColor("#FF9800")),circleRadius(8f),circleStrokeColor(Color.WHITE),circleStrokeWidth(2.5f)))
  s.addSource(GeoJsonSource("osm-parking-source"));s.addSource(GeoJsonSource("osm-signals-source"))
  val p=CircleLayer("osm-parking-circles","osm-parking-source").withProperties(circleColor(Color.parseColor("#1565C0")),circleRadius(7f),circleStrokeColor(Color.WHITE),circleStrokeWidth(1.5f));p.setMinZoom(14f);s.addLayer(p)
  val pt=SymbolLayer("osm-parking-labels","osm-parking-source").withProperties(textField("P"),textSize(10f),textColor(Color.WHITE),textIgnorePlacement(true),textAllowOverlap(true));pt.setMinZoom(14f);s.addLayer(pt)
  val l=CircleLayer("osm-signal-circles","osm-signals-source").withProperties(circleColor(Color.parseColor("#D32F2F")),circleRadius(6f),circleStrokeColor(Color.WHITE),circleStrokeWidth(1.5f));l.setMinZoom(14f);s.addLayer(l)
  val lt=SymbolLayer("osm-signal-labels","osm-signals-source").withProperties(textField("●"),textSize(10f),textColor(Color.WHITE),textIgnorePlacement(true),textAllowOverlap(true));lt.setMinZoom(14f);s.addLayer(lt)
 }
 private fun loadOsmFeaturesIfNeeded(){
  val m=map?:return;if(m.cameraPosition.zoom<13.0||System.currentTimeMillis()-lastPoiLoad<60_000L)return
  val b=m.projection.visibleRegion.latLngBounds;val south=b.latitudeSouth;val west=b.longitudeWest;val north=b.latitudeNorth;val east=b.longitudeEast;lastPoiLoad=System.currentTimeMillis()
  scope.launch(Dispatchers.IO){try{
   val q="[out:json][timeout:20];(node[\"amenity\"=\"parking\"]($south,$west,$north,$east);way[\"amenity\"=\"parking\"]($south,$west,$north,$east);node[\"highway\"=\"traffic_signals\"]($south,$west,$north,$east););out center;"
   val body="data="+URLEncoder.encode(q,"UTF-8")
   http.newCall(Request.Builder().url("https://overpass-api.de/api/interpreter").post(body.toRequestBody("application/x-www-form-urlencoded".toMediaType())).header("User-Agent","BAKE-Navigator/1.0").build()).execute().use{r->
    if(!r.isSuccessful)error("Overpass HTTP ${r.code}")
    val arr=JSONObject(r.body?.string()?:"{}").optJSONArray("elements")?:return@use
    val parking=ArrayList<Feature>();val lights=ArrayList<Feature>()
    for(i in 0 until arr.length()){val item=arr.optJSONObject(i)?:continue;val tags=item.optJSONObject("tags")?:JSONObject();val c=item.optJSONObject("center")
     val lat=if(item.has("lat"))item.optDouble("lat")else c?.optDouble("lat")?:continue
     val lon=if(item.has("lon"))item.optDouble("lon")else c?.optDouble("lon")?:continue
     val f=Feature.fromGeometry(Point.fromLngLat(lon,lat));if(tags.optString("amenity")=="parking")parking.add(f);if(tags.optString("highway")=="traffic_signals")lights.add(f)
    }
    withContext(Dispatchers.Main){map?.getStyle{s->s.getSourceAs<GeoJsonSource>("osm-parking-source")?.setGeoJson(FeatureCollection.fromFeatures(parking));s.getSourceAs<GeoJsonSource>("osm-signals-source")?.setGeoJson(FeatureCollection.fromFeatures(lights))}}
   }
  }catch(_:Exception){}}
 }
}