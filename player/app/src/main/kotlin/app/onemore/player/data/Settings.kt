package app.onemore.player.data

import android.content.Context
import android.content.SharedPreferences
import app.onemore.player.core.EndAction
import app.onemore.player.core.Feature
import app.onemore.player.core.SortOrder
import app.onemore.player.core.Speed
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** Where the user was when they stopped touching the phone and the sleep timer ran out. */
data class SleepNote(val uri: String, val key: String, val name: String, val positionMs: Long, val stoppedKey: String)

class Settings(context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    var seekStepSec by int("seek_step", 10)
    var background by bool("background", false)
    var showTotalTime by bool("show_total", false)
    var introAutoSkip by bool("intro_auto", false)
    var nightSound by bool("night_sound", false)
    var askedNotifications by bool("asked_notifications", false)
    /** Access to videos was refused at least once; see [app.onemore.player.core.permissionDialogBlocked]. */
    var videoAccessRefused by bool("video_access_refused", false)

    /** The gestures have been shown over a video once. */
    var guideSeen by bool("guide_seen", false)

    /** Look for subtitle files next to a video, asking for the folder once. */
    var findSubtitles by bool("find_subtitles", true)

    var endAction: EndAction
        get() = EndAction.entries.getOrElse(prefs.getInt("end_action", 0)) { EndAction.NEXT }
        set(value) = prefs.edit().putInt("end_action", value.ordinal).apply()

    /** Null until changed in the player; then the system's caption settings apply. */
    var subtitleScale: Float?
        get() = if (prefs.contains("subtitle_scale")) {
            prefs.getFloat("subtitle_scale", 1f).coerceIn(SUBTITLE_MIN, SUBTITLE_MAX)
        } else {
            null
        }
        set(value) {
            val edit = prefs.edit()
            if (value == null) {
                edit.remove("subtitle_scale")
            } else {
                edit.putFloat("subtitle_scale", value.coerceIn(SUBTITLE_MIN, SUBTITLE_MAX))
            }
            edit.apply()
        }

    var subtitleBackground: Boolean?
        get() = if (prefs.contains("subtitle_background")) prefs.getBoolean("subtitle_background", false) else null
        set(value) {
            val edit = prefs.edit()
            if (value == null) edit.remove("subtitle_background") else edit.putBoolean("subtitle_background", value)
            edit.apply()
        }

    /** How much later than the file says a folder's embedded subtitles are shown. */
    fun embeddedDelay(folder: Long): Long = prefs.getLong("embedded_delay_$folder", 0)

    fun setEmbeddedDelay(folder: Long, delayMs: Long) =
        prefs.edit().putLong("embedded_delay_$folder", delayMs).apply()

    /** Whether black bars are to be removed in a folder's videos; null until the user has said. */
    fun barsChoice(folder: Long): Boolean? =
        if (prefs.contains("bars_$folder")) prefs.getBoolean("bars_$folder", false) else null

    fun setBarsChoice(folder: Long, remove: Boolean) = prefs.edit().putBoolean("bars_$folder", remove).apply()

    /** Videos for which removing the bars has been offered. */
    fun barsOffered(key: String): Boolean = key in prefs.getStringSet("bars_offered", emptySet()).orEmpty()

    fun rememberBarsOffered(key: String) {
        val old = prefs.getStringSet("bars_offered", emptySet()).orEmpty()
        prefs.edit().putStringSet("bars_offered", old.toList().takeLast(200).toSet() + key).apply()
    }

    /**
     * What the search for bars found in a video: "top side", or empty for nothing. Null when it has
     * not been searched. It is noted before the search starts, so that a file that brings the app
     * down is not searched again.
     */
    fun barsScan(key: String): String? = barsScans().firstOrNull { it.substringAfter('\t') == key }?.substringBefore('\t')

    fun setBarsScan(key: String, result: String?) {
        val others = barsScans().filterNot { it.substringAfter('\t') == key }.takeLast(200)
        val own = if (result == null) emptyList() else listOf("$result\t$key")
        prefs.edit().putStringSet("bars_scans", (others + own).toSet()).apply()
    }

    private fun barsScans(): List<String> = prefs.getStringSet("bars_scans", emptySet()).orEmpty().toList()

    /** A clip finished where nothing could say so; said when the app is next opened. */
    var pendingClipMessage: String?
        get() = prefs.getString("clip_message", null)
        set(value) = prefs.edit().putString("clip_message", value).apply()

    var speed: Float
        get() = Speed.snap(prefs.getFloat("speed", 1f))
        set(value) = prefs.edit().putFloat("speed", Speed.snap(value)).apply()

    var sortOrder: SortOrder
        get() = SortOrder.entries.getOrElse(prefs.getInt("sort", 0)) { SortOrder.DATE }
        set(value) = prefs.edit().putInt("sort", value.ordinal).apply()

    var filmMapDensity by int("film_map_density", 24)

    fun isEnabled(feature: Feature): Boolean = prefs.getBoolean("feature_${feature.name}", true)

    fun setEnabled(feature: Feature, on: Boolean) = prefs.edit().putBoolean("feature_${feature.name}", on).apply()

    /** True exactly once per feature: the caller then shows its hint. */
    fun takeHint(feature: Feature): Boolean {
        val key = "hint_${feature.name}"
        if (prefs.getBoolean(key, false)) return false
        prefs.edit().putBoolean(key, true).apply()
        return true
    }

    var sleepNote: SleepNote?
        get() {
            val uri = prefs.getString("sleep_uri", null) ?: return null
            return SleepNote(
                uri,
                prefs.getString("sleep_key", "").orEmpty(),
                prefs.getString("sleep_name", "").orEmpty(),
                prefs.getLong("sleep_position", 0),
                prefs.getString("sleep_stopped", "").orEmpty(),
            )
        }
        set(value) {
            val edit = prefs.edit()
            if (value == null) {
                edit.remove("sleep_uri")
            } else {
                edit.putString("sleep_uri", value.uri)
                    .putString("sleep_key", value.key)
                    .putString("sleep_name", value.name)
                    .putLong("sleep_position", value.positionMs)
                    .putString("sleep_stopped", value.stoppedKey)
            }
            edit.apply()
        }

    private fun bool(key: String, default: Boolean) = object : ReadWriteProperty<Any, Boolean> {
        override fun getValue(thisRef: Any, property: KProperty<*>) = prefs.getBoolean(key, default)
        override fun setValue(thisRef: Any, property: KProperty<*>, value: Boolean) =
            prefs.edit().putBoolean(key, value).apply()
    }

    private fun int(key: String, default: Int) = object : ReadWriteProperty<Any, Int> {
        override fun getValue(thisRef: Any, property: KProperty<*>) = prefs.getInt(key, default)
        override fun setValue(thisRef: Any, property: KProperty<*>, value: Int) =
            prefs.edit().putInt(key, value).apply()
    }

    companion object {
        val SEEK_STEPS = intArrayOf(5, 10, 15, 30)
        const val SUBTITLE_MIN = 0.6f
        const val SUBTITLE_MAX = 2f
    }
}
