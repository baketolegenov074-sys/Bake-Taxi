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

private const val EARTH_RADIUS_METERS = 6371000.0

fun offsetLocation(origin: LatLng, distanceMeters: Double, bearingDegrees: Double): LatLng {
    val angularDistance = distanceMeters / EARTH_RADIUS_METERS
    val bearing = Math.toRadians(bearingDegrees)
    val originLatitude = Math.toRadians(origin.latitude)
    val originLongitude = Math.toRadians(origin.longitude)

    val targetLatitude = Math.asin(
        Math.sin(originLatitude) * Math.cos(angularDistance) +
            Math.cos(originLatitude) * Math.sin(angularDistance) * Math.cos(bearing)
    )
    val targetLongitude = originLongitude + Math.atan2(
        Math.sin(bearing) * Math.sin(angularDistance) * Math.cos(originLatitude),
        Math.cos(angularDistance) - Math.sin(originLatitude) * Math.sin(targetLatitude)
    )
    val normalizedLongitude = ((Math.toDegrees(targetLongitude) + 540.0) % 360.0) - 180.0
    return LatLng(Math.toDegrees(targetLatitude), normalizedLongitude)
}

class MapEngineManager(private val context: Context, private val scope: CoroutineScope) {
    companion object {
        const val STYLE_URL = "https://styles.maptoolkit.org/street.json"
        fun initializeSdk(context: Context) { MapLibre.getInstance(context) }
    }
    var map: MapLibreMap? = null
        private set
    private val http = OkHttpClient.Builder().connectTimeout(12, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS).build()
    private var lastPoiLoad = 0L
    private var styleReady = false
    private var pendingRoute: List<Point>? = null
    private var pendingDestination: LatLng? = null
    private var pendingLocation: Point? = null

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
                styleReady = true
                pendingLocation?.let { point ->
                    style.getSourceAs<GeoJsonSource>("gps-position-source")
                        ?.setGeoJson(Feature.fromGeometry(point))
                }
                pendingRoute?.let { points ->
                    val source = style.getSourceAs<GeoJsonSource>("route-source")
                    if (points.isEmpty()) source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
                    else source?.setGeoJson(LineString.fromLngLats(points))
                }
                if (pendingDestination != null) {
                    val point = pendingDestination!!
                    style.getSourceAs<GeoJsonSource>("destination-source")
                        ?.setGeoJson(Feature.fromGeometry(Point.fromLngLat(point.longitude, point.latitude)))
                }
                pendingLocation = null
                pendingRoute = null
                pendingDestination = null
                onReady()
            }
        }
    }

    fun updateRealLocation(location: android.location.Location) {
        val point = Point.fromLngLat(location.longitude, location.latitude)
        if (!styleReady) {
            pendingLocation = point
            return
        }
        map?.getStyle { it.getSourceAs<GeoJsonSource>("gps-position-source")?.setGeoJson(Feature.fromGeometry(point)) }
    }
    fun buildDrivingRoute(start: LatLng, end: LatLng): List<Point> {
        val requestJson = JSONObject().apply {
            put("locations", org.json.JSONArray().apply {
                put(JSONObject().put("lat", start.latitude).put("lon", start.longitude).put("type", "break"))
                put(JSONObject().put("lat", end.latitude).put("lon", end.longitude).put("type", "break"))
            })
            put("costing", "auto")
            put("units", "kilometers")
            put("language", "ru-RU")
            put("directions_type", "maneuvers")
            put("shape_format", "polyline6")
        }
        val body = requestJson.toString().toRequestBody("application/json; charset=utf-8".toMediaType())
        return http.newCall(
            Request.Builder()
                .url("https://valhalla1.openstreetmap.de/route")
                .post(body)
                .header("User-Agent", "Bake-Taxi-Driver/1.0")
                .header("X-Client-Id", "bake-taxi-android")
                .build()
        ).execute().use { response ->
            val responseText = response.body?.string().orEmpty()
            if (!response.isSuccessful) error("Valhalla недоступна: HTTP ${response.code}")
            val root = JSONObject(responseText)
            root.optJSONObject("trip")?.optJSONArray("legs")
                ?: error(root.optJSONObject("error")?.optString("message") ?: "Valhalla не вернула маршрут")
            val legs = root.getJSONObject("trip").getJSONArray("legs")
            if (legs.length() == 0) error("Маршрут не найден")
            val points = ArrayList<Point>()
            for (i in 0 until legs.length()) {
                val encoded = legs.getJSONObject(i).optString("shape")
                if (encoded.isBlank()) continue
                points.addAll(decodePolyline6(encoded))
            }
            if (points.size < 2) error("Valhalla вернула пустую геометрию маршрута")
            points
        }
    }

    private fun decodePolyline6(encoded: String): List<Point> {
        val points = ArrayList<Point>()
        var index = 0
        var latitude = 0
        var longitude = 0
        while (index < encoded.length) {
            var result = 0
            var shift = 0
            var chunk: Int
            do {
                if (index >= encoded.length || shift > 30) error("Некорректная геометрия Valhalla")
                chunk = encoded[index++].code - 63
                if (chunk < 0 || chunk > 0x3f) error("Некорректная геометрия Valhalla")
                result = result or ((chunk and 0x1f) shl shift)
                shift += 5
            } while (chunk >= 0x20)
            latitude += if ((result and 1) != 0) (result shr 1).inv() else (result shr 1)

            result = 0
            shift = 0
            do {
                if (index >= encoded.length || shift > 30) error("Некорректная геометрия Valhalla")
                chunk = encoded[index++].code - 63
                if (chunk < 0 || chunk > 0x3f) error("Некорректная геометрия Valhalla")
                result = result or ((chunk and 0x1f) shl shift)
                shift += 5
            } while (chunk >= 0x20)
            longitude += if ((result and 1) != 0) (result shr 1).inv() else (result shr 1)
            points.add(Point.fromLngLat(longitude / 1_000_000.0, latitude / 1_000_000.0))
        }
        return points
    }
    fun followLocation(point: LatLng, bearing: Double = 0.0) {
        val currentMap = map ?: return
        val currentZoom = currentMap.cameraPosition.zoom.takeIf { it.isFinite() } ?: 17.0
        val shiftMeters = 130.0 * Math.pow(2.0, 16.5 - currentZoom)
        val cameraCenter = offsetLocation(point, shiftMeters, bearing)
        currentMap.animateCamera(
            CameraUpdateFactory.newCameraPosition(
                CameraPosition.Builder().target(cameraCenter).zoom(17.0).tilt(48.0).bearing(bearing).build()
            ), 450
        )
    }
    fun setRoute(points: List<Point>) {
        if (!styleReady) {
            pendingRoute = points
            return
        }
        map?.getStyle { style ->
            val source = style.getSourceAs<GeoJsonSource>("route-source")
            if (points.isEmpty()) source?.setGeoJson(FeatureCollection.fromFeatures(emptyArray()))
            else source?.setGeoJson(LineString.fromLngLats(points))
        }
    }
    fun setDestination(point: LatLng?) {
        if (!styleReady) {
            pendingDestination = point
            return
        }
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