package app.onemore.player.core

import kotlin.math.roundToLong
import kotlin.math.abs

/** Clock-style time: 0:07, 12:35, 1:02:03. */
fun formatTime(ms: Long): String {
    val total = ms.coerceAtLeast(0) / 1000
    val h = total / 3600
    val m = total / 60 % 60
    val s = total % 60
    val ss = s.toString().padStart(2, '0')
    return if (h > 0) "$h:${m.toString().padStart(2, '0')}:$ss" else "$m:$ss"
}

/** Signed offset with a typographic minus: +0:42, −1:05. */
fun formatDelta(ms: Long): String = (if (ms < 0) "−" else "+") + formatTime(abs(ms))

fun formatRemaining(positionMs: Long, durationMs: Long): String =
    "−" + formatTime((durationMs - positionMs).coerceAtLeast(0))

/** 1×, 1,25×, 0,5×, with the decimal mark of the screen's language. */
fun formatSpeed(speed: Float, comma: Char): String {
    val hundredths = Math.round(speed * 100)
    val whole = hundredths / 100
    val frac = hundredths % 100
    return when {
        frac == 0 -> "$whole×"
        frac % 10 == 0 -> "$whole$comma${frac / 10}×"
        else -> "$whole$comma${frac.toString().padStart(2, '0')}×"
    }
}

/** Subtitle shift in seconds: +0,3, −1,0, 0,0 */
fun formatShift(ms: Long, comma: Char): String {
    val tenths = ms / 100
    val sign = when {
        tenths > 0 -> "+"
        tenths < 0 -> "−"
        else -> ""
    }
    return "$sign${abs(tenths) / 10}$comma${abs(tenths) % 10}"
}

/**
 * "1,2 GB", "350 MB": decimal units, as Android shows file sizes. [units] are the names of bytes,
 * kilobytes and so on up to terabytes.
 */
fun formatSize(bytes: Long, units: Array<String>, comma: Char): String {
    if (bytes < 1000) return "$bytes ${units[0]}"
    var value = bytes / 1000.0
    var unit = 0
    while (value >= 999.5 && unit < units.lastIndex - 1) {
        value /= 1000
        unit++
    }
    val text = if (value < 9.95 && unit > 0) {
        val tenths = (value * 10).roundToLong()
        if (tenths % 10 == 0L) "${tenths / 10}" else "${tenths / 10}$comma${tenths % 10}"
    } else {
        "${value.roundToLong()}"
    }
    return "$text ${units[unit + 1]}"
}
