package kz.baketaxi.driver_taxi

import android.content.Context
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import androidx.lifecycle.Lifecycle

class NativeMapViewFactory(
    private val context: Context,
    private val engine: MapEngineManager,
    private val channel: MethodChannel,
    private val lifecycle: Lifecycle
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        NativeMapPlatformView(context, engine, channel, lifecycle)
}