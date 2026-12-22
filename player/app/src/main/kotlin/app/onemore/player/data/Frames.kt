package app.onemore.player.data

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.util.LruCache
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs

/** Still pictures out of one video. Blocking; one caller thread at a time. */
interface FrameGrabber {
    /** [exact] decodes up to the very frame; otherwise the nearest keyframe is used, which is fast. */
    fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap?
    fun close()

    /** No more frames are waiting: let go of what playback might need. */
    fun idle() = Unit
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

/**
 * Checks every picture of the first way for being broken and then takes the second. A video that
 * needed the second way once is not tried the first way again.
 */
class CheckedGrabbers(
    private val first: FrameGrabberFactory,
    private val second: FrameGrabberFactory,
) : FrameGrabberFactory {
    private val troubled: MutableSet<String> = ConcurrentHashMap.newKeySet()

    override fun open(uri: String): FrameGrabber = object : FrameGrabber {
        private var usual: FrameGrabber? = null
        private var spare: FrameGrabber? = null

        override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap? {
            if (uri !in troubled) {
                val source = usual ?: first.open(uri).also { usual = it }
                val bitmap = source.frame(timeMs, maxWidth, maxHeight, exact) ?: return null
                if (!isBroken(bitmap)) return bitmap
                bitmap.recycle()
            }
            val source = spare ?: second.open(uri).also { spare = it }
            // An empty cell is better than a grey one.
            val bitmap = source.frame(timeMs, maxWidth, maxHeight, exact)?.takeUnless(::isBroken) ?: return null
            troubled += uri
            return bitmap
        }

        override fun idle() {
            spare?.idle()
        }

        override fun close() {
            usual?.close()
            spare?.close()
            usual = null
            spare = null
        }
    }
}

internal fun isBroken(bitmap: Bitmap): Boolean {
    // A picture in graphics memory has to be copied out before it can be read.
    val readable = if (bitmap.config == Bitmap.Config.HARDWARE) {
        bitmap.copy(Bitmap.Config.ARGB_8888, false) ?: return false
    } else {
        bitmap
    }
    return isBrokenGrey(readable.width, readable.height, readable::getPixel)
}

/**
 * What a decoder leaves where it decoded nothing: one flat mid-grey, from somewhere high up down to
 * the bottom edge. Real scenes that dull are neither that flat nor exactly that grey.
 */
internal fun isBrokenGrey(width: Int, height: Int, pixel: (Int, Int) -> Int): Boolean {
    val columns = minOf(width, 32)
    val rows = minOf(height, 48)
    if (columns <= 0 || rows <= 0) return false
    val lowest = intArrayOf(255, 255, 255)
    val highest = intArrayOf(0, 0, 0)
    var grey = 0
    for (row in rows - 1 downTo 0) {
        val y = ((2 * row + 1) * height) / (2 * rows)
        var matching = 0
        val low = lowest.copyOf()
        val high = highest.copyOf()
        for (column in 0 until columns) {
            val colour = pixel(((2 * column + 1) * width) / (2 * columns), y)
            val channels = intArrayOf(colour shr 16 and 255, colour shr 8 and 255, colour and 255)
            if (channels.any { abs(it - 128) > GREY_TOLERANCE }) continue
            matching++
            for (i in 0..2) {
                low[i] = minOf(low[i], channels[i])
                high[i] = maxOf(high[i], channels[i])
            }
        }
        // The half-decoded row above the grey has stray values of its own: it does not count.
        if (matching * 20 < columns * 19) break
        low.copyInto(lowest)
        high.copyInto(highest)
        grey++
    }
    return grey * 5 >= rows * 3 && (0..2).all { highest[it] - lowest[it] <= GREY_SPREAD }
}

// Wide enough for 16-bit bitmaps, which store mid-grey as 132, 130, 132.
private const val GREY_TOLERANCE = 6
private const val GREY_SPREAD = 8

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
    private val waiting = AtomicInteger()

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
        waiting.incrementAndGet()
        worker.execute {
            if (!closed) task()
            if (waiting.decrementAndGet() == 0) grabber?.idle()
        }
    }

    private fun fetch(timeMs: Long): Bitmap? {
        memory.get(timeMs)?.let { return it }
        val file = cacheDir?.let { File(it, "$CACHE_VERSION${identity.hashCode().toUInt()}_${identity.length}_$timeMs.jpg") }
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

        // Earlier versions may have saved grey pictures; this name leaves those unread.
        private const val CACHE_VERSION = "v2_"

        /** Keeps the disk cache bounded; call on a background thread. */
        fun trim(cacheDir: File) {
            val files = cacheDir.listFiles() ?: return
            if (files.size <= DISK_FILES) return
            files.sortedBy { it.lastModified() }.take(files.size - DISK_FILES / 2).forEach { it.delete() }
        }
    }
}
