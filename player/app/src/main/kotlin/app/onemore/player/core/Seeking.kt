package app.onemore.player.core

import kotlin.math.abs
import kotlin.math.max

fun clampPosition(positionMs: Long, durationMs: Long): Long =
    if (durationMs > 0) positionMs.coerceIn(0, durationMs) else max(0, positionMs)

/**
 * The target of a double-tap series. The player position may lag behind rapid taps, so every step
 * is added to the previous target rather than to the reported position.
 */
class SeekAccumulator {
    data class Step(val targetMs: Long, val originMs: Long) {
        /** How far this side of the series really moves, after clamping to the video. */
        val shiftedMs: Long get() = abs(targetMs - originMs)
    }

    private var origin = 0L
    private var sideOrigin = 0L
    private var target = 0L
    private var direction = 0

    fun tap(direction: Int, stepMs: Long, positionMs: Long, durationMs: Long): Step {
        if (this.direction == 0) {
            origin = clampPosition(positionMs, durationMs)
            target = origin
            sideOrigin = origin
        } else if (this.direction != direction) {
            sideOrigin = target
        }
        this.direction = direction
        target = clampPosition(target + direction * stepMs, durationMs)
        return Step(target, sideOrigin)
    }

    /** Ends the series and returns where it started and where it went, null if there was none. */
    fun finish(): Pair<Long, Long>? {
        if (direction == 0) return null
        direction = 0
        return origin to target
    }

    /** Call after any other kind of seek or a new video: the stored target is no longer current. */
    fun reset() {
        direction = 0
    }
}

/**
 * Scrubbing on the seek bar. Lifting the finger above the bar slows the movement down to a half
 * and then a quarter.
 */
class FineScrubber(private val halfAtPx: Float, private val quarterAtPx: Float) {
    private var barLeft = 0f
    private var barWidth = 1f
    private var duration = 0L
    private var lastX = 0f
    private var value = 0.0

    var rate = 1f
        private set

    val positionMs: Long get() = value.toLong()

    fun start(x: Float, barLeft: Float, barWidth: Float, durationMs: Long): Long {
        this.barLeft = barLeft
        this.barWidth = barWidth.coerceAtLeast(1f)
        duration = durationMs.coerceAtLeast(0)
        lastX = x
        rate = 1f
        value = ((x - barLeft) / this.barWidth).coerceIn(0f, 1f).toDouble() * duration
        return positionMs
    }

    /** [liftPx] is how far above the bar the finger is now. */
    fun move(x: Float, liftPx: Float): Long {
        rate = when {
            liftPx >= quarterAtPx -> 0.25f
            liftPx >= halfAtPx -> 0.5f
            else -> 1f
        }
        value = (value + (x - lastX) / barWidth * duration * rate).coerceIn(0.0, duration.toDouble())
        lastX = x
        return positionMs
    }
}

/** Offers to go back after a single action moved playback by 30 s or more. */
object UndoSeek {
    const val THRESHOLD_MS = 30_000L
    const val VISIBLE_MS = 6_000L

    fun shouldOffer(fromMs: Long, toMs: Long): Boolean = abs(toMs - fromMs) >= THRESHOLD_MS
}
