package app.onemore.player.ui.player

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import app.onemore.player.R
import app.onemore.player.core.formatTime
import app.onemore.player.ui.common.ButtonRow
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.NoticeLine
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.pillButton
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.singleLine

/** A small dark pill near the top: hold speed, zoom mode, replay. */
class Badge(context: Context) : LinearLayout(context) {
    private val text = context.label("", 15f).bold()
    val label: CharSequence get() = text.text

    init {
        gravity = Gravity.CENTER
        background = rounded(0xB3000000.toInt(), dp(20))
        setPadding(dp(18), dp(8), dp(18), dp(8))
        addView(text)
        visibility = GONE
    }

    fun show(value: CharSequence) {
        removeCallbacks(hide)
        text.text = value
        visibility = VISIBLE
    }

    fun flash(value: CharSequence) {
        show(value)
        postDelayed(hide, 800)
    }

    private val hide = Runnable { visibility = GONE }

    fun hide() {
        removeCallbacks(hide)
        visibility = GONE
    }
}

/** Brightness or volume while swiping. */
class LevelIndicator(context: Context) : LinearLayout(context) {
    private val icon = ImageView(context)
    private val bar = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)
    private val value = context.label("", 14f).bold()
    private val hide = Runnable { visibility = GONE }

    init {
        gravity = Gravity.CENTER_VERTICAL
        background = rounded(0xB3000000.toInt(), dp(22))
        setPadding(dp(16), dp(10), dp(16), dp(10))
        icon.imageTintList = ColorStateList.valueOf(Color.WHITE)
        addView(icon, linear(dp(24), dp(24)))
        bar.progressTintList = ColorStateList.valueOf(context.accent)
        addView(bar, linear(dp(140), WRAP).margins(left = dp(12), right = dp(12)))
        value.minWidth = dp(44)
        value.gravity = Gravity.END
        addView(value)
        visibility = GONE
    }

    /** [percent] of [max]; values above 100 are software amplification. */
    fun show(iconRes: Int, percent: Int, max: Int) {
        removeCallbacks(hide)
        icon.setImageResource(iconRes)
        bar.max = max
        bar.progress = percent
        value.text = context.getString(R.string.percent, percent)
        visibility = VISIBLE
    }

    fun hideSoon() {
        removeCallbacks(hide)
        postDelayed(hide, 500)
    }
}

/** Frame and time above the finger while seeking. */
class PreviewBubble(context: Context) : LinearLayout(context) {
    private val image = ImageView(context)
    val caption = context.label("", 15f).bold()

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        background = rounded(0xE6000000.toInt(), dp(12))
        setPadding(dp(4), dp(4), dp(4), dp(6))
        image.scaleType = ImageView.ScaleType.FIT_CENTER
        image.visibility = GONE
        addView(image, linear(dp(160), dp(90)))
        caption.gravity = Gravity.CENTER
        addView(caption, linear(WRAP, WRAP).margins(top = dp(4)))
        visibility = GONE
    }

    fun show(text: CharSequence) {
        caption.text = text
        visibility = VISIBLE
    }

    /** The thumbnail is only there when the video itself cannot follow the finger. */
    fun setFrame(bitmap: Bitmap?) {
        image.setImageBitmap(bitmap)
        image.visibility = if (bitmap == null) GONE else VISIBLE
    }

    fun hide() {
        visibility = GONE
        image.setImageDrawable(null)
    }
}

/** "One more?" at the end of a video. */
class NextUpCard(context: Context, onWatch: () -> Unit, onCancel: () -> Unit) : LinearLayout(context) {
    private val name = context.label("", 16f).singleLine()
    private val countdown = context.label("", 13f, context.getColor(R.color.text_secondary))

    init {
        orientation = VERTICAL
        background = rounded(0xF2141414.toInt(), dp(20))
        setPadding(dp(20), dp(16), dp(20), dp(16))
        isClickable = true
        addView(context.label(context.getString(R.string.next_title), 20f, context.accent).bold())
        addView(name, linear(dp(260), WRAP).margins(top = dp(6)))
        addView(countdown, linear().margins(top = dp(2)))
        val buttons = ButtonRow(context, gapDp = 10)
        buttons.addView(context.pillButton(context.getString(R.string.watch_now), true) { onWatch() })
        buttons.addView(context.pillButton(context.getString(R.string.cancel), false) { onCancel() })
        addView(buttons, linear().margins(top = dp(12)))
        visibility = GONE
    }

    /** Without [seconds] the next video waits to be asked for. */
    fun show(title: String, seconds: Int?) {
        name.text = title
        countdown.visibility = if (seconds == null) GONE else VISIBLE
        if (seconds != null) countdown.text = context.getString(R.string.next_in, seconds)
        visibility = VISIBLE
    }
}

/** A blocking message with up to three ways out. */
class ErrorCard(context: Context) : LinearLayout(context) {
    private val message = context.label("", 15f)
    private val buttons = ButtonRow(context, gapDp = 8)

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        background = rounded(0xF2141414.toInt(), dp(20))
        setPadding(dp(24), dp(20), dp(24), dp(20))
        isClickable = true
        val title = context.label(context.getString(R.string.error_title), 18f).bold()
        title.gravity = Gravity.CENTER
        // Its own width: stretched to the card after measuring, a second line would be cut off.
        addView(title, linear())
        message.gravity = Gravity.CENTER
        message.maxWidth = dp(320)
        addView(message, linear().margins(top = dp(10)))
        addView(buttons, linear().margins(top = dp(16)))
        visibility = GONE
    }

    /** The first action is highlighted. */
    fun show(text: CharSequence, actions: List<Pair<CharSequence, () -> Unit>>) {
        message.text = text
        buttons.removeAllViews()
        actions.forEachIndexed { index, (label, action) ->
            buttons.addView(context.pillButton(label, index == 0) { action() })
        }
        visibility = VISIBLE
    }
}

/** Shown while the sleep timer fades out. */
class SleepPrompt(context: Context) : LinearLayout(context) {
    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        background = rounded(0xE6141414.toInt(), dp(20))
        setPadding(dp(28), dp(20), dp(28), dp(20))
        addView(context.label(context.getString(R.string.sleep_prompt_title), 24f, context.accent).bold())
        val text = context.label(context.getString(R.string.sleep_prompt_text), 15f)
        text.gravity = Gravity.CENTER
        text.maxWidth = dp(280)
        addView(text, linear().margins(top = dp(8)))
        visibility = GONE
    }
}

/** While locked, the only thing on screen is a button that must be held. */
class LockOverlay(context: Context, private val onUnlock: () -> Unit) : FrameLayout(context) {
    private val button = context.row(gravity = Gravity.CENTER)
    private val hint = context.label(context.getString(R.string.unlock_hold), 13f)
    private val box: LinearLayout
    private val stack: LinearLayout
    private val progress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)
    private val hide = Runnable { showBox(false) }
    private val unlock = Runnable { onUnlock() }

    /** Where playback is, to be seen but not touched. */
    private val time = context.label("", 12f)
    private val bar = TimeLine(context)
    private val timeline = context.column(time, bar)

    /** Called as the button appears, so that the time shown is current. */
    var onReveal: () -> Unit = {}

    init {
        val icon = ImageView(context)
        icon.setImageResource(R.drawable.ic_unlock)
        icon.imageTintList = ColorStateList.valueOf(Color.WHITE)
        button.addView(icon, linear(dp(28), dp(28)))
        button.background = ripple(rounded(BACKING, dp(36)), dp(36))
        button.contentDescription = context.getString(R.string.unlock)
        button.isClickable = true
        button.isFocusable = true
        progress.max = 100
        progress.progressTintList = ColorStateList.valueOf(context.accent)
        hint.gravity = Gravity.CENTER
        // Bright video would swallow thin white text.
        hint.background = rounded(BACKING, dp(12))
        hint.setPadding(dp(12), dp(6), dp(12), dp(6))
        box = context.column(button, progress, hint)
        box.gravity = Gravity.CENTER_HORIZONTAL
        button.layoutParams = linear(dp(72), dp(72))
        progress.layoutParams = linear(dp(72), WRAP).margins(top = dp(4))
        hint.layoutParams = linear(WRAP, WRAP).margins(top = dp(4))
        time.gravity = Gravity.CENTER
        time.setShadowLayer(dp(3).toFloat(), 0f, 0f, Color.BLACK)
        time.layoutParams = linear(MATCH, WRAP)
        bar.layoutParams = linear(MATCH, dp(2)).margins(top = dp(4))
        timeline.background = rounded(BACKING, dp(12))
        timeline.setPadding(dp(12), dp(6), dp(12), dp(8))
        // One column, so that a large font cannot push the time under the button's hint.
        stack = context.column(box, timeline)
        stack.gravity = Gravity.CENTER_HORIZONTAL
        box.layoutParams = linear(WRAP, WRAP)
        timeline.layoutParams = linear(MATCH, WRAP).margins(left = dp(24), top = dp(8), right = dp(24))
        addView(stack, frame(MATCH, WRAP, Gravity.BOTTOM).margins(bottom = dp(8)))
        showBox(false)
        button.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    removeCallbacks(hide)
                    button.isPressed = true
                    progress.animate().cancel()
                    android.animation.ObjectAnimator.ofInt(progress, "progress", 0, 100)
                        .setDuration(HOLD_MS).also { progress.tag = it }.start()
                    postDelayed(unlock, HOLD_MS)
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> release()
            }
            true
        }
        // Screen readers cannot hold a button; a double tap on it unlocks.
        button.accessibilityDelegate = object : AccessibilityDelegate() {
            override fun performAccessibilityAction(host: View, action: Int, args: android.os.Bundle?): Boolean {
                if (action == android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK) {
                    onUnlock()
                    return true
                }
                return super.performAccessibilityAction(host, action, args)
            }
        }
        visibility = GONE
    }

    private fun showBox(on: Boolean) {
        box.visibility = if (on) VISIBLE else INVISIBLE
        timeline.visibility = box.visibility
    }

    fun renderTime(positionMs: Long, durationMs: Long) {
        val total = if (durationMs > 0) formatTime(durationMs) else "--:--"
        time.text = context.getString(R.string.time_of, formatTime(positionMs), total)
        bar.fraction = if (durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
    }

    private fun release() {
        button.isPressed = false
        removeCallbacks(unlock)
        (progress.tag as? android.animation.ObjectAnimator)?.cancel()
        progress.progress = 0
        postDelayed(hide, 3000)
    }

    fun showButton() {
        onReveal()
        showBox(true)
        removeCallbacks(hide)
        postDelayed(hide, 3000)
    }

    fun setBottomInset(inset: Int) {
        (stack.layoutParams as LayoutParams).bottomMargin = inset + dp(8)
        stack.requestLayout()
    }

    fun reset() {
        removeCallbacks(hide)
        removeCallbacks(unlock)
        (progress.tag as? android.animation.ObjectAnimator)?.cancel()
        progress.progress = 0
        showBox(false)
    }

    private companion object {
        const val HOLD_MS = 800L
        const val BACKING = 0xCC222222.toInt()
    }
}

/** A thin line filled up to [fraction]. */
private class TimeLine(context: Context) : View(context) {
    private val paint = Paint()
    var fraction = 0f
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    override fun onDraw(canvas: Canvas) {
        paint.color = 0x66FFFFFF
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), paint)
        paint.color = context.accent
        canvas.drawRect(0f, 0f, width * fraction, height.toFloat(), paint)
    }
}

/** Frame by frame stepping, without a menu in the way of the picture. */
class FrameStepBar(context: Context, onStep: (Int) -> Unit, onClose: () -> Unit) : LinearLayout(context) {
    init {
        gravity = Gravity.CENTER_VERTICAL
        background = rounded(0xE6222222.toInt(), dp(28))
        setPadding(dp(4), dp(4), dp(4), dp(4))
        isClickable = true
        addView(context.iconButton(R.drawable.ic_frame_prev, R.string.frame_back) { onStep(-1) })
        addView(context.iconButton(R.drawable.ic_frame_next, R.string.frame_forward) { onStep(1) })
        addView(context.iconButton(R.drawable.ic_close, R.string.close) { onClose() })
        visibility = GONE
    }
}

/** A line across the top: something about this file does not work, but it still plays. */
class WarningBanner(context: Context, onNext: () -> Unit, onClose: () -> Unit) : LinearLayout(context) {
    private val text = context.label("", 14f)
    private val next = context.label(context.getString(R.string.next_video), 14f, context.accent).bold()

    init {
        background = rounded(0xF2222222.toInt(), dp(24))
        setPadding(dp(16), 0, dp(4), 0)
        isClickable = true
        text.maxWidth = dp(220)
        text.setPadding(0, dp(8), 0, dp(8))
        next.gravity = Gravity.CENTER
        next.minHeight = dp(48)
        next.setPadding(dp(12), 0, dp(8), 0)
        next.background = ripple(null, dp(24))
        next.isClickable = true
        next.setOnClickListener { onNext() }
        val close = context.iconButton(R.drawable.ic_close, R.string.close) { onClose() }
        addView(NoticeLine(context, text, next, close))
        visibility = GONE
    }

    fun show(message: CharSequence, hasNext: Boolean) {
        text.text = message
        next.visibility = if (hasNext) VISIBLE else GONE
        visibility = VISIBLE
    }
}

/** A strip of frames from the minutes before the last stop. */
class RecapStrip(context: Context, private val onPick: (Long) -> Unit, private val onClose: () -> Unit) :
    LinearLayout(context) {
    private val frames = context.row()

    init {
        orientation = VERTICAL
        background = rounded(0xF2141414.toInt(), dp(16))
        setPadding(dp(8), dp(4), dp(8), dp(8))
        isClickable = true
        val title = context.label(context.getString(R.string.recap_title), 15f).bold()
        val close = context.label(context.getString(R.string.recap_dismiss), 14f, context.accent).bold()
        close.gravity = Gravity.CENTER
        close.minHeight = dp(48)
        close.setPadding(dp(12), 0, dp(12), 0)
        close.background = ripple(null, dp(24))
        close.isClickable = true
        close.setOnClickListener { onClose() }
        val header = context.row(title, close)
        title.layoutParams = linear(0, WRAP, 1f).margins(left = dp(8))
        addView(header, linear(MATCH, WRAP))
        addView(frames, linear(MATCH, WRAP))
        visibility = GONE
    }

    /** [load] delivers each frame when it is ready. */
    fun show(times: List<Long>, label: (Long) -> String, description: (Long) -> String, load: (Long, (Bitmap) -> Unit) -> Unit) {
        frames.removeAllViews()
        val columns = if (resources.configuration.screenWidthDp >= 600) times.size else 3
        frames.orientation = VERTICAL
        times.chunked(columns).forEach { chunk ->
            val line = context.row()
            for (time in chunk) {
                val image = ImageView(context)
                image.scaleType = ImageView.ScaleType.CENTER_CROP
                image.setBackgroundColor(context.getColor(R.color.surface_high))
                val cell = FrameLayout(context)
                cell.addView(image, frame(MATCH, MATCH))
                val caption = context.label(label(time), 12f)
                caption.setShadowLayer(dp(3).toFloat(), 0f, 0f, Color.BLACK)
                cell.addView(caption, frame(WRAP, WRAP, Gravity.BOTTOM or Gravity.END).margins(right = dp(4), bottom = dp(2)))
                cell.contentDescription = description(time)
                cell.isClickable = true
                cell.isFocusable = true
                cell.foreground = ripple(null, 0)
                cell.setOnClickListener { onPick(time) }
                line.addView(cell, linear(0, dp(58), 1f).margins(left = dp(2), right = dp(2), top = dp(4)))
                load(time) { image.setImageBitmap(it) }
            }
            frames.addView(line, linear(MATCH, WRAP))
        }
        visibility = VISIBLE
    }

    fun hide() {
        visibility = GONE
        frames.removeAllViews()
    }
}
