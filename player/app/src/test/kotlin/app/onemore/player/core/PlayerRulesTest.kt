package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlayerRulesTest {
    @Test
    fun abRepeat() {
        val ab = AbRepeat()
        assertFalse(ab.setEnd(5_000))
        ab.setStart(10_000)
        assertNull(ab.loopTarget(20_000))
        assertFalse(ab.setEnd(10_499))
        assertTrue(ab.setEnd(20_000))
        assertTrue(ab.isActive)
        assertNull(ab.loopTarget(19_999))
        assertEquals(10_000L, ab.loopTarget(20_000))
        ab.setStart(19_900)
        assertNull(ab.endMs)
        ab.clear()
        assertNull(ab.startMs)
    }

    @Test
    fun frameDuration() {
        assertEquals(40, FrameStep.durationMs(25f))
        assertEquals(42, FrameStep.durationMs(23.976f))
        assertEquals(33, FrameStep.durationMs(0f))
        assertEquals(33, FrameStep.durationMs(Float.NaN))
    }

    @Test
    fun autoplayStopsAfterThreeUntouchedEpisodes() {
        val streak = AutoplayStreak()
        repeat(3) {
            assertTrue(streak.mayContinue)
            streak.advanced()
        }
        assertFalse(streak.mayContinue)
        streak.touched()
        assertTrue(streak.mayContinue)
    }

    @Test
    fun panelHidesByItselfOnlyDuringPlayback() {
        val panel = PanelVisibility()
        panel.setPlaying(true, 0)
        assertFalse(panel.visible)
        assertNull(panel.deadline)
        panel.show(1_000)
        assertEquals(4_000L, panel.deadline)
        assertFalse(panel.tick(3_999))
        assertTrue(panel.tick(4_000))
        assertFalse(panel.visible)
        assertFalse(panel.tick(9_000))
    }

    @Test
    fun panelStaysWhilePausedButATapStillHidesIt() {
        val panel = PanelVisibility()
        panel.show(0)
        assertNull(panel.deadline)
        panel.toggle(100)
        assertFalse(panel.visible)
        panel.toggle(200)
        assertTrue(panel.visible)
        panel.setPlaying(true, 1_000)
        assertEquals(4_000L, panel.deadline)
        panel.setPlaying(true, 2_000)
        assertEquals(4_000L, panel.deadline)
        panel.setPlaying(false, 3_000)
        assertNull(panel.deadline)
    }

    @Test
    fun panelWaitsForTheFingerAndNeverHidesForScreenReaders() {
        val panel = PanelVisibility()
        panel.setPlaying(true, 0)
        panel.show(0)
        panel.setHeld(true, 2_000)
        assertNull(panel.deadline)
        panel.setHeld(false, 8_000)
        assertEquals(11_000L, panel.deadline)
        panel.setTouchExploration(true, 9_000)
        assertNull(panel.deadline)
        panel.setTouchExploration(false, 10_000)
        assertEquals(13_000L, panel.deadline)
    }

    @Test
    fun oneNoticeAtATimeByPriority() {
        val board = NoticeBoard()
        assertNull(board.current(0))
        board.post(NoticeKind.HINT, 0, 7_000)
        board.post(NoticeKind.RESUME, 0, 5_000)
        board.post(NoticeKind.SLEEP, 0)
        assertEquals(NoticeKind.SLEEP, board.current(0))
        board.post(NoticeKind.UNDO, 100, 6_000)
        assertEquals(NoticeKind.UNDO, board.current(100))
        board.post(NoticeKind.INTRO, 200)
        board.post(NoticeKind.ERROR, 200)
        assertEquals(NoticeKind.ERROR, board.current(200))
        board.dismiss(NoticeKind.ERROR)
        // The way back runs out, so it goes above the skip button, which stays.
        assertEquals(NoticeKind.UNDO, board.current(200))
        board.dismiss(NoticeKind.UNDO)
        assertEquals(NoticeKind.INTRO, board.current(200))
        board.dismiss(NoticeKind.INTRO)
        assertEquals(5_000L, board.nextExpiry())
        assertEquals(NoticeKind.SLEEP, board.current(6_100))
        assertFalse(board.isPending(NoticeKind.RESUME))
        board.dismiss(NoticeKind.SLEEP)
        assertEquals(NoticeKind.HINT, board.current(6_100))
        assertNull(board.current(7_000))
        board.post(NoticeKind.RECAP, 0)
        board.clear()
        assertNull(board.current(0))
    }

    @Test
    fun priorityIsTheOneFromTheSpecification() {
        val wanted = listOf(
            NoticeKind.ERROR,
            NoticeKind.UNDO,
            NoticeKind.INTRO,
            NoticeKind.SLEEP,
            NoticeKind.RECAP,
            NoticeKind.RESUME,
            NoticeKind.HINT,
        )
        assertEquals(wanted, NoticeKind.entries.filter { it in wanted })
    }

    @Test
    fun zoomFitFillAndFree() {
        val zoom = Zoom()
        zoom.setGeometry(2_000f, 1_000f, 16f / 9)
        assertEquals(1_000f, zoom.fitHeight)
        assertEquals(1.125f, zoom.fillScale, 0.001f)
        zoom.startPinch()
        zoom.pinch(10f, 0f, 0f)
        assertEquals(4f, zoom.scale)
        assertEquals(ZoomMode.FREE, zoom.endPinch())
        zoom.startPinch()
        zoom.pinch(1f, 100_000f, -100_000f)
        assertEquals((zoom.fitWidth * 4 - 2_000) / 2, zoom.panX, 0.5f)
        assertEquals(-(1_000f * 4 - 1_000) / 2, zoom.panY, 0.5f)
        zoom.startPinch()
        zoom.pinch(0.01f, 0f, 0f)
        assertEquals(1f, zoom.scale)
        assertEquals(ZoomMode.FIT, zoom.endPinch())
        zoom.startPinch()
        zoom.pinch(1.1f, 0f, 0f)
        assertEquals(ZoomMode.FILL, zoom.endPinch())
        assertEquals(ZoomMode.FIT, zoom.toggle())
        assertEquals(ZoomMode.FILL, zoom.toggle())
        // A fold or a rotation keeps "fill" filling.
        zoom.setGeometry(1_000f, 1_000f, 16f / 9)
        assertEquals(16f / 9, zoom.scale, 0.001f)
        zoom.setGeometry(0f, 0f, 1f)
        zoom.setGeometry(1_000f, 500f, 0f)
        assertEquals(1f, zoom.scale, 0.001f)
    }

    @Test
    fun videoAccessByAndroidVersion() {
        assertEquals(Access.FULL, videoAccess(26, false, false, true))
        assertEquals(Access.NONE, videoAccess(32, true, true, false))
        assertEquals(Access.FULL, videoAccess(33, true, false, false))
        assertEquals(Access.NONE, videoAccess(33, false, true, true))
        assertEquals(Access.PARTIAL, videoAccess(34, false, true, false))
        assertEquals(Access.FULL, videoAccess(35, true, true, false))
        assertEquals(Access.NONE, videoAccess(35, false, false, true))
    }

    @Test
    fun codecNames() {
        assertEquals("DTS", codecName("audio/vnd.dts"))
        assertEquals("DTS-HD", codecName("audio/vnd.dts.hd"))
        assertEquals("Dolby Digital", codecName("audio/ac3"))
        assertEquals("Dolby Digital Plus", codecName("audio/eac3"))
        assertEquals("Dolby TrueHD", codecName("audio/true-hd"))
        assertEquals("H.265", codecName("video/hevc"))
        assertEquals("FLAC", codecName("audio/flac"))
        assertEquals("", codecName(null))
    }

    @Test
    fun nightSoundLiftsQuietAndHoldsBackLoud() {
        assertEquals(-38f, NightSound.outputDb(-50f))
        assertTrue(NightSound.outputDb(-20f) > -20f)
        assertTrue(NightSound.outputDb(0f) < -5f)
        var previous = -100f
        for (input in -90..0) {
            val output = NightSound.outputDb(input.toFloat())
            assertTrue(output >= previous)
            previous = output
        }
    }

    @Test
    fun skippedSilenceSurvivesCounterResets() {
        val silence = SkippedSilence()
        silence.update(48_000, 48_000)
        silence.update(96_000, 48_000)
        assertEquals(2_000, silence.totalMs)
        silence.update(24_000, 48_000)
        assertEquals(2_500, silence.totalMs)
        silence.update(1, 0)
        assertEquals(2_500, silence.totalMs)
        silence.reset()
        assertEquals(0, silence.totalMs)
    }

    @Test
    fun clipRules() {
        assertTrue(ClipRules.canCopyVideo("video/AVC", 26))
        assertFalse(ClipRules.canCopyVideo("video/av01", 33))
        assertTrue(ClipRules.canCopyVideo("video/av01", 34))
        assertFalse(ClipRules.canCopyVideo("video/x-vnd.on2.vp9", 35))
        assertTrue(ClipRules.canCopyAudio("audio/mp4a-latm"))
        assertFalse(ClipRules.canCopyAudio("audio/ac3"))
        assertEquals("a b 1.00-1.02.03.mp4", ClipRules.fileName("a/b", 60_000, 3_723_000))
        assertEquals("0.00-0.05.mp4", ClipRules.fileName("???", 0, 5_000))
        assertEquals("0.00.png", ClipRules.snapshotName("", 0))
        assertTrue(ClipRules.startMoved(10_000, 9_500))
        assertFalse(ClipRules.startMoved(10_000, 9_501))
    }

    @Test
    fun aClipTakesTheTrackAskedFor() {
        val aac = "audio/mp4a-latm"
        val file = listOf(aac to "eng", "audio/ac3" to "rus", aac to "rus", aac to "rus", aac to null)
        fun choose(language: String?, ofLanguage: Int, ofCodec: Int, mime: String = aac) =
            ClipRules.chooseAudio(file, AudioChoice(mime, language, ofLanguage, ofCodec))
        // The player says "ru" where the container says "rus".
        assertEquals(2, choose("ru", 0, 1))
        assertEquals(3, choose("ru-RU", 1, 2))
        assertEquals(0, choose("en", 0, 0))
        // German and French have a second three-letter code.
        assertEquals(0, ClipRules.chooseAudio(listOf(aac to "ger"), AudioChoice(aac, "de", 0, 0)))
        assertEquals(0, ClipRules.chooseAudio(listOf(aac to "fre"), AudioChoice(aac, "fra", 0, 0)))
        // No language, or one the file does not have: the place among tracks of the codec decides.
        assertEquals(4, choose(null, 0, 3))
        assertEquals(2, choose("ja", 0, 1))
        assertNull(choose("ru", 2, 3))
        assertNull(choose("ru", 0, 0, mime = "audio/opus"))
    }
}
