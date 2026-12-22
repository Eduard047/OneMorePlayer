package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import kotlin.random.Random

private const val W = 192
private const val H = 108

private fun grey(level: Int): Int = (0xFF shl 24) or (level shl 16) or (level shl 8) or level

private fun frame(level: (x: Int, y: Int) -> Int) =
    BlackBars.Frame(W, H, IntArray(W * H) { grey(level(it % W, it / W).coerceIn(0, 255)) })

/** A picture that differs from frame to frame, with [top] rows and [side] columns of bar. */
private fun boxed(n: Int, top: Int = 0, side: Int = 0, noise: Int = 0, level: Int = 90, bottom: Int = top): BlackBars.Frame {
    val random = Random(n)
    return frame { x, y ->
        val black = y < top || y >= H - bottom || x < side || x >= W - side
        val dirt = if (noise > 0) random.nextInt(noise) else 0
        if (black) dirt else level + (x * (n % 3 + 1) + y * 2 + n * 23) % 120 + dirt
    }
}

class BlackBarsTest {
    private fun frames(make: (Int) -> BlackBars.Frame) = List(10, make)

    @Test
    fun letterboxAndPillarbox() {
        val letterbox = BlackBars.detect(frames { boxed(it, top = 14) })!!
        assertEquals(14f / H, letterbox.top, 0.001f)
        assertEquals(0f, letterbox.side, 0f)
        val pillarbox = BlackBars.detect(frames { boxed(it, side = 24) })!!
        assertEquals(24f / W, pillarbox.side, 0.001f)
        assertEquals(0f, pillarbox.top, 0f)
        assertNotNull(BlackBars.detect(frames { boxed(it, top = 10, side = 20) }))
        assertNotNull(BlackBars.detect(frames { boxed(it, side = 65) }))
    }

    @Test
    fun noiseInTheBarsIsTolerated() {
        val bars = BlackBars.detect(frames { boxed(it, top = 14, noise = 18) })!!
        assertEquals(14f / H, bars.top, 0.001f)
    }

    @Test
    fun aFullPictureHasNone() {
        assertNull(BlackBars.detect(frames { boxed(it) }))
        assertFalse(BlackBars.possible(boxed(1)))
        assertTrue(BlackBars.possible(boxed(1, top = 14)))
    }

    @Test
    fun darkScenesProveNothing() {
        assertNull("all black", BlackBars.detect(frames { frame { _, _ -> 0 } }))
        // A night shot: a little light in the middle, moving.
        assertNull("night", BlackBars.detect(frames { n -> frame { x, y ->
            if ((x - 60 - n * 7) * (x - 60 - n * 7) + (y - 54) * (y - 54) < 200) 200 else 8
        } }))
        assertNull("dim all over", BlackBars.detect(frames { n -> frame { x, y -> 10 + (x + y + n * 9) % 24 } }))
        assertNull("noisy black", BlackBars.detect(frames { n -> val r = Random(n); frame { _, _ -> r.nextInt(24) } }))
        // Dark frames among clearly boxed ones neither add to the proof nor take from it.
        assertNotNull(BlackBars.detect(frames { if (it < 4) frame { _, _ -> 0 } else boxed(it, top = 14) }))
        assertNull("too little proof", BlackBars.detect(frames { if (it < 7) frame { _, _ -> 0 } else boxed(it, top = 14) }))
    }

    @Test
    fun aDarkSkyOrAFadingEdgeIsNotABar() {
        assertNull("top only", BlackBars.detect(frames { boxed(it, top = 20, bottom = 0) }))
        assertNull("unequal", BlackBars.detect(frames { boxed(it, top = 30, bottom = 8) }))
        // Edges that move with the scene.
        assertNull("moving", BlackBars.detect(frames { boxed(it, top = 8 + it * 2) }))
        assertNull("fading", BlackBars.detect(frames { n -> frame { _, y ->
            val fromEdge = minOf(y, H - 1 - y)
            minOf(150, fromEdge * 3 + n)
        } }))
    }

    @Test
    fun oneFrameWithPictureInTheBarsEndsIt() {
        assertNull("changing format", BlackBars.detect(frames { if (it == 6) boxed(it) else boxed(it, top = 14) }))
        // A subtitle printed on the lower bar.
        assertNull("subtitle", BlackBars.detect(frames { n ->
            val picture = boxed(n, top = 14)
            if (n == 3) for (x in 60 until 130) picture.luma[(H - 6) * W + x] = 230
            picture
        }))
        assertNull("narrower bars once", BlackBars.detect(frames { boxed(it, top = if (it == 2) 8 else 14) })?.takeIf { it.top > 9f / H })
    }

    @Test
    fun theSamePictureAgainIsNotSeveralFrames() {
        assertNull(BlackBars.detect(List(10) { boxed(1, top = 14) }))
        assertNull(BlackBars.detect(List(5) { boxed(it, top = 14) }))
    }

    @Test
    fun cuttingKeepsTheWholePicture() {
        val zoom = Zoom()
        // 16:9 video on a 20:9 screen with bars of 2.39:1: limited by the width, so 1.25.
        zoom.setGeometry(2000f, 900f, 16f / 9)
        val bars = Bars(top = 0.128f, side = 0f)
        assertEquals(1.25f, zoom.cropScale(bars), 0.01f)
        zoom.removeBars(bars)
        assertEquals(ZoomMode.CROP, zoom.mode)
        // Turned upright there is nothing to gain, and nothing is cut.
        zoom.setGeometry(900f, 2000f, 16f / 9)
        assertEquals(1f, zoom.scale, 0.001f)
    }
}

class CueDelayTest {
    @Test
    fun cuesShowLaterByTheDelay() {
        val delay = CueDelay<String>()
        delay.push(1_000, "one")
        delay.push(3_000, "")
        delay.push(5_000, "two")
        assertNull(delay.at(1_000, 500))
        assertEquals("one", delay.at(1_500, 500))
        assertEquals("one", delay.at(3_400, 500))
        assertEquals("", delay.at(3_500, 500))
        assertEquals("two", delay.at(5_500, 500))
    }

    @Test
    fun goingBackForgetsWhatWasNotedLater() {
        val delay = CueDelay<String>()
        delay.push(8_000, "late")
        delay.push(2_000, "early")
        assertEquals("early", delay.at(9_000, 100))
        delay.clear()
        assertNull(delay.at(9_000, 100))
    }
}

class FailureReportTest {
    @get:Rule val folder = TemporaryFolder()

    private val secret = "/storage/emulated/0/Movies/Семейный отпуск.mp4"

    private fun failure() = IllegalStateException("cannot open $secret", java.io.FileNotFoundException(secret))

    @Test
    fun theReportHasTheTraceButNoMessagesOrNames() {
        val journal = Journal()
        journal.add(1_000, "ready play")
        journal.videoDecoder = "c2.qti.hevc.decoder"
        val report = FailureReport.build("One More 1.2 (3)", journal, 3_000, listOf("x  error IO"), failure())
        assertTrue("One More 1.2 (3)" in report)
        assertTrue("java.lang.IllegalStateException" in report)
        assertTrue("Причина: java.io.FileNotFoundException" in report)
        assertTrue("-2 с  ready play" in report)
        assertTrue("c2.qti.hevc.decoder" in report)
        assertTrue("x  error IO" in report)
        assertFalse("storage" in report)
        assertFalse("отпуск" in report)
        assertEquals("a.b", FailureReport.word("a./b"))
    }

    @Test
    fun aCrashIsSavedAndStillReachesTheSystem() {
        var passed: Throwable? = null
        var saved = 0
        val handler = CrashHandler({ _, e -> passed = e }) { saved++ }
        val error = failure()
        handler.uncaughtException(Thread.currentThread(), error)
        assertSame(error, passed)
        // A second crash meanwhile goes straight on: no loop, and the first report stays.
        handler.uncaughtException(Thread.currentThread(), RuntimeException())
        assertEquals(1, saved)
        // A report that cannot be written must not hide the crash either.
        passed = null
        CrashHandler({ _, e -> passed = e }) { throw OutOfMemoryError() }.uncaughtException(Thread.currentThread(), error)
        assertSame(error, passed)
    }

    @Test
    fun aNewCrashIsOfferedOnceAndKept() {
        val files = ReportFiles(folder.newFolder())
        assertFalse(files.takeNewCrash())
        assertNull(files.lastCrash())
        files.writeCrash("boom")
        assertTrue(files.takeNewCrash())
        assertFalse(files.takeNewCrash())
        assertEquals("boom", files.lastCrash())
        repeat(15) { files.addError("e$it") }
        assertEquals(10, files.errors().size)
        assertEquals("e14", files.errors().last())
    }
}
