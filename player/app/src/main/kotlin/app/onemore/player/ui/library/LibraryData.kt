package app.onemore.player.ui.library

import app.onemore.player.core.LibraryLogic
import app.onemore.player.core.Progress
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.SortOrder
import app.onemore.player.core.VideoItem
import app.onemore.player.data.Record

/** The stored record of each video, keyed by the video's URI. */
fun matchRecords(
    videos: List<VideoItem>,
    records: List<Record>,
    aliases: Map<String, String> = emptyMap(),
): Map<String, Record> {
    val byKey = records.associateBy { it.key }
    val byUri = records.groupBy { it.uri }
    val result = HashMap<String, Record>()
    for (video in videos) {
        val key = ProgressKey.of(video.uri, video.name, video.sizeBytes)
        val record = byKey[key]
            // Another name under which the same file has been played.
            ?: aliases[key]?.let(byKey::get)
            ?: byUri[video.uri]?.firstOrNull { ProgressKey.sameFile(it.sizeBytes, video.sizeBytes) }
        if (record != null) result[video.uri] = record
    }
    return result
}

fun Record.progress() = Progress(positionMs, durationMs, watched, playedAt)

/** One tile as data; the card is only built for the ones on screen. */
sealed interface Tile {
    /** What it stands for, to find it again after the list has changed. */
    val key: String
}

data class VideoTile(val video: VideoItem, val record: Record?) : Tile {
    override val key: String get() = video.uri
}

data class FolderTile(val id: Long, val name: String, val count: Int, val cover: String) : Tile {
    override val key: String get() = "folder:$id"
}

/** What the library was asked to show; [query] is empty when not searching. */
data class ListRequest(
    val order: SortOrder,
    val foldersTab: Boolean = false,
    val folderId: Long? = null,
    val searching: Boolean = false,
    val query: String = "",
)

data class Listing(
    val request: ListRequest,
    /** Null on the top level, also when the folder asked for has gone. */
    val folderId: Long?,
    val folderName: String,
    val strip: List<VideoTile>,
    val grid: List<Tile>,
)

/** Sorting, searching and grouping of the whole library: work for a background thread. */
fun prepareListing(videos: List<VideoItem>, records: Map<String, Record>, request: ListRequest): Listing {
    val folder = request.folderId?.let { id -> videos.filter { it.folderId == id } }?.takeIf { it.isNotEmpty() }
    val inFolder = folder != null
    val scope = LibraryLogic.sort(folder ?: videos, request.order)
    val grid: List<Tile> = if (request.foldersTab && !inFolder && !request.searching) {
        LibraryLogic.folders(scope).map { FolderTile(it.id, it.name, it.videos.size, it.videos.first().uri) }
    } else {
        LibraryLogic.search(scope, request.query).map { VideoTile(it, records[it.uri]) }
    }
    val strip = if (!request.foldersTab && !inFolder && !request.searching) {
        val progress = records.mapValues { it.value.progress() }
        LibraryLogic.continueWatching(videos, progress).map { VideoTile(it, records[it.uri]) }
    } else {
        emptyList()
    }
    return Listing(request, if (inFolder) request.folderId else null, folder?.first()?.folderName.orEmpty(), strip, grid)
}
