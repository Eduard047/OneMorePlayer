package app.onemore.player.ui.common

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import app.onemore.player.R

/**
 * A menu panel: from the right in landscape, from the bottom in portrait. Rows are rebuilt by the
 * caller through [refresh] after a choice that changes what they show.
 */
class Sheet(context: Context, title: CharSequence, private val fill: Sheet.() -> Unit) : LinearLayout(context) {
    private val heading: TextView = context.label(title, 18f).bold()
    private val content = context.column()
    private val scroll = ScrollView(context)
    var onClose: () -> Unit = {}

    /** Rows whose text starts at the edge; they move right if another row has an icon. */
    private val plain = ArrayList<View>()
    private var hasIcons = false

    init {
        orientation = VERTICAL
        isClickable = true
        val back = context.iconButton(R.drawable.ic_close, R.string.close) { onClose() }
        val bar = context.row(heading, back)
        bar.setPadding(dp(20), dp(8), dp(8), dp(4))
        heading.layoutParams = linear(0, WRAP, 1f)
        addView(bar, linear(MATCH, WRAP))
        scroll.addView(content)
        addView(scroll, linear(MATCH, WRAP))
        build()
    }

    fun refresh() {
        val at = scroll.scrollY
        content.removeAllViews()
        build()
        scroll.post { scroll.scrollY = at }
    }

    private fun build() {
        plain.clear()
        hasIcons = false
        fill()
        if (!hasIcons) return
        // Every text in one sheet starts at the same place: an empty slot as wide as an icon.
        for (view in plain) {
            view.setPadding(view.paddingLeft + dp(ICON + ICON_GAP), view.paddingTop, view.paddingRight, view.paddingBottom)
        }
    }

    /** One selectable line. [checked] shows a tick, [value] is secondary text on the right. */
    fun item(
        text: CharSequence,
        icon: Int = 0,
        value: CharSequence? = null,
        checked: Boolean = false,
        enabled: Boolean = true,
        description: CharSequence? = null,
        onClick: () -> Unit,
    ): View {
        val line = line(text, icon, value, checked, enabled, description, onClick)
        if (checked) {
            val tick = ImageView(context)
            tick.setImageResource(R.drawable.ic_check)
            tick.imageTintList = ColorStateList.valueOf(context.accent)
            line.addView(tick, linear(dp(20), dp(20)).margins(left = dp(12)))
        }
        line.isSelected = checked
        return line
    }

    /** A line that switches something on or off, with a switch that shows which it is now. */
    fun toggle(
        text: CharSequence,
        icon: Int = 0,
        on: Boolean,
        value: CharSequence? = null,
        onClick: () -> Unit,
    ): View {
        val line = line(text, icon, value, false, true, null, onClick)
        line.addView(SwitchMark(context, on), linear(dp(36), dp(20)).margins(left = dp(8)))
        line.accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                info.className = android.widget.Switch::class.java.name
                info.isCheckable = true
                @Suppress("DEPRECATION")
                info.setChecked(on)
            }
        }
        return line
    }

    private fun line(
        text: CharSequence,
        icon: Int,
        value: CharSequence?,
        highlight: Boolean,
        enabled: Boolean,
        description: CharSequence?,
        onClick: () -> Unit,
    ): LinearLayout {
        val line = context.row()
        line.minimumHeight = dp(52)
        line.setPadding(dp(20), dp(6), dp(16), dp(6))
        line.background = ripple(null, 0)
        if (icon == 0) plain += line else hasIcons = true
        if (icon != 0) {
            val image = ImageView(context)
            image.setImageResource(icon)
            image.imageTintList = ColorStateList.valueOf(if (highlight) context.accent else Color.WHITE)
            line.addView(image, linear(dp(ICON), dp(ICON)).margins(right = dp(ICON_GAP)))
        }
        val main = context.label(text, 16f, if (highlight) context.accent else context.getColor(R.color.text))
        if (value == null) {
            line.addView(main, linear(0, WRAP, 1f))
        } else {
            val side = context.label(value, 14f, context.getColor(R.color.text_secondary))
            line.addView(NameAndValue(context, main, side), linear(0, WRAP, 1f))
        }
        line.isEnabled = enabled
        line.alpha = if (enabled) 1f else 0.4f
        line.isClickable = true
        line.isFocusable = true
        description?.let { line.contentDescription = it }
        line.setOnClickListener { onClick() }
        content.addView(line, linear(MATCH, WRAP))
        return line
    }

    fun header(text: CharSequence) {
        val view = context.label(text, 14f, context.accent).bold()
        view.setPadding(dp(20), dp(12), dp(20), dp(4))
        if (android.os.Build.VERSION.SDK_INT >= 28) view.isAccessibilityHeading = true
        content.addView(view, linear(MATCH, WRAP))
    }

    /** A row of mutually exclusive choices. */
    fun choices(labels: List<CharSequence>, selected: Int, onPick: (Int) -> Unit) {
        val line = context.row()
        line.setPadding(dp(16), dp(2), dp(16), dp(6))
        labels.forEachIndexed { index, text ->
            val button = context.pillButton(text, index == selected) { onPick(index) }
            button.textSize = 14f
            button.minimumWidth = 0
            button.minWidth = 0
            button.setPadding(dp(4), 0, dp(4), 0)
            // A large system font shrinks the word instead of breaking it in two.
            button.maxLines = 1
            button.setAutoSizeTextTypeUniformWithConfiguration(10, 18, 1, TypedValue.COMPLEX_UNIT_SP)
            button.isSelected = index == selected
            line.addView(button, linear(0, dp(48), 1f).margins(left = dp(3), right = dp(3)))
        }
        content.addView(line, linear(MATCH, WRAP))
    }

    fun note(text: CharSequence) {
        val view = context.label(text, 14f, context.getColor(R.color.text_secondary))
        view.setPadding(dp(20), dp(8), dp(20), dp(8))
        plain += view
        content.addView(view, linear(MATCH, WRAP))
    }

    fun custom(view: View) {
        if (view is LabelledRow) plain += view
        content.addView(view, linear(MATCH, WRAP))
    }

    private companion object {
        const val ICON = 24
        const val ICON_GAP = 16
    }
}

/** The switch drawn at the end of a [Sheet.toggle] line; the line itself is what is pressed. */
class SwitchMark(context: Context, val on: Boolean) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onDraw(canvas: Canvas) {
        val half = height / 2f
        paint.color = if (on) context.accent else 0xFF4A4A4A.toInt()
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), half, half, paint)
        paint.color = if (on) Color.WHITE else 0xFFBDBDBD.toInt()
        canvas.drawCircle(if (on) width - half else half, half, half - dp(2), paint)
    }
}

/**
 * A name with its controls after it. The controls go under the name when a word of it would not
 * fit beside them.
 */
class LabelledRow(context: Context, private val name: TextView, private val controls: View) : ViewGroup(context) {
    private var stacked = false

    init {
        addView(name)
        addView(controls)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val inside = maxOf(0, width - paddingLeft - paddingRight)
        val free = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        controls.measure(free, free)
        val beside = inside - controls.measuredWidth
        val longest = name.text.split(' ').maxOf { name.paint.measureText(it) }
        stacked = longest > beside
        name.measure(MeasureSpec.makeMeasureSpec(if (stacked) inside else beside, MeasureSpec.EXACTLY), free)
        val height = if (stacked) {
            name.measuredHeight + controls.measuredHeight
        } else {
            maxOf(name.measuredHeight, controls.measuredHeight)
        }
        setMeasuredDimension(width, height + paddingTop + paddingBottom)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val inside = height - paddingTop - paddingBottom
        val nameTop = paddingTop + if (stacked) 0 else (inside - name.measuredHeight) / 2
        name.layout(paddingLeft, nameTop, paddingLeft + name.measuredWidth, nameTop + name.measuredHeight)
        val top = paddingTop + if (stacked) name.measuredHeight else (inside - controls.measuredHeight) / 2
        val right = width - paddingRight
        controls.layout(right - controls.measuredWidth, top, right, top + controls.measuredHeight)
    }
}

/**
 * Hosts one panel over a screen: a menu sheet or a full-screen view. Touching outside a sheet
 * closes it.
 */
class PanelHost(context: Context) : FrameLayout(context) {
    private var panel: View? = null
    private var closed: (() -> Unit)? = null
    private var safeLeft = 0
    private var safeTop = 0
    private var safeRight = 0
    private var safeBottom = 0

    var onVisibilityChanged: (Boolean) -> Unit = {}
    val isOpen: Boolean get() = panel != null
    val current: View? get() = panel

    init {
        visibility = GONE
        setOnApplyWindowInsetsListener { _, insets ->
            val safe = safeInsets(insets)
            safeLeft = safe.left
            safeTop = safe.top
            safeRight = safe.right
            safeBottom = safe.bottom
            panel?.let { applyInsets(it) }
            insets
        }
        setOnClickListener { close() }
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** [onClosed] runs however the panel goes away. */
    fun show(view: View, onClosed: () -> Unit = {}) {
        val wasOpen = panel != null
        dismiss()
        panel = view
        closed = onClosed
        val landscape = resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
        if (view is Sheet) {
            view.onClose = { close() }
            setBackgroundColor(0x66000000)
            val params = if (landscape) {
                frame(sheetWidth(view), MATCH, Gravity.END)
            } else {
                frame(MATCH, WRAP, Gravity.BOTTOM).margins(top = dp(120))
            }
            view.background = rounded(context.getColor(R.color.surface), dp(20))
            addView(view, params)
        } else {
            setBackgroundColor(context.getColor(R.color.black))
            addView(view, frame(MATCH, MATCH))
        }
        applyInsets(view)
        visibility = VISIBLE
        view.alpha = 0f
        if (view is Sheet) {
            if (landscape) view.translationX = dp(48).toFloat() else view.translationY = dp(48).toFloat()
        }
        view.animate().alpha(1f).translationX(0f).translationY(0f).setDuration(160).start()
        if (!wasOpen) onVisibilityChanged(true)
    }

    private fun applyInsets(view: View) {
        if (view is Sheet) {
            val params = view.layoutParams as? LayoutParams ?: return
            val atEnd = params.gravity == Gravity.END
            view.setPadding(0, if (atEnd) safeTop else 0, if (atEnd) safeRight else 0, safeBottom)
            if (atEnd) params.width = sheetWidth(view) + safeRight
            view.layoutParams = params
        } else {
            view.setPadding(safeLeft, safeTop, safeRight, safeBottom)
        }
    }

    /** Narrow windows, e.g. split screen, get a narrower sheet. */
    private fun sheetWidth(sheet: View): Int = minOf(sheet.dp(360), resources.displayMetrics.widthPixels * 9 / 10)

    private fun dismiss() {
        val view = panel ?: return
        view.animate().cancel()
        removeView(view)
        panel = null
        val callback = closed
        closed = null
        callback?.invoke()
    }

    fun close() {
        if (panel == null) return
        dismiss()
        // The panel may have opened another one from its closing callback.
        if (panel == null) {
            visibility = GONE
            onVisibilityChanged(false)
        }
    }
}

fun linearRow(context: Context, gap: Int, vararg views: View): LinearLayout {
    val layout = context.row()
    views.forEachIndexed { index, view -> layout.addView(view, linear().margins(left = if (index == 0) 0 else gap)) }
    return layout
}
