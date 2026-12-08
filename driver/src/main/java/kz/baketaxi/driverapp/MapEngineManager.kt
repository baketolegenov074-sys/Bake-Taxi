package kz.baketaxi.driverapp
import android.content.Context
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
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
import org.json.JSONArray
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
private const val EARTH_RADIUS_METERS = 6371000.0

private fun offsetLocation(origin: LatLng, distanceMeters: Double, bearingDegrees: Double): LatLng {
  val angularDistance = distanceMeters / EARTH_RADIUS_METERS
  val bearing = Math.toRadians(bearingDegrees)
  val originLatitude = Math.toRadians(origin.latitude)
  val originLongitude = Math.toRadians(origin.longitude)
  val targetLatitude = kotlin.math.asin(
   kotlin.math.sin(originLatitude) * kotlin.math.cos(angularDistance) +
    kotlin.math.cos(originLatitude) * kotlin.math.sin(angularDistance) * kotlin.math.cos(bearing)
  )
  val targetLongitude = originLongitude + kotlin.math.atan2(
   kotlin.math.sin(bearing) * kotlin.math.sin(angularDistance) * kotlin.math.cos(originLatitude),
   kotlin.math.cos(angularDistance) - kotlin.math.sin(originLatitude) * kotlin.math.sin(targetLatitude)
  )
  val normalizedLongitude = ((Math.toDegrees(targetLongitude) + 540.0) % 360.0) - 180.0
  return LatLng(Math.toDegrees(targetLatitude), normalizedLongitude)
}

class MapEngineManager(private val context: Context, private val scope: CoroutineScope) {
 companion object {
  const val STYLE_URL="https://styles.maptoolkit.org/street.json"
  fun initializeSdk(context:Context){MapLibre.getInstance(context)}
 }
 var map:MapLibreMap?=null;private set
 var onAlternativeRouteTap: ((Int)->Unit)? = null
 private val http=OkHttpClient.Builder().connectTimeout(12,TimeUnit.SECONDS).readTimeout(25,TimeUnit.SECONDS).build()
 private var displayedGps: LatLng? = null
 private var displayedBearing: Float = 0f
 private var smoothBearing: Float? = null
 private var gpsSource: GeoJsonSource? = null
 private var routeSource: GeoJsonSource? = null
 private var lastCameraAnimationAt = 0L
 private var frameLoopActive = false
 private var frameCallback: Choreographer.FrameCallback? = null
 private var cameraFocusShiftCoefficient = 25.0

 fun setCameraFocusShiftCoefficient(value: Double) {
  cameraFocusShiftCoefficient = value.coerceIn(0.0, 100.0)
 }

 var isFollowMode = true
  private set
 private var followCourseUp = false
 private var lastArrowGeoJsonUpdateAt = 0L
 private var lastRouteGeometryUpdateAt = 0L
 private var gpsAnchor: LatLng? = null
 private var gpsAnchorElapsedMs = 0L
 private var gpsFixIntervalMs = 1_000L
 private var gpsSpeedMetersPerSecond = 0f
 private var gpsHeading = 0f
 private var correctionOffsetLatitude = 0.0
 private var correctionOffsetLongitude = 0.0
 private var correctionStartedAt = 0L
 private val correctionDurationMs = 350L
 private var lastAcceptedFixElapsedMs = 0L
 private var lastAcceptedFixPriority = -1
 private var activeRoutePoints: List<Point> = emptyList()
 // Monotonic segment cursor prevents the erased route tail from reappearing.
 private var routeProgressSegmentIndex: Int = 0
 private var styleReady: Boolean = false
 private val pedestrianCrossings = LinkedHashMap<String, LatLng>()
 private val warnedCrossingIds = LinkedHashSet<String>()
 private val speedCameras = LinkedHashMap<String, LatLng>()
 private val warnedCameraIds = LinkedHashSet<String>()
 private var lastWarningLocation: LatLng? = null
 private var lastWarningHeading: Float? = null
 var onPedestrianCrossingWarning: ((Int) -> Unit)? = null
 var onSpeedCameraWarning: ((Int) -> Unit)? = null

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
   m.setStyle(Style.Builder().fromUri(STYLE_URL)){s->
    styleReady=false
    s.layers.filterIsInstance<FillExtrusionLayer>().forEach { layer -> s.removeLayer(layer) }
    addLayers(s)
    gpsSource=s.getSourceAs<GeoJsonSource>("gps-position-source")
    routeSource=s.getSourceAs<GeoJsonSource>("route-source")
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
  // Road-correlated fixes take priority over a raw GPS fix with the same timestamp.
  val target=roadSnap?.let { LatLng(it.latitude,it.longitude) }
      ?: LatLng(location.latitude,location.longitude)
  acceptGpsFix(location,target,followCourseUp,if(roadSnap!=null) 1 else 0)
 }

 private fun acceptGpsFix(location:android.location.Location,target:LatLng,followCamera:Boolean,priority:Int){
  val now=SystemClock.elapsedRealtime()
  val previousPosition = gpsAnchor ?: displayedGps
  if (previousPosition != null && location.speed < 0.833f &&
      distanceMeters(previousPosition.latitude, previousPosition.longitude, target.latitude, target.longitude) < 2.0) return
  val fixElapsed=if(location.elapsedRealtimeNanos>0L) location.elapsedRealtimeNanos/1_000_000L else now
  if(fixElapsed<lastAcceptedFixElapsedMs ||
     (fixElapsed==lastAcceptedFixElapsedMs && priority<=lastAcceptedFixPriority)) return
  if(lastAcceptedFixElapsedMs>0L && fixElapsed>lastAcceptedFixElapsedMs){
   gpsFixIntervalMs=(fixElapsed-lastAcceptedFixElapsedMs).coerceIn(250L,2_500L)
  }
  val current=positionAt(now)?:displayedGps?:target
  val moving=location.speed.isFinite() && location.speed>=0.833f
  val canRotate=moving && location.speed>=1.389f
  val routeHeading=if(canRotate) routeBearingNear(target.latitude,target.longitude) else null
  val nextHeading=when {
   !canRotate -> displayedBearing
   routeHeading!=null -> routeHeading
   location.hasBearing() && location.bearing.isFinite() -> location.bearing
   else -> displayedBearing
  }
  val normalized=((nextHeading%360f)+360f)%360f
  if(canRotate){
   val previous=smoothBearing ?: displayedBearing
   val delta=((normalized-previous+540f)%360f)-180f
   if(kotlin.math.abs(delta)>=5f){
    smoothBearing=((previous+delta*0.38f)%360f+360f)%360f
    displayedBearing=smoothBearing ?: displayedBearing
   }
  }
  val ageAtReceipt=(now-fixElapsed).coerceIn(0L,1_500L)
  val baseAtNow=if(moving) destinationPoint(
   target.latitude,target.longitude,normalized.toDouble(),
   location.speed.toDouble()*ageAtReceipt/1_000.0
  ) else current
  correctionOffsetLatitude=current.latitude-baseAtNow.latitude
  correctionOffsetLongitude=current.longitude-baseAtNow.longitude
  correctionStartedAt=now
  gpsAnchor=if(moving) target else current
  gpsAnchorElapsedMs=fixElapsed
  gpsSpeedMetersPerSecond=if(moving) location.speed else 0f
  if(moving){ gpsHeading=displayedBearing }
  if (followCamera) isFollowMode = true
  followCourseUp=followCamera && isFollowMode
  lastAcceptedFixElapsedMs=fixElapsed
  lastAcceptedFixPriority=priority
  // Route geometry is snapped and refreshed together with the arrow on each render frame.
  if (followCourseUp && isFollowMode) animateFollowCamera(positionAt(now) ?: target, displayedBearing)
  if(displayedGps==null) displayedGps=current
  startFrameLoop()
 }

 private fun startFrameLoop(){
  if(frameLoopActive) return
  frameLoopActive=true
  val callback=object:Choreographer.FrameCallback{
   override fun doFrame(frameTimeNanos:Long){
    if(!frameLoopActive) return
    renderFrame(SystemClock.elapsedRealtime())
    if(frameLoopActive) Choreographer.getInstance().postFrameCallback(this)
   }
  }
  frameCallback=callback
  Choreographer.getInstance().postFrameCallback(callback)
 }

 private fun stopFrameLoop(){
  frameLoopActive=false
  frameCallback?.let{Choreographer.getInstance().removeFrameCallback(it)}
  frameCallback=null
 }

 private fun renderFrame(now:Long){
  if(!styleReady) return
  val rawPosition=positionAt(now)?:return
  // Snap the arrow to the remaining route and publish arrow + route from this same frame.
  val snappedLocation=snapToRemainingRoute(rawPosition)
  displayedGps=snappedLocation
  setGpsPoint(snappedLocation, displayedBearing)
  lastArrowGeoJsonUpdateAt = now
  if(now-lastAcceptedFixElapsedMs>5_000L) stopFrameLoop()
 }

 private fun positionAt(now:Long):LatLng?{
  val anchor=gpsAnchor?:return displayedGps
  val predictionHorizon=gpsFixIntervalMs.plus(400L).coerceAtMost(1_500L)
  val age=(now-gpsAnchorElapsedMs).coerceIn(0L,predictionHorizon)
  val predicted=if(gpsSpeedMetersPerSecond>=0.833f){
   destinationPoint(anchor.latitude,anchor.longitude,gpsHeading.toDouble(),gpsSpeedMetersPerSecond*age/1_000.0)
  }else anchor
  val correction=(1.0-((now-correctionStartedAt).toDouble()/correctionDurationMs).coerceIn(0.0,1.0))
  return LatLng(
   predicted.latitude+correctionOffsetLatitude*correction,
   predicted.longitude+correctionOffsetLongitude*correction
  )
 }

 fun dispose(){
  followCourseUp=false
  stopFrameLoop()
  gpsSource=null
  routeSource=null
  map=null
 }

 fun centerOnGps(position:LatLng){
  isFollowMode = true
  followCourseUp = true
  pendingGpsCamera=position
  val currentMap=map
  if(styleReady && currentMap!=null){
   currentMap.cancelTransitions()
   val speedKmh = gpsSpeedMetersPerSecond * 3.6f
   val zoom = when {
    speedKmh < 30f -> 17.3
    speedKmh <= 65f -> 16.0
    else -> 14.6
   }
   val bearing = if (gpsSpeedMetersPerSecond >= 1.389f) displayedBearing else currentMap.cameraPosition.bearing.toFloat()
   val shiftMeters = cameraFocusShiftCoefficient * Math.pow(2.0, 16.5 - zoom)
   val cameraCenter = offsetLocation(position, shiftMeters, bearing.toDouble())
   currentMap.animateCamera(CameraUpdateFactory.newCameraPosition(
    CameraPosition.Builder().target(cameraCenter).zoom(zoom)
     .tilt(45.0).bearing(bearing.toDouble()).build()
   ), 650)
   pendingGpsCamera=null
  }
 }

 fun onUserGesture(){
  isFollowMode = false
  followCourseUp = false
  map?.cancelTransitions()
  stopFrameLoop()
 }

 fun setManualCameraMode(){
  isFollowMode = false
  followCourseUp = false
  map?.cancelTransitions()
 }

 fun zoomBy(delta: Double){
  val currentMap = map ?: return
  setManualCameraMode()
  currentMap.animateCamera(
   if (delta > 0) CameraUpdateFactory.zoomIn() else CameraUpdateFactory.zoomOut(),
   180
  )
 }

  fun setTrafficSegments(segments: JSONArray) {
   val features = ArrayList<Feature>()
   for (index in 0 until segments.length()) {
    val item = segments.optJSONObject(index) ?: continue
    val lat = item.optDouble("lat", Double.NaN); val lng = item.optDouble("lng", Double.NaN)
    if (!lat.isFinite() || !lng.isFinite()) continue
    val toLat = item.optDouble("to_lat", Double.NaN); val toLng = item.optDouble("to_lng", Double.NaN)
    val geometry: Geometry = if (toLat.isFinite() && toLng.isFinite())
     LineString.fromLngLats(listOf(Point.fromLngLat(lng, lat), Point.fromLngLat(toLng, toLat)))
    else Point.fromLngLat(lng, lat)
    features.add(Feature.fromGeometry(geometry).apply { addStringProperty("level", item.optString("level", "yellow")) })
   }
   map?.getStyle { style ->
    style.getSourceAs<GeoJsonSource>("traffic-source")?.setGeoJson(FeatureCollection.fromFeatures(features.toTypedArray()))
   }
  }

 private fun setGpsPoint(position:LatLng,bearing:Float){
  if(!styleReady) return
  val point=Point.fromLngLat(position.longitude,position.latitude)
  val feature=Feature.fromGeometry(point).apply { addNumberProperty("bearing",bearing.toDouble()) }
  gpsSource?.setGeoJson(feature)
 }
 fun setSimulationMarker(point:LatLng){
  map?.getStyle{s->s.getSourceAs<GeoJsonSource>("sim-marker-source")?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(point.longitude,point.latitude)))}
 }
 fun clearSimulationMarker(){
  map?.getStyle{s->s.getSourceAs<GeoJsonSource>("sim-marker-source")?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))}
 }
 fun setRoute(points:List<Point>){
  activeRoutePoints=points.toList()
  routeProgressSegmentIndex=0
  map?.getStyle{s->
   val src=s.getSourceAs<GeoJsonSource>("route-source")
   routeSource=src
   if(points.isEmpty())src?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))else src?.setGeoJson(LineString.fromLngLats(points))
  }
 }
 fun clearRouteLine(){
  activeRoutePoints=emptyList()
  routeProgressSegmentIndex=0
  map?.getStyle{s->
   routeSource=s.getSourceAs<GeoJsonSource>("route-source")
   routeSource?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
   s.getSourceAs<GeoJsonSource>("route-alt-source-0")?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
   s.getSourceAs<GeoJsonSource>("route-alt-source-1")?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
  }
 }
 fun setRouteAlternatives(
  routes:List<List<Point>>,
  selectedIndex:Int,
  labels:List<String> = emptyList()
 ){
  map?.getStyle { style ->
   val main=routes.getOrNull(selectedIndex).orEmpty()
   activeRoutePoints=main.toList()
   routeProgressSegmentIndex=0
   routeSource=style.getSourceAs<GeoJsonSource>("route-source")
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
 fun setSharedStopMarkers(points: List<Triple<Double, Double, String>>) {
  val features = points.mapNotNull { (lat, lon, label) ->
   if (!lat.isFinite() || !lon.isFinite() || lat !in -90.0..90.0 || lon !in -180.0..180.0) null
   else Feature.fromGeometry(Point.fromLngLat(lon, lat)).apply { addStringProperty("label", label) }
  }
  map?.getStyle { style ->
   style.getSourceAs<GeoJsonSource>("shared-stops-source")
    ?.setGeoJson(FeatureCollection.fromFeatures(features.toTypedArray()))
  }
 }
 fun setDestination(p:LatLng?){map?.getStyle{s->val src=s.getSourceAs<GeoJsonSource>("destination-source");if(p==null)src?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))else src?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(p.longitude,p.latitude)))}}
 fun cameraTo(p:LatLng,zoom:Double=14.5){map?.animateCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(p).zoom(zoom).tilt(0.0).bearing(0.0).build()),500)}
 fun follow(p:LatLng,bearing:Double){
  val location=android.location.Location("course-up").apply { latitude=p.latitude; longitude=p.longitude; speed=2f; setBearing(bearing.toFloat()) }
  updateCourseUp(location,true)
 }
 
 /** Course-Up: the vehicle glyph stays screen-up; the map rotates underneath it. */
 fun updateCourseUp(location:android.location.Location,enabled:Boolean,positionOverride:LatLng?=null){
  val position=positionOverride?:LatLng(location.latitude,location.longitude)
  if(!enabled){
   followCourseUp=false
   acceptGpsFix(location,position,false,0)
   return
  }
  // Heading filtering is centralized in acceptGpsFix; low-speed compass noise is ignored.
  acceptGpsFix(location,position,true,0)
 }
 
 private fun routeBearingNear(latitude:Double,longitude:Double):Float?{
  if(activeRoutePoints.size<2) return null
  val cosLat=kotlin.math.cos(Math.toRadians(latitude)).coerceAtLeast(0.01)
  var bestDistance=Double.MAX_VALUE
  var bestBearing:Float?=null
  for(i in 0 until activeRoutePoints.lastIndex){
   val a=activeRoutePoints[i];val b=activeRoutePoints[i+1]
   val ax=(a.longitude()-longitude)*111320.0*cosLat
   val ay=(a.latitude()-latitude)*110540.0
   val bx=(b.longitude()-longitude)*111320.0*cosLat
   val by=(b.latitude()-latitude)*110540.0
   val dx=bx-ax;val dy=by-ay;val den=dx*dx+dy*dy
   val t=if(den<=0.0001)0.0 else (-(ax*dx+ay*dy)/den).coerceIn(0.0,1.0)
   val px=ax+t*dx;val py=ay+t*dy
   val distance=kotlin.math.hypot(px,py)
   if(distance<bestDistance){
    bestDistance=distance
    bestBearing=((Math.toDegrees(kotlin.math.atan2(dx,dy))+360.0)%360.0).toFloat()
   }
  }
  return bestBearing?.takeIf{bestDistance<=25.0}
 }
 
 private fun snapToRemainingRoute(position:LatLng):LatLng{
  if(activeRoutePoints.size<2) return position
  val latitude=position.latitude
  val longitude=position.longitude
  val firstSegment=routeProgressSegmentIndex.coerceIn(0,activeRoutePoints.lastIndex-1)
  val cosLat=kotlin.math.cos(Math.toRadians(latitude)).coerceAtLeast(0.01)
  var bestDistance=Double.MAX_VALUE;var bestIndex=firstSegment;var bestT=0.0
  // Search only this segment and the route ahead. The cursor never moves backwards,
  // so geometry already passed by the driver cannot be drawn again behind the marker.
  for(i in firstSegment until activeRoutePoints.lastIndex){
   val a=activeRoutePoints[i];val b=activeRoutePoints[i+1]
   val ax=(a.longitude()-longitude)*111320.0*cosLat
   val ay=(a.latitude()-latitude)*110540.0
   val bx=(b.longitude()-longitude)*111320.0*cosLat
   val by=(b.latitude()-latitude)*110540.0
   val dx=bx-ax;val dy=by-ay;val den=dx*dx+dy*dy
   val t=if(den<=0.0001)0.0 else (-(ax*dx+ay*dy)/den).coerceIn(0.0,1.0)
   val distance=kotlin.math.hypot(ax+t*dx,ay+t*dy)
   if(distance<bestDistance){bestDistance=distance;bestIndex=i;bestT=t}
  }
  routeProgressSegmentIndex=bestIndex
  val a=activeRoutePoints[bestIndex];val b=activeRoutePoints[bestIndex+1]
  val snapped=Point.fromLngLat(
   a.longitude()+(b.longitude()-a.longitude())*bestT,
   a.latitude()+(b.latitude()-a.latitude())*bestT
  )
  val remaining=ArrayList<Point>()
  remaining.add(snapped)
  for(i in bestIndex+1 until activeRoutePoints.size) remaining.add(activeRoutePoints[i])
  if(remaining.size>=2) routeSource?.setGeoJson(LineString.fromLngLats(remaining))
  return LatLng(snapped.latitude(),snapped.longitude())
 }

 private fun animateFollowCamera(position:LatLng,bearing:Float){
  val m=map?:return
  val now=SystemClock.elapsedRealtime()
  if(now-lastCameraAnimationAt<250L) return
  lastCameraAnimationAt=now
  val speedKmh = gpsSpeedMetersPerSecond * 3.6f
  val zoom = when {
   speedKmh < 30f -> 17.3
   speedKmh <= 65f -> 16.0
   else -> 14.6
  }
  // Keep the vehicle in the lower third so the upcoming route stays visible.
  val shiftMeters=cameraFocusShiftCoefficient*Math.pow(2.0,16.5-zoom)
  val cameraCenter=offsetLocation(position,shiftMeters,bearing.toDouble())
  val update=CameraUpdateFactory.newCameraPosition(
   CameraPosition.Builder().target(cameraCenter).zoom(zoom).tilt(45.0).bearing(bearing.toDouble()).build()
  )
  // MapLibre's false easing flag selects a linear interpolator.
  m.easeCamera(update,950,false)
 }
 
 private fun destinationPoint(latitude:Double,longitude:Double,bearing:Double,distanceMeters:Double):LatLng{
  val angular=distanceMeters/6371000.0
  val heading=Math.toRadians(bearing)
  val lat1=Math.toRadians(latitude);val lon1=Math.toRadians(longitude)
  val lat2=kotlin.math.asin(kotlin.math.sin(lat1)*kotlin.math.cos(angular)+kotlin.math.cos(lat1)*kotlin.math.sin(angular)*kotlin.math.cos(heading))
  val lon2=lon1+kotlin.math.atan2(kotlin.math.sin(heading)*kotlin.math.sin(angular)*kotlin.math.cos(lat1),kotlin.math.cos(angular)-kotlin.math.sin(lat1)*kotlin.math.sin(lat2))
  return LatLng(Math.toDegrees(lat2),Math.toDegrees(lon2))
 }
 
 fun loadLogo(image:ImageView){scope.launch(Dispatchers.IO){try{
  val bytes=http.newCall(Request.Builder().url("https://www.maptoolkit.org/assets/maptoolkit-attribution.png").header("User-Agent","BAKE-Navigator/1.0").build()).execute().use{if(!it.isSuccessful)return@launch;it.body?.bytes()?:return@launch}
  val bitmap=android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size)?:return@launch
  withContext(Dispatchers.Main){image.setImageBitmap(bitmap)}
 }catch(_:Exception){}}}
 private fun addLayers(s:Style){
  // Approximate center divider for mapped two-way streets.
  // Maptoolkit's road tiles expose oneway, but not lane-marking geometry.
  val twoWayCenterLine = LineLayer("two-way-center-divider", "mtk")
   .withSourceLayer("road")
   .withProperties(
    lineColor(Color.parseColor("#FFFFFF")),
    lineOpacity(0.88f),
    lineWidth(1.25f),
    lineDasharray(arrayOf(2f, 2f)),
    lineCap(Property.LINE_CAP_BUTT),
    lineJoin(Property.LINE_JOIN_ROUND)
   )
   .withFilter(Expression.all(
    Expression.not(Expression.has("oneway")),
    Expression.any(
     Expression.eq(Expression.get("type"), Expression.literal("motorway")),
     Expression.eq(Expression.get("type"), Expression.literal("trunk")),
     Expression.eq(Expression.get("type"), Expression.literal("primary")),
     Expression.eq(Expression.get("type"), Expression.literal("secondary")),
     Expression.eq(Expression.get("type"), Expression.literal("tertiary")),
     Expression.eq(Expression.get("type"), Expression.literal("minor"))
    )
   ))
  twoWayCenterLine.setMinZoom(15.0f)
  s.addLayer(twoWayCenterLine)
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

  s.addSource(GeoJsonSource("traffic-source"))
  s.addLayer(LineLayer("traffic-yellow-lines","traffic-source").withFilter(Expression.eq(Expression.get("level"),Expression.literal("yellow")))
   .withProperties(lineColor(Color.parseColor("#F9A825")),lineWidth(8f),lineOpacity(0.9f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(LineLayer("traffic-red-lines","traffic-source").withFilter(Expression.eq(Expression.get("level"),Expression.literal("red")))
   .withProperties(lineColor(Color.parseColor("#D32F2F")),lineWidth(9f),lineOpacity(0.95f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(LineLayer("traffic-closed-lines","traffic-source").withFilter(Expression.eq(Expression.get("level"),Expression.literal("closed")))
   .withProperties(lineColor(Color.parseColor("#424242")),lineWidth(10f),lineOpacity(0.95f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addSource(GeoJsonSource("route-source"))
  s.addLayer(LineLayer("route-outline-layer","route-source").withProperties(lineColor(Color.parseColor("#17324D")),lineWidth(14f),lineOpacity(0.88f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addLayer(LineLayer("route-layer","route-source").withProperties(lineColor(Color.parseColor("#1976D2")),lineWidth(9.5f),lineCap(Property.LINE_CAP_ROUND),lineJoin(Property.LINE_JOIN_ROUND)))
  s.addSource(GeoJsonSource("shared-stops-source"))
  s.addLayer(SymbolLayer("shared-stops-layer","shared-stops-source").withProperties(
   textField(Expression.get("label")),textSize(11f),textColor(Color.parseColor("#17324D")),
   textHaloColor(Color.WHITE),textHaloWidth(2.5f),textAnchor(Property.TEXT_ANCHOR_TOP),
   textOffset(arrayOf(0f,1.2f)),textAllowOverlap(true),textIgnorePlacement(true)
  ))
  s.addSource(GeoJsonSource("destination-source"));s.addLayer(CircleLayer("destination-layer","destination-source").withProperties(circleColor(Color.parseColor("#E53935")),circleRadius(9f),circleStrokeColor(Color.WHITE),circleStrokeWidth(2.5f)))
  val arrowDrawable=ContextCompat.getDrawable(context,R.drawable.ic_navigation_arrow)
  if(arrowDrawable!=null){
   val arrowSize=(48f*context.resources.displayMetrics.density).toInt().coerceAtLeast(48)
   val arrowBitmap=Bitmap.createBitmap(arrowSize,arrowSize,Bitmap.Config.ARGB_8888)
   val canvas=Canvas(arrowBitmap);arrowDrawable.setBounds(0,0,arrowSize,arrowSize);arrowDrawable.draw(canvas)
   s.addImage("bake-navigation-arrow",arrowBitmap)
   s.addSource(GeoJsonSource("gps-position-source"))
   val gpsArrowLayer = SymbolLayer("gps-position-layer","gps-position-source").withProperties(
    iconImage("bake-navigation-arrow"),iconSize(1.0f),iconRotate(0f),
    iconRotationAlignment(Property.ICON_ROTATION_ALIGNMENT_VIEWPORT),iconAnchor(Property.ICON_ANCHOR_CENTER),
    iconAllowOverlap(true),iconIgnorePlacement(true)
   )
   s.addLayer(gpsArrowLayer)
  }
  s.addSource(GeoJsonSource("sim-marker-source"));s.addLayer(CircleLayer("sim-marker-layer","sim-marker-source").withProperties(circleColor(Color.parseColor("#FF9800")),circleRadius(8f),circleStrokeColor(Color.WHITE),circleStrokeWidth(2.5f)))
  s.addSource(GeoJsonSource("osm-parking-source"))
  val p=CircleLayer("osm-parking-circles","osm-parking-source").withProperties(circleColor(Color.parseColor("#1565C0")),circleRadius(7f),circleStrokeColor(Color.WHITE),circleStrokeWidth(1.5f));p.setMinZoom(14f);s.addLayer(p)
  val pt=SymbolLayer("osm-parking-labels","osm-parking-source").withProperties(textField("P"),textSize(10f),textColor(Color.WHITE),textIgnorePlacement(true),textAllowOverlap(true));pt.setMinZoom(14f);s.addLayer(pt)
 }
 private fun checkPedestrianCrossing(latitude:Double,longitude:Double,speedMetersPerSecond:Float){
  if (pedestrianCrossings.isEmpty()) return
  var nearestId:String?=null
  var nearestMeters=Double.MAX_VALUE
  for((id,point) in pedestrianCrossings){
   val distance=distanceMeters(latitude,longitude,point.latitude,point.longitude)
   if (distance > 260.0) warnedCrossingIds.remove(id)
   if(distance<nearestMeters){nearestMeters=distance;nearestId=id}
  }
  if(speedMetersPerSecond>=0.7f && nearestId!=null && nearestMeters<=180.0 && warnedCrossingIds.add(nearestId)){
   onPedestrianCrossingWarning?.invoke(nearestMeters.toInt().coerceAtLeast(1))
  }
 }

 private fun checkSpeedCamera(latitude:Double,longitude:Double,speedMetersPerSecond:Float,heading:Float?){
  if (speedCameras.isEmpty()) return
  var nearestId:String?=null
  var nearestMeters=Double.MAX_VALUE
  for((id,point) in speedCameras){
   val distance=distanceMeters(latitude,longitude,point.latitude,point.longitude)
   if (distance > 800.0) {
    warnedCameraIds.remove(id)
    continue
   }
   if (speedMetersPerSecond < 2.0f || heading == null || !heading.isFinite()) continue
   val bearing=bearingTo(latitude,longitude,point.latitude,point.longitude)
   val angle=kotlin.math.abs(((bearing-heading+540.0)%360.0)-180.0)
   if(angle<=75.0 && distance<nearestMeters){
    nearestMeters=distance
    nearestId=id
   }
  }
  if(nearestId!=null && nearestMeters<=650.0 && warnedCameraIds.add(nearestId)){
   onSpeedCameraWarning?.invoke(nearestMeters.toInt().coerceAtLeast(1))
  }
 }

 private fun bearingTo(lat1:Double,lon1:Double,lat2:Double,lon2:Double):Double{
  val p1=Math.toRadians(lat1);val p2=Math.toRadians(lat2);val dLon=Math.toRadians(lon2-lon1)
  return (Math.toDegrees(kotlin.math.atan2(kotlin.math.sin(dLon)*kotlin.math.cos(p2),kotlin.math.cos(p1)*kotlin.math.sin(p2)-kotlin.math.sin(p1)*kotlin.math.cos(p2)*kotlin.math.cos(dLon)))+360.0)%360.0
 }

 private fun distanceMeters(lat1:Double,lon1:Double,lat2:Double,lon2:Double):Double{
  val dLat=Math.toRadians(lat2-lat1);val dLon=Math.toRadians(lon2-lon1)
  val a=kotlin.math.sin(dLat/2)*kotlin.math.sin(dLat/2)+kotlin.math.cos(Math.toRadians(lat1))*Math.cos(Math.toRadians(lat2))*kotlin.math.sin(dLon/2)*kotlin.math.sin(dLon/2)
  return 6371000.0*2*kotlin.math.atan2(kotlin.math.sqrt(a),kotlin.math.sqrt(1-a))
 }
}