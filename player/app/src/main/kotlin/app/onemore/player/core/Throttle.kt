package app.onemore.player.core

/** Lets a frequent event act at most once per [gapMs], without losing the last one of a burst. */
class Throttle(private val gapMs: Long) {
    private var dueAt = -gapMs

    /** How long to wait before acting, or null when an action still to come covers this event. */
    fun request(now: Long): Long? {
        if (dueAt > now) return null
        val at = maxOf(now, dueAt + gapMs)
        dueAt = at
        return at - now
    }
}
