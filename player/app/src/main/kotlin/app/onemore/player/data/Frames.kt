package app.onemore.player.data

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.util.LruCache
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicInteger

/** Still pictures out of one video. Blocking; one caller thread at a time. */
interface FrameGrabber {
    /** [exact] decodes up to the very frame; otherwise the nearest keyframe is used, which is fast. */
    fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap?
    fun close()
}

fun interface FrameGrabberFactory {
    fun open(uri: String): FrameGrabber
}

class RetrieverGrabber(context: Context, uri: String) : FrameGrabber {
    private var retriever: MediaMetadataRetriever? = MediaMetadataRetriever()

    init {
        try {
            retriever?.setDataSource(context, Uri.parse(uri))
        } catch (e: RuntimeException) {
            close()
        }
    }

    override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap? {
        val source = retriever ?: return null
        val option = if (exact) MediaMetadataRetriever.OPTION_CLOSEST else MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        return try {
            when {
                maxWidth <= 0 -> source.getFrameAtTime(timeMs * 1000, option)
                Build.VERSION.SDK_INT >= 27 -> source.getScaledFrameAtTime(timeMs * 1000, option, maxWidth, maxHeight)
                else -> source.getFrameAtTime(timeMs * 1000, option)?.let { scaleInto(it, maxWidth, maxHeight) }
            }
        } catch (e: RuntimeException) {
            null
        } catch (e: OutOfMemoryError) {
            null
        }
    }

    override fun close() {
        runCatching { retriever?.release() }
        retriever = null
    }
}

/** Shrinks a full-size frame right away; holding many of them would exhaust a small phone. */
internal fun scaleInto(source: Bitmap, maxWidth: Int, maxHeight: Int): Bitmap {
    val factor = minOf(maxWidth.toFloat() / source.width, maxHeight.toFloat() / source.height)
    if (factor >= 1f) return source
    val scaled = Bitmap.createScaledBitmap(
        source,
        (source.width * factor).toInt().coerceAtLeast(1),
        (source.height * factor).toInt().coerceAtLeast(1),
        true,
    )
    if (scaled !== source) source.recycle()
    return scaled
}

/**
 * Frames for one video, loaded on a background thread and cached in memory and on disk. Grids ask
 * for many frames; the seek preview only ever wants the newest one.
 */
class FrameLoader(
    private val factory: FrameGrabberFactory,
    private val worker: ExecutorService,
    private val post: (Runnable) -> Unit,
    private val cacheDir: File?,
    val uri: String,
    private val identity: String,
    private val width: Int,
    private val height: Int,
) {
    // At most a sixteenth of the heap, so frames never starve playback on small phones.
    private val memory = object : LruCache<Long, Bitmap>(
        minOf(MEMORY_BYTES.toLong(), Runtime.getRuntime().maxMemory() / 16).toInt(),
    ) {
        override fun sizeOf(key: Long, value: Bitmap) = value.byteCount
    }
    private var grabber: FrameGrabber? = null
    private var failures = 0

    /** The phone cannot decode frames next to the playing video; stop trying. */
    @Volatile var broken = false
        private set
    private val previewGeneration = AtomicInteger()

    @Volatile private var closed = false

    fun cached(timeMs: Long): Bitmap? = memory.get(timeMs)

    /** Queues one frame of a grid; [wanted] is checked on the worker just before the slow part. */
    fun load(timeMs: Long, wanted: () -> Boolean, done: (Bitmap) -> Unit) {
        cached(timeMs)?.let {
            done(it)
            return
        }
        submit {
            if (!wanted()) return@submit
            val bitmap = fetch(timeMs) ?: return@submit
            post(Runnable { if (!closed) done(bitmap) })
        }
    }

    /** For scrubbing: requests made stale by a newer one are dropped unanswered. */
    fun preview(timeMs: Long, done: (Bitmap) -> Unit) {
        val generation = previewGeneration.incrementAndGet()
        val bucket = timeMs / PREVIEW_STEP_MS * PREVIEW_STEP_MS
        cached(bucket)?.let {
            done(it)
            return
        }
        submit {
            if (generation != previewGeneration.get()) return@submit
            val bitmap = fetch(bucket) ?: return@submit
            post(Runnable { if (!closed && generation == previewGeneration.get()) done(bitmap) })
        }
    }

    private fun submit(task: () -> Unit) {
        if (closed || worker.isShutdown) return
        worker.execute { if (!closed) task() }
    }

    private fun fetch(timeMs: Long): Bitmap? {
        memory.get(timeMs)?.let { return it }
        val file = cacheDir?.let { File(it, "${identity.hashCode().toUInt()}_${identity.length}_$timeMs.jpg") }
        if (file != null && file.isFile) {
            android.graphics.BitmapFactory.decodeFile(file.path)?.let {
                memory.put(timeMs, it)
                return it
            }
        }
        if (broken) return null
        val bitmap = try {
            val source = grabber ?: factory.open(uri).also { grabber = it }
            source.frame(timeMs, width, height, exact = false)
        } catch (e: Exception) {
            null
        } catch (e: OutOfMemoryError) {
            memory.evictAll()
            null
        }
        if (bitmap == null) {
            if (++failures >= MAX_FAILURES) broken = true
            return null
        }
        failures = 0
        memory.put(timeMs, bitmap)
        if (file != null) {
            runCatching {
                cacheDir?.mkdirs()
                file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 80, it) }
            }
        }
        return bitmap
    }

    fun close() {
        if (closed) return
        closed = true
        previewGeneration.incrementAndGet()
        if (!worker.isShutdown) {
            worker.execute {
                grabber?.close()
                grabber = null
            }
        }
    }

    companion object {
        private const val MEMORY_BYTES = 24 * 1024 * 1024
        private const val PREVIEW_STEP_MS = 500L
        private const val DISK_FILES = 600
        private const val MAX_FAILURES = 3

        /** Keeps the disk cache bounded; call on a background thread. */
        fun trim(cacheDir: File) {
            val files = cacheDir.listFiles() ?: return
            if (files.size <= DISK_FILES) return
            files.sortedBy { it.lastModified() }.take(files.size - DISK_FILES / 2).forEach { it.delete() }
        }
    }
}
