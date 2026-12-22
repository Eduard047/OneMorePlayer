package app.onemore.player.core

import kotlin.math.log10
import kotlin.math.roundToInt

object Speed {
    const val MIN = 0.25f
    const val MAX = 4f
    const val STEP = 0.05f
    val PRESETS = floatArrayOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 3f)

    /** Number of slider positions minus one. */
    val STEPS = ((MAX - MIN) / STEP).roundToInt()

    fun snap(speed: Float): Float {
        if (speed.isNaN()) return 1f
        val twentieths = (speed.coerceIn(MIN, MAX) * 20).roundToInt()
        return twentieths / 20f
    }

    fun fromStep(step: Int): Float = snap(MIN + step * STEP)
    fun toStep(speed: Float): Int = ((snap(speed) - MIN) / STEP).roundToInt()
}

/**
 * One volume scale for the right-hand swipe: 0..1 is the system media volume, 1..2 is the system
 * maximum plus software amplification.
 */
class VolumeLevel(initial: Float = 0f) {
    var level: Float = initial.coerceIn(0f, MAX)
        private set

    fun set(value: Float) {
        level = value.coerceIn(0f, MAX)
    }

    /** Moves to a new level and returns true when a notable threshold was crossed or hit. */
    fun dragTo(value: Float): Boolean {
        val before = level
        set(value)
        val crossedUnity = before < 1f && level >= 1f || before > 1f && level <= 1f
        val hitEnd = level != before && (level == 0f || level == MAX)
        return crossedUnity || hitEnd
    }

    fun streamIndex(maxIndex: Int): Int = (level.coerceAtMost(1f) * maxIndex).roundToInt()

    /** LoudnessEnhancer gain in millibels; 200 % doubles the amplitude. */
    val boostMillibels: Int
        get() = if (level <= 1f) 0 else (2000 * log10(level.toDouble())).roundToInt()

    val percent: Int get() = (level * 100).roundToInt()

    companion object {
        const val MAX = 2f
    }
}

class AbRepeat {
    var startMs: Long? = null
        private set
    var endMs: Long? = null
        private set

    val isActive: Boolean get() = startMs != null && endMs != null

    fun setStart(positionMs: Long) {
        startMs = positionMs
        endMs?.let { if (it - positionMs < MIN_LENGTH_MS) endMs = null }
    }

    /** Returns false when the point is not far enough after A. */
    fun setEnd(positionMs: Long): Boolean {
        val start = startMs ?: return false
        if (positionMs - start < MIN_LENGTH_MS) return false
        endMs = positionMs
        return true
    }

    fun clear() {
        startMs = null
        endMs = null
    }

    /** The position to jump to, or null to keep playing. */
    fun loopTarget(positionMs: Long): Long? {
        val start = startMs ?: return null
        val end = endMs ?: return null
        return if (positionMs >= end) start else null
    }

    private companion object {
        const val MIN_LENGTH_MS = 500L
    }
}

class SleepTimer {
    private var deadlineMs: Long? = null

    var atEndOfVideo = false
        private set

    /** Minutes the user picked, 0 when off; for the menu. */
    var minutes = 0
        private set

    val isOn: Boolean get() = deadlineMs != null || atEndOfVideo

    fun start(minutes: Int, nowMs: Long) {
        cancel()
        this.minutes = minutes
        deadlineMs = nowMs + minutes * 60_000L
    }

    fun startUntilEnd() {
        cancel()
        atEndOfVideo = true
    }

    fun cancel() {
        deadlineMs = null
        atEndOfVideo = false
        minutes = 0
    }

    fun remainingMs(nowMs: Long): Long? = deadlineMs?.let { (it - nowMs).coerceAtLeast(0) }

    /** True exactly once, when the time runs out. */
    fun expire(nowMs: Long): Boolean {
        val deadline = deadlineMs ?: return false
        if (nowMs < deadline) return false
        cancel()
        return true
    }
}

object FrameStep {
    fun durationMs(frameRate: Float): Long {
        val fps = if (frameRate >= 1f && frameRate <= 240f) frameRate else 30f
        return (1000f / fps).roundToInt().toLong().coerceAtLeast(1)
    }
}

/** What happens when a video ends. */
enum class EndAction { NEXT, REPEAT, STOP }

/** Stops autoplay when nobody seems to be watching any more. */
class AutoplayStreak(private val limit: Int = 3) {
    private var count = 0

    /** True while another video may start by itself. */
    val mayContinue: Boolean get() = count < limit

    fun advanced() {
        count++
    }

    /** Any sign of the user. */
    fun touched() {
        count = 0
    }
}
