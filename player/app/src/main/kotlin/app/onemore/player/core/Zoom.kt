package app.onemore.player.core

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** [CROP] leaves out burned-in bars; it is never stored as a folder's zoom. */
enum class ZoomMode { FIT, FILL, FREE, CROP }

/**
 * Picture scale relative to "fit inside the screen", plus the pan offset. Positions are in pixels
 * of the viewport.
 */
class Zoom {
    var mode = ZoomMode.FIT
        private set
    var scale = 1f
        private set
    var panX = 0f
        private set
    var panY = 0f
        private set

    private var viewW = 0f
    private var viewH = 0f
    private var fitW = 0f
    private var fitH = 0f

    val fitWidth: Float get() = fitW
    val fitHeight: Float get() = fitH

    /** Scale at which the picture covers the whole viewport. */
    val fillScale: Float
        get() = if (fitW > 0 && fitH > 0) max(viewW / fitW, viewH / fitH) else 1f

    private val maxScale: Float get() = max(MAX_SCALE, fillScale)

    /** [aspect] is the displayed width divided by height, 0 while unknown. */
    fun setGeometry(viewWidth: Float, viewHeight: Float, aspect: Float) {
        viewW = viewWidth
        viewH = viewHeight
        if (viewW <= 0 || viewH <= 0) return
        val ratio = if (aspect > 0f) aspect else viewW / viewH
        if (viewW / viewH > ratio) {
            fitH = viewH
            fitW = viewH * ratio
        } else {
            fitW = viewW
            fitH = viewW / ratio
        }
        scale = when (mode) {
            ZoomMode.FIT -> 1f
            ZoomMode.FILL -> fillScale
            ZoomMode.FREE -> scale.coerceIn(1f, maxScale)
            ZoomMode.CROP -> cropScale(bars)
        }
        clampPan()
    }

    private var bars = Bars(0f, 0f)

    /** The scale at which the picture inside [bars] fits the viewport: nothing of it is lost. */
    fun cropScale(bars: Bars): Float {
        val width = fitW * (1 - 2 * bars.side)
        val height = fitH * (1 - 2 * bars.top)
        if (width <= 0 || height <= 0) return 1f
        return min(viewW / width, viewH / height).coerceIn(1f, maxScale)
    }

    fun removeBars(value: Bars) {
        bars = value
        mode = ZoomMode.CROP
        scale = cropScale(value)
        panX = 0f
        panY = 0f
        clampPan()
    }

    private var pinchScale = 1f
    private var pinchPanX = 0f
    private var pinchPanY = 0f

    fun startPinch() {
        pinchScale = scale
        pinchPanX = panX
        pinchPanY = panY
    }

    /** [factor] and the offsets are relative to [startPinch]. */
    fun pinch(factor: Float, dx: Float, dy: Float) {
        scale = (pinchScale * factor).coerceIn(1f, maxScale)
        mode = ZoomMode.FREE
        panX = pinchPanX + dx
        panY = pinchPanY + dy
        clampPan()
    }

    /** Snaps to fit or fill when the fingers ended up close to either. */
    fun endPinch(): ZoomMode {
        when {
            scale <= 1f + SNAP -> setMode(ZoomMode.FIT)
            abs(scale - fillScale) <= fillScale * SNAP -> setMode(ZoomMode.FILL)
        }
        return mode
    }

    fun setMode(value: ZoomMode) {
        mode = value
        when (value) {
            ZoomMode.FIT -> {
                scale = 1f
                panX = 0f
                panY = 0f
            }
            ZoomMode.FILL -> {
                scale = fillScale
                panX = 0f
                panY = 0f
            }
            ZoomMode.FREE, ZoomMode.CROP -> Unit
        }
        clampPan()
    }

    /** A remembered zoom; applied again once the geometry is known. */
    fun restore(mode: ZoomMode, scale: Float) {
        this.mode = mode
        this.scale = if (mode == ZoomMode.FREE) scale.coerceIn(1f, MAX_SCALE) else 1f
        panX = 0f
        panY = 0f
        if (viewW > 0 && viewH > 0 && mode == ZoomMode.FILL) this.scale = fillScale
    }

    /** The zoom button: fit ↔ fill; a free scale goes back to fit. */
    fun toggle(): ZoomMode {
        setMode(if (mode == ZoomMode.FIT) ZoomMode.FILL else ZoomMode.FIT)
        return mode
    }

    private fun clampPan() {
        val limitX = max(0f, (fitW * scale - viewW) / 2)
        val limitY = max(0f, (fitH * scale - viewH) / 2)
        panX = min(limitX, max(-limitX, panX))
        panY = min(limitY, max(-limitY, panY))
    }

    private companion object {
        const val MAX_SCALE = 4f
        const val SNAP = 0.08f
    }
}
