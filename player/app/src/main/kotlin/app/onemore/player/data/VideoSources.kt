package app.onemore.player.data

import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import app.onemore.player.core.FolderPaths
import app.onemore.player.core.VideoItem
import java.io.File

/** The library of videos on the device. All calls block; use a background thread. */
interface VideoSource {
    fun all(): List<VideoItem>

    /** Name, size and duration of anything another app hands over; never throws. */
    fun describe(uri: String, fallbackName: String): VideoItem
}

class MediaStoreVideos(private val context: Context) : VideoSource {
    private val resolver: ContentResolver get() = context.contentResolver

    private val projection = arrayOf(
        MediaStore.Video.Media._ID,
        MediaStore.Video.Media.DISPLAY_NAME,
        MediaStore.Video.Media.SIZE,
        MediaStore.Video.Media.DURATION,
        MediaStore.Video.Media.DATE_ADDED,
        MediaStore.Video.Media.BUCKET_ID,
        MediaStore.Video.Media.BUCKET_DISPLAY_NAME,
        MediaStore.Video.Media.WIDTH,
        MediaStore.Video.Media.HEIGHT,
        pathColumn,
    )

    /** Where the file lies; before Android 10 only the full path says. */
    private val pathColumn: String
        get() = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.Video.Media.RELATIVE_PATH
        } else {
            @Suppress("DEPRECATION")
            MediaStore.Video.Media.DATA
        }

    override fun all(): List<VideoItem> {
        val result = ArrayList<VideoItem>()
        try {
            resolver.query(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, projection, null, null, null)?.use { c ->
                while (c.moveToNext()) result += read(c)
            }
        } catch (e: SecurityException) {
            // Access was withdrawn between the permission check and the query.
        }
        return result
    }

    private fun read(c: Cursor) = VideoItem(
        uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, c.getLong(0)).toString(),
        name = c.getString(1).orEmpty(),
        sizeBytes = c.getLong(2),
        durationMs = c.getLong(3),
        addedSec = c.getLong(4),
        folderId = c.getLong(5),
        folderName = c.getString(6).orEmpty(),
        width = c.getInt(7),
        height = c.getInt(8),
        folderPath = c.getString(9)?.let {
            if (Build.VERSION.SDK_INT >= 29) FolderPaths.normalize(it) else FolderPaths.ofFile(it)
        },
    )

    override fun describe(uri: String, fallbackName: String): VideoItem {
        val parsed = Uri.parse(uri)
        if (parsed.scheme == null || parsed.scheme == ContentResolver.SCHEME_FILE) {
            val file = File(parsed.path.orEmpty())
            return VideoItem(
                uri,
                file.name.ifEmpty { fallbackName },
                sizeBytes = file.length(),
                folderId = file.parent?.let(FolderPaths::bucketId) ?: 0,
                folderPath = FolderPaths.ofFile(file.absolutePath),
            )
        }
        if (parsed.authority == MediaStore.AUTHORITY) {
            queryMediaStore(parsed)?.let { return it.copy(uri = uri) }
        }
        var name = ""
        var size = 0L
        // Third-party providers may lack columns or throw anything at all.
        runCatching {
            resolver.query(parsed, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val nameColumn = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeColumn = c.getColumnIndex(OpenableColumns.SIZE)
                    if (nameColumn >= 0) name = c.getString(nameColumn).orEmpty()
                    if (sizeColumn >= 0 && !c.isNull(sizeColumn)) size = c.getLong(sizeColumn)
                }
            }
        }
        if (name.isBlank()) name = parsed.lastPathSegment?.substringAfterLast('/').orEmpty()
        return VideoItem(uri, name.ifBlank { fallbackName }, sizeBytes = size.coerceAtLeast(0))
    }

    private fun queryMediaStore(uri: Uri): VideoItem? = runCatching {
        resolver.query(uri, projection, null, null, null)?.use { c -> if (c.moveToFirst()) read(c) else null }
    }.getOrNull()
}
