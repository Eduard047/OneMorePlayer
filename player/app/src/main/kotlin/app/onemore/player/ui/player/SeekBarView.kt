package app.onemore.player.ui.player

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Bundle
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.SeekBar
import app.onemore.player.R
import app.onemore.player.core.FineScrubber
import app.onemore.player.core.formatTime
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.dp

/** The timeline: played part, bookmarks, the A–B range and fine scrubbing. */
class SeekBarView(context: Context) : View(context) {
    interface Listener {
        fun onScrubStart()

        /** [x] is the finger position within the bar; [rate] is 1, ½ or ¼. */
        fun onScrub(positionMs: Long, x: Float, rate: Float)

        /** [commit] is false when the system took the finger away. */
        fun onScrubEnd(positionMs: Long, commit: Boolean)
        fun onStep(direction: Int)
    }

    var listener: Listener? = null
    private val scrubber = FineScrubber(dp(60).toFloat(), dp(140).toFloat())
    private val track = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x55FFFFFF }
    private val played = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = context.accent }
    private val range = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x99FFFFFF.toInt() }
    private val marks = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }

    private var position = 0L
    private var duration = 0L
    var bookmarks: List<Long> = emptyList()
        private set
    private var abStart: Long? = null
    private var abEnd: Long? = null

    var isScrubbing = false
        private set

    private val inset get() = dp(10).toFloat()

    init {
        contentDescription = context.getString(R.string.seek_bar)
        isFocusable = true
    }

    fun update(positionMs: Long, durationMs: Long) {
        duration = durationMs
        if (!isScrubbing) position = positionMs
        invalidate()
    }

    fun setMarks(bookmarks: List<Long>, abStart: Long?, abEnd: Long?) {
        this.bookmarks = bookmarks
        this.abStart = abStart
        this.abEnd = abEnd
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), dp(48))
    }

    private fun xOf(timeMs: Long): Float {
        val fraction = if (duration > 0) (timeMs.toFloat() / duration).coerceIn(0f, 1f) else 0f
        return inset + fraction * (width - 2 * inset)
    }

    override fun onDraw(canvas: Canvas) {
        val middle = height / 2f
        val half = dp(if (isScrubbing) 3 else 2).toFloat()
        canvas.drawRoundRect(inset, middle - half, width - inset, middle + half, half, half, track)
        val a = abStart
        val b = abEnd
        if (a != null) {
            val end = if (b != null) xOf(b) else xOf(a) + dp(3)
            canvas.drawRect(xOf(a), middle - dp(7), end, middle - dp(4), range)
        }
        canvas.drawRoundRect(inset, middle - half, xOf(position), middle + half, half, half, played)
        for (mark in bookmarks) {
            val x = xOf(mark)
            canvas.drawRect(x - dp(1), middle - dp(6), x + dp(1), middle + dp(6), marks)
        }
        canvas.drawCircle(xOf(position), middle, dp(if (isScrubbing) 10 else 7).toFloat(), played)
    }

    @Suppress("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (duration <= 0) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                parent?.requestDisallowInterceptTouchEvent(true)
                isScrubbing = true
                position = scrubber.start(event.x, inset, width - 2 * inset, duration)
                listener?.onScrubStart()
                listener?.onScrub(position, event.x, 1f)
            }
            MotionEvent.ACTION_MOVE -> if (isScrubbing) {
                position = scrubber.move(event.x, -event.y)
                listener?.onScrub(position, event.x, scrubber.rate)
            }
            MotionEvent.ACTION_UP -> finish(true)
            MotionEvent.ACTION_CANCEL -> finish(false)
        }
        invalidate()
        return true
    }

    /** Gives up a drag, e.g. when the app goes to the background. */
    fun cancel() = finish(commit = false)

    private fun finish(commit: Boolean) {
        if (!isScrubbing) return
        isScrubbing = false
        listener?.onScrubEnd(position, commit)
    }

    override fun onDetachedFromWindow() {
        finish(false)
        super.onDetachedFromWindow()
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = SeekBar::class.java.name
        info.text = "${formatTime(position)} / ${formatTime(duration)}"
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        when (action) {
            AccessibilityNodeInfo.ACTION_SCROLL_FORWARD -> listener?.onStep(1)
            AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD -> listener?.onStep(-1)
            else -> return super.performAccessibilityAction(action, arguments)
        }
        return true
    }
}
