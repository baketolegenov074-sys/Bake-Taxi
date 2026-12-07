package kz.baketaxi.driverapp

import android.content.Context
import android.location.Location
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

enum class RoadWarningType { CAMERA, TRAFFIC_SIGNAL, SPEED_40, SPEED_50, SPEED_60, CROSSING }
data class RoadWarningPoint(val id: String, val latitude: Double, val longitude: Double, val type: RoadWarningType, val label: String)
data class RoadWarningEvent(val id: String, val type: RoadWarningType, val label: String, val distanceMeters: Int)

class CityRoadWarnings(private val context: Context) {
    companion object {
        private const val TAG = "BAKE_ROAD_WARNINGS"
        private const val PREFS = "bake_city_road_warnings"
        private const val CACHE_KEY = "shymkent_points_json"
        private const val BBOX = "42.22,69.45,42.45,69.75"
        private const val COOLDOWN_MS = 60_000L
    }
    private val http = OkHttpClient.Builder().connectTimeout(10, TimeUnit.SECONDS).readTimeout(35, TimeUnit.SECONDS).callTimeout(45, TimeUnit.SECONDS).build()
    @Volatile private var loading = false
    @Volatile private var loaded = false
    private val points = LinkedHashMap<String, RoadWarningPoint>()
    private val lastAlertAt = HashMap<String, Long>()
    private var previousFix: Location? = null

    fun cachedPoints(): List<RoadWarningPoint> {
        if (points.isNotEmpty()) return synchronized(points) { points.values.toList() }
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(CACHE_KEY, null) ?: return emptyList()
        return runCatching {
            val array = JSONObject(raw).optJSONArray("elements") ?: return@runCatching emptyList()
            buildList {
                for (i in 0 until array.length()) {
                    val item = array.optJSONObject(i) ?: continue
                    val type = runCatching { RoadWarningType.valueOf(item.optString("type")) }.getOrNull() ?: continue
                    add(RoadWarningPoint(item.optString("id"), item.optDouble("lat"), item.optDouble("lon"), type, item.optString("label")))
                }
            }
        }.getOrDefault(emptyList())
    }

    suspend fun loadOnce(onUpdated: (List<RoadWarningPoint>, String) -> Unit) {
        synchronized(this) {
            if (loading || loaded) return
            loading = true
        }
        try {
            // Map startup is cache-only: never trigger an Overpass download here.
            val cached = withContext(Dispatchers.IO) { cachedPoints() }
            synchronized(points) {
                points.clear()
                cached.forEach { points[it.id] = it }
            }
            withContext(Dispatchers.Main) {
                onUpdated(cached, if (cached.isEmpty()) "Локально" else "Кэш")
            }
        } finally {
            synchronized(this) {
                loaded = true
                loading = false
            }
        }
    }

    private fun parse(root: JSONObject): List<RoadWarningPoint> {
        val array = root.optJSONArray("elements") ?: return emptyList()
        val result = LinkedHashMap<String, RoadWarningPoint>()
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val tags = item.optJSONObject("tags") ?: JSONObject()
            val center = item.optJSONObject("center")
            val lat = if (item.has("lat")) item.optDouble("lat", Double.NaN) else center?.optDouble("lat", Double.NaN) ?: Double.NaN
            val lon = if (item.has("lon")) item.optDouble("lon", Double.NaN) else center?.optDouble("lon", Double.NaN) ?: Double.NaN
            if (!lat.isFinite() || !lon.isFinite() || lat !in 42.22..42.45 || lon !in 69.45..69.75) continue
            val id = item.optString("type", "osm") + ":" + item.optString("id", "$lat,$lon")
            val highway = tags.optString("highway")
            val crossing = tags.optString("crossing")
            val manMade = tags.optString("man_made")
            val trafficSign = tags.optString("traffic_sign")
            val maxSpeed = listOf(tags.optString("maxspeed"), tags.optString("maxspeed:forward"), tags.optString("maxspeed:backward")).filter { it.isNotBlank() }.joinToString(" ").trim().lowercase()
            val type = when {
                highway == "speed_camera" || manMade == "surveillance" -> RoadWarningType.CAMERA
                highway == "traffic_signals" -> RoadWarningType.TRAFFIC_SIGNAL
                highway == "crossing" || crossing.isNotBlank() || tags.optString("footway") == "crossing" -> RoadWarningType.CROSSING
                trafficSign == "maxspeed" || maxSpeed.isNotBlank() -> when {
                    Regex("(^|[^0-9])40([^0-9]|$)").containsMatchIn(maxSpeed) -> RoadWarningType.SPEED_40
                    Regex("(^|[^0-9])50([^0-9]|$)").containsMatchIn(maxSpeed) -> RoadWarningType.SPEED_50
                    Regex("(^|[^0-9])60([^0-9]|$)").containsMatchIn(maxSpeed) -> RoadWarningType.SPEED_60
                    else -> null
                }
                else -> null
            } ?: continue
            val label = when (type) {
                RoadWarningType.CAMERA -> "КАМЕРА"
                RoadWarningType.TRAFFIC_SIGNAL -> "СВЕТОФОР"
                RoadWarningType.CROSSING -> "ПЕРЕХОД"
                RoadWarningType.SPEED_40 -> "40"
                RoadWarningType.SPEED_50 -> "50"
                RoadWarningType.SPEED_60 -> "60"
            }
            result[id] = RoadWarningPoint(id, lat, lon, type, label)
        }
        return result.values.toList()
    }

    fun check(location: Location, additionalPoints: List<RoadWarningPoint> = emptyList()): RoadWarningEvent? {
        if (!location.speed.isFinite() || location.speed * 3.6f <= 10f) { previousFix = Location(location); return null }
        // Include driver-created markers as well as cached city data. These were
        // previously drawn on the map but never passed into the alert detector.
        val list = (synchronized(points) { points.values.toList() } + additionalPoints).distinctBy { it.id }
        if (list.isEmpty()) { previousFix = Location(location); return null }
        val prior = previousFix
        val derivedBearing = if (prior != null && prior.distanceTo(location) >= 3f) prior.bearingTo(location) else null
        previousFix = Location(location)
        val bearing = when {
            location.hasBearing() && location.bearing.isFinite() -> location.bearing.toDouble()
            derivedBearing != null -> derivedBearing.toDouble()
            else -> return null
        }
        val now = android.os.SystemClock.elapsedRealtime()
        var best: RoadWarningEvent? = null
        var bestDistance = Double.MAX_VALUE
        for (point in list) {
            val distance = FloatArray(1)
            Location.distanceBetween(location.latitude, location.longitude, point.latitude, point.longitude, distance)
            val meters = distance[0].toDouble()
            if (meters > 180.0) continue
            val targetBearing = location.bearingTo(Location("warning-target").apply { latitude = point.latitude; longitude = point.longitude })
                .let { ((it + 360f) % 360f).toDouble() }
            val difference = kotlin.math.abs(((targetBearing - bearing + 540.0) % 360.0) - 180.0)
            if (difference > 45.0 || meters >= bestDistance) continue
            val lastAlert = lastAlertAt[point.id]
            if (lastAlert != null && now - lastAlert < COOLDOWN_MS) continue
            bestDistance = meters
            best = RoadWarningEvent(point.id, point.type, point.label, meters.toInt().coerceAtLeast(1))
        }
        best?.let { lastAlertAt[it.id] = now }
        return best
    }
}
