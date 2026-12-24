package app.onemore.player.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeaturesTest {
    @Test
    fun filmMapCells() {
        assertArrayEquals(longArrayOf(0, 25, 50, 75), FilmMap.times(100, 4))
        assertEquals(0, FilmMap.times(0, 24).size)
        for (count in FilmMap.DENSITIES) {
            val times = FilmMap.times(2_700_001, count)
            times.forEachIndexed { i, time -> assertEquals(i, FilmMap.cellAt(time, 2_700_001, count)) }
            assertEquals(count - 1, FilmMap.cellAt(2_700_001, 2_700_001, count))
        }
        assertEquals(1f, FilmMap.watched(0, 4, 100, 50))
        assertEquals(0.5f, FilmMap.watched(1, 4, 100, 37), 0.05f)
        assertEquals(0f, FilmMap.watched(3, 4, 100, 50))
    }

    @Test
    fun filmMapFillsATabletWindow() {
        // 24 frames on 10 inches lying down: five across use the height, six would leave a band.
        assertEquals(5, FilmMap.fit(24, 1232, 700, 6).first)
        assertEquals(3, FilmMap.fit(24, 776, 1200, 6).first)
        for (count in FilmMap.DENSITIES) {
            val (columns, cell) = FilmMap.fit(count, 1232, 700, 6)
            val rows = (count + columns - 1) / columns
            assertTrue(columns * cell + (columns - 1) * 6 <= 1232)
            assertTrue(rows * (cell * 9 / 16) + (rows - 1) * 6 <= 700)
        }
    }

    @Test
    fun pinchChangesTheDensity() {
        assertEquals(12, FilmMap.densityAfterPinch(24, 1.5f))
        assertEquals(48, FilmMap.densityAfterPinch(24, 0.6f))
        assertEquals(24, FilmMap.densityAfterPinch(24, 1.1f))
        assertEquals(12, FilmMap.densityAfterPinch(12, 2f))
        assertEquals(48, FilmMap.densityAfterPinch(48, 0.1f))
    }

    private val cues = listOf(Cue(10_000, 12_000, "раз"), Cue(20_000, 23_000, "два"), Cue(30_000, 32_000, "три"))

    @Test
    fun whatDidTheySayGoesBackLineByLine() {
        val replay = Replay()
        assertEquals(Replay.Plan(29_800, 33_000), replay.trigger(33_000, cues, 0))
        assertEquals(Replay.Plan(19_800, 33_000), replay.trigger(30_000, cues, 0))
        assertEquals(Replay.Plan(9_800, 33_000), replay.trigger(20_000, cues, 0))
        assertFalse(replay.isFinished(32_999))
        assertTrue(replay.isFinished(33_000))
        replay.clear()
        assertNull(replay.active)
        assertFalse(replay.isFinished(33_000))
    }

    @Test
    fun replayInTheMiddleOfALineFinishesTheLine() {
        assertEquals(Replay.Plan(19_800, 23_000), Replay().trigger(21_000, cues, 0))
    }

    @Test
    fun replayWithoutSubtitlesGoesBackTenSeconds() {
        val replay = Replay()
        assertEquals(Replay.Plan(50_000, 60_000), replay.trigger(60_000, null, 0))
        assertEquals(Replay.Plan(40_000, 60_000), replay.trigger(52_000, null, 0))
        assertEquals(Replay.Plan(0, 4_000), Replay().trigger(4_000, emptyList(), 0))
        // After a long silence "the last line" is not what was just missed.
        assertEquals(Replay.Plan(90_000, 100_000), Replay().trigger(100_000, cues, 0))
    }

    @Test
    fun replayBeforeTheFirstLineStepsBackWithoutGoingBelowZero() {
        assertEquals(Replay.Plan(0, 8_000), Replay().trigger(8_000, cues, 0))
    }

    @Test
    fun replayHonoursTheSubtitleShift() {
        assertEquals(Replay.Plan(31_800, 35_000), Replay().trigger(35_000, cues, 2_000))
    }

    @Test
    fun sleepFadeAndReturnOffer() {
        assertEquals(1f, SleepGuard.fadeLevel(SleepGuard.FADE_MS + 1))
        assertEquals(0.5f, SleepGuard.fadeLevel(30_000))
        assertEquals(0f, SleepGuard.fadeLevel(-1))
        assertEquals(0.25f, SleepGuard.brightness(0.5f, 0.5f))
        assertEquals(0.01f, SleepGuard.brightness(0.5f, 0f))
        assertEquals(0.005f, SleepGuard.brightness(0.005f, 0f))
        assertTrue(SleepGuard.shouldOffer(0, 60_000))
        assertFalse(SleepGuard.shouldOffer(0, 59_999))
        assertFalse(SleepGuard.shouldOffer(-1, 600_000))
    }

    @Test
    fun sleepTimerExpiresOnce() {
        val timer = SleepTimer()
        assertFalse(timer.isOn)
        timer.start(15, 1_000)
        assertEquals(15, timer.minutes)
        assertEquals(900_000L, timer.remainingMs(1_000))
        assertFalse(timer.expire(900_999))
        assertTrue(timer.expire(901_000))
        assertFalse(timer.expire(901_000))
        assertFalse(timer.isOn)
        timer.startUntilEnd()
        assertTrue(timer.isOn && timer.atEndOfVideo)
        assertNull(timer.remainingMs(0))
        timer.cancel()
        assertFalse(timer.isOn)
    }

    private fun shake(detector: ShakeDetector, vararg samples: Pair<Float, Long>) =
        samples.count { (z, t) -> detector.sample(0f, 0f, z, t) }

    @Test
    fun aShakeNeedsThreeSharpJolts() {
        val jolt = 25f
        val rest = 9.81f
        assertEquals(1, shake(ShakeDetector(), jolt to 0L, rest to 100L, jolt to 200L, rest to 300L, jolt to 400L))
        assertEquals(0, shake(ShakeDetector(), jolt to 0L, rest to 100L, jolt to 2_000L, rest to 2_100L, jolt to 4_000L))
        // One long push is one jolt.
        assertEquals(0, shake(ShakeDetector(), jolt to 0L, jolt to 20L, jolt to 40L, jolt to 60L))
        assertEquals(0, shake(ShakeDetector(), rest to 0L, 11f to 100L, 8f to 200L, 11f to 300L))
    }

    @Test
    fun recapAfterADayAway() {
        val day = 86_400_000L
        assertTrue(Recap.shouldOffer(1, day + 2, 600_000))
        assertFalse(Recap.shouldOffer(1, day, 600_000))
        assertFalse(Recap.shouldOffer(0, 10 * day, 600_000))
        assertFalse(Recap.shouldOffer(1, 2 * day, 30_000))
        assertArrayEquals(longArrayOf(300_000, 350_000, 400_000, 450_000, 500_000, 550_000), Recap.times(600_000))
        assertArrayEquals(longArrayOf(0, 20_000, 40_000, 60_000, 80_000, 100_000), Recap.times(120_000))
        assertEquals(0, Recap.times(0).size)
    }

    @Test
    fun introBelongsToTheOtherEpisodes() {
        val intro = Intro(30_000, 90_000, "key-1")
        assertFalse(intro.covers(29_999))
        assertTrue(intro.covers(30_000))
        assertFalse(intro.covers(89_000))
        assertFalse(intro.appliesTo("key-1", 1_000_000))
        assertTrue(intro.appliesTo("key-2", 1_000_000))
        assertTrue(intro.appliesTo("key-2", 0))
        assertFalse(intro.appliesTo("key-2", 60_000))
        assertTrue(Intro.isValid(0, 3_000))
        assertFalse(Intro.isValid(0, 2_999))
        assertFalse(Intro.isValid(0, 600_001))
        assertFalse(Intro.isValid(-1, 10_000))
    }

    @Test
    fun lineSearch() {
        val lines = listOf(Cue(1_000, 2_000, "Всё\nхорошо"), Cue(3_000, 4_000, "Нет"), Cue(5_000, 6_000, "ХОРОШО!"))
        assertEquals(listOf(0, 2), LineSearch.search(lines, "хорошо"))
        assertEquals(listOf(0), LineSearch.search(lines, "все хор"))
        assertEquals(listOf(0, 1, 2), LineSearch.search(lines, "  "))
        assertEquals(-1, LineSearch.currentIndex(lines, 999, 0))
        assertEquals(0, LineSearch.currentIndex(lines, 2_500, 0))
        assertEquals(2, LineSearch.currentIndex(lines, 9_000, 0))
        assertEquals(1, LineSearch.currentIndex(lines, 9_000, 5_000))
    }
}
