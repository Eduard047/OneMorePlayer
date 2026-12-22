package app.onemore.player.core

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** Every number of the gesture rules, in dp and milliseconds. */
data class GestureConfig(
    /** Seconds added by one seek tap. */
    val step: Int = 10,
    /** Travel below which a finger counts as still. */
    val slop: Double = 12.0,
    /** How much one axis must lead the other to be chosen. */
    val axisRatio: Double = 1.3,
    /** After this travel the larger axis wins without the ratio. */
    val axisGiveUp: Double = 28.0,
    val doubleTapMs: Long = 280,
    val tapMaxMs: Long = 300,
    val seriesMs: Long = 700,
    val holdMs: Long = 400,
    val holdSpeed: Double = 2.0,
    val speeds: List<Double> = listOf(0.5, 1.0, 1.5, 2.0, 2.5, 3.0),
    val holdStepDp: Double = 56.0,
    /** Seconds covered by a swipe across the whole width. */
    val scrubSec: Double = 120.0,
    /** Share of the height that runs brightness or volume through its full range. */
    val levelSpan: Double = 0.7,
    val pinchSlop: Double = 18.0,
    val twoTapMs: Long = 300,
    /** Swipes and holds never start closer to an edge than this; the system insets may add to it. */
    val edgeLeft: Double = 24.0,
    val edgeRight: Double = 24.0,
    val edgeTop: Double = 32.0,
    val edgeBottom: Double = 32.0,
    /** Share of the height at the top where letting go cancels a seek. */
    val cancelTop: Double = 0.15,
)

enum class Side { LEFT, RIGHT }

enum class Level { BRIGHTNESS, VOLUME }

sealed interface GestureCommand {
    data object ToggleControls : GestureCommand

    /** [total] is the number of seconds the running series has collected on this side. */
    data class SeekBy(val side: Side, val step: Int, val total: Int) : GestureCommand
    data class SeekSeriesEnd(val total: Int) : GestureCommand

    data class HoldStart(val speed: Double) : GestureCommand
    data class HoldSpeed(val speed: Double) : GestureCommand
    data object HoldEnd : GestureCommand

    data object ScrubStart : GestureCommand

    /** [delta] in seconds from the starting position; [cancel] while letting go would discard it. */
    data class ScrubMove(val delta: Double, val cancel: Boolean) : GestureCommand
    data class ScrubEnd(val delta: Double) : GestureCommand
    data object ScrubCancel : GestureCommand

    data class LevelStart(val which: Level) : GestureCommand

    /** [delta] is measured from the start of the gesture, as a share of the full range. */
    data class LevelMove(val which: Level, val delta: Double) : GestureCommand
    data class LevelEnd(val which: Level) : GestureCommand
    data class LevelCancel(val which: Level) : GestureCommand

    data object PinchStart : GestureCommand

    /** Relative to the moment the pinch was recognised. */
    data class PinchMove(val scale: Double, val dx: Double, val dy: Double) : GestureCommand
    data object PinchEnd : GestureCommand

    data object TwoFingerTap : GestureCommand
    data object LockedTap : GestureCommand
}

/**
 * The single source of truth for touches on the video. Coordinates are dp, time is passed in, so
 * the machine knows neither clocks nor screens. The owner calls [tick] at [deadline].
 */
class GestureMachine(var config: GestureConfig = GestureConfig()) {
    private enum class Mode { IDLE, PRESS, SCRUB, LEVEL, HOLD, TWO, PINCH, DEAD }

    private class Finger(var x: Double, var y: Double)

    private class PendingTap(val side: Side, val at: Long)

    private class Series(var side: Side, var total: Int, var at: Long)

    private class Pair(val t: Long, val distance: Double, val x: Double, val y: Double)

    var width = 0.0
    var height = 0.0
    var locked = false

    /** Seconds; infinity while unknown. */
    var duration = Double.POSITIVE_INFINITY

    /** False while paused. */
    var canHold = true

    private var mode = Mode.IDLE
    private val fingers = LinkedHashMap<Int, Finger>()
    private var pendingTap: PendingTap? = null
    private var series: Series? = null

    private var startId = 0
    private var startX = 0.0
    private var startY = 0.0
    private var startTime = 0L
    private var onEdge = false
    private var baseX = 0.0
    private var baseY = 0.0
    private var scrubDelta = 0.0
    private var willCancel = false
    private var level = Level.VOLUME
    private var speed = 0.0
    private var two = Pair(0, 0.0, 0.0, 0.0)

    /** True while a finger gesture that changes something is running. */
    val isManipulating: Boolean get() = mode == Mode.SCRUB || mode == Mode.LEVEL || mode == Mode.HOLD || mode == Mode.PINCH

    val isSeriesActive: Boolean get() = series != null

    fun down(time: Long, id: Int, x: Double, y: Double): List<GestureCommand> = feed(time) { out ->
        fingers[id] = Finger(x, y)
        if (mode == Mode.DEAD) return@feed
        if (fingers.size == 1) {
            startId = id
            startX = x
            startY = y
            startTime = time
            onEdge = isEdge(x, y)
            mode = Mode.PRESS
            return@feed
        }
        if (fingers.size == 2 && !locked) {
            abortOne(out)
            pendingTap = null
            mode = Mode.TWO
            two = geometry(time)
            return@feed
        }
        if (mode == Mode.PINCH) out += GestureCommand.PinchEnd
        // Only reachable with a one-finger gesture if the lock came on in the middle of it.
        abortOne(out)
        mode = Mode.DEAD
    }

    fun move(time: Long, id: Int, x: Double, y: Double): List<GestureCommand> = feed(time) { out ->
        val finger = fingers[id] ?: return@feed
        finger.x = x
        finger.y = y
        if (mode == Mode.TWO || mode == Mode.PINCH) {
            pinchMove(out)
            return@feed
        }
        if (id != startId) return@feed
        val dx = x - startX
        val dy = y - startY
        when (mode) {
            Mode.PRESS -> recognise(x, y, abs(dx), abs(dy), out)
            Mode.SCRUB -> {
                scrubDelta = round((x - baseX) / width * scrubRange(), 1)
                val top = height * config.cancelTop
                willCancel = startY > top * 1.6 && y < top
                out += GestureCommand.ScrubMove(scrubDelta, willCancel)
            }
            Mode.LEVEL -> out += GestureCommand.LevelMove(level, round((baseY - y) / (height * config.levelSpan), 3))
            Mode.HOLD -> {
                val from = config.speeds.indexOf(config.holdSpeed)
                val index = (from + (dx / config.holdStepDp).toInt()).coerceIn(0, config.speeds.lastIndex)
                if (config.speeds[index] != speed) {
                    speed = config.speeds[index]
                    out += GestureCommand.HoldSpeed(speed)
                }
            }
            else -> Unit
        }
    }

    /** One motion event carrying several fingers: all positions update before anything is judged. */
    fun moveAll(time: Long, positions: List<Triple<Int, Double, Double>>): List<GestureCommand> {
        if (mode != Mode.TWO && mode != Mode.PINCH) {
            return positions.flatMap { (id, x, y) -> move(time, id, x, y) }
        }
        return feed(time) { out ->
            for ((id, x, y) in positions) {
                fingers[id]?.let {
                    it.x = x
                    it.y = y
                }
            }
            pinchMove(out)
        }
    }

    fun up(time: Long, id: Int): List<GestureCommand> = feed(time) { out ->
        if (fingers.remove(id) == null) return@feed
        val was = mode
        when (was) {
            Mode.TWO -> {
                if (fingers.isEmpty()) {
                    if (time - two.t <= config.twoTapMs) out += GestureCommand.TwoFingerTap
                    mode = Mode.IDLE
                }
                return@feed
            }
            Mode.PINCH -> {
                out += GestureCommand.PinchEnd
                mode = if (fingers.isEmpty()) Mode.IDLE else Mode.DEAD
                return@feed
            }
            Mode.DEAD -> {
                if (fingers.isEmpty()) mode = Mode.IDLE
                return@feed
            }
            else -> Unit
        }
        mode = Mode.IDLE
        when (was) {
            Mode.SCRUB -> out += if (willCancel || scrubDelta == 0.0) {
                GestureCommand.ScrubCancel
            } else {
                GestureCommand.ScrubEnd(scrubDelta)
            }
            Mode.LEVEL -> out += GestureCommand.LevelEnd(level)
            Mode.HOLD -> out += GestureCommand.HoldEnd
            Mode.PRESS -> if (time - startTime <= config.tapMaxMs) tap(sideOf(startX), time, out)
            else -> Unit
        }
        willCancel = false
    }

    /** The system took the fingers away: undo, apply nothing. */
    fun cancel(time: Long): List<GestureCommand> = feed(time) { out ->
        abortOne(out)
        if (mode == Mode.PINCH) out += GestureCommand.PinchEnd
        fingers.clear()
        mode = Mode.IDLE
        pendingTap = null
        willCancel = false
    }

    /** Also ends a running series without waiting, e.g. when the screen gets locked. */
    fun reset(time: Long): List<GestureCommand> {
        val out = cancel(time).toMutableList()
        series?.let { out += GestureCommand.SeekSeriesEnd(it.total) }
        series = null
        return out
    }

    fun tick(time: Long): List<GestureCommand> {
        val out = mutableListOf<GestureCommand>()
        val tap = pendingTap
        if (tap != null && fingers.isEmpty() && time >= tap.at + config.doubleTapMs) {
            pendingTap = null
            out += GestureCommand.ToggleControls
        }
        val running = series
        if (running != null && fingers.isEmpty() && time >= running.at + config.seriesMs) {
            series = null
            out += GestureCommand.SeekSeriesEnd(running.total)
        }
        if (mode == Mode.PRESS && holdPossible() && time >= startTime + config.holdMs) {
            mode = Mode.HOLD
            pendingTap = null
            speed = config.holdSpeed
            out += GestureCommand.HoldStart(speed)
        }
        return out
    }

    /** When [tick] is due next, null if nothing is waiting. */
    fun deadline(): Long? {
        var next: Long? = null
        fun consider(time: Long) {
            next = min(next ?: time, time)
        }
        if (fingers.isEmpty()) {
            pendingTap?.let { consider(it.at + config.doubleTapMs) }
            series?.let { consider(it.at + config.seriesMs) }
        }
        if (mode == Mode.PRESS && holdPossible()) consider(startTime + config.holdMs)
        return next
    }

    private inline fun feed(time: Long, event: (MutableList<GestureCommand>) -> Unit): List<GestureCommand> {
        val out = tick(time).toMutableList()
        event(out)
        return out
    }

    private fun holdPossible() = !onEdge && !locked && canHold

    private fun sideOf(x: Double) = if (x < width / 2) Side.LEFT else Side.RIGHT

    private fun isEdge(x: Double, y: Double) =
        x < config.edgeLeft || x > width - config.edgeRight || y < config.edgeTop || y > height - config.edgeBottom

    /** A full width never covers more than half of a short video. */
    private fun scrubRange() = min(config.scrubSec, duration / 2)

    private fun recognise(x: Double, y: Double, ax: Double, ay: Double, out: MutableList<GestureCommand>) {
        val far = max(ax, ay)
        if (far < config.slop) return
        if (onEdge || locked) {
            mode = Mode.DEAD
            pendingTap = null
            return
        }
        if (far < config.axisRatio * min(ax, ay) && far < config.axisGiveUp) return
        pendingTap = null
        // Measure from where the gesture was recognised, so nothing jumps by the threshold.
        baseX = x
        baseY = y
        if (ax >= ay) {
            mode = Mode.SCRUB
            scrubDelta = 0.0
            out += GestureCommand.ScrubStart
        } else {
            mode = Mode.LEVEL
            level = if (sideOf(startX) == Side.LEFT) Level.BRIGHTNESS else Level.VOLUME
            out += GestureCommand.LevelStart(level)
        }
    }

    /** A second finger or the system interrupted a one-finger gesture: nothing is applied. */
    private fun abortOne(out: MutableList<GestureCommand>) {
        when (mode) {
            Mode.SCRUB -> out += GestureCommand.ScrubCancel
            Mode.LEVEL -> out += GestureCommand.LevelCancel(level)
            Mode.HOLD -> out += GestureCommand.HoldEnd
            else -> Unit
        }
    }

    private fun geometry(time: Long): Pair {
        val (a, b) = fingers.values.take(2)
        return Pair(time, hypot(a.x - b.x, a.y - b.y), (a.x + b.x) / 2, (a.y + b.y) / 2)
    }

    private fun pinchMove(out: MutableList<GestureCommand>) {
        if (fingers.size < 2) return
        val now = geometry(two.t)
        if (mode == Mode.TWO) {
            if (abs(now.distance - two.distance) < config.pinchSlop &&
                hypot(now.x - two.x, now.y - two.y) < config.pinchSlop
            ) {
                return
            }
            mode = Mode.PINCH
            two = now
            out += GestureCommand.PinchStart
            return
        }
        out += GestureCommand.PinchMove(
            round(now.distance / max(two.distance, 1.0), 3),
            round(now.x - two.x, 1),
            round(now.y - two.y, 1),
        )
    }

    private fun tap(side: Side, time: Long, out: MutableList<GestureCommand>) {
        if (locked) {
            out += GestureCommand.LockedTap
            return
        }
        val running = series
        if (running != null) {
            // One tap is enough now; the other half goes straight back.
            if (running.side == side) {
                running.total += config.step
            } else {
                running.side = side
                running.total = config.step
            }
            running.at = time
            out += GestureCommand.SeekBy(side, config.step, running.total)
            return
        }
        if (pendingTap?.side == side) {
            pendingTap = null
            series = Series(side, config.step, time)
            out += GestureCommand.SeekBy(side, config.step, config.step)
            return
        }
        pendingTap = PendingTap(side, time)
    }

    private fun round(value: Double, digits: Int): Double {
        var k = 1.0
        repeat(digits) { k *= 10 }
        val result = floor(value * k + 0.5) / k
        return if (result == 0.0) 0.0 else result
    }
}
