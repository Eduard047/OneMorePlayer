package app.onemore.player.core

/**
 * Holds back subtitles that arrive from the player at the moment they are due, so that they show
 * later. Positions are media time, so pausing and speed take care of themselves. Showing them
 * earlier is not possible this way: what has not arrived yet cannot be shown.
 */
class CueDelay<T> {
    private class Entry<T>(val atMs: Long, val value: T)

    private val entries = ArrayDeque<Entry<T>>()

    /**
     * [value] became current at [atMs]; what had been noted for later than that is out of date.
     * Nothing older than [keepMs] is held on to, which matters for picture subtitles.
     */
    fun push(atMs: Long, value: T, keepMs: Long = MAX_DELAY_MS) {
        while (entries.isNotEmpty() && entries.last().atMs >= atMs) entries.removeLast()
        entries.addLast(Entry(atMs, value))
        while (entries.size > 1 && entries[1].atMs <= atMs - keepMs) entries.removeFirst()
        while (entries.size > MAX_ENTRIES) entries.removeFirst()
    }

    /** What was current [delayMs] before [positionMs], null when nothing is known about then. */
    fun at(positionMs: Long, delayMs: Long): T? {
        val time = positionMs - delayMs
        while (entries.size > 1 && entries[1].atMs <= time) entries.removeFirst()
        return entries.firstOrNull()?.takeIf { it.atMs <= time }?.value
    }

    fun clear() = entries.clear()

    companion object {
        /** More than enough for [MAX_DELAY_MS], and a bound on memory for picture subtitles. */
        private const val MAX_ENTRIES = 120
        const val MAX_DELAY_MS = 30_000L
    }
}
