package app.onemore.player.ui.common

import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.TextUtils
import android.util.TypedValue
import android.view.ContextThemeWrapper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.formatShift
import app.onemore.player.core.formatSize
import app.onemore.player.core.formatSpeed
import java.text.DecimalFormatSymbols
import java.util.Locale
import kotlin.math.max

const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT

fun Context.dp(value: Int): Int = (value * resources.displayMetrics.density + 0.5f).toInt()
fun View.dp(value: Int): Int = context.dp(value)

/** Seven inches and more in the smaller direction. */
val Context.isTablet: Boolean get() = resources.configuration.smallestScreenWidthDp >= 600

/**
 * A tablet is looked at from further away, so the player's controls and menus are drawn 1.3 times
 * larger there. Anything smaller gets this very context back.
 */
fun Context.roomy(): Context {
    if (!isTablet) return this
    val larger = Configuration()
    larger.densityDpi = resources.configuration.densityDpi * 13 / 10
    return ContextThemeWrapper(this, R.style.AppTheme).apply { applyOverrideConfiguration(larger) }
}

val Context.accent: Int get() = getColor(R.color.accent)

fun rounded(color: Int, radiusPx: Int): GradientDrawable = GradientDrawable().apply {
    setColor(color)
    cornerRadius = radiusPx.toFloat()
}

fun ripple(content: GradientDrawable?, radiusPx: Int): RippleDrawable {
    val mask = rounded(Color.WHITE, radiusPx)
    return RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), content, mask)
}

fun Context.label(text: CharSequence = "", sizeSp: Float = 15f, color: Int = getColor(R.color.text)): TextView =
    TextView(this).also {
        it.text = text
        it.setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        it.setTextColor(color)
    }

fun TextView.bold(): TextView = apply { typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }

fun TextView.singleLine(): TextView = apply {
    maxLines = 1
    ellipsize = TextUtils.TruncateAt.END
}

/** A round 48 dp button holding one icon. */
fun Context.iconButton(icon: Int, description: Int, sizeDp: Int = 48, onClick: (View) -> Unit): ImageButton =
    ImageButton(this).also {
        it.setImageResource(icon)
        it.imageTintList = ColorStateList.valueOf(Color.WHITE)
        it.scaleType = ImageView.ScaleType.CENTER
        it.background = ripple(null, dp(sizeDp / 2))
        it.contentDescription = getString(description)
        it.tooltipText = getString(description)
        it.minimumWidth = dp(sizeDp)
        it.minimumHeight = dp(sizeDp)
        it.setPadding(0, 0, 0, 0)
        it.setOnClickListener(onClick)
    }

/** A pill with a text label; [filled] uses the accent colour. */
fun Context.pillButton(text: CharSequence, filled: Boolean, onClick: (View) -> Unit): TextView =
    label(text, 15f, getColor(if (filled) R.color.on_accent else R.color.text)).bold().also {
        it.gravity = Gravity.CENTER
        it.minHeight = dp(48)
        it.minimumWidth = dp(72)
        it.setPadding(dp(20), dp(8), dp(20), dp(8))
        it.background = ripple(rounded(if (filled) accent else 0x33FFFFFF, dp(24)), dp(24))
        it.isClickable = true
        it.isFocusable = true
        it.setOnClickListener(onClick)
    }

fun Context.row(vararg children: View, gravity: Int = Gravity.CENTER_VERTICAL): LinearLayout =
    LinearLayout(this).also { layout ->
        layout.orientation = LinearLayout.HORIZONTAL
        layout.gravity = gravity
        children.forEach { layout.addView(it) }
    }

fun Context.column(vararg children: View): LinearLayout =
    LinearLayout(this).also { layout ->
        layout.orientation = LinearLayout.VERTICAL
        children.forEach { layout.addView(it) }
    }

fun linear(width: Int = WRAP, height: Int = WRAP, weight: Float = 0f): LinearLayout.LayoutParams =
    LinearLayout.LayoutParams(width, height, weight)

fun frame(width: Int = WRAP, height: Int = WRAP, gravity: Int = Gravity.NO_GRAVITY): FrameLayout.LayoutParams =
    FrameLayout.LayoutParams(width, height, gravity)

fun <T : ViewGroup.MarginLayoutParams> T.margins(left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0): T =
    apply { setMargins(left, top, right, bottom) }

const val VIEW_FADE_MS = 150L

/** Fades a view in or out, ending in GONE so that it takes no touches while hidden. */
fun View.fadeTo(visible: Boolean, durationMs: Long = VIEW_FADE_MS) {
    if (visible) {
        if (visibility == View.VISIBLE && alpha == 1f) return
        animate().cancel()
        if (visibility != View.VISIBLE) {
            alpha = 0f
            visibility = View.VISIBLE
        }
        animate().alpha(1f).setDuration(durationMs).withEndAction(null).start()
    } else {
        if (visibility != View.VISIBLE) return
        animate().cancel()
        animate().alpha(0f).setDuration(durationMs).withEndAction { visibility = View.GONE }.start()
    }
}

/**
 * Keeps texts, plural forms, dates and numbers in one language: a phone set to a language the app
 * has no texts for gets all of them in English. Call from attachBaseContext.
 */
fun ContextThemeWrapper.useAppLanguage() {
    // The base context: this one's resources must not be touched before the override.
    val language = baseContext.getString(R.string.ui_language)
    if (baseContext.textLocale.language == language) return
    applyOverrideConfiguration(
        Configuration().apply {
            // Zero leaves the user's font size alone.
            fontScale = 0f
            setLocale(Locale(language))
        },
    )
}

val Context.textLocale: Locale get() = resources.configuration.locales[0]

private val Context.decimalMark: Char get() = DecimalFormatSymbols.getInstance(textLocale).decimalSeparator

fun Context.speedText(speed: Float): String = formatSpeed(speed, decimalMark)

fun Context.shiftText(ms: Long): String = formatShift(ms, decimalMark)

fun Context.sizeText(bytes: Long): String =
    formatSize(bytes, resources.getStringArray(R.array.size_units), decimalMark)

/** Margins in pixels; android.graphics.Insets does not exist before Android 10. */
data class Safe(val left: Int = 0, val top: Int = 0, val right: Int = 0, val bottom: Int = 0)

/** Room taken by the camera cutout and system bars, whether or not the bars are showing now. */
fun safeInsets(insets: WindowInsets): Safe {
    val bars = if (Build.VERSION.SDK_INT >= 30) {
        val value = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars())
        Safe(value.left, value.top, value.right, value.bottom)
    } else {
        @Suppress("DEPRECATION")
        Safe(insets.stableInsetLeft, insets.stableInsetTop, insets.stableInsetRight, insets.stableInsetBottom)
    }
    if (Build.VERSION.SDK_INT < 28) return bars
    val cutout = insets.displayCutout ?: return bars
    return Safe(
        max(bars.left, cutout.safeInsetLeft),
        max(bars.top, cutout.safeInsetTop),
        max(bars.right, cutout.safeInsetRight),
        max(bars.bottom, cutout.safeInsetBottom),
    )
}

/** Keeps content of a normal screen out from under the bars, cutout and keyboard. */
fun View.padForSystemBars() {
    setOnApplyWindowInsetsListener { view, insets ->
        val safe = safeInsets(insets)
        val keyboard = if (Build.VERSION.SDK_INT >= 30) insets.getInsets(WindowInsets.Type.ime()).bottom else 0
        view.setPadding(safe.left, safe.top, safe.right, max(safe.bottom, keyboard))
        insets
    }
}
