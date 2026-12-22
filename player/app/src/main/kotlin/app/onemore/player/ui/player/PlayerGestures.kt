package app.onemore.player.ui.player

import android.view.HapticFeedbackConstants
import app.onemore.player.R
import app.onemore.player.core.GestureCommand
import app.onemore.player.core.GestureMachine
import app.onemore.player.core.Level
import app.onemore.player.core.SeekAccumulator
import app.onemore.player.core.Side
import app.onemore.player.core.ZoomMode
import app.onemore.player.core.clampPosition
import app.onemore.player.core.formatDelta
import app.onemore.player.core.formatTime
import app.onemore.player.data.Settings
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.speedText
import kotlin.math.roundToInt

/** Carries out what the gesture machine decided: seeking, speed, levels, zoom. */
class PlayerGestures(private val screen: PlayerScreen, private val stage: Stage) : GestureLayer.Host {
    interface Stage {
        val playback: PlaybackController
        val settings: Settings
        var brightness: Float

        /** The brightness in effect now, 0..1, even while the window follows the system. */
        fun currentBrightness(): Float
        val isLocked: Boolean
        fun toggleControls()
        fun hideControlsForGesture()

        /** Frame at [positionMs] for the bubble; ignored when previews are unavailable. */
        fun preview(positionMs: Long)
    }

    private val playback get() = stage.playback
    private val context get() = screen.context
    private val series = SeekAccumulator()
    private var seriesSerial = -1
    private var scrubStartMs: Long? = null
    private var scrubTargetMs = 0L
    private var scrubCancelling = false
    private var levelBase = 0f

    override fun prepare(machine: GestureMachine) {
        val duration = playback.durationMs
        machine.duration = if (duration > 0) duration / 1000.0 else Double.POSITIVE_INFINITY
        machine.canHold = playback.isPlayRequested && playback.loaded
        machine.locked = stage.isLocked
    }

    override fun onCommand(command: GestureCommand) {
        val seekable = playback.loaded && playback.error == null
        when (command) {
            GestureCommand.ToggleControls -> stage.toggleControls()
            GestureCommand.LockedTap -> screen.lock.showButton()
            is GestureCommand.SeekBy -> if (seekable) seekStep(command)
            is GestureCommand.SeekSeriesEnd -> endSeries()
            is GestureCommand.HoldStart -> {
                haptic(HapticFeedbackConstants.LONG_PRESS)
                stage.hideControlsForGesture()
                hold(command.speed)
            }
            is GestureCommand.HoldSpeed -> {
                haptic(HapticFeedbackConstants.CLOCK_TICK)
                hold(command.speed)
            }
            GestureCommand.HoldEnd -> {
                playback.setHoldSpeed(null)
                screen.badge.hide()
            }
            GestureCommand.ScrubStart -> if (seekable) startScrub()
            is GestureCommand.ScrubMove -> scrub(command.delta, command.cancel)
            is GestureCommand.ScrubEnd -> endScrub(commit = true)
            GestureCommand.ScrubCancel -> endScrub(commit = false)
            is GestureCommand.LevelStart -> startLevel(command.which)
            is GestureCommand.LevelMove -> moveLevel(command.which, command.delta.toFloat())
            is GestureCommand.LevelEnd -> screen.level.hideSoon()
            is GestureCommand.LevelCancel -> {
                restoreLevel(command.which)
                screen.level.hideSoon()
            }
            GestureCommand.PinchStart -> {
                stage.hideControlsForGesture()
                screen.video.startPinch()
            }
            is GestureCommand.PinchMove -> {
                val density = context.resources.displayMetrics.density
                screen.video.pinch(
                    command.scale.toFloat(),
                    command.dx.toFloat() * density,
                    command.dy.toFloat() * density,
                )
                screen.badge.show(context.getString(R.string.percent, (screen.video.zoom.scale * 100).roundToInt()))
            }
            GestureCommand.PinchEnd -> {
                val mode = screen.video.endPinch()
                playback.rememberZoom(mode, screen.video.zoom.scale)
                showZoom(mode)
            }
            GestureCommand.TwoFingerTap -> replay()
        }
    }

    fun replay() {
        if (!playback.loaded || playback.error != null) return
        playback.replayLastLine()
        if (playback.isReplaying) {
            haptic(HapticFeedbackConstants.VIRTUAL_KEY)
            screen.badge.flash(context.getString(R.string.replaying))
        }
    }

    fun showZoom(mode: ZoomMode) {
        screen.badge.flash(
            when (mode) {
                ZoomMode.FIT -> context.getString(R.string.zoom_fit)
                ZoomMode.FILL -> context.getString(R.string.zoom_fill)
                ZoomMode.FREE, ZoomMode.CROP ->
                    context.getString(R.string.percent, (screen.video.zoom.scale * 100).roundToInt())
            },
        )
    }

    // region double tap

    private fun seekStep(command: GestureCommand.SeekBy) {
        // Something else moved the position since the last tap: count from where it is now.
        // The buttons in the middle would sit under the wave and its counter.
        stage.hideControlsForGesture()
        if (playback.seekSerial != seriesSerial) series.reset()
        val direction = if (command.side == Side.LEFT) -1 else 1
        val step = series.tap(direction, command.step * 1000L, playback.positionMs, playback.durationMs)
        playback.seekTo(step.targetMs, offerUndo = false)
        seriesSerial = playback.seekSerial
        val duration = playback.durationMs
        val label = when {
            direction < 0 && step.targetMs == 0L -> context.getString(R.string.seek_start)
            direction > 0 && duration > 0 && step.targetMs >= duration -> context.getString(R.string.seek_end)
            else -> context.getString(R.string.seek_label, if (direction < 0) "−" else "+", command.total)
        }
        val layer = screen.gestures
        screen.ripple.show(command.side, label, layer.lastDownX, layer.lastDownY)
        val said = if (direction < 0) R.plurals.seek_back_said else R.plurals.seek_forward_said
        screen.ripple.announceForAccessibility(context.resources.getQuantityString(said, command.total, command.total))
        haptic(HapticFeedbackConstants.VIRTUAL_KEY)
    }

    private fun endSeries() {
        screen.ripple.dismiss()
        val (from, to) = series.finish() ?: return
        if (playback.seekSerial == seriesSerial) playback.offerUndo(from, to)
    }

    /** TalkBack's seek actions: one step, without the series. */
    override fun onAccessibilitySeek(side: Side) {
        val step = stage.settings.seekStepSec
        playback.seekBy(if (side == Side.LEFT) -step * 1000L else step * 1000L)
    }

    override fun onAccessibilityTap() = stage.toggleControls()

    // endregion

    private fun hold(speed: Double) {
        playback.setHoldSpeed(speed.toFloat())
        screen.badge.show(context.speedText(speed.toFloat()))
    }

    // region horizontal swipe

    private fun startScrub() {
        stage.hideControlsForGesture()
        series.reset()
        scrubStartMs = playback.positionMs
        scrubTargetMs = playback.positionMs
        scrubCancelling = false
        playback.scrubStart()
    }

    private fun scrub(deltaSec: Double, cancel: Boolean) {
        val start = scrubStartMs ?: return
        if (cancel && !scrubCancelling) haptic(HapticFeedbackConstants.CLOCK_TICK)
        scrubCancelling = cancel
        scrubTargetMs = clampPosition(start + (deltaSec * 1000).toLong(), playback.durationMs)
        val text = if (cancel) {
            context.getString(R.string.seek_release_cancel)
        } else {
            playback.scrubTo(scrubTargetMs)
            stage.preview(scrubTargetMs)
            "${formatDelta(scrubTargetMs - start)} → ${formatTime(scrubTargetMs)}"
        }
        placeBubble(screen.gestures.width / 2f, screen.safe.top + context.dp(56))
        screen.bubble.show(text)
    }

    /** Centres the preview above [x]; [top] is its upper edge. */
    fun placeBubble(x: Float, top: Int) {
        val bubble = screen.bubble
        val width = if (bubble.width > 0) bubble.width else context.dp(168)
        bubble.translationX = (x - width / 2f).coerceIn(0f, maxOf(0f, (screen.width - width).toFloat()))
        bubble.translationY = top.toFloat()
    }

    /** A swipe begun on the previous video has nothing to say about the new one. */
    fun videoChanged() {
        if (scrubStartMs == null) return
        scrubStartMs = null
        screen.bubble.hide()
    }

    private fun endScrub(commit: Boolean) {
        val start = scrubStartMs ?: return
        scrubStartMs = null
        screen.bubble.hide()
        playback.scrubEnd(start, if (commit) scrubTargetMs else start)
    }

    // endregion

    // region brightness and volume

    private fun startLevel(which: Level) {
        stage.hideControlsForGesture()
        levelBase = if (which == Level.BRIGHTNESS) stage.currentBrightness() else playback.volumeLevel.level
        if (which == Level.BRIGHTNESS) originalBrightness = stage.brightness
        showLevel(which)
    }

    /** The window value, which may be "follow the system" rather than a number. */
    private var originalBrightness = -1f

    private fun moveLevel(which: Level, delta: Float) {
        if (which == Level.BRIGHTNESS) {
            stage.brightness = (levelBase + delta).coerceIn(0.01f, 1f)
        } else {
            // The full travel covers silence to 200 %.
            if (playback.setVolume(levelBase + delta * 2)) haptic(HapticFeedbackConstants.CLOCK_TICK)
        }
        showLevel(which)
    }

    private fun restoreLevel(which: Level) {
        if (which == Level.BRIGHTNESS) stage.brightness = originalBrightness else playback.setVolume(levelBase)
        showLevel(which)
    }

    private fun showLevel(which: Level) {
        if (which == Level.BRIGHTNESS) {
            screen.level.show(R.drawable.ic_brightness, (stage.currentBrightness() * 100).roundToInt(), 100)
        } else {
            screen.level.show(R.drawable.ic_volume, playback.volumeLevel.percent, 200)
        }
    }

    // endregion

    /** The system's touch feedback setting decides whether anything is felt. */
    private fun haptic(kind: Int) {
        screen.gestures.performHapticFeedback(kind)
    }
}
