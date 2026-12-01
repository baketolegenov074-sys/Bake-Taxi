package kz.baketaxi.driverapp

import android.util.Log
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Online Valhalla client for the native Kotlin driver app.
 * Routing uses the configured native navigation engine.
 */
class NativeValhallaEngine : AutoCloseable {
    private val http = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .callTimeout(35, TimeUnit.SECONDS)
        .build()

    private val locateHttp = OkHttpClient.Builder()
        .connectTimeout(3, TimeUnit.SECONDS)
        .readTimeout(3, TimeUnit.SECONDS)
        .callTimeout(5, TimeUnit.SECONDS)
        .build()

    data class RoadSnap(
        val latitude: Double,
        val longitude: Double,
        val heading: Float,
        val distanceMeters: Double
    )

    fun initialize(): Boolean = true

    /**
     * Correlates one GPS fix to the Valhalla auto road graph.
     * Valhalla may return a candidate outside radius when no in-radius edge exists,
     * so distance is checked again locally before accepting the snap.
     */
    fun locateRoad(latitude: Double, longitude: Double): RoadSnap? = try {
        val location = JSONObject()
            .put("lat", latitude)
            .put("lon", longitude)
            .put("radius", 50)
        val payload = JSONObject()
            .put("locations", JSONArray().put(location))
            .put("costing", "auto")
            .put("verbose", true)
            .toString()

        val request = Request.Builder()
            .url(LOCATE_URL)
            .post(payload.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .header("User-Agent", "BAKE-Taxi-Driver/2.1")
            .header("X-Client-Id", "bake-taxi-driver")
            .header("Accept", "application/json")
            .build()

        locateHttp.newCall(request).execute().use { response ->
            val responseBody = response.body?.string().orEmpty()
            if (!response.isSuccessful || responseBody.isBlank()) {
                Log.w(TAG, "Valhalla locate HTTP ${response.code}: ${responseBody.take(250)}")
                return null
            }
            val locations = JSONArray(responseBody)
            if (locations.length() == 0) return null
            val edges = locations.optJSONObject(0)?.optJSONArray("edges") ?: return null
            var best: RoadSnap? = null
            for (index in 0 until edges.length()) {
                val edge = edges.optJSONObject(index) ?: continue
                if (!edge.has("correlated_lat") || !edge.has("correlated_lon")) continue
                val snappedLat = edge.optDouble("correlated_lat", Double.NaN)
                val snappedLon = edge.optDouble("correlated_lon", Double.NaN)
                if (!snappedLat.isFinite() || !snappedLon.isFinite()) continue
                val distance = if (edge.has("distance") && !edge.isNull("distance")) {
                    edge.optDouble("distance", Double.NaN)
                } else {
                    distanceMeters(latitude, longitude, snappedLat, snappedLon)
                }
                if (!distance.isFinite() || distance < 0.0 || distance > 50.0) continue
                val heading = edge.optDouble("heading", Double.NaN).toFloat()
                val candidate = RoadSnap(
                    snappedLat,
                    snappedLon,
                    if (heading.isFinite()) ((heading % 360f) + 360f) % 360f else Float.NaN,
                    distance
                )
                if (best == null || candidate.distanceMeters < best!!.distanceMeters) best = candidate
            }
            best
        }
    } catch (error: Exception) {
        Log.w(TAG, "Valhalla locate failed: ${error.message}")
        null
    }

    private fun distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val earthRadius = 6371000.0
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = kotlin.math.sin(dLat / 2) * kotlin.math.sin(dLat / 2) +
            kotlin.math.cos(Math.toRadians(lat1)) * kotlin.math.cos(Math.toRadians(lat2)) *
            kotlin.math.sin(dLon / 2) * kotlin.math.sin(dLon / 2)
        return earthRadius * 2 * kotlin.math.atan2(kotlin.math.sqrt(a), kotlin.math.sqrt(1 - a))
    }

    fun routeRaw(startLat: Double, startLon: Double, endLat: Double, endLon: Double): String {
        val requestJson = JSONObject()
            .put("locations", JSONArray()
                .put(JSONObject().put("lat", startLat).put("lon", startLon).put("type", "break"))
                .put(JSONObject().put("lat", endLat).put("lon", endLon).put("type", "break")))
            .put("costing", "auto")
            .put("costing_options", JSONObject().put("auto", JSONObject()
                .put("shortest", false)
                .put("use_highways", 0.3)))
            .put("alternates", 2)
            .put("format", "osrm")
            .put("shape_format", "geojson")
            .put("units", "kilometers")
            .toString()

        val body = requestJson.toRequestBody("application/json; charset=utf-8".toMediaType())
        val request = Request.Builder()
            .url(ROUTE_URL)
            .post(body)
            .header("User-Agent", "BAKE-Taxi-Driver/2.0")
            .header("X-Client-Id", "bake-taxi-driver")
            .header("Accept", "application/json")
            .build()

        http.newCall(request).execute().use { response ->
            val responseBody = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                Log.e(TAG, "Valhalla HTTP ${response.code}: ${responseBody.take(500)}")
                error("Valhalla HTTP ${response.code}")
            }
            if (responseBody.isBlank()) error("Пустой ответ Valhalla")
            val json = JSONObject(responseBody)
            if (json.optString("code").isNotBlank() && json.optString("code") != "Ok") {
                error(json.optString("message", "Valhalla не построил маршрут"))
            }
            return responseBody
        }
    }

    override fun close() {\n        http.dispatcher.executorService.shutdown()\n        locateHttp.dispatcher.executorService.shutdown()\n    }

    private companion object {
        const val TAG = "BAKE-VALHALLA-ONLINE"
        const val ROUTE_URL = "https://valhalla1.openstreetmap.de/route"\n        const val LOCATE_URL = "https://valhalla1.openstreetmap.de/locate"
    }
}
