package kz.baketaxi.driverapp

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.os.Build
import android.os.IBinder
import android.os.Looper
import androidx.core.content.ContextCompat
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority

/**
 * Keeps high-accuracy GPS active while the driver is online or following a route.
 * The foreground notification keeps the driver process alive for order polling.
 */
class DriverForegroundService : Service() {
    private val fusedLocation by lazy { LocationServices.getFusedLocationProviderClient(this) }
    private var locationCallback: LocationCallback? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
            return START_NOT_STICKY
        }
        if (!hasLocationPermission()) {
            stopSelf()
            return START_NOT_STICKY
        }
        startDriverForeground()
        startGpsUpdates()
        return START_STICKY
    }

    private fun startDriverForeground() {
        val openApp = PendingIntent.getActivity(
            this,
            7102,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }.setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("Bake Taxi: Вы на линии")
            .setContentText("GPS и получение заказов активны")
            .setContentIntent(openApp)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setPriority(Notification.PRIORITY_LOW)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startGpsUpdates() {
        if (locationCallback != null || !hasLocationPermission()) return
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 500L)
            .setMinUpdateIntervalMillis(300L)
            .setWaitForAccurateLocation(false)
            .build()
        locationCallback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                val location = result.lastLocation ?: return
                publishLocation(location)
            }
        }
        try {
            fusedLocation.requestLocationUpdates(request, locationCallback!!, Looper.getMainLooper())
        } catch (_: SecurityException) {
            locationCallback = null
            stopSelf()
        }
    }

    private fun publishLocation(location: Location) {
        val update = Intent(ACTION_LOCATION).setPackage(packageName).apply {
            putExtra("latitude", location.latitude)
            putExtra("longitude", location.longitude)
            putExtra("accuracy", location.accuracy)
            putExtra("speed", if (location.hasSpeed()) location.speed else 0f)
            putExtra("bearing", if (location.hasBearing()) location.bearing else 0f)
            putExtra("hasBearing", location.hasBearing())
            putExtra("time", location.time)
            putExtra("elapsedRealtimeNanos", location.elapsedRealtimeNanos)
        }
        sendBroadcast(update)
    }

    private fun hasLocationPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "BAKE Taxi — водитель на линии",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "GPS и получение заказов во время работы водителя"
            setShowBadge(false)
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    override fun onDestroy() {
        locationCallback?.let { fusedLocation.removeLocationUpdates(it) }
        locationCallback = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ACTION_START = "kz.baketaxi.driverapp.action.START_DRIVER_SERVICE"
        const val ACTION_STOP = "kz.baketaxi.driverapp.action.STOP_DRIVER_SERVICE"
        const val ACTION_LOCATION = "kz.baketaxi.driverapp.action.DRIVER_LOCATION"
        private const val CHANNEL_ID = "bake_driver_active"
        private const val NOTIFICATION_ID = 7101
    }
}
