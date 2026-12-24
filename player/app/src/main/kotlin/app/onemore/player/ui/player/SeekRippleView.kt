package app.onemore.player.ui.player

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.Typeface
import android.view.View
import android.view.animation.LinearInterpolator
import app.onemore.player.core.Side
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.isTablet
import kotlin.math.max
import kotlin.math.min

/** The YouTube-like feedback of a double tap: half circle, ripple, running arrows and counter. */
class SeekRippleView(context: Context) : View(context) {
    private val shade = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x26FFFFFF }
    private val wave = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val arrow = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val tablet = context.isTablet

    /** Where the picture is; a tablet keeps the shade off the black bars. */
    var picture: Rect? = null

    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        textSize = dp(if (tablet) 28 else 16).toFloat()
        setShadowLayer(dp(6).toFloat(), 0f, dp(1).toFloat(), SHADOW)
    }
    private val area = Path()
    private val triangle = Path()

    var side = Side.RIGHT
        private set
    var labelText = ""
        private set
    private var tapX = 0f
    private var tapY = 0f
    private var waveProgress = 1f
    private var arrowPhase = 0f

    private val waveAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 450
        addUpdateListener {
            waveProgress = it.animatedValue as Float
            invalidate()
        }
    }
    private val arrowAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 750
        interpolator = LinearInterpolator()
        repeatCount = ValueAnimator.INFINITE
        addUpdateListener {
            arrowPhase = it.animatedValue as Float
            invalidate()
        }
    }
    private val hideLater = Runnable { dismiss() }

    init {
        visibility = GONE
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** [x] and [y] place the ripple; a new side restarts the arrows. */
    fun show(side: Side, label: String, x: Float, y: Float) {
        val changed = this.side != side || visibility != VISIBLE
        this.side = side
        labelText = label
        tapX = x
        tapY = y
        removeCallbacks(hideLater)
        animate().cancel()
        alpha = 1f
        visibility = VISIBLE
        buildArea()
        waveAnimator.cancel()
        waveAnimator.start()
        if (changed || !arrowAnimator.isStarted) {
            arrowAnimator.cancel()
            arrowAnimator.start()
        }
        // The series normally ends the effect; this is only a safety net.
        postDelayed(hideLater, 1500)
        invalidate()
    }

    fun dismiss() {
        removeCallbacks(hideLater)
        if (visibility != VISIBLE) return
        animate().alpha(0f).setDuration(200).withEndAction {
            visibility = GONE
            arrowAnimator.cancel()
        }.start()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = buildArea()

    /** A half plane bounded by an arc that bulges towards the middle of the screen. */
    private fun buildArea() {
        area.reset()
        val w = width.toFloat()
        val h = height.toFloat()
        val edge = w * 0.3f
        val tip = w * 0.43f
        if (side == Side.LEFT) {
            area.moveTo(0f, 0f)
            area.lineTo(edge, 0f)
            area.quadTo(2 * tip - edge, h / 2, edge, h)
            area.lineTo(0f, h)
        } else {
            area.moveTo(w, 0f)
            area.lineTo(w - edge, 0f)
            area.quadTo(w - (2 * tip - edge), h / 2, w - edge, h)
            area.lineTo(w, h)
        }
        area.close()
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        if (tablet) picture?.takeUnless { it.isEmpty }?.let { canvas.clipRect(it) }
        canvas.clipPath(area)
        canvas.drawPath(area, shade)
        if (waveProgress < 1f) {
            wave.alpha = ((1 - waveProgress) * 60).toInt()
            canvas.drawCircle(tapX, tapY, max(width, height) * 0.6f * waveProgress + dp(24), wave)
        }
        canvas.restore()

        val centre = if (side == Side.LEFT) width * 0.18f else width * 0.82f
        val middle = height / 2f
        val size = min(dp(if (tablet) 24 else 14).toFloat(), width * 0.03f)
        val direction = if (side == Side.LEFT) -1 else 1
        for (i in 0..2) {
            // Each arrow lights up a third of a cycle after the one before it, outwards.
            val local = (arrowPhase - i * 0.2f + 1f) % 1f
            arrow.alpha = (150 + 105 * (1f - min(1f, local * 2.2f))).toInt()
            // A shadow stronger than the arrow itself would show through it as dirt.
            arrow.setShadowLayer(dp(4).toFloat(), 0f, 0f, (arrow.alpha / 3) shl 24)
            val x = centre + direction * (i - 1) * size * 1.25f
            triangle.reset()
            triangle.moveTo(x - direction * size / 2, middle - size * 0.7f)
            triangle.lineTo(x + direction * size / 2, middle)
            triangle.lineTo(x - direction * size / 2, middle + size * 0.7f)
            triangle.close()
            canvas.drawPath(triangle, arrow)
        }
        canvas.drawText(labelText, centre, middle + size + dp(if (tablet) 40 else 26), text)
    }

    override fun onDetachedFromWindow() {
        waveAnimator.cancel()
        arrowAnimator.cancel()
        super.onDetachedFromWindow()
    }

    private companion object {
        const val SHADOW = 0xE6000000.toInt()
    }
}
