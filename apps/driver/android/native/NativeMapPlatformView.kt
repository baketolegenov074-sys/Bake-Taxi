package kz.baketaxi.driver_taxi

import android.content.Context
import android.view.View
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapView
import org.maplibre.geojson.Point

class NativeMapPlatformView(
    context: Context,
    private val engine: MapEngineManager,
    private val channel: MethodChannel
) : PlatformView {
    private val mapView = MapView(context)
    override fun getView(): View = mapView

    init {
        mapView.onCreate(null)
        engine.initialize(mapView, { point ->
            channel.invokeMethod("mapLongPress", mapOf("latitude" to point.latitude, "longitude" to point.longitude))
        }) { channel.invokeMethod("mapReady", null) }
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "zoom" -> { engine.zoom((call.argument<Number>("delta") ?: 1).toDouble()); result.success(null) }
                    "cameraTo" -> {
                        val lat = (call.argument<Number>("latitude") ?: 42.3417).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: 69.5901).toDouble()
                        val zoom = (call.argument<Number>("zoom") ?: 15).toDouble()
                        engine.cameraTo(LatLng(lat, lon), zoom); result.success(null)
                    }
                    "setLocation" -> {
                        val lat = (call.argument<Number>("latitude") ?: return@setMethodCallHandler result.error("ARGUMENT", "latitude missing", null)).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: return@setMethodCallHandler result.error("ARGUMENT", "longitude missing", null)).toDouble()
                        val location = android.location.Location("flutter").apply { latitude = lat; longitude = lon }
                        engine.updateRealLocation(location); result.success(null)
                    }
                    "setRoute" -> {
                        val coords = call.argument<List<Map<String, Number>>>("points") ?: emptyList()
                        engine.setRoute(coords.map { Point.fromLngLat(it["longitude"]!!.toDouble(), it["latitude"]!!.toDouble()) })
                        result.success(null)
                    }
                    "setDestination" -> {
                        val lat = (call.argument<Number>("latitude") ?: 0).toDouble()
                        val lon = (call.argument<Number>("longitude") ?: 0).toDouble()
                        engine.setDestination(if (call.argument<Boolean>("clear") == true) null else LatLng(lat, lon))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) { result.error("NATIVE_MAP", error.message, null) }
        }
    }

    override fun dispose() {
        channel.setMethodCallHandler(null)
        mapView.onPause(); mapView.onStop(); mapView.onDestroy()
    }
}