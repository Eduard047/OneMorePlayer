package app.onemore.player.core

/**
 * When the control panel shows and when it goes away by itself: only during playback, never while
 * a finger or a sheet is on it, and never for screen reader users. Time is passed in.
 */
class PanelVisibility(private val autoHideMs: Long = AUTO_HIDE_MS) {
    var visible = false
        private set

    /** When to call [tick], or null while nothing will hide by itself. */
    var deadline: Long? = null
        private set

    private var playing = false
    private var held = false
    private var touchExploration = false

    fun show(now: Long) {
        visible = true
        arm(now)
    }

    fun hide() {
        visible = false
        deadline = null
    }

    /** A tap on the video. It hides the panel even while paused. */
    fun toggle(now: Long) {
        if (visible) hide() else show(now)
    }

    fun setPlaying(value: Boolean, now: Long) {
        if (playing == value) return
        playing = value
        arm(now)
    }

    /** A finger on the panel, a scrub or an open sheet. Letting go restarts the countdown. */
    fun setHeld(value: Boolean, now: Long) {
        held = value
        arm(now)
    }

    fun setTouchExploration(value: Boolean, now: Long) {
        if (touchExploration == value) return
        touchExploration = value
        arm(now)
    }

    /** Returns true when the panel has just gone away by itself. */
    fun tick(now: Long): Boolean {
        val due = deadline ?: return false
        if (now < due) return false
        hide()
        return true
    }

    private fun arm(now: Long) {
        deadline = if (visible && playing && !held && !touchExploration) now + autoHideMs else null
    }

    companion object {
        const val AUTO_HIDE_MS = 3_000L
    }
}
