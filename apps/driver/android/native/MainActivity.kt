package kz.baketaxi.driver_taxi

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformViewRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.maplibre.android.MapLibre

class MainActivity : FlutterActivity() {
    private val mapScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var mapEngine: MapEngineManager
    private lateinit var mapChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MapEngineManager.initializeSdk(applicationContext)
        mapEngine = MapEngineManager(applicationContext, mapScope)
        mapChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bake_taxi/native_map")
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "bake_taxi/native_map_view",
            NativeMapViewFactory(this, mapEngine, mapChannel)
        )
    }
}