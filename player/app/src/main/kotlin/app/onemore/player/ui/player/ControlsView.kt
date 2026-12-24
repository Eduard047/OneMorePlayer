package app.onemore.player.ui.player

import android.content.Context
import android.text.TextUtils
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.formatRemaining
import app.onemore.player.core.formatTime
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.Safe
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.isTablet
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.singleLine

/**
 * The panel over the video, deliberately small: title bar with two buttons, play (and next), the
 * timeline and three buttons. Only the two bars are shaded.
 */
class ControlsView(context: Context, private val actions: Actions) : FrameLayout(context) {
    interface Actions {
        fun back()
        fun tracks()
        fun more()
        fun playPause()
        fun next()
        fun toggleTimeMode()
        fun whatSaid()
        fun filmMap()
        fun lock()
    }

    // Cut in the middle: the episode number is usually at the end.
    val title: TextView = context.label("", 16f).bold().singleLine().apply { ellipsize = TextUtils.TruncateAt.MIDDLE }
    val position: TextView = context.label("0:00", 13f)
    val remaining: TextView = context.label("0:00", 13f)
    val seekBar = SeekBarView(context)

    private val playButton = context.iconButton(R.drawable.ic_pause, R.string.pause, 72) { actions.playPause() }
    private val nextButton = context.iconButton(R.drawable.ic_next, R.string.next_video, 56) { actions.next() }
    val whatSaidButton = action(R.drawable.ic_what_said, R.string.what_said) { actions.whatSaid() }
    val filmMapButton = action(R.drawable.ic_film_map, R.string.film_map_short) { actions.filmMap() }
    private val lockButton = action(R.drawable.ic_lock, R.string.lock_short) { actions.lock() }

    private val top: LinearLayout
    private val center: LinearLayout
    private val bottom: LinearLayout
    private var playing: Boolean? = null
    private val tracksButton: ImageButton
    private var failed = false

    init {
        val back = context.iconButton(R.drawable.ic_back, R.string.back) { actions.back() }
        val tracks = context.iconButton(R.drawable.ic_subtitles, R.string.audio_and_subtitles) { actions.tracks() }
        tracksButton = tracks
        val more = context.iconButton(R.drawable.ic_more, R.string.more) { actions.more() }
        top = context.row(back, title, tracks, more)
        title.layoutParams = linear(0, WRAP, 1f).margins(left = dp(8), right = dp(8))
        top.background = gradient(GradientDrawable.Orientation.TOP_BOTTOM)
        addView(top, frame(MATCH, WRAP, Gravity.TOP))

        playButton.background = ripple(rounded(0x66000000, dp(36)), dp(36))
        nextButton.background = ripple(rounded(0x66000000, dp(28)), dp(28))
        // An empty box of the same size keeps play in the middle.
        val balance = View(context)
        center = context.row(balance, playButton, nextButton)
        balance.layoutParams = linear(dp(56), dp(56))
        playButton.layoutParams = linear(dp(72), dp(72)).margins(left = dp(32), right = dp(32))
        nextButton.layoutParams = linear(dp(56), dp(56))
        addView(center, frame(WRAP, WRAP, Gravity.CENTER))

        position.gravity = Gravity.CENTER
        position.minWidth = dp(52)
        remaining.gravity = Gravity.CENTER
        remaining.minWidth = dp(56)
        remaining.minHeight = dp(48)
        remaining.background = ripple(null, dp(8))
        remaining.contentDescription = context.getString(R.string.time_toggle)
        remaining.isClickable = true
        remaining.setOnClickListener { actions.toggleTimeMode() }
        val timeline = context.row(position, seekBar, remaining)
        seekBar.layoutParams = linear(0, dp(48), 1f)

        val buttons = context.row(whatSaidButton, filmMapButton, lockButton, gravity = Gravity.CENTER)
        for (i in 0 until buttons.childCount) buttons.getChildAt(i).layoutParams = linear(0, WRAP, 1f)
        bottom = context.column(timeline, buttons)
        timeline.layoutParams = linear(MATCH, WRAP)
        // Across a tablet the three would drift into the corners.
        buttons.layoutParams = if (context.isTablet) {
            linear(dp(480), WRAP).apply { gravity = Gravity.CENTER_HORIZONTAL }
        } else {
            linear(MATCH, WRAP)
        }
        bottom.background = gradient(GradientDrawable.Orientation.BOTTOM_TOP)
        addView(bottom, frame(MATCH, WRAP, Gravity.BOTTOM))
    }

    /** A button with its name under the icon. */
    private fun action(icon: Int, name: Int, onClick: () -> Unit): LinearLayout {
        val image = ImageView(context)
        image.setImageResource(icon)
        image.imageTintList = ColorStateList.valueOf(Color.WHITE)
        val text = context.label(context.getString(name), 12f)
        text.gravity = Gravity.CENTER
        // A large system font shrinks the name instead of cutting it off.
        text.maxLines = 1
        text.setAutoSizeTextTypeUniformWithConfiguration(8, 12, 1, TypedValue.COMPLEX_UNIT_SP)
        val button = context.column(image, text)
        button.gravity = Gravity.CENTER
        image.layoutParams = linear(dp(24), dp(24))
        text.layoutParams = linear(MATCH, WRAP)
        button.minimumHeight = dp(52)
        button.background = ripple(null, dp(12))
        button.contentDescription = context.getString(name)
        button.isClickable = true
        button.isFocusable = true
        button.setOnClickListener { onClick() }
        return button
    }

    private fun gradient(direction: GradientDrawable.Orientation) =
        GradientDrawable(direction, intArrayOf(0xB3000000.toInt(), Color.TRANSPARENT))

    /** Keeps the controls clear of the cutout and system bars while the video uses them. */
    fun applyInsets(safe: Safe) {
        top.setPadding(safe.left + dp(4), safe.top + dp(4), safe.right + dp(4), dp(24))
        bottom.setPadding(safe.left + dp(8), dp(16), safe.right + dp(8), safe.bottom + dp(4))
        center.translationX = (safe.left - safe.right) / 2f
    }

    /** Height of the bottom panel, so subtitles and notices can stay above it. */
    val bottomHeight: Int get() = if (bottom.visibility == VISIBLE) bottom.height else 0

    /**
     * A file that cannot be played leaves only back, the name and the menu. Returns whether
     * anything changed.
     */
    fun setFailed(failed: Boolean): Boolean {
        if (this.failed == failed) return false
        this.failed = failed
        val visibility = if (failed) GONE else VISIBLE
        bottom.visibility = visibility
        center.visibility = visibility
        tracksButton.visibility = visibility
        if (failed) seekBar.cancel()
        return true
    }

    fun render(playing: Boolean, hasNext: Boolean) {
        if (this.playing != playing) {
            this.playing = playing
            playButton.setImageResource(if (playing) R.drawable.ic_pause else R.drawable.ic_play)
            playButton.contentDescription = context.getString(if (playing) R.string.pause else R.string.play)
            playButton.tooltipText = playButton.contentDescription
        }
        nextButton.visibility = if (hasNext) VISIBLE else INVISIBLE
    }

    fun renderTime(positionMs: Long, durationMs: Long, showTotal: Boolean) {
        position.text = formatTime(positionMs)
        remaining.text = when {
            durationMs <= 0 -> "--:--"
            showTotal -> formatTime(durationMs)
            else -> formatRemaining(positionMs, durationMs)
        }
        seekBar.update(positionMs, durationMs)
    }
}
