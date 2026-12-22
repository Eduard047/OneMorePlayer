package app.onemore.player.data

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import app.onemore.player.R
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A new file in the shared Pictures or Movies folder, in a subfolder named after the app. Android
 * 10+ goes through MediaStore; older versions write the file and ask the media scanner to add it,
 * which needs the storage write permission. Blocking.
 */
class MediaOutput private constructor(
    private val context: Context,
    private val mime: String,
    private val uri: Uri?,
    /**
     * The path to write to before Android 10. Until [commit] it is a hidden file that is not a video
     * to the media scanner, so that a killed process leaves nothing broken in the gallery.
     */
    file: File?,
    private val finalFile: File?,
) {
    var file: File? = file
        private set

    fun open(): ParcelFileDescriptor {
        if (file != null) {
            return ParcelFileDescriptor.open(
                file,
                ParcelFileDescriptor.MODE_READ_WRITE or ParcelFileDescriptor.MODE_CREATE or
                    ParcelFileDescriptor.MODE_TRUNCATE,
            )
        }
        return context.contentResolver.openFileDescriptor(uri ?: throw IOException("no target"), "rw")
            ?: throw IOException("cannot open output")
    }

    /** Publishes the finished file and returns a content URI that can be shared, if there is one. */
    fun commit(): Uri? {
        val written = file
        if (written == null) {
            val target = uri ?: return null
            val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            context.contentResolver.update(target, values, null, null)
            forget(context, target.toString())
            return target
        }
        // Another file of the same name may have appeared while this one was being written.
        val published = free(finalFile ?: written)
        if (!written.renameTo(published)) throw IOException("cannot publish $published")
        forget(context, written.path)
        file = published
        val scanned = CountDownLatch(1)
        var result: Uri? = null
        MediaScannerConnection.scanFile(context, arrayOf(published.path), arrayOf(mime)) { _, found ->
            result = found
            scanned.countDown()
        }
        scanned.await(10, TimeUnit.SECONDS)
        return result
    }

    fun discard() {
        val written = file
        runCatching {
            if (written != null) written.delete() else uri?.let { context.contentResolver.delete(it, null, null) }
        }
        forget(context, written?.path ?: uri.toString())
    }

    companion object {
        private const val PREFS = "unfinished"
        private const val KEY = "outputs"
        private const val VIDEO = 'v'

        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        /** Written before the first byte: the process may be killed at any moment after it. */
        @Synchronized
        private fun remember(context: Context, target: String, mime: String) {
            val prefs = prefs(context)
            val kind = if (mime.startsWith("video/")) VIDEO else 'i'
            val all = prefs.getStringSet(KEY, emptySet()).orEmpty() + "$kind$target"
            prefs.edit().putStringSet(KEY, all).commit()
        }

        @Synchronized
        private fun forget(context: Context, target: String) {
            val prefs = prefs(context)
            val all = prefs.getStringSet(KEY, emptySet()).orEmpty()
            prefs.edit().putStringSet(KEY, all.filterNot { it.drop(1) == target }.toSet()).apply()
        }

        /** What a killed process was still writing. Read at process start, before anything writes. */
        fun unfinished(context: Context): List<String> =
            prefs(context).getStringSet(KEY, emptySet()).orEmpty().toList()

        fun isVideo(entry: String): Boolean = entry.startsWith(VIDEO)

        /** Deletes entries of [unfinished]. Blocking. */
        fun remove(context: Context, entries: List<String>) {
            entries.forEach { entry ->
                val target = entry.drop(1)
                runCatching {
                    if (target.startsWith("content:")) {
                        val uri = Uri.parse(target)
                        // Killed between publishing and forgetting: the file is whole, so it stays.
                        if (!isPublished(context, uri)) context.contentResolver.delete(uri, null, null)
                    } else {
                        File(target).delete()
                    }
                }
                forget(context, target)
            }
        }

        private fun isPublished(context: Context, uri: Uri): Boolean =
            context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.IS_PENDING), null, null, null)
                ?.use { it.moveToFirst() && it.getInt(0) == 0 } ?: false

        private fun free(wanted: File): File {
            var file = wanted
            var number = 1
            while (file.exists()) {
                val name = "${wanted.name.substringBeforeLast('.')} (${++number}).${wanted.name.substringAfterLast('.')}"
                file = File(wanted.parentFile, name)
            }
            return file
        }

        fun video(context: Context, name: String): MediaOutput =
            create(context, name, "video/mp4", Environment.DIRECTORY_MOVIES)

        fun picture(context: Context, name: String): MediaOutput =
            create(context, name, "image/png", Environment.DIRECTORY_PICTURES)

        /** True when saving needs the runtime storage permission first. */
        val needsWritePermission: Boolean get() = Build.VERSION.SDK_INT < 29

        private fun create(context: Context, name: String, mime: String, directory: String): MediaOutput {
            val folder = context.getString(R.string.app_name)
            if (Build.VERSION.SDK_INT >= 29) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, "$directory/$folder")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val collection = if (mime.startsWith("video/")) {
                    MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                }
                val uri = context.contentResolver.insert(collection, values) ?: throw IOException("insert failed")
                remember(context, uri.toString(), mime)
                return MediaOutput(context, mime, uri, null, null)
            }
            @Suppress("DEPRECATION")
            val parent = File(Environment.getExternalStoragePublicDirectory(directory), folder)
            if (!parent.isDirectory && !parent.mkdirs()) throw IOException("cannot create $parent")
            val part = File(parent, ".${System.nanoTime()}.part")
            remember(context, part.path, mime)
            return MediaOutput(context, mime, null, part, File(parent, name))
        }
    }
}
