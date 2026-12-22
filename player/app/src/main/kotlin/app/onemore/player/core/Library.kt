package app.onemore.player.core

/**
 * A playable video. [uri] is kept as text so that this class stays free of Android types.
 * Sizes, durations and dates are 0 when unknown; names may be empty.
 */
data class VideoItem(
    val uri: String,
    val name: String,
    val sizeBytes: Long = 0,
    val durationMs: Long = 0,
    val addedSec: Long = 0,
    val folderId: Long = 0,
    val folderName: String = "",
    val width: Int = 0,
    val height: Int = 0,
    /** Path of the folder on its volume, without slashes at the ends; null when unknown. */
    val folderPath: String? = null,
) {
    val title: String get() = name.substringBeforeLast('.', name).ifEmpty { name }
}

data class Folder(val id: Long, val name: String, val videos: List<VideoItem>)

enum class SortOrder { DATE, NAME, SIZE, DURATION }

/** What is remembered about watching one video. */
data class Progress(val positionMs: Long, val durationMs: Long, val watched: Boolean, val playedAt: Long)

/** Compares names so that "Серия 2" comes before "Серия 10". */
object NaturalOrder : Comparator<String> {
    override fun compare(a: String, b: String): Int {
        var i = 0
        var j = 0
        while (i < a.length && j < b.length) {
            if (a[i].isDigit() && b[j].isDigit()) {
                var x = i
                while (x < a.length && a[x].isDigit()) x++
                var y = j
                while (y < b.length && b[y].isDigit()) y++
                val left = a.substring(i, x).trimStart('0')
                val right = b.substring(j, y).trimStart('0')
                val cmp = if (left.length != right.length) left.length - right.length else left.compareTo(right)
                if (cmp != 0) return cmp
                i = x
                j = y
            } else {
                val cmp = fold(a[i]).compareTo(fold(b[j]))
                if (cmp != 0) return cmp
                i++
                j++
            }
        }
        return (a.length - i) - (b.length - j)
    }

    fun fold(c: Char): Char {
        val lower = c.lowercaseChar()
        return if (lower == 'ё') 'е' else lower
    }
}

object LibraryLogic {
    private const val NEW_WINDOW_SEC = 7L * 24 * 3600

    fun sort(videos: List<VideoItem>, order: SortOrder): List<VideoItem> {
        val byName = Comparator<VideoItem> { a, b -> NaturalOrder.compare(a.name, b.name) }
        val comparator = when (order) {
            SortOrder.DATE -> compareByDescending<VideoItem> { it.addedSec }.then(byName)
            SortOrder.NAME -> byName
            SortOrder.SIZE -> compareByDescending<VideoItem> { it.sizeBytes }.then(byName)
            SortOrder.DURATION -> compareByDescending<VideoItem> { it.durationMs }.then(byName)
        }
        return videos.sortedWith(comparator)
    }

    private fun normalize(text: String): String = buildString {
        for (c in text) append(NaturalOrder.fold(c))
    }

    fun search(videos: List<VideoItem>, query: String): List<VideoItem> {
        val q = normalize(query.trim())
        if (q.isEmpty()) return videos
        return videos.filter { normalize(it.name).contains(q) }
    }

    /** Folders ordered by name; videos keep the order they were given in. */
    fun folders(videos: List<VideoItem>): List<Folder> =
        videos.groupBy { it.folderId }
            .map { (id, list) -> Folder(id, list.first().folderName, list) }
            .sortedWith { a, b -> NaturalOrder.compare(a.name, b.name) }

    /** Videos stopped part way, the most recently played first. [progress] is keyed by URI. */
    fun continueWatching(videos: List<VideoItem>, progress: Map<String, Progress>, limit: Int = 12): List<VideoItem> =
        videos.filter { video ->
            val state = progress[video.uri] ?: return@filter false
            val duration = state.durationMs.takeIf { it > 0 } ?: video.durationMs
            ResumeRules.resumePosition(state.positionMs, duration) > 0
        }
            .sortedByDescending { progress.getValue(it.uri).playedAt }
            .take(limit)

    /** "Новое": never opened and added during the last week. */
    fun isNew(video: VideoItem, everOpened: Boolean, nowSec: Long): Boolean =
        !everOpened && video.addedSec > 0 && nowSec - video.addedSec < NEW_WINDOW_SEC
}

/** Identity under which progress, bookmarks and the subtitle file are remembered. */
object ProgressKey {
    /**
     * Name plus size survives MediaStore rescans and temporary content URIs. When a provider
     * reports neither, the URI itself is the only thing left.
     */
    fun of(uri: String, name: String, sizeBytes: Long): String =
        if (name.isNotBlank() && sizeBytes > 0) "f:$sizeBytes:$name" else "u:$uri"

    /** A row found by URI is trusted only if it does not describe a different file. */
    fun sameFile(storedSize: Long, sizeBytes: Long): Boolean =
        storedSize <= 0 || sizeBytes <= 0 || storedSize == sizeBytes
}
