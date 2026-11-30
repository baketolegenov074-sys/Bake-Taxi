package kz.baketaxi.driverapp

import android.content.Context
import android.util.Log
import com.valhalla.valhalla.Valhalla
import com.valhalla.valhalla.config.ValhallaConfigFactory
import java.io.File

/**
 * Direct native Valhalla engine for the Kotlin driver APK.
 * No Flutter MethodChannel or Flutter runtime is involved.
 */
class NativeValhallaEngine(context: Context) : AutoCloseable {
    private val appContext = context.applicationContext
    private val lock = Any()
    @Volatile private var engine: Valhalla? = null
    @Volatile private var loadedPath: String? = null

    fun initialize(): Boolean = synchronized(lock) {
        val tileFile = findTileExtract() ?: run {
            Log.w(TAG, "Shymkent Valhalla tile extract is not installed")
            return false
        }
        val path = tileFile.absolutePath
        if (engine != null && loadedPath == path) return true
        val replacement = Valhalla(appContext, ValhallaConfigFactory.usingTileExtract(path))
        val previous = engine
        engine = replacement
        loadedPath = path
        previous?.close()
        Log.i(TAG, "Native Valhalla initialized from $path")
        true
    }

    fun routeRaw(startLat: Double, startLon: Double, endLat: Double, endLon: Double): String? =
        synchronized(lock) {
            var active = engine
            if (active == null) {
                if (!initialize()) return null
                active = engine ?: return null
            }
            val request = org.json.JSONObject()
                .put("locations", org.json.JSONArray()
                    .put(org.json.JSONObject().put("lat", startLat).put("lon", startLon).put("type", "break"))
                    .put(org.json.JSONObject().put("lat", endLat).put("lon", endLon).put("type", "break")))
                .put("alternates", 2)
                .put("costing", "auto")
                .put("costing_options", org.json.JSONObject().put("auto", org.json.JSONObject().put("shortest", true)))
                .put("format", "osrm")
                .put("overview", "full")
                .put("directions_options", org.json.JSONObject().put("overview", "full"))
                .put("shape_format", "geojson")
                .put("generalize", 0)
                .put("turn_lanes", true)
                .toString()
            active.routeRaw(request)
        }

    private fun findTileExtract(): File? {
        val candidates = listOf(
            File(appContext.filesDir, "valhalla/shymkent-valhalla.tar"),
            File(appContext.filesDir, "shymkent-valhalla.tar"),
            File(appContext.getExternalFilesDir(null), "valhalla/shymkent-valhalla.tar")
        )
        return candidates.firstOrNull { it.isFile && it.length() > 0L }
    }

    override fun close() = synchronized(lock) {
        engine?.close()
        engine = null
        loadedPath = null
    }

    private companion object { const val TAG = "BAKE-VALHALLA" }
}
