package kz.baketaxi.driver_taxi

import android.content.Context
import android.view.View
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapView
import org.maplibre.geojson.Point
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner

class NativeMapPlatformView(
    context: Context,
    private val engine: MapEngineManager,
    private val channel: MethodChannel,
    private val lifecycle: Lifecycle
) : PlatformView {
    private val mapView = MapView(context)
    override fun getView(): View = mapView

    private val lifecycleObserver = object : DefaultLifecycleObserver {
        override fun onStart(owner: LifecycleOwner) { mapView.onStart() }
        override fun onResume(owner: LifecycleOwner) { mapView.onResume() }
        override fun onPause(owner: LifecycleOwner) { mapView.onPause() }
        override fun onStop(owner: LifecycleOwner) { mapView.onStop() }
    }

    init {
        mapView.onCreate(null)
        lifecycle.addObserver(lifecycleObserver)
        engine.initialize(mapView, { point ->
            channel.invokeMethod("mapLongPress", mapOf("latitude" to point.latitude, "longitude" to point.longitude))
        }) { channel.invokeMethod("mapReady", null) }

    }

    override fun dispose() {
        lifecycle.removeObserver(lifecycleObserver)
        mapView.onDestroy()
    }
}