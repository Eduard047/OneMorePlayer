package app.onemore.player.data

import android.graphics.Bitmap
import app.onemore.player.core.Bars
import app.onemore.player.core.BlackBars
import java.util.concurrent.ExecutorService

/**
 * Looks for burned-in bars in frames spread over one video. Each frame is its own task on the frame
 * worker, so that previews get in between. The first full picture, the first failure or the time
 * limit ends the search, without a word.
 */
class BarScan(
    private val factory: FrameGrabberFactory,
    private val worker: ExecutorService,
    private val uri: String,
    private val durationMs: Long,
    private val landscape: Boolean,
    private val cancelled: () -> Boolean,
    /** Playback is in trouble: the search is not worth its decoder. */
    private val giveUp: () -> Boolean,
    private val now: () -> Long,
    /** Once, on the worker thread; null when there is nothing or the search was cancelled. */
    private val done: (Bars?) -> Unit,
) {
    private val frames = ArrayList<BlackBars.Frame>()
    private var grabber: FrameGrabber? = null

    private var deadline = 0L

    fun start() {
        deadline = now() + TIMEOUT_MS
        next(0)
    }

    private fun over() = giveUp() || now() > deadline

    private fun next(index: Int) {
        if (worker.isShutdown) return
        worker.execute {
            val more = !cancelled() && !over() && runCatching { look(index) }.getOrDefault(false)
            if (more && index + 1 < FRAMES) {
                next(index + 1)
            } else {
                runCatching { grabber?.close() }
                grabber = null
                val whole = more && !over() && !cancelled()
                done(if (whole) runCatching { BlackBars.detect(frames) }.getOrNull() else null)
                frames.clear()
            }
        }
    }

    /** False when the search is over without a result. */
    private fun look(index: Int): Boolean {
        val source = grabber ?: factory.open(uri).also { grabber = it }
        // From 5 to 95 % of the video.
        val time = durationMs * (5 + index * 90 / (FRAMES - 1)) / 100
        val bitmap = source.frame(time, SIZE, SIZE, exact = false) ?: return false
        // A picture that is turned the other way than the video cannot be trusted.
        if ((bitmap.width > bitmap.height) != landscape) return false
        val frame = read(bitmap)
        if (!BlackBars.possible(frame)) return false
        frames += frame
        return true
    }

    private fun read(bitmap: Bitmap): BlackBars.Frame {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        return BlackBars.Frame(bitmap.width, bitmap.height, pixels)
    }

    private companion object {
        const val FRAMES = 10
        const val SIZE = 192
        const val TIMEOUT_MS = 15_000L
    }
}
