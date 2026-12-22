package app.onemore.player.data

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.OperationCanceledException
import android.util.LruCache
import android.util.Size
import android.widget.ImageView
import java.util.concurrent.ExecutorService
import java.util.concurrent.Future

fun interface ThumbnailSource {
    fun load(uri: String, width: Int, height: Int, signal: CancellationSignal): Bitmap?
}

class SystemThumbnails(private val context: Context) : ThumbnailSource {
    override fun load(uri: String, width: Int, height: Int, signal: CancellationSignal): Bitmap? = try {
        val bitmap = if (Build.VERSION.SDK_INT >= 29) {
            context.contentResolver.loadThumbnail(Uri.parse(uri), Size(width, height), signal)
        } else {
            decode(uri, width, height, signal)
        }
        // The system's thumbnails come from the same retriever, grey frames included.
        if (bitmap == null || !isBroken(bitmap)) bitmap else again(uri, width, height, signal)
    } catch (e: OperationCanceledException) {
        null
    } catch (e: Exception) {
        // Damaged files and vanished entries have no thumbnail.
        null
    } catch (e: OutOfMemoryError) {
        null
    }

    private fun again(uri: String, width: Int, height: Int, signal: CancellationSignal): Bitmap? {
        signal.throwIfCanceled()
        val grabber = CodecGrabber(context, uri)
        return try {
            // The middle, as the system does: the start of a film is often black.
            grabber.frame(grabber.durationMs / 2, width, height, exact = false)?.takeUnless(::isBroken)
        } finally {
            grabber.close()
        }
    }

    private fun decode(uri: String, width: Int, height: Int, signal: CancellationSignal): Bitmap? {
        signal.throwIfCanceled()
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(context, Uri.parse(uri))
            signal.throwIfCanceled()
            retriever.getFrameAtTime(1_000_000)?.let { scaleInto(it, width, height) }
        } finally {
            retriever.release()
        }
    }
}

/** Fills image views in the background and cancels work for views that got reused. */
class ThumbnailLoader(
    private val source: ThumbnailSource,
    private val worker: ExecutorService,
    private val post: (Runnable) -> Unit,
) {
    private class Job(val uri: String, val signal: CancellationSignal) {
        var task: Future<*>? = null
    }

    private val cache = object : LruCache<String, Bitmap>((Runtime.getRuntime().maxMemory() / 8).toInt()) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }

    fun bind(view: ImageView, uri: String, width: Int, height: Int) {
        val running = view.tag as? Job
        if (running?.uri == uri) return
        cancel(view)
        val cached = cache.get(uri)
        view.setImageBitmap(cached)
        val job = Job(uri, CancellationSignal())
        view.tag = job
        if (cached != null || worker.isShutdown) return
        job.task = worker.submit {
            if (job.signal.isCanceled) return@submit
            val bitmap = source.load(uri, width, height, job.signal) ?: return@submit
            cache.put(uri, bitmap)
            post(Runnable { if (view.tag === job) view.setImageBitmap(bitmap) })
        }
    }

    fun cancel(view: ImageView) {
        val job = view.tag as? Job ?: return
        job.signal.cancel()
        job.task?.cancel(false)
        view.tag = null
    }
}
