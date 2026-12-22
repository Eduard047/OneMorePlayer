package app.onemore.player.core

/** The videos of one folder in the order the library showed them. */
class PlayQueue(items: List<VideoItem>, start: Int) {
    var items: List<VideoItem> = items.toList()
        private set
    var index: Int = start.coerceIn(0, (items.size - 1).coerceAtLeast(0))
        private set

    val current: VideoItem? get() = items.getOrNull(index)
    val next: VideoItem? get() = items.getOrNull(index + 1)
    val hasNext: Boolean get() = index + 1 < items.size
    val hasPrevious: Boolean get() = index > 0

    fun moveNext(): VideoItem? {
        if (!hasNext) return null
        index++
        return current
    }

    fun movePrevious(): VideoItem? {
        if (!hasPrevious) return null
        index--
        return current
    }

    /** Swaps in the full folder list once it is loaded, keeping the current video selected. */
    fun replace(all: List<VideoItem>): Boolean {
        val now = current ?: return false
        val at = all.indexOfFirst { it.uri == now.uri }
        if (at < 0) return false
        items = all.toList()
        index = at
        return true
    }

    /** "Previous" restarts the current video first, like every music and video player. */
    fun previousRestarts(positionMs: Long): Boolean = positionMs > RESTART_AFTER_MS || !hasPrevious

    private companion object {
        const val RESTART_AFTER_MS = 5_000L
    }
}
