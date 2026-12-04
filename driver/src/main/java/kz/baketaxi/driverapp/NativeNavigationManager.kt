package kz.baketaxi.driverapp

import android.content.Context
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import org.maplibre.android.geometry.LatLng
import org.maplibre.geojson.Point
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

class NativeNavigationManager(context: Context) {
    private val valhalla = NativeValhallaEngine()
    fun initializeValhalla(): Boolean = valhalla.initialize()
    fun locateRoad(latitude: Double, longitude: Double): NativeValhallaEngine.RoadSnap? =
        valhalla.locateRoad(latitude, longitude)
    fun close() = valhalla.close()
    data class Place(val label: String, val lat: Double, val lon: Double)
    data class NavigationStep(
        val instruction: String,
        val instructionKazakh: String,
        val latitude: Double,
        val longitude: Double,
        val distanceMeters: Double,
        val maneuverType: String,
        val maneuverModifier: String,
        val roadName: String
    )
    data class RouteResult(
        val points: List<Point>,
        val distanceMeters: Double,
        val durationSeconds: Double,
        val steps: List<NavigationStep>
    )

    private val http = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .callTimeout(30, TimeUnit.SECONDS)
        .build()

    private val shymkentWest = 69.35
    private val shymkentSouth = 42.15
    private val shymkentEast = 69.85
    private val shymkentNorth = 42.50

    private fun insideShymkentBox(lat: Double, lon: Double): Boolean =
        lat in shymkentSouth..shymkentNorth && lon in shymkentWest..shymkentEast

    private fun isShymkentText(value: String): Boolean {
        val normalized = value.lowercase()
        return normalized.contains("шымкент") || normalized.contains("shymkent")
    }

    private fun isTurkestanRegionText(value: String): Boolean {
        val normalized = value.lowercase()
        return normalized.contains("туркестан") ||
            normalized.contains("түркістан") ||
            normalized.contains("turkestan")
    }

    private fun photonIsShymkent(props: JSONObject): Boolean {
        val locality = listOf(
            "city", "locality", "municipality", "county", "state",
            "district", "city_district"
        ).joinToString(" ") { props.optString(it).takeUnless { v -> v == "null" }.orEmpty() }
        return isShymkentText(locality)
    }

    private fun addressValue(address: JSONObject, vararg keys: String): String =
        keys.firstNotNullOfOrNull { key ->
            address.optString(key).takeIf { it.isNotBlank() && it != "null" }
        }.orEmpty()

    private fun shortAddress(address: JSONObject, fallback: String = ""): String {
        val road = addressValue(address, "road", "street")
        val locality = addressValue(address, "suburb", "neighbourhood", "quarter", "residential")
        val house = addressValue(address, "house_number")
        val base = road.ifBlank { locality }.ifBlank { fallback }
        if (base.isBlank()) return house
        return if (house.isNotBlank() && !base.endsWith(house)) "$base, $house" else base
    }

    private fun nominatimAddressText(item: JSONObject): String {
        val address = item.optJSONObject("address") ?: JSONObject()
        return listOf(
            address.optString("city"), address.optString("town"),
            address.optString("village"), address.optString("municipality"),
            address.optString("county"), address.optString("state"),
            address.optString("state_district"), item.optString("display_name")
        ).filter { it.isNotBlank() && it != "null" }.joinToString(" ")
    }

    /** Returns a compact street/house label; never exposes Nominatim display_name. */
    fun reverseGeocode(latitude: Double, longitude: Double): String? {
        if (!latitude.isFinite() || !longitude.isFinite() ||
            latitude !in -90.0..90.0 || longitude !in -180.0..180.0
        ) return null
        val url = "https://nominatim.openstreetmap.org/reverse?format=jsonv2" +
            "&lat=$latitude&lon=$longitude&zoom=18&addressdetails=1"
        return http.newCall(
            Request.Builder().url(url)
                .header("User-Agent", "BAKETaxiDriver/1.0")
                .header("Accept", "application/json")
                .header("Accept-Language", "ru")
                .build()
        ).execute().use { response ->
            if (!response.isSuccessful) throw java.io.IOException("Nominatim reverse HTTP " + response.code)
            val body = response.body?.string() ?: throw java.io.IOException("Пустой ответ Nominatim reverse")
            val item = JSONObject(body)
            val address = item.optJSONObject("address") ?: JSONObject()
            shortAddress(address)
                .takeIf { it.isNotBlank() }
        }
    }

    /**
     * Search priority: Shymkent-only Photon, bounded Shymkent Nominatim,
     * then Turkestan Region only when no Shymkent address exists.
     */
    fun search(query: String): List<Place> {
        val clean = query.trim()
        require(clean.length >= 2) { "Введите минимум 2 символа" }

        var photonError: Exception? = null
        val photonPlaces = try { searchPhoton(clean) } catch (error: Exception) {
            photonError = error
            emptyList()
        }
        if (photonPlaces.isNotEmpty()) return photonPlaces

        var nominatimError: Exception? = null
        val cityPlaces = try { searchNominatim(clean) } catch (error: Exception) {
            nominatimError = error
            emptyList()
        }
        if (cityPlaces.isNotEmpty()) return cityPlaces

        var regionError: Exception? = null
        val regionPlaces = try { searchTurkestanRegion(clean) } catch (error: Exception) {
            regionError = error
            emptyList()
        }
        if (regionPlaces.isNotEmpty()) return regionPlaces

        if (photonError != null && nominatimError != null && regionError != null) {
            throw java.io.IOException(
                "Ошибка геокодера: Photon (" + (photonError.message ?: "недоступен") +
                    "), Nominatim (" + (nominatimError.message ?: "недоступен") +
                    "), Туркестанская область (" + (regionError.message ?: "недоступна") + ")"
            )
        }
        return emptyList()
    }

    private fun searchPhoton(query: String): List<Place> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val url = "https://photon.komoot.io/api/?q=$encoded&lat=42.3417&lon=69.5901&bbox=69.35,42.15,69.85,42.50&limit=6"
        return http.newCall(
            Request.Builder().url(url)
                .header("User-Agent", "BAKETaxiDriver/1.0")
                .header("Accept", "application/json")
                .build()
        ).execute().use { response ->
            if (!response.isSuccessful) throw java.io.IOException("Photon HTTP " + response.code)
            val body = response.body?.string() ?: throw java.io.IOException("Пустой ответ Photon")
            val features = JSONObject(body).optJSONArray("features") ?: return@use emptyList()
            buildList {
                for (i in 0 until minOf(features.length(), 6)) {
                    val feature = features.optJSONObject(i) ?: continue
                    val coords = feature.optJSONObject("geometry")?.optJSONArray("coordinates") ?: continue
                    if (coords.length() < 2) continue
                    val lon = coords.optDouble(0, Double.NaN)
                    val lat = coords.optDouble(1, Double.NaN)
                    if (!lat.isFinite() || !lon.isFinite() || !insideShymkentBox(lat, lon)) continue
                    val props = feature.optJSONObject("properties") ?: JSONObject()
                    if (!photonIsShymkent(props)) continue
                    val street = addressValue(props, "street").ifBlank {
                        addressValue(props, "name")
                    }
                    val house = addressValue(props, "housenumber", "house_number")
                    val locality = addressValue(props, "district", "suburb", "locality")
                    val label = when {
                        street.isNotBlank() && house.isNotBlank() -> "$street, $house"
                        street.isNotBlank() -> street
                        locality.isNotBlank() -> locality
                        else -> query
                    }
                    add(Place(label, lat, lon))
                }
            }
        }
    }

    private fun searchNominatim(query: String): List<Place> {
        val encoded = URLEncoder.encode(query + " Шымкент", "UTF-8")
        val url = "https://nominatim.openstreetmap.org/search?q=$encoded" +
            "&format=json&limit=6&addressdetails=1&countrycodes=kz" +
            "&viewbox=69.35,42.50,69.85,42.15&bounded=1"
        return http.newCall(
            Request.Builder().url(url)
                .header("User-Agent", "BAKETaxiDriver/1.0")
                .header("Accept", "application/json")
                .build()
        ).execute().use { response ->
            if (!response.isSuccessful) throw java.io.IOException("Nominatim HTTP " + response.code)
            val body = response.body?.string() ?: throw java.io.IOException("Пустой ответ Nominatim")
            val results = org.json.JSONArray(body)
            buildList {
                for (i in 0 until minOf(results.length(), 6)) {
                    val item = results.optJSONObject(i) ?: continue
                    val lat = item.optString("lat").toDoubleOrNull() ?: continue
                    val lon = item.optString("lon").toDoubleOrNull() ?: continue
                    if (!lat.isFinite() || !lon.isFinite() || !insideShymkentBox(lat, lon)) continue
                    if (!isShymkentText(nominatimAddressText(item))) continue
                    val address = item.optJSONObject("address") ?: JSONObject()
                    val label = shortAddress(address).ifBlank { query }
                    add(Place(label, lat, lon))
                }
            }
        }
    }

    private fun searchTurkestanRegion(query: String): List<Place> {
        val encoded = URLEncoder.encode(query + " Туркестанская область Казахстан", "UTF-8")
        val url = "https://nominatim.openstreetmap.org/search?q=$encoded" +
            "&format=json&limit=6&addressdetails=1&countrycodes=kz"
        return http.newCall(
            Request.Builder().url(url)
                .header("User-Agent", "BAKETaxiDriver/1.0")
                .header("Accept", "application/json")
                .build()
        ).execute().use { response ->
            if (!response.isSuccessful) throw java.io.IOException("Nominatim HTTP " + response.code)
            val body = response.body?.string() ?: throw java.io.IOException("Пустой ответ Nominatim")
            val results = org.json.JSONArray(body)
            buildList {
                for (i in 0 until minOf(results.length(), 6)) {
                    val item = results.optJSONObject(i) ?: continue
                    val lat = item.optString("lat").toDoubleOrNull() ?: continue
                    val lon = item.optString("lon").toDoubleOrNull() ?: continue
                    if (!lat.isFinite() || !lon.isFinite()) continue
                    val address = item.optJSONObject("address") ?: JSONObject()
                    val region = listOf(
                        address.optString("state"), address.optString("county"),
                        address.optString("state_district"), item.optString("display_name")
                    ).joinToString(" ")
                    if (!isTurkestanRegionText(region) || isShymkentText(region)) continue
                    val label = shortAddress(address).ifBlank { query }
                    add(Place(label, lat, lon))
                }
            }
        }
    }

    fun buildRoutes(start: LatLng, end: LatLng): List<RouteResult> {
        // Use the public online Valhalla service first; OSRM remains a network fallback.
        val valhallaJson = runCatching { valhalla.routeRaw(start.latitude, start.longitude, end.latitude, end.longitude) }.getOrNull()
        val responseJson = valhallaJson ?: run {
            val url = "https://router.project-osrm.org/route/v1/driving/${start.longitude},${start.latitude};${end.longitude},${end.latitude}?alternatives=true&steps=true&overview=full&geometries=geojson"
            http.newCall(Request.Builder().url(url).header("User-Agent", "BAKE-Navigator/1.0").build()).execute().use { response ->
                if (!response.isSuccessful) error("OSRM HTTP ${response.code}")
                response.body?.string() ?: error("Пустой ответ OSRM")
            }
        }
        val root = JSONObject(responseJson)
        if (root.optString("code") != "Ok") error(root.optString("message", "Маршрут не найден"))
        val routes = root.optJSONArray("routes") ?: error("Маршрутизатор не вернул маршруты")
        return buildList {
            for (i in 0 until minOf(routes.length(), 3)) {
                val route = routes.optJSONObject(i) ?: continue
                val coords = route.getJSONObject("geometry").getJSONArray("coordinates")
                val points = ArrayList<Point>(coords.length())
                for (j in 0 until coords.length()) {
                    val pair = coords.getJSONArray(j)
                    points.add(Point.fromLngLat(pair.getDouble(0), pair.getDouble(1)))
                }
                val steps = ArrayList<NavigationStep>()
                val legs = route.optJSONArray("legs")
                if (legs != null) for (legIndex in 0 until legs.length()) {
                    val leg = legs.optJSONObject(legIndex) ?: continue
                    val legSteps = leg.optJSONArray("steps") ?: continue
                    for (stepIndex in 0 until legSteps.length()) {
                        val step = legSteps.optJSONObject(stepIndex) ?: continue
                        val maneuver = step.optJSONObject("maneuver") ?: continue
                        val location = maneuver.optJSONArray("location") ?: continue
                        if (location.length() < 2) continue
                        val type = maneuver.optString("type")
                        val modifier = maneuver.optString("modifier")
                        val name = step.optString("name").takeUnless { it == "null" }.orEmpty()
                        steps.add(
                            NavigationStep(
                                instruction = makeInstruction(type, modifier, name, maneuver.optInt("exit", -1)),
                                instructionKazakh = makeInstructionKazakh(type, modifier, name, maneuver.optInt("exit", -1)),
                                latitude = location.getDouble(1),
                                longitude = location.getDouble(0),
                                distanceMeters = step.optDouble("distance", 0.0),
                                maneuverType = type,
                                maneuverModifier = modifier,
                                roadName = name
                            )
                        )
                    }
                }
                add(RouteResult(points, route.optDouble("distance", 0.0), route.optDouble("duration", 0.0), steps))
            }
        }
    }

    fun fetchSpeedLimit(latitude: Double, longitude: Double): Int? = try {
        val query = "[out:json][timeout:10];way(around:25,$latitude,$longitude)[\"highway\"][\"maxspeed\"];out geom;"
        val body = "data=" + URLEncoder.encode(query, "UTF-8")
        http.newCall(
            Request.Builder()
                .url("https://overpass-api.de/api/interpreter")
                .post(body.toRequestBody("application/x-www-form-urlencoded".toMediaType()))
                .header("User-Agent", "BAKE-Navigator/1.0")
                .build()
        ).execute().use { response ->
            if (!response.isSuccessful) return null
            val elements = JSONObject(response.body?.string() ?: return null).optJSONArray("elements") ?: return null
            var nearestDistance = Double.MAX_VALUE
            var nearestLimit: Int? = null
            val scaleY = 111320.0
            val scaleX = scaleY * kotlin.math.cos(Math.toRadians(latitude))
            for (i in 0 until elements.length()) {
                val item = elements.optJSONObject(i) ?: continue
                val tags = item.optJSONObject("tags") ?: continue
                val rawLimit = tags.optString("maxspeed").trim()
                val number = Regex("\\d+(?:\\.\\d+)?").find(rawLimit)?.value?.toDoubleOrNull() ?: continue
                val limit = if (rawLimit.contains("mph", true)) (number * 1.60934).toInt() else number.toInt()
                val geometry = item.optJSONArray("geometry") ?: continue
                for (j in 0 until geometry.length() - 1) {
                    val a = geometry.optJSONObject(j) ?: continue
                    val b = geometry.optJSONObject(j + 1) ?: continue
                    val ax = (a.optDouble("lon") - longitude) * scaleX
                    val ay = (a.optDouble("lat") - latitude) * scaleY
                    val bx = (b.optDouble("lon") - longitude) * scaleX
                    val by = (b.optDouble("lat") - latitude) * scaleY
                    val dx = bx - ax
                    val dy = by - ay
                    val denominator = dx * dx + dy * dy
                    val t = if (denominator == 0.0) 0.0 else (-(ax * dx + ay * dy) / denominator).coerceIn(0.0, 1.0)
                    val distance = kotlin.math.hypot(ax + t * dx, ay + t * dy)
                    if (distance < nearestDistance) {
                        nearestDistance = distance
                        nearestLimit = limit
                    }
                }
            }
            if (nearestDistance <= 20.0) nearestLimit else null
        }
    } catch (_: Exception) { null }

 
    private fun makeInstructionKazakh(type: String, modifier: String, road: String, exit: Int): String {
        val direction = when (modifier) {
            "left", "slight left", "sharp left" -> "солға"
            "right", "slight right", "sharp right" -> "оңға"
            "straight" -> "тура"
            "uturn" -> "кері"
            else -> ""
        }
        val action = when (type) {
            "depart" -> "Қозғалысты бастаңыз"
            "arrive" -> "Межелі жерге жеттіңіз"
            "turn", "end of road" -> if (direction.isNotEmpty()) "$direction бұрылыңыз" else "Тура жүре беріңіз"
            "new name", "continue" -> "Тура жүре беріңіз"
            "merge" -> "Қатарға ауысыңыз"
            "on ramp" -> "Кіру жолына бұрылыңыз"
            "off ramp" -> "Жолдан шығыңыз"
            "fork" -> if (direction.isNotEmpty()) "Айрықта $direction бағытты ұстаныңыз" else "Айрықта тура жүріңіз"
            "roundabout", "rotary" -> if (exit > 0) "Айналма жолда $exit-ші шығаберісті пайдаланыңыз" else "Айналма жолға кіріңіз"
            "exit roundabout", "exit rotary" -> "Айналма жолдан шығыңыз"
            else -> if (direction.isNotEmpty()) "$direction жүріңіз" else "Тура жүре беріңіз"
        }
        return if (road.isNotBlank() && type != "arrive" && type != "depart") "$action, $road көшесімен" else action
    }

    private fun makeInstruction(type: String, modifier: String, road: String, exit: Int): String {
        val direction = when (modifier) {
            "left", "slight left", "sharp left" -> "налево"
            "right", "slight right", "sharp right" -> "направо"
            "straight" -> "прямо"
            "uturn" -> "развернитесь"
            else -> ""
        }
        val action = when (type) {
            "depart" -> "Начинайте движение"
            "arrive" -> "Вы прибыли в пункт назначения"
            "turn", "end of road" -> if (direction.isNotEmpty()) "Поверните $direction" else "Продолжайте движение"
            "new name", "continue" -> "Продолжайте движение"
            "merge" -> "Перестройтесь"
            "on ramp" -> "Съезжайте на въезд"
            "off ramp" -> "Съезжайте с дороги"
            "fork" -> if (direction.isNotEmpty()) "На развилке держитесь $direction" else "На развилке продолжайте движение"
            "roundabout", "rotary" -> if (exit > 0) "На круговом движении используйте $exit-й съезд" else "Въезжайте на круговое движение"
            "exit roundabout", "exit rotary" -> "Съезжайте с кругового движения"
            else -> if (direction.isNotEmpty()) "Двигайтесь $direction" else "Продолжайте движение"
        }
        return if (road.isNotBlank() && type != "arrive" && type != "depart") "$action на $road" else action
    }
}