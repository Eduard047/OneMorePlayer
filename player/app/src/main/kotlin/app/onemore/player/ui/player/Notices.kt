package app.onemore.player.ui.player

import android.content.Context
import android.os.Build
import android.view.Gravity
import android.view.accessibility.AccessibilityManager
import android.widget.LinearLayout
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.Clock
import app.onemore.player.core.NoticeBoard
import app.onemore.player.core.NoticeKind
import app.onemore.player.ui.common.NoticeLine
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded

/**
 * The one spot for notices and hints: only the most important pending one is on screen. Kinds with
 * their own view (the warning, the intro button, the recap strip) are reported through [onShow].
 */
class Notices(context: Context, private val clock: Clock) : LinearLayout(context) {
    private class Content(
        val text: CharSequence,
        val action: CharSequence?,
        val closable: Boolean,
        val onClose: () -> Unit,
        val onAction: () -> Unit,
    )

    private val board = NoticeBoard()
    private val contents = HashMap<NoticeKind, Content>()
    private var drawn: Content? = null
    private val expire = Runnable { refresh() }

    var onShow: (NoticeKind?) -> Unit = {}

    /** Everything is held back, e.g. under the screen lock. Timers keep running. */
    var suppressed = false
        set(value) {
            if (field == value) return
            field = value
            refresh()
        }

    /** Held back with their timers standing still, under the gesture guide. */
    var waiting = false
        set(value) {
            if (field == value) return
            field = value
            board.hold(value, clock.uptimeMs())
            refresh()
        }

    var shown: NoticeKind? = null
        private set

    init {
        gravity = Gravity.START
    }

    /** A text notice; [durationMs] null keeps it until dismissed. */
    fun show(
        kind: NoticeKind,
        text: CharSequence,
        action: CharSequence? = null,
        durationMs: Long? = 4000,
        closable: Boolean = false,
        onClose: () -> Unit = {},
        onAction: () -> Unit = {},
    ) {
        contents[kind] = Content(text, action, closable, onClose, onAction)
        board.post(kind, clock.uptimeMs(), durationMs?.let(::readingTime))
        refresh()
    }

    /** A notice drawn by someone else; it only takes its turn here. */
    fun claim(kind: NoticeKind, durationMs: Long? = null) {
        if (durationMs == null && board.isPending(kind)) return
        contents.remove(kind)
        board.post(kind, clock.uptimeMs(), durationMs)
        refresh()
    }

    fun dismiss(kind: NoticeKind) {
        if (!board.isPending(kind)) return
        board.dismiss(kind)
        contents.remove(kind)
        refresh()
    }

    fun isPending(kind: NoticeKind): Boolean = board.isPending(kind)

    val isEmpty: Boolean get() = board.current(clock.uptimeMs()) == null

    fun clear() {
        board.clear()
        contents.clear()
        refresh()
    }

    /** People using a screen reader get the time their settings ask for. */
    private fun readingTime(durationMs: Long): Long {
        if (Build.VERSION.SDK_INT < 29) return durationMs
        val manager = context.getSystemService(AccessibilityManager::class.java) ?: return durationMs
        return manager.getRecommendedTimeoutMillis(
            durationMs.toInt(),
            AccessibilityManager.FLAG_CONTENT_TEXT or AccessibilityManager.FLAG_CONTENT_CONTROLS,
        ).toLong()
    }

    private fun refresh() {
        removeCallbacks(expire)
        val current = board.current(clock.uptimeMs())
        board.nextExpiry()?.let { postDelayed(expire, maxOf(0, it - clock.uptimeMs())) }
        val visible = current.takeUnless { suppressed || waiting }
        val content = visible?.let { contents[it] }
        if (content !== drawn) {
            drawn = content
            removeAllViews()
            if (content != null) draw(visible, content)
        }
        if (visible != shown) {
            shown = visible
            onShow(visible)
        }
    }

    private fun draw(kind: NoticeKind, content: Content) {
        var message: TextView? = null
        if (content.text.isNotEmpty()) {
            message = context.label(content.text, 14f)
            val width = resources.displayMetrics.widthPixels
            message.maxWidth = if (content.action == null && !content.closable) {
                minOf(dp(320), width * 6 / 10)
            } else {
                dp(if (content.action == null) 320 else 240)
            }
            val bare = content.action == null && !content.closable
            message.setPadding(0, dp(8), if (bare) dp(12) else 0, dp(8))
        }
        val button = content.action?.let { action ->
            val button = context.label(action, 14f, context.accent).bold()
            button.gravity = Gravity.CENTER
            button.minHeight = dp(48)
            button.minWidth = dp(48)
            button.setPadding(dp(14), 0, dp(14), 0)
            button.background = ripple(null, dp(24))
            button.isClickable = true
            button.isFocusable = true
            button.setOnClickListener {
                dismiss(kind)
                content.onAction()
            }
            button
        }
        val close = if (!content.closable) {
            null
        } else {
            context.iconButton(R.drawable.ic_close, R.string.close) {
                dismiss(kind)
                content.onClose()
            }
        }
        val line = NoticeLine(context, message, button, close)
        line.background = rounded(0xE6222222.toInt(), dp(24))
        val left = if (message == null) dp(4) else dp(16)
        line.setPadding(left, 0, dp(4), 0)
        line.minimumHeight = dp(48)
        line.isClickable = true
        addView(line)
        line.alpha = 0f
        line.animate().alpha(1f).setDuration(150).start()
        line.announceForAccessibility(content.text.ifEmpty { content.action ?: "" })
    }
}
