package app.onemore.player.core

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** The nine signature features. Each can be switched off and introduces itself once. */
enum class Feature { FILM_MAP, REPLAY, SLEEP_GUARD, RECAP, INTRO, NIGHT_SOUND, SKIP_SILENCE, LINE_SEARCH, CLIP }

/** Film map: a grid of frames over the whole video. */
object FilmMap {
    val DENSITIES = intArrayOf(12, 24, 48)
    const val DEFAULT_DENSITY = 24

    /** Frame times in order. Sparser grids are subsets of denser ones, so cached frames are reused. */
    fun times(durationMs: Long, count: Int): LongArray {
        if (durationMs <= 0 || count <= 0) return LongArray(0)
        return LongArray(count) { durationMs * it / count }
    }

    fun cellAt(positionMs: Long, durationMs: Long, count: Int): Int {
        if (durationMs <= 0 || count <= 0) return 0
        // Rounding up matches the floor in times(), so a cell contains its own start.
        return (((positionMs.coerceIn(0, durationMs) + 1) * count - 1) / durationMs).toInt().coerceIn(0, count - 1)
    }

    /** Share of the cell that lies before the furthest point ever reached. */
    fun watched(cell: Int, count: Int, durationMs: Long, furthestMs: Long): Float {
        if (durationMs <= 0 || count <= 0) return 0f
        val start = durationMs * cell / count
        val end = durationMs * (cell + 1) / count
        if (end <= start) return 0f
        return ((furthestMs - start).toFloat() / (end - start)).coerceIn(0f, 1f)
    }

    /**
     * Turns a pinch into density steps. Spreading the fingers makes cells bigger (fewer frames),
     * squeezing shows more.
     */
    fun densityAfterPinch(current: Int, factor: Float): Int {
        val index = DENSITIES.indexOf(current).let { if (it < 0) 1 else it }
        val next = when {
            factor >= PINCH_STEP -> index - 1
            factor <= 1 / PINCH_STEP -> index + 1
            else -> index
        }
        return DENSITIES[next.coerceIn(0, DENSITIES.lastIndex)]
    }

    const val PINCH_STEP = 1.3f

    /**
     * Columns and cell width for the largest 16:9 cells that show all [count] frames at once in a
     * [width] by [height] area, [gap] apart.
     */
    fun fit(count: Int, width: Int, height: Int, gap: Int): Pair<Int, Int> {
        var best = 1 to 0
        for (columns in 1..count) {
            val rows = (count + columns - 1) / columns
            val wide = (width - (columns - 1) * gap) / columns
            val tall = (height - (rows - 1) * gap) / rows * 16 / 9
            val cell = minOf(wide, tall)
            if (cell > best.second) best = columns to cell
        }
        return best
    }
}

/**
 * "What did they say?": goes back to the start of the last line and plays that piece slowly. Calling
 * it again while the piece is playing goes back one more line.
 */
class Replay {
    data class Plan(val fromMs: Long, val untilMs: Long)

    var active: Plan? = null
        private set

    /** Start of the cue the current plan jumps to, null without external subtitles. */
    private var cueStart: Long? = null

    fun trigger(positionMs: Long, cues: List<Cue>?, shiftMs: Long): Plan {
        val running = active
        val until = running?.untilMs ?: positionMs
        var from: Long? = null
        var end = until
        if (!cues.isNullOrEmpty()) {
            val before = if (running != null) {
                cueStart?.let { it - 1 }
            } else {
                // A line that started this very instant has not been "missed" yet.
                positionMs - shiftMs - JUST_STARTED_MS
            }
            val cue = before?.let { limit -> cues.lastOrNull { it.startMs <= limit } }
            // A line far in the past is not "the last line": a silent stretch gets the fixed step.
            val anchor = running?.fromMs ?: positionMs
            if (cue != null && anchor - (cue.endMs + shiftMs) <= STALE_MS) {
                cueStart = cue.startMs
                from = cue.startMs + shiftMs - LEAD_IN_MS
                if (running == null) end = max(until, cue.endMs + shiftMs)
            }
        }
        if (from == null) {
            cueStart = null
            from = (running?.fromMs ?: positionMs) - FALLBACK_MS
        }
        return Plan(max(0, from), end).also { active = it }
    }

    /** True once the replayed piece is over; the caller then restores speed and subtitles. */
    fun isFinished(positionMs: Long): Boolean {
        val plan = active ?: return false
        return positionMs >= plan.untilMs
    }

    fun clear() {
        active = null
        cueStart = null
    }

    companion object {
        const val SPEED = 0.8f
        const val FALLBACK_MS = 10_000L
        private const val LEAD_IN_MS = 200L
        private const val JUST_STARTED_MS = 500L
        private const val STALE_MS = 30_000L
    }
}

/** "Asleep?": the fade at the end of the sleep timer and the place to come back to. */
object SleepGuard {
    const val FADE_MS = 60_000L
    const val EXTEND_MINUTES = 15
    private const val WORTH_OFFERING_MS = 60_000L

    /** 1 at full volume and brightness, falling to 0 as the timer runs out. */
    fun fadeLevel(remainingMs: Long): Float =
        if (remainingMs >= FADE_MS) 1f else (remainingMs.coerceAtLeast(0).toFloat() / FADE_MS)

    /** Brightness never reaches zero: a black screen looks like a crash. */
    fun brightness(base: Float, level: Float): Float = max(min(base, 0.01f), base * level)

    /** Offer to return only when noticeably more was played after the last user action. */
    fun shouldOffer(lastActionMs: Long, resumeMs: Long): Boolean =
        lastActionMs >= 0 && resumeMs - lastActionMs >= WORTH_OFFERING_MS
}

/** Recognises a deliberate shake from raw accelerometer samples. */
class ShakeDetector(private val threshold: Float = 6f) {
    private var peaks = 0
    private var lastPeakAt = 0L
    private var above = false

    fun sample(x: Float, y: Float, z: Float, timeMs: Long): Boolean {
        val force = abs(sqrt(x * x + y * y + z * z) - GRAVITY)
        if (force < threshold) {
            if (force < threshold / 2) above = false
            return false
        }
        if (above) return false
        above = true
        peaks = if (timeMs - lastPeakAt <= WINDOW_MS) peaks + 1 else 1
        lastPeakAt = timeMs
        if (peaks < PEAKS) return false
        peaks = 0
        return true
    }

    private companion object {
        const val GRAVITY = 9.81f
        const val WINDOW_MS = 700L
        const val PEAKS = 3
    }
}

/** "Previously on": frames from the last minutes before the stop, after a day away. */
object Recap {
    const val AWAY_MS = 24L * 3600 * 1000
    const val SPAN_MS = 5L * 60_000
    const val FRAMES = 6
    private const val MIN_WATCHED_MS = 60_000L

    fun shouldOffer(lastOpenedMs: Long, nowMs: Long, resumeMs: Long): Boolean =
        lastOpenedMs > 0 && nowMs - lastOpenedMs > AWAY_MS && resumeMs >= MIN_WATCHED_MS

    fun times(resumeMs: Long): LongArray {
        val start = max(0, resumeMs - SPAN_MS)
        val span = resumeMs - start
        if (span <= 0) return LongArray(0)
        return LongArray(FRAMES) { start + span * it / FRAMES }
    }
}

/** The intro of a series, marked once in one episode and valid for its folder. */
data class Intro(val startMs: Long, val endMs: Long, val sourceKey: String) {
    /** True while the skip button makes sense. */
    fun covers(positionMs: Long): Boolean = positionMs >= startMs && positionMs < endMs - TAIL_MS

    /** Whether this video should offer a skip: any other video of the folder that is long enough. */
    fun appliesTo(videoKey: String, durationMs: Long): Boolean =
        videoKey != sourceKey && (durationMs <= 0 || durationMs > endMs)

    companion object {
        private const val TAIL_MS = 1_000L
        const val MIN_LENGTH_MS = 3_000L
        const val MAX_LENGTH_MS = 600_000L

        fun isValid(startMs: Long, endMs: Long): Boolean =
            startMs >= 0 && endMs - startMs in MIN_LENGTH_MS..MAX_LENGTH_MS
    }
}

/** Search over subtitle lines. */
object LineSearch {
    fun search(cues: List<Cue>, query: String): List<Int> {
        val q = fold(query.trim())
        if (q.isEmpty()) return cues.indices.toList()
        return cues.indices.filter { fold(cues[it].text).contains(q) }
    }

    /** Index of the line being said, or the last one said; -1 before the first. */
    fun currentIndex(cues: List<Cue>, positionMs: Long, shiftMs: Long): Int {
        val t = positionMs - shiftMs
        var low = 0
        var high = cues.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (cues[mid].startMs <= t) low = mid + 1 else high = mid
        }
        return low - 1
    }

    private fun fold(text: String): String = buildString {
        for (c in text) append(if (c == '\n') ' ' else NaturalOrder.fold(c))
    }
}
