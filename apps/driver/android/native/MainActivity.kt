package kz.baketaxi.driver_taxi

import android.media.Ringtone
import android.media.RingtoneManager
import android.speech.tts.TextToSpeech
import java.util.Locale
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformViewRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : FlutterActivity() {
    private val mapScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var mapEngine: MapEngineManager
    private lateinit var mapChannel: MethodChannel
    private var orderRingtone: Ringtone? = null
    private val navigationManager = NativeNavigationManager()
    private var navigationTts: TextToSpeech? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MapEngineManager.initializeSdk(applicationContext)
        mapEngine = MapEngineManager(applicationContext, mapScope)
        navigationTts = TextToSpeech(applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) navigationTts?.language = Locale("ru", "RU")
        }
        mapChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bake_taxi/native_map")
        mapChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "playOrderAlert" -> {
                        if (orderRingtone?.isPlaying != true) {
                            val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                            orderRingtone?.stop()
                            orderRingtone = sound?.let { RingtoneManager.getRingtone(applicationContext, it) }
                            orderRingtone?.play()
                        }
                        result.success(null)
                    }
                    "stopOrderAlert" -> {
                        orderRingtone?.stop()
                        orderRingtone = null
                        result.success(null)
                    }
                    "zoom" -> { mapEngine.zoom((call.argument<Number>("delta") ?: 1).toDouble()); result.success(null) }
                    "cameraTo" -> {
                        val lat = (call.argument<Number>("latitude") ?: 42.3417).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: 69.5901).toDouble()
                        val zoom = (call.argument<Number>("zoom") ?: 15).toDouble()
                        mapEngine.cameraTo(org.maplibre.android.geometry.LatLng(lat, lon), zoom); result.success(null)
                    }
                    "setLocation" -> {
                        val lat = call.argument<Number>("latitude")?.toDouble()
                        val lon = call.argument<Number>("longitude")?.toDouble()
                        if (lat == null || lon == null) result.error("ARGUMENT", "GPS coordinates missing", null)
                        else {
                            val location = android.location.Location("flutter").apply { latitude = lat; longitude = lon }
                            mapEngine.updateRealLocation(location); result.success(null)
                        }
                    }
                    "followLocation" -> {
                        val lat = (call.argument<Number>("latitude") ?: 0).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: 0).toDouble()
                        val bearing = (call.argument<Number>("bearing") ?: 0).toDouble()
                        mapEngine.followLocation(org.maplibre.android.geometry.LatLng(lat, lon), bearing)
                        result.success(null)
                    }
                    "buildRoute" -> {
                        val startLat = call.argument<Number>("startLatitude")?.toDouble()
                        val startLon = call.argument<Number>("startLongitude")?.toDouble()
                        val endLat = call.argument<Number>("endLatitude")?.toDouble()
                        val endLon = call.argument<Number>("endLongitude")?.toDouble()
                        if (startLat == null || startLon == null || endLat == null || endLon == null) {
                            result.error("ARGUMENT", "Route coordinates missing", null)
                        } else {
                            mapScope.launch {
                                try {
                                    val points = withContext(Dispatchers.IO) {
                                        mapEngine.buildDrivingRoute(
                                            org.maplibre.android.geometry.LatLng(startLat, startLon),
                                            org.maplibre.android.geometry.LatLng(endLat, endLon)
                                        )
                                    }
                                    mapEngine.setRoute(points)
                                    mapEngine.setDestination(org.maplibre.android.geometry.LatLng(endLat, endLon))
                                    mapEngine.cameraTo(org.maplibre.android.geometry.LatLng(startLat, startLon), 16.5)
                                    result.success(mapOf("points" to points.size))
                                } catch (error: Exception) {
                                    result.error("ROUTE", error.message ?: "Не удалось построить маршрут", null)
                                }
                            }
                        }
                    }
                    "buildNavigationRoute" -> {
                        val startLat = call.argument<Number>("startLatitude")?.toDouble()
                        val startLon = call.argument<Number>("startLongitude")?.toDouble()
                        val endLat = call.argument<Number>("endLatitude")?.toDouble()
                        val endLon = call.argument<Number>("endLongitude")?.toDouble()
                        if (startLat == null || startLon == null || endLat == null || endLon == null) {
                            result.error("ARGUMENT", "Route coordinates missing", null)
                        } else {
                            mapScope.launch {
                                try {
                                    val route = withContext(Dispatchers.IO) {
                                        navigationManager.buildRoutes(
                                            org.maplibre.android.geometry.LatLng(startLat, startLon),
                                            org.maplibre.android.geometry.LatLng(endLat, endLon)
                                        ).firstOrNull() ?: error("Маршрут не найден")
                                    }
                                    mapEngine.setRoute(route.points)
                                    mapEngine.setDestination(org.maplibre.android.geometry.LatLng(endLat, endLon))
                                    result.success(mapOf(
                                        "distanceMeters" to route.distanceMeters,
                                        "durationSeconds" to route.durationSeconds,
                                        "steps" to route.steps.map { step -> mapOf(
                                            "instruction" to step.instruction,
                                            "instructionKazakh" to step.instructionKazakh,
                                            "latitude" to step.latitude,
                                            "longitude" to step.longitude,
                                            "distanceMeters" to step.distanceMeters
                                        ) }
                                    ))
                                } catch (error: Exception) {
                                    result.error("NAVIGATION", error.message ?: "Не удалось построить маршрут", null)
                                }
                            }
                        }
                    }
                    "speakNavigationInstruction" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val language = call.argument<String>("language") ?: "ru"
                        navigationTts?.language = if (language.startsWith("kk")) Locale("kk", "KZ") else Locale("ru", "RU")
                        if (text.isNotBlank()) navigationTts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "bake-navigation")
                        result.success(null)
                    }
                    "setRoute" -> {
                        val coords = call.argument<List<Map<String, Number>>>("points") ?: emptyList()
                        mapEngine.setRoute(coords.map { org.maplibre.geojson.Point.fromLngLat(it["longitude"]!!.toDouble(), it["latitude"]!!.toDouble()) })
                        result.success(null)
                    }
                    "setDestination" -> {
                        val lat = (call.argument<Number>("latitude") ?: 0).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: 0).toDouble()
                        mapEngine.setDestination(if (call.argument<Boolean>("clear") == true) null else org.maplibre.android.geometry.LatLng(lat, lon))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) { result.error("NATIVE_MAP", error.message, null) }
        }
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "bake_taxi/native_map_view",
            NativeMapViewFactory(this, mapEngine, mapChannel, lifecycle)
        )
    }
 
    override fun onDestroy() {
        orderRingtone?.stop()
        navigationTts?.stop()
        navigationTts?.shutdown()
        mapScope.coroutineContext[kotlinx.coroutines.Job]?.cancel()
        super.onDestroy()
    }
}
