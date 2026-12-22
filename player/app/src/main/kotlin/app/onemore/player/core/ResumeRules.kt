package app.onemore.player.core

object ResumeRules {
    const val MIN_POSITION_MS = 10_000L
    const val MIN_REMAINING_MS = 15_000L
    const val SAVE_INTERVAL_MS = 5_000L
    private const val WATCHED_PERCENT = 95

    /** Watched to the end, for all practical purposes. An unknown duration never counts. */
    fun isFinished(positionMs: Long, durationMs: Long): Boolean {
        if (durationMs <= 0) return false
        if (positionMs * 100 >= durationMs * WATCHED_PERCENT) return true
        // Very short clips would otherwise count as finished right from the start.
        return durationMs > MIN_POSITION_MS + MIN_REMAINING_MS && durationMs - positionMs <= MIN_REMAINING_MS
    }

    /** Where to start playback given the saved position; 0 means from the beginning. */
    fun resumePosition(savedMs: Long, durationMs: Long): Long {
        if (savedMs <= MIN_POSITION_MS) return 0
        if (durationMs <= 0) return savedMs
        if (durationMs - savedMs <= MIN_REMAINING_MS) return 0
        if (savedMs * 100 >= durationMs * WATCHED_PERCENT) return 0
        return savedMs
    }

    /** Share of the progress bar to fill on a library card. */
    fun progressFraction(positionMs: Long, durationMs: Long, watched: Boolean): Float {
        if (resumePosition(positionMs, durationMs) > 0 && durationMs > 0) {
            return (positionMs.toFloat() / durationMs).coerceIn(0f, 1f)
        }
        return if (watched) 1f else 0f
    }
}
