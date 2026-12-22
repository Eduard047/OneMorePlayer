package app.onemore.player.core

import java.util.Locale

/**
 * Settings of the night-sound compressor and limiter. The same numbers configure the platform
 * effect and describe its static curve, so the curve can be tested.
 */
object NightSound {
    const val THRESHOLD_DB = -32f
    const val RATIO = 4f
    const val KNEE_DB = 8f
    const val MAKEUP_DB = 12f
    const val ATTACK_MS = 5f
    const val RELEASE_MS = 120f
    const val LIMITER_THRESHOLD_DB = -6f
    const val LIMITER_RATIO = 20f
    const val LIMITER_ATTACK_MS = 1f
    const val LIMITER_RELEASE_MS = 60f

    /** Output level for a steady input level, both in dBFS (knee ignored). */
    fun outputDb(inputDb: Float): Float {
        var level = if (inputDb > THRESHOLD_DB) THRESHOLD_DB + (inputDb - THRESHOLD_DB) / RATIO else inputDb
        level += MAKEUP_DB
        if (level > LIMITER_THRESHOLD_DB) {
            level = LIMITER_THRESHOLD_DB + (level - LIMITER_THRESHOLD_DB) / LIMITER_RATIO
        }
        return level
    }
}

/** Accumulates a resettable frame counter into removed media time. */
class SkippedSilence {
    private var lastFrames = 0L

    // Written on the playback thread, read on the main thread.
    @Volatile private var totalUs = 0L

    val totalMs: Long get() = totalUs / 1000

    /** [frames] restarts from zero after every seek. */
    fun update(frames: Long, sampleRate: Int) {
        if (sampleRate <= 0) return
        val added = if (frames >= lastFrames) frames - lastFrames else frames
        lastFrames = frames
        totalUs += added * 1_000_000 / sampleRate
    }

    fun reset() {
        lastFrames = 0
        totalUs = 0
    }
}

/**
 * The sound track a clip is to carry: its codec and language, and its place among the file's tracks
 * of that codec and language (or of that codec, where the other reader does not know languages).
 */
data class AudioChoice(val mime: String, val language: String?, val nthOfLanguage: Int, val nthOfMime: Int)

/** Rules for cutting a fragment into an MP4 without re-encoding. */
object ClipRules {
    const val MIN_LENGTH_MS = 1_000L

    private val VIDEO = setOf("video/avc", "video/hevc", "video/mp4v-es", "video/3gpp", "video/av01")
    private val AUDIO = setOf("audio/mp4a-latm", "audio/3gpp", "audio/amr-wb")

    fun canCopyVideo(mime: String, sdk: Int): Boolean =
        mime.lowercase() in VIDEO && (mime.lowercase() != "video/av01" || sdk >= 34)

    fun canCopyAudio(mime: String): Boolean = mime.lowercase() in AUDIO

    /**
     * Index in [tracks] (codec and language of each sound track of the file) of the track asked for.
     * Null when it is not there: another one is never taken in its place.
     */
    fun chooseAudio(tracks: List<Pair<String, String?>>, wanted: AudioChoice): Int? {
        val alike = tracks.indices.filter { tracks[it].first.equals(wanted.mime, ignoreCase = true) }
        val language = language(wanted.language)
        val sameLanguage = alike.filter { language(tracks[it].second) == language }
        return if (language != null && sameLanguage.isNotEmpty()) {
            sameLanguage.getOrNull(wanted.nthOfLanguage)
        } else {
            alike.getOrNull(wanted.nthOfMime)
        }
    }

    /** One spelling for "ru", "rus" and "ru-RU"; null when unknown. */
    private fun language(code: String?): String? {
        val short = code?.lowercase()?.substringBefore('-')?.takeUnless { it.isEmpty() || it == "und" } ?: return null
        if (short.length == 2) return runCatching { Locale(short).isO3Language }.getOrDefault(short)
        return BIBLIOGRAPHIC[short] ?: short
    }

    /** Containers may use the other ISO 639-2 code for these. */
    private val BIBLIOGRAPHIC = mapOf(
        "alb" to "sqi", "arm" to "hye", "baq" to "eus", "bur" to "mya", "chi" to "zho", "cze" to "ces",
        "dut" to "nld", "fre" to "fra", "geo" to "kat", "ger" to "deu", "gre" to "ell", "ice" to "isl",
        "mac" to "mkd", "mao" to "mri", "may" to "msa", "per" to "fas", "rum" to "ron", "slo" to "slk",
        "tib" to "bod", "wel" to "cym",
    )

    /** Output name: source title plus the range, with characters a file system would reject removed. */
    fun fileName(title: String, startMs: Long, endMs: Long): String {
        val safe = title.replace(Regex("""[\\/:*?"<>|\p{Cntrl}]"""), " ").trim().take(60).trim()
        val range = "${stamp(startMs)}-${stamp(endMs)}"
        return if (safe.isEmpty()) "$range.mp4" else "$safe $range.mp4"
    }

    fun snapshotName(title: String, positionMs: Long): String {
        val safe = title.replace(Regex("""[\\/:*?"<>|\p{Cntrl}]"""), " ").trim().take(60).trim()
        return if (safe.isEmpty()) "${stamp(positionMs)}.png" else "$safe ${stamp(positionMs)}.png"
    }

    private fun stamp(ms: Long): String = formatTime(ms).replace(':', '.')

    /**
     * Whether a written file can hold every sample given to the muxer. A guard against a muxer
     * (older Android versions are suspected) that stops without an error on a full disk and leaves
     * a cut-off file. A negative [fileBytes] means the size is not known.
     */
    fun isWhole(fileBytes: Long, sampleBytes: Long): Boolean = fileBytes < 0 || fileBytes >= sampleBytes

    /** True when the keyframe the clip had to start from is visibly earlier than what was asked. */
    fun startMoved(requestedMs: Long, actualMs: Long): Boolean = requestedMs - actualMs >= 500
}
