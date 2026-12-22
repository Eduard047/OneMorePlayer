package app.onemore.player.data

import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

private const val W = 160
private const val H = 90
private val GREY = Color.rgb(128, 128, 128)

private fun rgb(value: Int) = Color.rgb(value, value, value)

private fun picture(colour: (Int, Int) -> Int): Bitmap =
    Bitmap.createBitmap(IntArray(W * H) { colour(it % W, it / W) }, W, H, Bitmap.Config.ARGB_8888)

private fun grey() = picture { _, y -> if (y < 3) Color.rgb(200, 80, 40) else GREY }
private fun good() = picture { x, _ -> Color.rgb(x, 90, 40) }

/** Hands out what [next] says and counts what was asked of it. */
private class Source(var next: () -> Bitmap?) : FrameGrabberFactory {
    var opened = 0
    var asked = 0
    var idled = 0
    var closed = 0
    override fun open(uri: String): FrameGrabber {
        opened++
        return object : FrameGrabber {
            override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap? {
                asked++
                return next()
            }

            override fun idle() {
                idled++
            }

            override fun close() {
                closed++
            }
        }
    }
}

private class Queued : AbstractExecutorService() {
    val tasks = ArrayDeque<Runnable>()
    override fun execute(command: Runnable) = tasks.addLast(command)
    fun run() {
        while (tasks.isNotEmpty()) tasks.removeFirst().run()
    }

    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

@RunWith(RobolectricTestRunner::class)
class FramesTest {
    private fun broken(colour: (Int, Int) -> Int) = isBrokenGrey(W, H, colour)

    // region the grey check

    @Test
    fun aStripOfPictureOverFlatGreyIsBroken() {
        assertTrue(broken { _, y -> if (y < 4) Color.RED else GREY })
        assertTrue(broken { _, _ -> GREY })
        // The same grey in a 16-bit bitmap.
        assertTrue(broken { _, y -> if (y < 4) Color.RED else Color.rgb(132, 130, 132) })
        assertTrue(isBroken(grey()))
        // Under the strip a half-decoded row, grey only in places and not quite.
        assertTrue(
            broken { x, y ->
                when {
                    y >= 12 -> GREY
                    x % 4 == 0 -> Color.RED
                    else -> rgb(if (x % 2 == 0) 123 else 133)
                }
            },
        )
    }

    @Test
    fun ordinaryScenesAreNotBroken() {
        assertFalse(broken { _, _ -> Color.BLACK })
        assertFalse(broken { _, _ -> Color.WHITE })
        assertFalse(broken { x, y -> rgb((x + y) % 24) })
        assertFalse(broken { _, _ -> Color.rgb(128, 40, 40) })
        assertFalse(broken { _, _ -> Color.rgb(150, 128, 110) })
        assertFalse(broken { _, _ -> rgb(180) })
        assertFalse(broken { _, _ -> rgb(100) })
        // A fade: everything dimmed, nothing flat.
        assertFalse(broken { x, y -> rgb((x + y) / 4) })
        // A grey wall has grain.
        assertFalse(broken { x, y -> rgb(118 + (x * 7 + y * 13) % 21) })
        assertFalse(isBroken(good()))
    }

    @Test
    fun greyThatDoesNotReachTheBottomOrFillsLittleIsNotBroken() {
        assertFalse(broken { _, y -> if (y < 70) GREY else Color.BLUE })
        assertFalse(broken { _, y -> if (y < H / 2) Color.BLUE else GREY })
        assertFalse(broken { x, _ -> if (x < W / 4) Color.BLUE else GREY })
    }

    // endregion

    // region the second way

    @Test
    fun aGoodPictureNeverOpensTheDecoder() {
        val usual = Source { good() }
        val spare = Source { good() }
        val grabber = CheckedGrabbers(usual, spare).open("a")
        assertNotNull(grabber.frame(0, W, H, false))
        assertEquals(0, spare.opened)
    }

    @Test
    fun aBrokenPictureIsDecodedAgainAndTheVideoRemembered() {
        val usual = Source { grey() }
        val spare = Source { good() }
        val checked = CheckedGrabbers(usual, spare)
        val grabber = checked.open("a")
        assertFalse(isBroken(grabber.frame(0, W, H, false)!!))
        assertNotNull(grabber.frame(1_000, W, H, false))
        assertEquals(1, usual.asked)
        assertEquals(2, spare.asked)
        assertEquals(1, spare.opened)
        grabber.idle()
        grabber.close()
        assertEquals(1, spare.idled)
        assertEquals(1, usual.closed)
        assertEquals(1, spare.closed)
        // The next grabber of the same video goes straight to the decoder, another video does not.
        assertNotNull(checked.open("a").frame(0, W, H, false))
        assertEquals(1, usual.opened)
        assertNotNull(checked.open("b").frame(0, W, H, false))
        assertEquals(2, usual.opened)
    }

    @Test
    fun whenBothWaysFailThereIsNoPicture() {
        val usual = Source { grey() }
        val spare = Source { null }
        val grabber = CheckedGrabbers(usual, spare).open("a")
        assertNull(grabber.frame(0, W, H, false))
        spare.next = { grey() }
        assertNull(grabber.frame(0, W, H, false))
        // Nothing worked yet, so the usual way still gets its turn.
        assertEquals(2, usual.asked)
    }

    @Test
    fun noPictureAtAllStaysNoPicture() {
        val spare = Source { good() }
        assertNull(CheckedGrabbers(Source { null }, spare).open("a").frame(0, W, H, false))
        assertEquals(0, spare.opened)
    }

    // endregion

    // region the loader

    private fun loader(grabbers: FrameGrabberFactory, worker: Queued, directory: File) =
        FrameLoader(grabbers, worker, { it.run() }, directory, "a", "item", W, H)

    private fun directory(name: String) =
        File(RuntimeEnvironment.getApplication().cacheDir, name).apply {
            deleteRecursively()
            mkdirs()
        }

    @Test
    fun aBrokenFrameIsNeitherShownNorSaved() {
        val directory = directory("broken")
        val worker = Queued()
        var shown = 0
        loader(CheckedGrabbers(Source { grey() }, Source { null }), worker, directory)
            .load(0, wanted = { true }) { shown++ }
        worker.run()
        assertEquals(0, shown)
        assertEquals(0, directory.listFiles()!!.size)
    }

    @Test
    fun picturesSavedByEarlierVersionsAreNotShown() {
        val directory = directory("old")
        val old = File(directory, "${"item".hashCode().toUInt()}_4_0.jpg")
        old.outputStream().use { grey().compress(Bitmap.CompressFormat.JPEG, 80, it) }
        val worker = Queued()
        val source = Source { good() }
        var shown: Bitmap? = null
        loader(source, worker, directory).load(0, wanted = { true }) { shown = it }
        worker.run()
        assertEquals(1, source.asked)
        assertFalse(isBroken(shown!!))
    }

    @Test
    fun theDecoderIsLetGoOnceNothingIsWaiting() {
        val worker = Queued()
        val source = Source { good() }
        val loader = loader(source, worker, directory("idle"))
        for (time in 0L..2L) loader.load(time * 1_000, wanted = { true }) {}
        worker.tasks.removeFirst().run()
        worker.tasks.removeFirst().run()
        assertEquals(0, source.idled)
        worker.run()
        assertEquals(1, source.idled)
    }

    // endregion

    // region colours

    private fun plane(vararg values: Int, rowStride: Int = values.size, pixelStride: Int = 1) =
        YuvPlane(ByteBuffer.wrap(ByteArray(values.size) { values[it].toByte() }), rowStride, pixelStride)

    private fun one(y: Int, u: Int, v: Int, fullRange: Boolean, standard: Int) = yuvToArgb(
        plane(y, y, y, y, rowStride = 2), plane(u), plane(v),
        0, 0, 2, 2, 1, 1, 0, fullRange, standard,
    )[0]

    private fun assertColour(r: Int, g: Int, b: Int, actual: Int) {
        val got = listOf(Color.red(actual), Color.green(actual), Color.blue(actual))
        assertTrue("$got", listOf(r, g, b).zip(got).all { (a, c) -> kotlin.math.abs(a - c) <= 2 })
    }

    @Test
    fun rangeAndMatrixAreRespected() {
        val bt601 = MediaFormat.COLOR_STANDARD_BT601_NTSC
        val bt709 = MediaFormat.COLOR_STANDARD_BT709
        assertColour(0, 0, 0, one(16, 128, 128, false, bt601))
        assertColour(255, 255, 255, one(235, 128, 128, false, bt601))
        assertColour(16, 16, 16, one(16, 128, 128, true, bt601))
        assertColour(255, 0, 0, one(81, 90, 240, false, bt601))
        assertColour(255, 0, 0, one(63, 102, 240, false, bt709))
        assertColour(255, 0, 0, one(74, 97, 240, false, MediaFormat.COLOR_STANDARD_BT2020))
        assertColour(254, 0, 0, one(76, 85, 255, true, bt601))
    }

    /** 4x2 picture with padded rows and interleaved chroma, as decoders hand it out. */
    private fun greys(left: Int, width: Int, outWidth: Int, outHeight: Int, rotation: Int): List<Int> {
        val luma = plane(10, 20, 30, 40, 0, 0, 50, 60, 70, 80, 0, 0, rowStride = 6)
        val chroma = plane(128, 0, 128, 0, rowStride = 4, pixelStride = 2)
        return yuvToArgb(
            luma, chroma, chroma, left, 0, width, 2, outWidth, outHeight, rotation,
            fullRange = true, standard = MediaFormat.COLOR_STANDARD_BT709,
        ).map { Color.red(it) }
    }

    @Test
    fun stridesCropAndRotationAreRespected() {
        assertEquals(listOf(10, 20, 30, 40, 50, 60, 70, 80), greys(0, 4, 4, 2, 0))
        assertEquals(listOf(30, 40, 70, 80), greys(2, 2, 2, 2, 0))
        assertEquals(listOf(50, 10, 60, 20, 70, 30, 80, 40), greys(0, 4, 2, 4, 90))
        assertEquals(listOf(80, 70, 60, 50, 40, 30, 20, 10), greys(0, 4, 4, 2, 180))
        assertEquals(listOf(40, 80, 30, 70, 20, 60, 10, 50), greys(0, 4, 2, 4, 270))
        // Half the size: each pixel is the mean of its four.
        assertEquals(listOf(35, 55), greys(0, 4, 2, 1, 0))
    }

    // endregion
}
