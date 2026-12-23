package app.onemore.player.ui

import android.view.View
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.Intro
import app.onemore.player.core.NoticeBoard
import app.onemore.player.core.NoticeKind
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.WarningBanner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w800dp-h360dp-land-xhdpi")
class NoticeOrderTest {
    private val h = Harness()

    private fun warned(a: PlayerActivity) = a.window.decorView.all<WarningBanner>().single().visibility == View.VISIBLE
    private fun has(a: PlayerActivity, text: String) =
        a.window.decorView.all<TextView>().any { it.isShown && it.text.toString() == text }

    private fun open(index: Int = 0): PlayerActivity {
        h.grantVideos()
        h.engine.unsupportedAudio = "Dolby Digital"
        return h.player(index)
    }

    @Test
    fun theWarningStepsAsideForAMessageAndComesBack() {
        val a = open()
        assertTrue(warned(a))
        a.notice("Saved")
        h.idle(400)
        assertTrue(has(a, "Saved"))
        assertFalse(warned(a))
        h.idle(5_000)
        assertTrue(warned(a))
    }

    @Test
    fun theWayBackDoesNotRunOutUnderAMessage() {
        val board = NoticeBoard()
        board.post(NoticeKind.WARNING, 0)
        board.post(NoticeKind.UNDO, 0, 6_000)
        board.post(NoticeKind.MESSAGE, 1_000, 8_000)
        assertEquals(NoticeKind.MESSAGE, board.current(1_000))
        assertEquals(NoticeKind.UNDO, board.current(9_000))
        assertEquals(NoticeKind.UNDO, board.current(14_999))
        assertEquals(NoticeKind.WARNING, board.current(15_000))
        board.post(NoticeKind.ERROR, 15_000)
        board.post(NoticeKind.UNDO, 15_000, 6_000)
        assertEquals(NoticeKind.ERROR, board.current(60_000))
        assertNull(board.nextExpiry())
    }

    @Test
    fun aClosedWarningStaysClosedAfterRecreationForThatVideoOnly() {
        var a = open()
        a.warningClosed()
        RuntimeEnvironment.setFontScale(1.3f)
        h.controller.configurationChange()
        h.idle(600)
        a = h.controller.get()
        assertFalse(warned(a))
        h.graph.playback().next()
        h.idle(600)
        assertTrue(warned(a))
    }

    @Test
    fun skipIntroIsOfferedWhilePaused() {
        // Marked in the first episode, watched in the second.
        h.graph.store.saveIntro(1, Intro(42_000, 57_000, "the-first-episode"))
        val a = open()
        a.warningClosed()
        val playback = h.graph.playback()
        playback.pause()
        h.idle(600)
        playback.seekTo(45_000, offerUndo = false)
        h.idle(600)
        assertTrue(has(a, a.getString(R.string.skip_intro)))
        playback.seekTo(100_000, offerUndo = false)
        h.idle(600)
        assertFalse(has(a, a.getString(R.string.skip_intro)))
    }
}
