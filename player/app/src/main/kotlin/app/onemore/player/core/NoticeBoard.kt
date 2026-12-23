package app.onemore.player.core

/**
 * Everything that can ask for the one notice spot, the most important first. The warning stays until
 * closed, so whatever the viewer has just caused, and whatever runs out by itself, goes above it.
 */
enum class NoticeKind { ERROR, MESSAGE, UNDO, INTRO, SLEEP, INTRO_END, RECAP, RESUME, WARNING, SUBTITLES, BARS, HINT }

/** One spot for notices: several may be pending, only the most important one shows. */
class NoticeBoard {
    private class Pending(val durationMs: Long?, var until: Long?)

    private val pending = HashMap<NoticeKind, Pending>()
    private var held = false

    /** [durationMs] null keeps the notice until it is dismissed. A new post replaces the old one. */
    fun post(kind: NoticeKind, now: Long, durationMs: Long? = null) {
        pending[kind] = Pending(durationMs, durationMs?.takeUnless { held }?.let { now + it })
    }

    /** While held nothing runs out; on release every timed notice gets its full time from [now]. */
    fun hold(on: Boolean, now: Long) {
        if (held == on) return
        held = on
        for (entry in pending.values) entry.until = entry.durationMs?.takeUnless { on }?.let { now + it }
    }

    fun dismiss(kind: NoticeKind) {
        pending.remove(kind)
    }

    fun clear() = pending.clear()

    fun isPending(kind: NoticeKind): Boolean = kind in pending

    /** The notice to show at [now], or null. */
    fun current(now: Long): NoticeKind? {
        pending.entries.removeAll { entry -> entry.value.until?.let { now >= it } == true }
        val top = pending.keys.minOrNull()
        // The way back must not run out unseen: under another notice it does not count down.
        pending[NoticeKind.UNDO]?.let { undo ->
            if (top != NoticeKind.UNDO) {
                undo.until = null
            } else if (undo.until == null && !held) {
                undo.until = undo.durationMs?.let { now + it }
            }
        }
        return top
    }

    /** When [current] may change without anything being posted. */
    fun nextExpiry(): Long? = pending.values.mapNotNull { it.until }.minOrNull()
}
