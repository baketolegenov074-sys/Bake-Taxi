package kz.baketaxi.driverapp

import org.maplibre.geojson.Point
import kotlin.math.cos
import kotlin.math.hypot

/**
 * Measures the shortest distance from a GPS fix to the route polyline.
 * Uses a local metric projection, suitable for city-scale navigation.
 */
internal object NativeRouteMonitor {
    fun distanceToRouteMeters(latitude: Double, longitude: Double, points: List<Point>): Double {
        if (points.isEmpty()) return Double.POSITIVE_INFINITY
        if (points.size == 1) {
            val p = points[0]
            val dx = (p.longitude() - longitude) * 111_320.0 * cos(Math.toRadians(latitude))
            val dy = (p.latitude() - latitude) * 111_320.0
            return hypot(dx, dy)
        }

        val scaleX = 111_320.0 * cos(Math.toRadians(latitude))
        var minimum = Double.POSITIVE_INFINITY
        for (index in 0 until points.lastIndex) {
            val a = points[index]
            val b = points[index + 1]
            val ax = (a.longitude() - longitude) * scaleX
            val ay = (a.latitude() - latitude) * 111_320.0
            val bx = (b.longitude() - longitude) * scaleX
            val by = (b.latitude() - latitude) * 111_320.0
            val dx = bx - ax
            val dy = by - ay
            val lengthSquared = dx * dx + dy * dy
            val t = if (lengthSquared <= 0.0001) 0.0 else
                (-(ax * dx + ay * dy) / lengthSquared).coerceIn(0.0, 1.0)
            minimum = minOf(minimum, hypot(ax + t * dx, ay + t * dy))
        }
        return minimum
    }
}
