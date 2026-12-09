package kz.baketaxi.driverapp

import android.content.Context
import android.net.Uri
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * Native REST adapter for the BAKE Taxi Supabase contract.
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
    private val profilePrefs: SharedPreferences =
        context.getSharedPreferences("bake_driver_profile", Context.MODE_PRIVATE)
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

    suspend fun setPresence(
        isOnline: Boolean,
        services: Set<String>,
        location: android.location.Location? = null,
        activeTariffs: Set<String> = services
    ) = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val query = "/rest/v1/taxi_drivers?user_id=eq.$id&select=user_id,approval_status,verification_status,is_blocked,vehicle_category,vehicle_year,allowed_tariffs"
        val existing = JSONArray(execute(authRequest(query).get().build()))
        val serviceArray = JSONArray(services.toList())
        val tariffArray = JSONArray(activeTariffs.toList())
        if (isOnline) {
            val driver = if (existing.length() > 0) existing.getJSONObject(0) else null
            if (driver == null || driver.optString("verification_status") != "approved" ||
                driver.optString("approval_status") != "approved" || driver.optBoolean("is_blocked", false)) {
                throw IOException("Документы не одобрены. Загрузите комплект документов и дождитесь проверки владельца Bake Taxi.")
            }
            val category = driver.optString("vehicle_category", "passenger")
            val year = if (driver.isNull("vehicle_year")) null else driver.optInt("vehicle_year")
            val allowedJson = driver.optJSONArray("allowed_tariffs") ?: JSONArray().put("economy")
            val allowed = (0 until allowedJson.length()).map { allowedJson.optString(it) }.toSet()
            val requested = activeTariffs.map { if (it == "econom") "economy" else it }.toSet()
            if (requested.isEmpty() || !allowed.containsAll(requested)) throw IOException("Выбранные тарифы не одобрены владельцем.")
            if (category == "tow_truck" && requested.any { it != "tow_truck" }) throw IOException("Эвакуатору разрешён только тариф «Эвакуатор».")
            if (category == "passenger" && "tow_truck" in requested) throw IOException("Легковому автомобилю недоступен тариф «Эвакуатор».")
            val settings = driverTariffSettings()
            for (tariff in requested) {
                val rowId = if (tariff == "economy") "econom" else tariff
                var minYear = 2005
                for (index in 0 until settings.length()) {
                    val row = settings.optJSONObject(index) ?: continue
                    if (row.optString("id") == rowId) { minYear = row.optInt("min_vehicle_year", 2005); break }
                }
                val legacyEconomyWithoutYear = category == "passenger" && tariff == "economy" && year == null
                if (!legacyEconomyWithoutYear && (year == null || year < minYear)) {
                    val label = if (tariff == "economy") "Эконом" else tariff
                    throw IOException("Автомобиль не подходит по году выпуска для тарифа $label. Минимальный год: $minYear.")
                }
            }
        }

        // Keep the existing driver registration path, but let the server RPC
        // own online state and coordinates instead of writing them directly.
        if (existing.length() == 0) {
            val payload = JSONObject()
                .put("user_id", id)
                .put("approval_status", "pending")
                .put("verification_status", "pending")
                .put("is_online", false)
                .put("services", serviceArray)
                .put("active_tariffs", tariffArray)
            execute(authRequest("/rest/v1/taxi_drivers")
                .header("Prefer", "return=minimal")
                .post(payload.toString().toRequestBody(JSON)).build())
        } else {
            val payload = JSONObject()
                .put("services", serviceArray)
                .put("active_tariffs", tariffArray)
                .put("updated_at", java.time.Instant.now().toString())
            execute(authRequest(query)
                .header("Prefer", "return=minimal")
                .patch(payload.toString().toRequestBody(JSON)).build())
        }

        val fix = location
        if (isOnline && (fix == null ||
                !fix.latitude.isFinite() || fix.latitude !in -90.0..90.0 ||
                !fix.longitude.isFinite() || fix.longitude !in -180.0..180.0)) {
            throw IOException("Для выхода на линию нужны корректные координаты GPS")
        }
        val bearing = if (fix?.hasBearing() == true) {
            ((fix.bearing % 360f) + 360f) % 360f
        } else 0f
        rpc(
            "taxi_update_driver_presence_location",
            JSONObject()
                .put("p_is_online", isOnline)
                .put("p_driver_lat", if (isOnline) fix!!.latitude else JSONObject.NULL)
                .put("p_driver_lon", if (isOnline) fix!!.longitude else JSONObject.NULL)
                .put("p_driver_bearing", if (isOnline) bearing.toDouble() else JSONObject.NULL)
        )
    }

    fun localDriverProfile(): JSONObject = JSONObject()
        .put("driver_name", profilePrefs.getString("driver_name", "").orEmpty())
        .put("driver_phone", profilePrefs.getString("driver_phone", "").orEmpty())
        .put("vehicle_make", profilePrefs.getString("vehicle_make", "").orEmpty())
        .put("vehicle_color", profilePrefs.getString("vehicle_color", "").orEmpty())
        .put("vehicle_plate", profilePrefs.getString("vehicle_plate", "").orEmpty())
        .put("vehicle_year", profilePrefs.getString("vehicle_year", "").orEmpty())
        .put("requested_vehicle_category", profilePrefs.getString("requested_vehicle_category", "").orEmpty())

    fun saveLocalDriverProfile(
        name: String,
        phone: String,
        vehicleMake: String,
        vehicleColor: String,
        vehiclePlate: String,
        vehicleYear: Int?,
        requestedVehicleCategory: String
    ) {
        profilePrefs.edit()
            .putString("driver_name", name.trim())
            .putString("driver_phone", phone.trim())
            .putString("vehicle_make", vehicleMake.trim())
            .putString("vehicle_color", vehicleColor.trim())
            .putString("vehicle_plate", vehiclePlate.trim())
            .putString("vehicle_year", vehicleYear?.toString().orEmpty())
            .putString("requested_vehicle_category", requestedVehicleCategory)
            .apply()
    }

    private fun profileValue(json: JSONObject?, key: String): String {
        val value = json?.opt(key) ?: return ""
        if (value == JSONObject.NULL) return ""
        return value.toString().takeUnless { it == "null" }?.trim().orEmpty()
    }

    suspend fun driverProfile(): JSONObject = withContext(Dispatchers.IO) {
        val local = localDriverProfile()
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_drivers?user_id=eq.$id&select=driver_name,driver_phone,vehicle_make,vehicle_color,vehicle_plate,vehicle_category,vehicle_year,allowed_tariffs&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        val remote = if (rows.length() == 0) null else rows.getJSONObject(0)
        val remoteYear = remote?.opt("vehicle_year")
        val localYear = profileValue(local, "vehicle_year")
        val allowed = remote?.optJSONArray("allowed_tariffs") ?: JSONArray().put("economy")
        JSONObject()
            .put("driver_name", profileValue(remote, "driver_name").ifBlank { profileValue(local, "driver_name") })
            .put("driver_phone", profileValue(remote, "driver_phone").ifBlank { profileValue(local, "driver_phone") })
            .put("vehicle_make", profileValue(remote, "vehicle_make").ifBlank { profileValue(local, "vehicle_make") })
            .put("vehicle_color", profileValue(remote, "vehicle_color").ifBlank { profileValue(local, "vehicle_color") })
            .put("vehicle_plate", profileValue(remote, "vehicle_plate").ifBlank { profileValue(local, "vehicle_plate") })
            .put("vehicle_category", profileValue(remote, "vehicle_category").ifBlank { "passenger" })
            .put("vehicle_year", if (remoteYear == null || remoteYear == JSONObject.NULL) localYear else remoteYear)
            .put("requested_vehicle_category", profileValue(local, "requested_vehicle_category"))
            .put("allowed_tariffs", allowed)
    }

    suspend fun saveDriverProfile(
        name: String,
        phone: String,
        vehicleMake: String,
        vehicleColor: String,
        vehiclePlate: String,
        vehicleYear: Int?,
        requestedVehicleCategory: String
    ) = withContext(Dispatchers.IO) {
        saveLocalDriverProfile(name, phone, vehicleMake, vehicleColor, vehiclePlate, vehicleYear, requestedVehicleCategory)
        val id = ensureAnonymousSession()
        val query = "/rest/v1/taxi_drivers?user_id=eq.$id"
        val existing = JSONArray(execute(authRequest(query + "&select=user_id").get().build()))
        val payload = JSONObject()
            .put("driver_name", name.trim())
            .put("driver_phone", phone.trim())
            .put("vehicle_make", vehicleMake.trim())
            .put("vehicle_color", vehicleColor.trim())
            .put("vehicle_plate", vehiclePlate.trim())
            .put("vehicle_year", vehicleYear ?: JSONObject.NULL)
            .put("updated_at", java.time.Instant.now().toString())
        if (existing.length() == 0) {
            payload.put("user_id", id)
                .put("approval_status", "approved")
                .put("is_online", false)
                .put("services", JSONArray())
                .put("vehicle_year", vehicleYear ?: JSONObject.NULL)
            execute(authRequest("/rest/v1/taxi_drivers")
                .header("Prefer", "return=minimal")
                .post(payload.toString().toRequestBody(JSON)).build())
        } else {
            execute(authRequest(query)
                .header("Prefer", "return=minimal")
                .patch(payload.toString().toRequestBody(JSON)).build())
        }
    }

    suspend fun driverTariffSettings(): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val path = "/rest/v1/taxi_service_tariffs?is_enabled=eq.true&select=id,min_vehicle_year,is_enabled,title,service,vehicle_class&order=id.asc"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun driverVerificationInfo(): JSONObject = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_drivers?user_id=eq.$id&select=approval_status,verification_status,rejection_reason,driver_license_front_url,driver_license_back_url,car_reg_front_url,car_reg_back_url,car_photo_url&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        if (rows.length() == 0) JSONObject().put("verification_status", "pending")
        else rows.getJSONObject(0)
    }

    suspend fun uploadDriverDocument(slot: String, bytes: ByteArray, mimeType: String): String = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val existing = JSONArray(execute(authRequest("/rest/v1/taxi_drivers?user_id=eq.$id&select=user_id").get().build()))
        if (existing.length() == 0) {
            val initial = JSONObject().put("user_id", id).put("approval_status", "pending")
                .put("verification_status", "pending").put("is_online", false).put("services", JSONArray())
            execute(authRequest("/rest/v1/taxi_drivers").header("Prefer", "return=minimal")
                .post(initial.toString().toRequestBody(JSON)).build())
        }
        val ext = when (mimeType.lowercase()) { "image/png" -> "png"; "image/webp" -> "webp"; else -> "jpg" }
        val path = id + "/" + slot + "_" + System.currentTimeMillis() + "." + ext
        val request = authRequest("/storage/v1/object/driver-docs/" + path)
            .header("Content-Type", mimeType).header("x-upsert", "false")
            .post(bytes.toRequestBody(mimeType.toMediaType())).build()
        execute(request)
        path
    }

    suspend fun submitDriverDocuments(paths: JSONObject): String = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val payload = JSONObject()
            .put("p_driver_license_front_url", paths.optString("driver_license_front_url"))
            .put("p_car_reg_front_url", paths.optString("car_reg_front_url"))
            .put("p_car_photo_url", paths.optString("car_photo_url"))
        val response = execute(authRequest("/rest/v1/rpc/taxi_driver_submit_documents")
            .post(payload.toString().toRequestBody(JSON)).build())
        response.trim().trim('"').ifBlank { "pending" }
    }
    suspend fun syncLocalDriverProfile() = withContext(Dispatchers.IO) {
        val local = localDriverProfile()
        val values = listOf("driver_name", "driver_phone", "vehicle_make", "vehicle_color", "vehicle_plate")
            .map { profileValue(local, it) }
        val year = profileValue(local, "vehicle_year").toIntOrNull()
        val category = profileValue(local, "requested_vehicle_category").ifBlank { "passenger" }
        if (values.any { it.isNotBlank() }) {
            saveDriverProfile(values[0], values[1], values[2], values[3], values[4], year, category)
        }
    }

    suspend fun fetchOrderMessages(orderId: String): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val safeId = java.net.URLEncoder.encode(orderId, "UTF-8")
        val path = "/rest/v1/taxi_order_messages?order_id=eq.$safeId&select=id,order_id,sender_id,body,created_at&order=id.asc&limit=250"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun submitSupportTicket(name: String, phone: String, message: String): String = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val text = message.trim()
        if (text.isEmpty() || text.length > 4000) throw IOException("Сообщение должно содержать от 1 до 4000 символов")
        val payload = JSONObject()
            .put("p_sender_role", "driver")
            .put("p_sender_name", name.trim())
            .put("p_sender_phone", phone.trim())
            .put("p_message", text)
        val response = execute(authRequest("/rest/v1/rpc/taxi_submit_support_ticket")
            .post(payload.toString().toRequestBody(JSON)).build())
        response.trim().trim('"')
    }

    suspend fun submitDriverMapPoint(category: String, title: String, latitude: Double, longitude: Double): String = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val payload = JSONObject()
            .put("p_category", category)
            .put("p_title", title)
            .put("p_latitude", latitude)
            .put("p_longitude", longitude)
        execute(authRequest("/rest/v1/rpc/taxi_submit_driver_map_point")
            .post(payload.toString().toRequestBody(JSON)).build()).trim().trim('"')
    }

    suspend fun fetchApprovedMapPoints(): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val path = "/rest/v1/taxi_map_points?status=eq.approved&select=id,category,title,latitude,longitude&limit=2000"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun sendOrderMessage(orderId: String, body: String): JSONObject = withContext(Dispatchers.IO) {
        val sender = ensureAnonymousSession()
        val message = body.trim()
        if (message.isEmpty() || message.length > 1000) {
            throw IOException("Сообщение должно содержать от 1 до 1000 символов")
        }
        val payload = JSONObject()
            .put("order_id", orderId)
            .put("sender_id", sender)
            .put("body", message)
        val response = execute(authRequest("/rest/v1/taxi_order_messages")
            .header("Prefer", "return=representation")
            .post(payload.toString().toRequestBody(JSON)).build())
        val rows = JSONArray(response)
        if (rows.length() == 0) throw IOException("Supabase не подтвердил отправку сообщения")
        rows.getJSONObject(0)
    }

    suspend fun subscribeOrderMessages(
        orderId: String,
        onMessage: (JSONObject) -> Unit,
        onStatus: (Boolean, String) -> Unit
    ): WebSocket = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val token = accessToken ?: throw IOException("Нет токена авторизации Supabase")
        val topic = "realtime:public:taxi_order_messages"
        val changes = JSONArray().put(
            JSONObject()
                .put("event", "INSERT")
                .put("schema", "public")
                .put("table", "taxi_order_messages")
                .put("filter", "order_id=eq.$orderId")
        )
        val config = JSONObject()
            .put("broadcast", JSONObject().put("ack", false).put("self", false))
            .put("presence", JSONObject().put("enabled", false).put("key", ""))
            .put("postgres_changes", changes)
            .put("private", false)
        val join = JSONObject()
            .put("topic", topic)
            .put("event", "phx_join")
            .put("payload", JSONObject().put("config", config).put("access_token", token))
            .put("ref", "1")
            .put("join_ref", "1")
        val request = Request.Builder()
            .url("$BASE/realtime/v1/websocket?apikey=$PUBLISHABLE_KEY&vsn=1.0.0")
            .build()
        http.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: okhttp3.Response) {
                webSocket.send(join.toString())
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                runCatching {
                    val envelope = JSONObject(text)
                    when (envelope.optString("event")) {
                        "phx_reply" -> {
                            val payload = envelope.optJSONObject("payload") ?: JSONObject()
                            val status = payload.optString("status")
                            if (status == "ok") onStatus(true, "Realtime подключён")
                            else if (status == "error") onStatus(false, payload.optJSONObject("response")?.toString() ?: "Realtime отказал в подписке")
                        }
                        "system" -> {
                            val payload = envelope.optJSONObject("payload") ?: JSONObject()
                            if (payload.optString("extension") == "postgres_changes") {
                                val ok = payload.optString("status") == "ok"
                                onStatus(ok, payload.optString("message"))
                            }
                        }
                        "postgres_changes" -> {
                            val data = envelope.optJSONObject("payload")?.optJSONObject("data") ?: return
                            val record = data.optJSONObject("record") ?: return
                            if (record.optString("order_id") == orderId) onMessage(record)
                        }
                    }
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: okhttp3.Response?) {
                onStatus(false, t.message ?: "Соединение чата потеряно")
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                onStatus(false, reason.ifBlank { "Соединение чата закрыто" })
            }
        })
    }

    fun sendRealtimeHeartbeat(socket: WebSocket) {
        socket.send(
            JSONObject()
                .put("topic", "phoenix")
                .put("event", "heartbeat")
                .put("payload", JSONObject())
                .put("ref", System.currentTimeMillis().toString())
                .toString()
        )
    }

    suspend fun availableOrders(services: Set<String>): JSONArray = withContext(Dispatchers.IO) {
        val driverId = ensureAnonymousSession()
        if (services.isEmpty()) return@withContext JSONArray()
        val encoded = services
            .filter { it.matches(Regex("[A-Za-z0-9_-]+")) }
            .joinToString(",")
        if (encoded.isBlank()) return@withContext JSONArray()
        // RLS exposes an active exclusive offer only to its VIP driver.
        // Expired offers become visible to every eligible online driver.
        val path = "/rest/v1/taxi_orders?status=eq.searching&driver_id=is.null&service=in.($encoded)&order=created_at.asc&select=*"
        val raw = JSONArray(execute(authRequest(path).get().build()))
        val vipFirst = (0 until raw.length())
            .mapNotNull { raw.optJSONObject(it) }
            .sortedWith(compareByDescending<JSONObject> {
                it.optString("exclusive_driver_id") == driverId &&
                    runCatching { java.time.Instant.parse(it.optString("exclusive_until")).isAfter(java.time.Instant.now()) }.getOrDefault(false)
            }.thenBy { it.optString("created_at") })
        JSONArray().apply { vipFirst.forEach { put(it) } }
    }

    suspend fun intercityRoutes(): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val path = "/rest/v1/intercity_routes?is_active=eq.true&select=id,from_city,to_city,seat_price_kzt,full_salon_price_kzt,sort_order&order=sort_order.asc"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun availableIntercityOrders(): JSONArray = withContext(Dispatchers.IO) {
        val driverId = ensureAnonymousSession()
        val path = "/rest/v1/taxi_orders?status=eq.searching&driver_id=is.null&service=eq.intercity&order=created_at.asc&select=*"
        val raw = JSONArray(execute(authRequest(path).get().build()))
        val vipFirst = (0 until raw.length())
            .mapNotNull { raw.optJSONObject(it) }
            .sortedWith(compareByDescending<JSONObject> {
                it.optString("exclusive_driver_id") == driverId &&
                    runCatching { java.time.Instant.parse(it.optString("exclusive_until")).isAfter(java.time.Instant.now()) }.getOrDefault(false)
            }.thenBy { it.optString("created_at") })
        JSONArray().apply { vipFirst.forEach { put(it) } }
    }

    suspend fun myIntercityOrders(): JSONArray = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_orders?driver_id=eq." + id + "&service=eq.intercity&status=in.(reserved,accepted,driverArriving,arrived,inProgress)&select=*&order=scheduled_at.asc.nullslast,created_at.desc&limit=100"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun reserveIntercityOrder(orderId: String): JSONObject =
        rpc("taxi_driver_reserve_intercity_order", JSONObject().put("p_order_id", orderId))

    suspend fun startIntercityOrder(orderId: String): JSONObject =
        rpc("taxi_driver_start_intercity_order", JSONObject().put("p_order_id", orderId))

    suspend fun cancelIntercityReservation(orderId: String): JSONObject =
        rpc("taxi_driver_cancel_intercity_reservation", JSONObject().put("p_order_id", orderId))

    suspend fun joinIntercityCarpool(orderId: String): JSONObject =
        rpc("taxi_driver_join_intercity_carpool", JSONObject().put("p_order_id", orderId))

    suspend fun intercityCarpoolPassengers(orderId: String): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val payload = JSONObject().put("p_order_id", orderId)
        JSONArray(execute(authRequest("/rest/v1/rpc/taxi_intercity_carpool_passengers")
            .post(payload.toString().toRequestBody(JSON)).build()))
    }
    suspend fun skipExclusiveOrder(orderId: String) {
        rpc("taxi_driver_skip_exclusive_order", JSONObject().put("p_order_id", orderId))
    }

    suspend fun driverBalance(): Long = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_drivers?user_id=eq.$id&select=balance_kzt&limit=1"
        val rows = JSONArray(execute(authRequest(path).get().build()))
        if (rows.length() == 0) 0L else rows.getJSONObject(0).optLong("balance_kzt", 0L)
    }

    suspend fun activeDriverOrder(): JSONObject? = withContext(Dispatchers.IO) {
        val id = ensureAnonymousSession()
        val path = "/rest/v1/taxi_orders?driver_id=eq.$id&status=in.(accepted,driverArriving,arrived,inProgress)&select=*&limit=1"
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

    suspend fun cancelOrder(orderId: String): JSONObject = rpc(
        "taxi_driver_cancel_order",
        JSONObject().put("p_order_id", orderId)
    )


    suspend fun publicAppSettings(): JSONObject = rpc("taxi_public_app_settings", JSONObject())

    suspend fun fetchTrafficSegments(): JSONArray = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val now = java.net.URLEncoder.encode(java.time.Instant.now().toString(), "UTF-8")
        val path = "/rest/v1/traffic_segments?expires_at=gt.$now&select=id,lat,lng,to_lat,to_lng,level,source,avg_speed_kmh,expires_at&order=updated_at.desc&limit=1000"
        JSONArray(execute(authRequest(path).get().build()))
    }

    suspend fun updateTrafficSegment(latitude: Double, longitude: Double, toLatitude: Double, toLongitude: Double, speedKmh: Double) {
        rpc("taxi_driver_update_traffic", JSONObject()
            .put("p_lat", latitude).put("p_lng", longitude)
            .put("p_to_lat", toLatitude).put("p_to_lng", toLongitude)
            .put("p_speed_kmh", speedKmh))
    }

    private suspend fun rpc(name: String, payload: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        ensureAnonymousSession()
        val responseBody = execute(authRequest("/rest/v1/rpc/$name")
            .post(payload.toString().toRequestBody(JSON)).build())
        // PostgreSQL void RPCs (including driver presence) legitimately return
        // HTTP 204 or an empty 2xx body. Do not feed that body to JSONObject.
        if (responseBody.isBlank()) JSONObject() else JSONObject(responseBody)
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
