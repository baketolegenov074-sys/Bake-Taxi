package kz.baketaxi.driver_taxi

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformViewRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

class MainActivity : FlutterActivity() {
    private val mapScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var mapEngine: MapEngineManager
    private lateinit var mapChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MapEngineManager.initializeSdk(applicationContext)
        mapEngine = MapEngineManager(applicationContext, mapScope)
        mapChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bake_taxi/native_map")
        mapChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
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
}