package app.onemore.player.ui.player

import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout
import app.onemore.player.core.Bars
import app.onemore.player.core.Zoom
import app.onemore.player.core.ZoomMode
import kotlin.math.roundToInt

/**
 * The surface, sized to fit the screen and then scaled and moved for zooming. SurfaceView follows
 * view transforms since Android 7, so no relayout is needed while pinching.
 */
class VideoLayout(context: Context) : FrameLayout(context) {
    val surface = SurfaceView(context)
    val zoom = Zoom()

    var aspect = 0f
        set(value) {
            if (field == value) return
            field = value
            requestLayout()
        }

    /** In the picture-in-picture window the whole frame is always visible. */
    var plain = false
        set(value) {
            field = value
            apply()
        }

    init {
        setBackgroundColor(Color.BLACK)
        addView(surface)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val height = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(width, height)
        zoom.setGeometry(width.toFloat(), height.toFloat(), aspect)
        surface.measure(
            MeasureSpec.makeMeasureSpec(zoom.fitWidth.roundToInt(), MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(zoom.fitHeight.roundToInt(), MeasureSpec.EXACTLY),
        )
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val w = surface.measuredWidth
        val h = surface.measuredHeight
        val x = (right - left - w) / 2
        val y = (bottom - top - h) / 2
        surface.layout(x, y, x + w, y + h)
        apply()
    }

    private fun apply() {
        surface.scaleX = if (plain) 1f else zoom.scale
        surface.scaleY = if (plain) 1f else zoom.scale
        surface.translationX = if (plain) 0f else zoom.panX
        surface.translationY = if (plain) 0f else zoom.panY
    }

    /** The zoom remembered for the folder. */
    fun restore(mode: ZoomMode, scale: Float) {
        zoom.restore(mode, scale)
        requestLayout()
        apply()
    }

    fun removeBars(bars: Bars) {
        zoom.removeBars(bars)
        requestLayout()
        apply()
    }

    fun startPinch() = zoom.startPinch()

    fun pinch(factor: Float, dx: Float, dy: Float) {
        zoom.pinch(factor, dx, dy)
        apply()
    }

    fun endPinch(): ZoomMode = zoom.endPinch().also { apply() }

    fun toggleZoom(): ZoomMode = zoom.toggle().also { apply() }

    /** Where the unzoomed picture is, for subtitles and the PiP transition. */
    fun pictureRect(): Rect = Rect(surface.left, surface.top, surface.right, surface.bottom)

    fun globalPictureRect(): Rect? {
        val rect = Rect()
        return if ((surface as View).getGlobalVisibleRect(rect)) rect else null
    }
}
