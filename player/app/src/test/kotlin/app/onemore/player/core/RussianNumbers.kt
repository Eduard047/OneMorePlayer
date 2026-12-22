package app.onemore.player.core

/** Numbers as the Russian screens write them, so the expectations need not name it each time. */
fun formatSpeed(speed: Float): String = formatSpeed(speed, ',')

fun formatShift(ms: Long): String = formatShift(ms, ',')

fun formatSize(bytes: Long): String = formatSize(bytes, arrayOf("Б", "КБ", "МБ", "ГБ", "ТБ"), ',')
