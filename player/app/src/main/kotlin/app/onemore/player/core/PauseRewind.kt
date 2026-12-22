package app.onemore.player.core

/**
 * Steps back a little when playback goes on after a long pause, so that the last words are heard
 * again. Calls and unplugged headphones cut a sentence off however short they are.
 */
class PauseRewind {
    private var pausedAt: Long? = null
    private var pausedPosition = 0L
    private var interrupted = false

    /** The furthest point already heard before a rewind; repeated pauses do not add up. */
    private var heardTo = 0L

    fun paused(positionMs: Long, nowMs: Long, byOutside: Boolean) {
        if (pausedAt == null) {
            pausedAt = nowMs
            pausedPosition = positionMs
            interrupted = false
        }
        if (byOutside) interrupted = true
    }

    /** Where to continue from, or null to go on from where it is. */
    fun resumed(positionMs: Long, nowMs: Long): Long? {
        val since = pausedAt ?: return null
        pausedAt = null
        // Frame steps and other moves during the pause were deliberate.
        if (kotlin.math.abs(positionMs - pausedPosition) > MOVED_MS) return null
        val pause = nowMs - since
        val back = when {
            interrupted || pause >= VERY_LONG_MS -> LONG_REWIND_MS
            pause >= LONG_MS -> SHORT_REWIND_MS
            else -> return null
        }
        heardTo = maxOf(heardTo, positionMs)
        val target = maxOf(0, heardTo - back)
        return if (target < positionMs) target else null
    }

    /** The user chose a place: nothing before it counts any more. */
    fun reset() {
        pausedAt = null
        heardTo = 0
    }

    companion object {
        const val LONG_MS = 60_000L
        const val VERY_LONG_MS = 600_000L
        const val SHORT_REWIND_MS = 3_000L
        const val LONG_REWIND_MS = 5_000L
        private const val MOVED_MS = 1_000L
    }
}
