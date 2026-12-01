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

    fun initialize(): Boolean = true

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

    override fun close() { http.dispatcher.executorService.shutdown() }

    private companion object {
        const val TAG = "BAKE-VALHALLA-ONLINE"
        const val ROUTE_URL = "https://valhalla1.openstreetmap.de/route"
    }
}
