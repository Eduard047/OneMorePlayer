package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SeekAndFormatTest {
    @Test
    fun tapSeriesAddsToTheTargetNotToTheLaggingPosition() {
        val series = SeekAccumulator()
        assertEquals(70_000, series.tap(1, 10_000, 60_000, 600_000).targetMs)
        // The player still reports the old position.
        assertEquals(80_000, series.tap(1, 10_000, 60_000, 600_000).targetMs)
        assertEquals(90_000, series.tap(1, 10_000, 71_000, 600_000).targetMs)
        assertEquals(60_000L to 90_000L, series.finish())
        assertNull(series.finish())
    }

    @Test
    fun changingSidesStartsFromTheTarget() {
        val series = SeekAccumulator()
        series.tap(1, 10_000, 60_000, 600_000)
        series.tap(1, 10_000, 60_000, 600_000)
        val back = series.tap(-1, 10_000, 60_000, 600_000)
        assertEquals(70_000, back.targetMs)
        assertEquals(10_000, back.shiftedMs)
    }

    @Test
    fun seriesStaysInsideTheVideoAndCanBeReset() {
        val series = SeekAccumulator()
        assertEquals(0, series.tap(-1, 10_000, 4_000, 30_000).targetMs)
        assertEquals(0, series.tap(-1, 10_000, 4_000, 30_000).targetMs)
        series.reset()
        assertEquals(30_000, series.tap(1, 10_000, 25_000, 30_000).targetMs)
        series.reset()
        // Unknown duration: only the start is a limit.
        assertEquals(1_010_000, series.tap(1, 10_000, 1_000_000, 0).targetMs)
    }

    @Test
    fun scrubbingGetsFinerAsTheFingerIsLifted() {
        val scrubber = FineScrubber(halfAtPx = 50f, quarterAtPx = 100f)
        assertEquals(50_000, scrubber.start(x = 110f, barLeft = 10f, barWidth = 200f, durationMs = 100_000))
        assertEquals(60_000, scrubber.move(130f, liftPx = 0f))
        assertEquals(65_000, scrubber.move(150f, liftPx = 60f))
        assertEquals(0.5f, scrubber.rate)
        assertEquals(67_500, scrubber.move(170f, liftPx = 200f))
        assertEquals(0.25f, scrubber.rate)
        assertEquals(100_000, scrubber.move(5_000f, liftPx = 0f))
        assertEquals(0, scrubber.move(-5_000f, liftPx = 0f))
    }

    @Test
    fun undoIsOfferedFromThirtySeconds() {
        assertFalse(UndoSeek.shouldOffer(10_000, 39_999))
        assertTrue(UndoSeek.shouldOffer(10_000, 40_000))
        assertTrue(UndoSeek.shouldOffer(90_000, 10_000))
    }

    @Test
    fun times() {
        assertEquals("0:00", formatTime(-5))
        assertEquals("0:07", formatTime(7_999))
        assertEquals("12:35", formatTime(755_000))
        assertEquals("1:02:03", formatTime(3_723_000))
        assertEquals("+0:42", formatDelta(42_000))
        assertEquals("−1:05", formatDelta(-65_000))
        assertEquals("−0:00", formatRemaining(90_000, 60_000))
    }

    @Test
    fun speedsAndShifts() {
        assertEquals("1×", formatSpeed(1f))
        assertEquals("0,5×", formatSpeed(0.5f))
        assertEquals("1,25×", formatSpeed(1.25f))
        assertEquals("1,05×", formatSpeed(1.05f))
        assertEquals("0,0", formatShift(0))
        assertEquals("+0,3", formatShift(300))
        assertEquals("−1,0", formatShift(-1_000))
    }

    @Test
    fun fileSizes() {
        assertEquals("999 Б", formatSize(999))
        assertEquals("88 МБ", formatSize(88_000_000))
        assertEquals("1,3 ГБ", formatSize(1_300_000_000))
        assertEquals("2 ГБ", formatSize(2_000_000_000))
        assertEquals("1 МБ", formatSize(999_900))
        assertEquals("734 МБ", formatSize(734_000_000))
    }

    @Test
    fun speedSnapsToSteps() {
        assertEquals(1f, Speed.snap(Float.NaN))
        assertEquals(0.25f, Speed.snap(0f))
        assertEquals(4f, Speed.snap(9f))
        assertEquals(1.35f, Speed.snap(1.3499f))
        for (step in 0..Speed.STEPS) assertEquals(step, Speed.toStep(Speed.fromStep(step)))
    }

    @Test
    fun volumeGoesPastFullWithAmplification() {
        val volume = VolumeLevel(0.5f)
        assertEquals(8, volume.streamIndex(15))
        assertEquals(0, volume.boostMillibels)
        assertTrue(volume.dragTo(1.2f))
        assertEquals(15, volume.streamIndex(15))
        assertEquals(120, volume.percent)
        assertFalse(volume.dragTo(1.3f))
        assertTrue(volume.dragTo(5f))
        assertEquals(602, volume.boostMillibels)
        assertFalse(volume.dragTo(6f))
        assertTrue(volume.dragTo(-1f))
    }
}
