package kz.baketaxi.driverapp
import android.content.Context
import android.animation.ValueAnimator
import android.view.animation.LinearInterpolator
import android.graphics.Color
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

 private var pendingGpsCamera: LatLng? = null

 fun initialize(view:MapView,onLongPress:(LatLng)->Unit,onReady:()->Unit){
  view.getMapAsync{m->
   map=m;m.cameraPosition=CameraPosition.Builder().target(LatLng(42.3417,69.5901)).zoom(12.5).build()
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
    pendingGpsCamera?.let { target ->
     m.moveCamera(CameraUpdateFactory.newLatLngZoom(target,16.5))
     pendingGpsCamera=null
    }
    onReady()
   }
  }
 }
 fun updateRealLocation(location:android.location.Location,roadSnap:NativeValhallaEngine.RoadSnap?=null){
  // Called with a road-correlated point, or with raw GPS only after locate failure.
  val target=roadSnap?.let { LatLng(it.latitude,it.longitude) }
      ?: LatLng(location.latitude,location.longitude)
  val targetBearing=when {
   roadSnap!=null && roadSnap.heading.isFinite() -> roadSnap.heading
   location.hasBearing() && location.speed>=0.8f -> location.bearing
   else -> displayedBearing
  }
  val normalizedBearing=((targetBearing%360f)+360f)%360f
  val start=displayedGps
  if(start==null){
   markerAnimator?.cancel()
   displayedGps=target
   displayedBearing=normalizedBearing
   setGpsPoint(target,normalizedBearing)
   return
  }
  markerAnimator?.cancel()
  val startBearing=displayedBearing
  var bearingDelta=((normalizedBearing-startBearing+540f)%360f)-180f
  val animator=ValueAnimator.ofFloat(0f,1f).apply {
   duration=400L
   interpolator=LinearInterpolator()
   addUpdateListener { animation ->
    val fraction=animation.animatedValue as Float
    val position=LatLng(
     start.latitude+(target.latitude-start.latitude)*fraction,
     start.longitude+(target.longitude-start.longitude)*fraction
    )
    val bearing=((startBearing+bearingDelta*fraction)%360f+360f)%360f
    displayedGps=position
    displayedBearing=bearing
    setGpsPoint(position,bearing)
   }
  }
  markerAnimator=animator
  animator.start()
 }

 fun centerOnGps(position:LatLng){
  pendingGpsCamera=position
  val currentMap=map
  if(styleReady && currentMap!=null){
   currentMap.moveCamera(CameraUpdateFactory.newLatLngZoom(position,16.5))
   pendingGpsCamera=null
  }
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
  map?.getStyle{s->val src=s.getSourceAs<GeoJsonSource>("route-source");if(points.isEmpty())src?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))else src?.setGeoJson(LineString.fromLngLats(points))}
 }
 fun setRouteAlternatives(
  routes:List<List<Point>>,
  selectedIndex:Int,
  labels:List<String> = emptyList()
 ){
  map?.getStyle { style ->
   val main=routes.getOrNull(selectedIndex).orEmpty()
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