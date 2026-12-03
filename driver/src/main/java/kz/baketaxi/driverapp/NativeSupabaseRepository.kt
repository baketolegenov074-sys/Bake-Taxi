package kz.baketaxi.driverapp

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * Native REST/Auth adapter matching packages/jibek_shared Supabase contract.
 * Uses only the publishable key and an anonymous-user JWT; never a service-role key.
 */
class NativeSupabaseRepository(private val context: Context) {
    companion object {
        private const val BASE = "https://cnyshqvdonqhkkcqgucf.supabase.co"
        private const val PUBLISHABLE_KEY = "sb_publishable_E3GcVNj3AdFcfsKtMb1Bog_m1ZMrgpZ"
        private val JSON = "application/json; charset=utf-8".toMediaType()
    }

    private val prefs: SharedPreferences =
        context.getSharedPreferences("bake_driver_supabase", Context.MODE_PRIVATE)
    private val http = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()

    @Volatile private var accessToken: String? = prefs.getString("access_token", null)
    @Volatile private var refreshToken: String? = prefs.getString("refresh_token", null)
    @Volatile var userId: String? = prefs.getString("user_id", null)
        private set

    suspend fun ensureAnonymousSession(): String = withContext(Dispatchers.IO) {
        if (!accessToken.isNullOrBlank() && !userId.isNullOrBlank()) return@withContext userId!!
        val response = execute(
            Request.Builder()
                .url("$BASE/auth/v1/signup")
                .header("apikey", PUBLISHABLE_KEY)
                .header("Content-Type", "application/json")
                .post("{}".toRequestBody(JSON))
                .build()
        )
        val json = JSONObject(response)
        val token = json.optString("access_token")
        val id = json.optJSONObject("user")?.optString("id").orEmpty()
        val refresh = json.optString("refresh_token")
        if (token.isBlank() || id.isBlank()) {
            throw IOException("Supabase не выдал anonymous JWT. Проверьте Anonymous Sign-ins.")
        }
        accessToken = token
        refreshToken = refresh
        userId = id
        prefs.edit().putString("access_token", token).putString("refresh_token", refresh).putString("user_id", id).apply()
        id
    }

    suspend fun setPresence(isOnline: Boolean, services: Set<String>) = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val query = "/rest/v1/taxi_drivers?user_id=eq.$id&select=approval_status"
        val existing = JSONArray(execute(authRequest(query).get().build()))
        val serviceArray = JSONArray(services.toList())
        val payload = JSONObject()
            .put("approval_status", "approved")
            .put("is_online", isOnline)
            .put("services", serviceArray)
        if (existing.length() == 0) {
            payload.put("user_id", id)
            execute(authRequest("/rest/v1/taxi_drivers")
                .header("Prefer", "return=minimal")
                .post(payload.toString().toRequestBody(JSON)).build())
        } else {
            payload.put("updated_at", java.time.Instant.now().toString())
            execute(authRequest(query)
                .header("Prefer", "return=minimal")
                .patch(payload.toString().toRequestBody(JSON)).build())
        }
    }

    suspend fun availableOrders(services: Set<String>): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        if (services.isEmpty()) return@withContext JSONArray()
        val encoded = services
            .filter { it.matches(Regex("[A-Za-z0-9_-]+")) }
            .joinToString(",")
        if (encoded.isBlank()) return@withContext JSONArray()
        // Free orders remain visible after the short incoming-order popup expires.
        // Only unassigned rows in either active dispatch state are returned.
        val path = "/rest/v1/taxi_orders?status=in.(new,searching)&driver_id=is.null&service=in.($encoded)&order=created_at.asc&select=*"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun driverBalance(): Long = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_drivers?user_id=eq.$id&select=balance_kzt&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        if (rows.length() == 0) 0L else rows.getJSONObject(0).optLong("balance_kzt", 0L)
    }

    suspend fun activeDriverOrder(): JSONObject? = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_orders?driver_id=eq.$id&status=in.(accepted,driverArriving,inProgress)&select=*&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        if (rows.length() == 0) null else rows.getJSONObject(0)
    }

    /**
     * Reads one specific order while the driver is assigned to it.
     * A null result means the row was removed or is no longer visible to this driver.
     */
    suspend fun orderById(orderId: String): JSONObject? = withContext(Dispatchers.IO) {
        val driverId = ensureAnonymousSession()
        val safeId = java.net.URLEncoder.encode(orderId, "UTF-8")
        val path = "/rest/v1/taxi_orders?id=eq.$safeId&driver_id=eq.$driverId&select=*&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        if (rows.length() == 0) null else rows.getJSONObject(0)
    }

    suspend fun updateDriverLocation(
        orderId: String,
        latitude: Double,
        longitude: Double,
        bearing: Float
    ): JSONObject = rpc(
        "taxi_update_driver_location",
        JSONObject()
            .put("p_order_id", orderId)
            .put("p_driver_lat", latitude)
            .put("p_driver_lon", longitude)
            .put("p_driver_bearing", ((bearing % 360f) + 360f) % 360f)
    )

    suspend fun acceptOrder(orderId: String): JSONObject = rpc(
        "taxi_accept_order", JSONObject().put("p_order_id", orderId)
    )

    suspend fun updateOrderStatus(orderId: String, status: String): JSONObject = rpc(
        "taxi_update_order_status",
        JSONObject().put("p_order_id", orderId).put("p_status", status)
    )

    private suspend fun rpc(name: String, payload: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        JSONObject(execute(authRequest("/rest/v1/rpc/$name")
            .post(payload.toString().toRequestBody(JSON)).build()))
    }

    private fun authRequest(path: String): Request.Builder =
        Request.Builder().url(BASE + path)
            .header("apikey", PUBLISHABLE_KEY)
            .header("Authorization", "Bearer ${accessToken ?: PUBLISHABLE_KEY}")
            .header("Content-Type", "application/json")

    @Synchronized
    @Throws(IOException::class)
    private fun refreshAccessToken(): Boolean {
        val refresh = refreshToken ?: return false
        val body = JSONObject().put("refresh_token", refresh).toString().toRequestBody(JSON)
        val request = Request.Builder()
            .url("$BASE/auth/v1/token?grant_type=refresh_token")
            .header("apikey", PUBLISHABLE_KEY)
            .header("Content-Type", "application/json")
            .post(body)
            .build()
        http.newCall(request).execute().use { response ->
            val payload = response.body?.string().orEmpty()
            if (!response.isSuccessful) return false
            val json = JSONObject(payload)
            val token = json.optString("access_token")
            val nextRefresh = json.optString("refresh_token", refresh)
            if (token.isBlank()) return false
            accessToken = token
            refreshToken = nextRefresh
            json.optJSONObject("user")?.optString("id")?.takeIf { it.isNotBlank() }?.let { userId = it }
            prefs.edit().putString("access_token", token)
                .putString("refresh_token", nextRefresh).putString("user_id", userId).apply()
            return true
        }
    }

    @Throws(IOException::class)
    private fun execute(request: Request): String {
        var attempt = 0
        while (true) {
            val actual = if (attempt == 0) request else request.newBuilder()
                .header("Authorization", "Bearer ${accessToken ?: PUBLISHABLE_KEY}")
                .build()
            http.newCall(actual).execute().use { response ->
                val body = response.body?.string().orEmpty()
                if (response.code == 401 && attempt == 0 && refreshAccessToken()) {
                    attempt++
                    return@use
                }
                if (!response.isSuccessful) {
                    val detail = try { JSONObject(body).optString("message", body) } catch (_: Exception) { body }
                    throw IOException("Supabase HTTP ${response.code}: $detail")
                }
                return body
            }
            if (attempt == 0) throw IOException("Supabase authentication failed")
        }
    }
}
