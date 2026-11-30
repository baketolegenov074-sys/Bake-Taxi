package kz.baketaxi.driverapp

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style

/**
 * Native driver shell. No Flutter engine or Flutter view is used in this application.
 * MapLibre owns map rendering; Android owns the screen and location lifecycle.
 */
class MainActivity : Activity(), LocationListener {
    private val navy = Color.rgb(16, 39, 69)
    private val gold = Color.rgb(244, 184, 35)
    private val ink = Color.rgb(30, 42, 56)
    private val muted = Color.rgb(105, 116, 128)
    private lateinit var mapView: MapView
    private var map: MapLibreMap? = null
    private lateinit var gpsLabel: TextView
    private lateinit var onlineLabel: TextView
    private var locationManager: LocationManager? = null
    private val permissionCode = 701
    private var online = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = navy
        window.navigationBarColor = Color.WHITE
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        MapLibre.getInstance(applicationContext)
        locationManager = getSystemService(LOCATION_SERVICE) as LocationManager
        buildScreen(savedInstanceState)
        requestLocationPermission()
    }

    private fun buildScreen(savedInstanceState: Bundle?) {
        val root = FrameLayout(this)
        mapView = MapView(this)
        mapView.onCreate(savedInstanceState)
        root.addView(mapView, FrameLayout.LayoutParams(-1, -1))
        mapView.getMapAsync { mapbox ->
            map = mapbox
            mapbox.setStyle(Style.Builder().fromUri("https://styles.maptoolkit.org/street.json")) {
                mapbox.cameraPosition = CameraPosition.Builder()
                    .target(LatLng(42.3154, 69.5869)).zoom(13.5).build()
                mapbox.uiSettings.isCompassEnabled = true
                mapbox.uiSettings.isAttributionEnabled = true
            }
        }

        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(7), dp(7), dp(7), dp(7))
            background = panel(Color.WHITE, 18)
        }
        controls.addView(action("＋") {
            map?.let { it.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.zoomIn()) }
        })
        controls.addView(action("－") {
            map?.let { it.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.zoomOut()) }
        })
        controls.addView(action("◎") { moveToLastLocation() })
        val controlParams = FrameLayout.LayoutParams(dp(52), -2, Gravity.END or Gravity.TOP)
        controlParams.setMargins(0, dp(18), dp(14), 0)
        root.addView(controls, controlParams)

        val bottom = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(14), dp(18), dp(22))
            background = panel(Color.WHITE, 24)
            elevation = dp(12).toFloat()
        }
        val grab = TextView(this).apply {
            text = "━━━━"
            textSize = 16f
            gravity = Gravity.CENTER
            setTextColor(Color.LTGRAY)
        }
        bottom.addView(grab)
        bottom.addView(text("BAKE TAXI", 21f, navy, true))
        onlineLabel = text("Вы не на линии", 15f, muted, true)
        onlineLabel.setPadding(0, dp(5), 0, dp(8))
        bottom.addView(onlineLabel)
        gpsLabel = text("Ожидание GPS", 13f, muted, false)
        bottom.addView(gpsLabel)
        val onlineButton = Button(this).apply {
            text = "ВЫЙТИ НА ЛИНИЮ"
            setTextColor(navy)
            setBackgroundColor(gold)
            setOnClickListener {
                if (!hasLocationPermission()) {
                    requestLocationPermission()
                    Toast.makeText(this@MainActivity, "Для выхода на линию нужен GPS", Toast.LENGTH_LONG).show()
                } else {
                    Toast.makeText(this@MainActivity, "Подключение водителя к серверу ещё не завершено", Toast.LENGTH_LONG).show()
                }
            }
        }
        bottom.addView(onlineButton, LinearLayout.LayoutParams(-1, dp(52)))
        bottom.addView(text("Заказы и статус водителя подключаются к Supabase.", 12f, muted, false).apply {
            setPadding(0, dp(8), 0, 0)
        })
        val bottomParams = FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM)
        bottomParams.setMargins(dp(10), 0, dp(10), dp(8))
        root.addView(bottom, bottomParams)
        setContentView(root)
    }

    private fun action(label: String, callback: () -> Unit): TextView =
        text(label, 24f, navy, true).apply {
            gravity = Gravity.CENTER
            minWidth = dp(38)
            minHeight = dp(42)
            setOnClickListener { callback() }
        }

    private fun text(value: String, size: Float, color: Int, bold: Boolean) =
        TextView(this).apply {
            text = value
            textSize = size
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
        }

    private fun panel(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private fun hasLocationPermission() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun requestLocationPermission() {
        if (!hasLocationPermission()) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                permissionCode
            )
        } else startLocationUpdates()
    }

    private fun startLocationUpdates() {
        try {
            val manager = locationManager ?: return
            if (ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
                ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
            val providers = manager.getProviders(true)
            providers.forEach { provider ->
                manager.requestLocationUpdates(provider, 1000L, 1f, this)
                manager.getLastKnownLocation(provider)?.let { onLocationChanged(it) }
            }
        } catch (_: SecurityException) {
            gpsLabel.text = "Нет разрешения на GPS"
        }
    }

    override fun onLocationChanged(location: Location) {
        gpsLabel.text = "GPS: %.5f, %.5f · ±%.0f м".format(location.latitude, location.longitude, location.accuracy)
        val point = LatLng(location.latitude, location.longitude)
        map?.let { current ->
            current.locationComponent.let { component ->
                if (current.style != null && hasLocationPermission()) {
                    try {
                        if (!component.isLocationComponentActivated) {
                            component.activateLocationComponent(
                                org.maplibre.android.location.LocationComponentActivationOptions.builder(this, current.style!!)
                                    .useDefaultLocationEngine(true).build()
                            )
                            component.isLocationComponentEnabled = true
                            component.cameraMode = org.maplibre.android.location.modes.CameraMode.TRACKING
                        }
                    } catch (_: Exception) {
                        current.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.newLatLng(point))
                    }
                }
            }
        }
    }

    private fun moveToLastLocation() {
        try {
            val manager = locationManager ?: return
            if (!hasLocationPermission()) { requestLocationPermission(); return }
            val last = manager.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                ?: manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
            if (last == null) {
                Toast.makeText(this, "Ожидание координат GPS", Toast.LENGTH_SHORT).show()
            } else {
                map?.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.newLatLngZoom(
                    LatLng(last.latitude, last.longitude), 16.0
                ))
            }
        } catch (_: SecurityException) { }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionCode && grantResults.any { it == PackageManager.PERMISSION_GRANTED }) startLocationUpdates()
    }

    override fun onStart() { super.onStart(); mapView.onStart(); if (hasLocationPermission()) startLocationUpdates() }
    override fun onResume() { super.onResume(); mapView.onResume() }
    override fun onPause() { mapView.onPause(); locationManager?.removeUpdates(this); super.onPause() }
    override fun onStop() { mapView.onStop(); super.onStop() }
    override fun onSaveInstanceState(outState: Bundle) { super.onSaveInstanceState(outState); mapView.onSaveInstanceState(outState) }
    override fun onLowMemory() { super.onLowMemory(); mapView.onLowMemory() }
    override fun onDestroy() { locationManager?.removeUpdates(this); mapView.onDestroy(); super.onDestroy() }
}
