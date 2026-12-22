package app.onemore.player.ui.common

import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min

private val ANY = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
private fun atMost(size: Int) = View.MeasureSpec.makeMeasureSpec(max(0, size), View.MeasureSpec.AT_MOST)
private fun exactly(size: Int) = View.MeasureSpec.makeMeasureSpec(max(0, size), View.MeasureSpec.EXACTLY)

/**
 * A message with an action and a cross. They share one line while the message keeps a readable
 * width; otherwise the action moves below it. The action and the cross are never squeezed.
 */
class NoticeLine(
    context: Context,
    private val message: TextView?,
    private val action: View?,
    private val close: View?,
) : ViewGroup(context) {
    private var wrapped = false

    init {
        listOfNotNull(message, action, close).forEach { addView(it) }
    }

    private val View?.shownWidth: Int get() = if (this == null || visibility == GONE) 0 else measuredWidth
    private val View?.shownHeight: Int get() = if (this == null || visibility == GONE) 0 else measuredHeight

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val limit = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) {
            Int.MAX_VALUE / 2
        } else {
            MeasureSpec.getSize(widthMeasureSpec)
        }
        val inner = limit - paddingLeft - paddingRight
        close?.measure(exactly(dp(48)), exactly(dp(48)))
        action?.measure(atMost(inner - close.shownWidth), ANY)
        val beside = inner - action.shownWidth - close.shownWidth
        message?.measure(ANY, ANY)
        wrapped = message != null && action != null && action.visibility != GONE &&
            beside < min(message.measuredWidth, dp(MIN_TEXT_DP))
        message?.measure(atMost(if (wrapped) inner - close.shownWidth else beside), ANY)

        val first = max(message.shownHeight, close.shownHeight)
        val width: Int
        val height: Int
        if (wrapped) {
            width = max(message.shownWidth + close.shownWidth, action.shownWidth)
            height = first + action.shownHeight
        } else {
            width = message.shownWidth + action.shownWidth + close.shownWidth
            height = max(first, action.shownHeight)
        }
        setMeasuredDimension(
            resolveSize(width + paddingLeft + paddingRight, widthMeasureSpec),
            resolveSize(max(height + paddingTop + paddingBottom, suggestedMinimumHeight), heightMeasureSpec),
        )
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val inner = measuredHeight - paddingTop - paddingBottom
        val first = if (wrapped) max(message.shownHeight, close.shownHeight) else inner
        fun put(view: View?, x: Int, top: Int, height: Int) {
            if (view == null || view.visibility == GONE) return
            val y = top + (height - view.measuredHeight) / 2
            view.layout(x, y, x + view.measuredWidth, y + view.measuredHeight)
        }
        put(message, paddingLeft, paddingTop, first)
        if (wrapped) {
            val end = measuredWidth - paddingRight
            put(close, end - close.shownWidth, paddingTop, first)
            put(action, end - action.shownWidth, paddingTop + first, action.shownHeight)
        } else {
            put(action, paddingLeft + message.shownWidth, paddingTop, inner)
            put(close, paddingLeft + message.shownWidth + action.shownWidth, paddingTop, inner)
        }
    }

    private companion object {
        const val MIN_TEXT_DP = 120
    }
}

/** Buttons side by side; one under another, all equally wide, where a row would squeeze them. */
class ButtonRow(context: Context, private val gapDp: Int) : ViewGroup(context) {
    private var stacked = false

    private fun shown(): List<View> = (0 until childCount).map { getChildAt(it) }.filter { it.visibility != GONE }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val limit = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) {
            Int.MAX_VALUE / 2
        } else {
            MeasureSpec.getSize(widthMeasureSpec)
        }
        val buttons = shown()
        if (buttons.isEmpty()) return setMeasuredDimension(0, 0)
        buttons.forEach { it.measure(ANY, ANY) }
        val gap = dp(gapDp)
        val gaps = gap * (buttons.size - 1)
        val natural = buttons.sumOf { it.measuredWidth } + gaps
        stacked = natural > limit
        if (stacked) {
            val width = min(limit, max(buttons.maxOf { it.measuredWidth }, dp(STACKED_DP)))
            buttons.forEach { it.measure(exactly(width), ANY) }
            setMeasuredDimension(width, buttons.sumOf { it.measuredHeight } + gaps)
        } else {
            val height = buttons.maxOf { it.measuredHeight }
            buttons.forEach { it.measure(exactly(it.measuredWidth), exactly(height)) }
            setMeasuredDimension(natural, height)
        }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        var x = 0
        var y = 0
        for (button in shown()) {
            button.layout(x, y, x + button.measuredWidth, y + button.measuredHeight)
            if (stacked) y += button.measuredHeight + dp(gapDp) else x += button.measuredWidth + dp(gapDp)
        }
    }

    private companion object {
        const val STACKED_DP = 220
    }
}

/** A name with a value on its right; the value goes under it where the name would lose its words. */
class NameAndValue(context: Context, private val name: TextView, private val value: TextView) : ViewGroup(context) {
    private var stacked = false

    init {
        addView(name)
        addView(value)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val gap = dp(12)
        value.measure(atMost(min(width, dp(170))), ANY)
        name.measure(ANY, ANY)
        val beside = width - value.measuredWidth - gap
        stacked = beside < min(name.measuredWidth, dp(120))
        if (stacked) {
            name.measure(atMost(width), ANY)
            value.gravity = Gravity.START
            value.measure(exactly(width), ANY)
        } else {
            name.measure(exactly(beside), ANY)
            value.gravity = Gravity.END
        }
        val height = if (stacked) {
            name.measuredHeight + value.measuredHeight
        } else {
            max(name.measuredHeight, value.measuredHeight)
        }
        setMeasuredDimension(width, height)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        if (stacked) {
            name.layout(0, 0, name.measuredWidth, name.measuredHeight)
            value.layout(0, name.measuredHeight, value.measuredWidth, name.measuredHeight + value.measuredHeight)
        } else {
            val nameTop = (measuredHeight - name.measuredHeight) / 2
            name.layout(0, nameTop, name.measuredWidth, nameTop + name.measuredHeight)
            val top = (measuredHeight - value.measuredHeight) / 2
            value.layout(measuredWidth - value.measuredWidth, top, measuredWidth, top + value.measuredHeight)
        }
    }
}
