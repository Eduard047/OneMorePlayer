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

/** 1×, 1,25×, 0,5× */
fun formatSpeed(speed: Float): String {
    val hundredths = Math.round(speed * 100)
    val whole = hundredths / 100
    val frac = hundredths % 100
    return when {
        frac == 0 -> "$whole×"
        frac % 10 == 0 -> "$whole,${frac / 10}×"
        else -> "$whole,${frac.toString().padStart(2, '0')}×"
    }
}

/** Subtitle shift in seconds: +0,3, −1,0, 0,0 */
fun formatShift(ms: Long): String {
    val tenths = ms / 100
    val sign = when {
        tenths > 0 -> "+"
        tenths < 0 -> "−"
        else -> ""
    }
    return "$sign${abs(tenths) / 10},${abs(tenths) % 10}"
}

/** "1,2 ГБ", "350 МБ": decimal units, as Android shows file sizes. */
fun formatSize(bytes: Long): String {
    if (bytes < 1000) return "$bytes Б"
    var value = bytes / 1000.0
    var unit = 0
    val units = arrayOf("КБ", "МБ", "ГБ", "ТБ")
    while (value >= 999.5 && unit < units.lastIndex) {
        value /= 1000
        unit++
    }
    val text = if (value < 9.95 && unit > 0) {
        val tenths = (value * 10).roundToLong()
        if (tenths % 10 == 0L) "${tenths / 10}" else "${tenths / 10},${tenths % 10}"
    } else {
        "${value.roundToLong()}"
    }
    return "$text ${units[unit]}"
}
