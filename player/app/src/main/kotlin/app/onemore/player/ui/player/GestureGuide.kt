package app.onemore.player.ui.player

import android.content.Context
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.row

/**
 * The three gestures, over the very first video. Nothing here takes touches, so the touch that
 * sends it away already reaches the gesture layer underneath.
 */
class GestureGuide(context: Context) : LinearLayout(context) {
    private val back = side()
    private val forward = side()

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER
        setBackgroundColor(0x99000000.toInt())
        setPadding(dp(24), dp(16), dp(24), dp(16))

        addView(text(R.string.guide_taps), linear(WRAP, WRAP))
        val line = View(context)
        line.setBackgroundColor(0x80FFFFFF.toInt())
        val halves = context.row(back, line, forward)
        back.layoutParams = linear(0, WRAP, 1f)
        line.layoutParams = linear(dp(1), dp(40))
        forward.layoutParams = linear(0, WRAP, 1f)
        addView(halves, linear(MATCH, WRAP).margins(top = dp(4)))

        val speed = ImageView(context)
        speed.setImageResource(R.drawable.ic_speed)
        speed.imageTintList = android.content.res.ColorStateList.valueOf(context.accent)
        addView(gesture(speed, R.string.guide_hold), linear(WRAP, WRAP).margins(top = dp(20)))
        val arrows = context.label("↔", 30f, context.accent)
        arrows.gravity = Gravity.CENTER
        addView(gesture(arrows, R.string.guide_slide), linear(WRAP, WRAP).margins(top = dp(12)))
        visibility = GONE
    }

    val isShowing: Boolean get() = visibility == VISIBLE

    fun show(stepSec: Int) {
        back.text = context.getString(R.string.seek_label, "« −", stepSec)
        forward.text = context.getString(R.string.seek_label, "+", stepSec) + " »"
        visibility = VISIBLE
    }

    fun dismiss() {
        visibility = GONE
    }

    private fun side(): TextView {
        val view = context.label("", 24f, context.accent).bold()
        view.gravity = Gravity.CENTER
        return view
    }

    private fun text(id: Int): TextView {
        val view = context.label(context.getString(id), 16f).bold()
        view.gravity = Gravity.CENTER
        return view
    }

    private fun gesture(icon: View, id: Int): LinearLayout {
        val words = text(id)
        words.gravity = Gravity.START
        words.maxWidth = dp(260)
        val line = context.row(icon, words)
        icon.layoutParams = linear(dp(32), WRAP).margins(right = dp(12))
        if (icon is ImageView) icon.layoutParams.height = dp(28)
        return line
    }
}
