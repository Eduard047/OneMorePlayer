package app.onemore.player.ui.player

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ProgressBar
import app.onemore.player.R
import app.onemore.player.core.Clock
import app.onemore.player.ui.common.roomy
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.PanelHost
import app.onemore.player.ui.common.Safe
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.pillButton
import app.onemore.player.ui.common.safeInsets

/** Every layer of the player, bottom to top. Holds no playback logic. */
class PlayerScreen(context: Context, clock: Clock, private val actions: Actions) : FrameLayout(context) {
    interface Actions : ControlsView.Actions {
        fun nextUpWatch()
        fun nextUpCancel()
        fun unlock()
        fun frameStep(direction: Int)
        fun closeFrameStep()
        fun warningClosed()
        fun recapPicked(timeMs: Long)
        fun recapClosed()
        fun skipIntro()
        fun insetsChanged()
        fun speed()
    }

    val video = VideoLayout(context)
    val subtitles = SubtitleView(context)
    val dim = View(context)
    val gestures = GestureLayer(context, clock)
    val ripple = SeekRippleView(context)
    val spinner = ProgressBar(context)
    val controls = ControlsView(context.roomy(), actions)
    val badge = Badge(context)
    val level = LevelIndicator(context)
    val bubble = PreviewBubble(context)
    val notices = Notices(context, clock)
    val guide = GestureGuide(context)
    val introButton = context.pillButton(context.getString(R.string.skip_intro), true) { actions.skipIntro() }
    val frameStep = FrameStepBar(context, actions::frameStep, actions::closeFrameStep)
    val recap = RecapStrip(context, actions::recapPicked, actions::recapClosed)
    val warning = WarningBanner(context, actions::next, actions::warningClosed)
    val sleepPrompt = SleepPrompt(context)
    val nextUp = NextUpCard(context.roomy(), actions::nextUpWatch, actions::nextUpCancel)
    val error = ErrorCard(context)
    val lock = LockOverlay(context, actions::unlock)
    val panels = PanelHost(context)
    /** On screen whenever the speed is not normal. */
    val speedTag = context.pillButton("", false) { actions.speed() }
    var safe = Safe()
        private set

    /** Views that make no sense in the picture-in-picture window or under the lock. */
    private val overlays = listOf(
        gestures, ripple, controls, badge, level, bubble, notices, introButton, frameStep, recap, warning,
        sleepPrompt, nextUp, lock, speedTag, guide,
    )

    init {
        setBackgroundColor(Color.BLACK)
        addView(video, frame(MATCH, MATCH))
        addView(subtitles, frame(MATCH, MATCH))
        dim.setBackgroundColor(Color.BLACK)
        dim.alpha = 0f
        dim.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(dim, frame(MATCH, MATCH))
        gestures.contentDescription = context.getString(R.string.video_surface)
        addView(gestures, frame(MATCH, MATCH))
        addView(ripple, frame(MATCH, MATCH))
        spinner.visibility = GONE
        addView(spinner, frame(dp(48), dp(48), Gravity.CENTER))
        addView(controls, frame(MATCH, MATCH))
        speedTag.visibility = GONE
        speedTag.minimumWidth = dp(48)
        addView(speedTag, frame(WRAP, dp(48), Gravity.TOP or Gravity.END))
        addView(badge, frame(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        addView(level, frame(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        addView(bubble, frame(WRAP, WRAP, Gravity.TOP or Gravity.START))
        addView(notices, frame(WRAP, WRAP, Gravity.BOTTOM or Gravity.START))
        introButton.visibility = GONE
        addView(introButton, frame(WRAP, dp(48), Gravity.BOTTOM or Gravity.END))
        addView(frameStep, frame(WRAP, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        addView(recap, frame(MATCH, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        addView(warning, frame(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        addView(sleepPrompt, frame(WRAP, WRAP, Gravity.CENTER).margins(left = dp(16), right = dp(16)))
        addView(nextUp, frame(WRAP, WRAP, Gravity.CENTER))
        addView(guide, frame(MATCH, MATCH))
        addView(error, frame(WRAP, WRAP, Gravity.CENTER).margins(left = dp(16), right = dp(16)))
        addView(lock, frame(MATCH, MATCH))
        addView(panels, frame(MATCH, MATCH))
        setOnApplyWindowInsetsListener { _, insets ->
            safe = safeInsets(insets)
            applyInsets()
            actions.insetsChanged()
            insets
        }
    }

    private fun applyInsets() {
        controls.applyInsets(safe)
        lock.setBottomInset(safe.bottom)
        move(speedTag, top = safe.top + controls.dp(60), right = safe.right + dp(12))
        move(badge, top = safe.top + controls.dp(64))
        move(level, top = safe.top + controls.dp(64))
        move(warning, left = safe.left + dp(12), top = safe.top + controls.dp(60), right = safe.right + dp(12))
    }

    /** Keeps everything near the bottom above the panel while it shows. */
    fun placeBottom(panelHeight: Int) {
        val base = if (panelHeight > 0) panelHeight else safe.bottom + dp(12)
        move(notices, left = safe.left + dp(12), right = safe.right + dp(12), bottom = base)
        move(introButton, right = safe.right + dp(16), bottom = base + dp(4))
        move(frameStep, bottom = base)
        move(recap, left = safe.left + dp(12), right = safe.right + dp(12), bottom = base)
        subtitles.lift = if (panelHeight > 0) panelHeight else safe.bottom
    }

    private fun move(view: View, left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0) {
        val params = view.layoutParams as LayoutParams
        if (params.leftMargin == left && params.topMargin == top && params.rightMargin == right &&
            params.bottomMargin == bottom
        ) {
            return
        }
        params.setMargins(left, top, right, bottom)
        view.layoutParams = params
    }

    private val hidden = HashMap<View, Int>()

    /** Picture-in-picture shows only the picture and the subtitles. */
    fun setBare(bare: Boolean) {
        video.plain = bare
        if (bare) {
            for (view in overlays) {
                hidden.getOrPut(view) { view.visibility }
                view.visibility = GONE
            }
        } else {
            hidden.forEach { (view, visibility) -> view.visibility = visibility }
            hidden.clear()
        }
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        subtitles.picture = video.pictureRect()
        ripple.picture = subtitles.picture
    }
}
