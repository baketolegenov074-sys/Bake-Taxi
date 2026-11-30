package kz.baketaxi.driver_taxi

import android.content.Context
import android.graphics.Color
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
import org.maplibre.android.style.layers.*
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.*
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

class MapEngineManager(private val context: Context, private val scope: CoroutineScope) {
    companion object {
        const val STYLE_URL = "https://styles.maptoolkit.org/street.json"
        fun initializeSdk(context: Context) { MapLibre.getInstance(context) }
    }
    var map: MapLibreMap? = null
        private set
    private val http = OkHttpClient.Builder().connectTimeout(12, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS).build()
    private var lastPoiLoad = 0L

    fun initialize(view: MapView, onLongPress: (LatLng) -> Unit, onReady: () -> Unit) {
        view.getMapAsync { m ->
            map = m
            m.cameraPosition = CameraPosition.Builder().target(LatLng(42.3417, 69.5901)).zoom(14.5).build()
            m.uiSettings.isLogoEnabled = false
            m.uiSettings.setAttributionMargins(0, 0, 12, 8)
            m.addOnMapLongClickListener { p -> onLongPress(p); true }
            m.addOnCameraIdleListener { loadOsmFeaturesIfNeeded() }
            m.setStyle(Style.Builder().fromUri(STYLE_URL)) { style ->
                addLayers(style)
                onReady()
            }
        }
    }

    fun updateRealLocation(location: android.location.Location) {
        val point = Point.fromLngLat(location.longitude, location.latitude)
        map?.getStyle { it.getSourceAs<GeoJsonSource>("gps-position-source")?.setGeoJson(Feature.fromGeometry(point)) }
    }
    fun buildDrivingRoute(start: LatLng, end: LatLng): List<Point> {
        val url = "https://router.project-osrm.org/route/v1/driving/${start.longitude},${start.latitude};${end.longitude},${end.latitude}?overview=full&geometries=geojson"
        return http.newCall(Request.Builder().url(url).header("User-Agent", "Bake-Taxi-Driver/1.0").build()).execute().use { response ->
            if (!response.isSuccessful) error("Маршрут недоступен: HTTP ${response.code}")
            val root = JSONObject(response.body?.string() ?: error("Пустой ответ маршрутизатора"))
            if (root.optString("code") != "Ok") error(root.optString("message", "Маршрут не найден"))
            val routes = root.optJSONArray("routes") ?: error("Маршрут не найден")
            if (routes.length() == 0) error("Маршрут не найден")
            val coordinates = routes.getJSONObject(0).getJSONObject("geometry").getJSONArray("coordinates")
            buildList {
                for (i in 0 until coordinates.length()) {
                    val pair = coordinates.getJSONArray(i)
                    add(Point.fromLngLat(pair.getDouble(0), pair.getDouble(1)))
                }
            }
        }
    }
    fun followLocation(point: LatLng, bearing: Double = 0.0) {
        map?.animateCamera(
            CameraUpdateFactory.newCameraPosition(
                CameraPosition.Builder().target(point).zoom(17.0).tilt(48.0).bearing(bearing).build()
            ), 450
        )
    }
    fun setRoute(points: List<Point>) {
        map?.getStyle { style ->
            val source = style.getSourceAs<GeoJsonSource>("route-source")
            if (points.isEmpty()) source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
            else source?.setGeoJson(LineString.fromLngLats(points))
        }
    }
    fun setDestination(point: LatLng?) {
        map?.getStyle { style ->
            val source = style.getSourceAs<GeoJsonSource>("destination-source")
            if (point == null) source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
            else source?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(point.longitude, point.latitude)))
        }
    }
    fun cameraTo(point: LatLng, zoom: Double = 15.0) {
        map?.animateCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(point).zoom(zoom).tilt(0.0).bearing(0.0).build()), 500)
    }
    fun zoom(delta: Double) {
        map?.let { it.animateCamera(CameraUpdateFactory.zoomTo((it.cameraPosition.zoom + delta).coerceIn(3.0, 20.0))) }
    }
    private fun addLayers(style: Style) {
        style.addSource(GeoJsonSource("route-source"))
        style.addLayer(LineLayer("route-layer", "route-source").withProperties(lineColor(Color.parseColor("#1976D2")), lineWidth(7f), lineCap(Property.LINE_CAP_ROUND), lineJoin(Property.LINE_JOIN_ROUND)))
        style.addSource(GeoJsonSource("destination-source"))
        style.addLayer(CircleLayer("destination-layer", "destination-source").withProperties(circleColor(Color.parseColor("#E53935")), circleRadius(9f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2.5f)))
        style.addSource(GeoJsonSource("gps-position-source"))
        style.addLayer(CircleLayer("gps-position-layer", "gps-position-source").withProperties(circleColor(Color.parseColor("#1976D2")), circleRadius(6f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2.5f)))
        style.addSource(GeoJsonSource("osm-parking-source"))
        style.addSource(GeoJsonSource("osm-signals-source"))
        val parking = CircleLayer("osm-parking-circles", "osm-parking-source").withProperties(circleColor(Color.parseColor("#1565C0")), circleRadius(7f), circleStrokeColor(Color.WHITE), circleStrokeWidth(1.5f))
        parking.setMinZoom(14f); style.addLayer(parking)
        val signals = CircleLayer("osm-signal-circles", "osm-signals-source").withProperties(circleColor(Color.parseColor("#D32F2F")), circleRadius(6f), circleStrokeColor(Color.WHITE), circleStrokeWidth(1.5f))
        signals.setMinZoom(14f); style.addLayer(signals)
    }
    private fun loadOsmFeaturesIfNeeded() {
        val currentMap = map ?: return
        if (currentMap.cameraPosition.zoom < 13.0 || System.currentTimeMillis() - lastPoiLoad < 60_000L) return
        val bounds = currentMap.projection.visibleRegion.latLngBounds
        val south = bounds.latitudeSouth; val west = bounds.longitudeWest
        val north = bounds.latitudeNorth; val east = bounds.longitudeEast
        lastPoiLoad = System.currentTimeMillis()
        scope.launch(Dispatchers.IO) {
            try {
                val query = "[out:json][timeout:20];(node[\"amenity\"=\"parking\"]($south,$west,$north,$east);way[\"amenity\"=\"parking\"]($south,$west,$north,$east);node[\"highway\"=\"traffic_signals\"]($south,$west,$north,$east););out center;"
                val body = "data=" + URLEncoder.encode(query, "UTF-8")
                http.newCall(Request.Builder().url("https://overpass-api.de/api/interpreter").post(body.toRequestBody("application/x-www-form-urlencoded".toMediaType())).header("User-Agent", "BAKE-Navigator/1.0").build()).execute().use { response ->
                    if (!response.isSuccessful) error("Overpass HTTP ${response.code}")
                    val elements = JSONObject(response.body?.string() ?: "{}").optJSONArray("elements") ?: return@use
                    val parking = ArrayList<Feature>(); val lights = ArrayList<Feature>()
                    for (i in 0 until elements.length()) {
                        val item = elements.optJSONObject(i) ?: continue
                        val tags = item.optJSONObject("tags") ?: JSONObject()
                        val center = item.optJSONObject("center")
                        val lat = if (item.has("lat")) item.optDouble("lat") else center?.optDouble("lat") ?: continue
                        val lon = if (item.has("lon")) item.optDouble("lon") else center?.optDouble("lon") ?: continue
                        val feature = Feature.fromGeometry(Point.fromLngLat(lon, lat))
                        if (tags.optString("amenity") == "parking") parking.add(feature)
                        if (tags.optString("highway") == "traffic_signals") lights.add(feature)
                    }
                    withContext(Dispatchers.Main) {
                        map?.getStyle { style ->
                            style.getSourceAs<GeoJsonSource>("osm-parking-source")?.setGeoJson(FeatureCollection.fromFeatures(parking))
                            style.getSourceAs<GeoJsonSource>("osm-signals-source")?.setGeoJson(FeatureCollection.fromFeatures(lights))
                        }
                    }
                }
            } catch (_: Exception) { }
        }
    }
}