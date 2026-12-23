package app.onemore.player.ui

import android.app.Activity
import android.view.View
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.NoticeBoard
import app.onemore.player.core.NoticeKind
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w800dp-h360dp-land-xhdpi")
class ComfortTest {
    private val h = Harness()

    private fun texts(a: Activity) = a.window.decorView.all<TextView>().filter { it.isShown }
    private fun has(a: Activity, text: String) = texts(a).any { it.text.toString() == text }

    private fun tap(a: Activity, label: String) {
        var view: View = a.window.decorView.all<View>().last {
            it.isShown && ((it as? TextView)?.text?.toString() == label || it.contentDescription?.toString() == label)
        }
        while (!view.isClickable) view = view.parent as View
        view.performClick()
        h.idle(400)
    }

    private fun marks(a: PlayerActivity) {
        tap(a, a.getString(R.string.more))
        tap(a, a.getString(R.string.marks))
    }

    private fun open(): PlayerActivity {
        h.grantVideos()
        return h.player()
    }

    @Test
    fun introEndOfferStaysAndGivesWayToMoreImportantNotices() {
        val board = NoticeBoard()
        board.post(NoticeKind.RESUME, 0, 5_000)
        board.post(NoticeKind.INTRO_END, 0)
        assertEquals(NoticeKind.INTRO_END, board.current(3_600_000))
        board.post(NoticeKind.MESSAGE, 3_600_000, 4_000)
        assertEquals(NoticeKind.MESSAGE, board.current(3_600_000))
        assertEquals(NoticeKind.INTRO_END, board.current(3_604_000))
        assertTrue(NoticeKind.SLEEP < NoticeKind.INTRO_END && NoticeKind.UNDO < NoticeKind.INTRO_END)
    }

    private fun introFlow(shot: String) {
        val a = open()
        h.engine.seekTo(30_000, true)
        h.idle(600)
        marks(a)
        tap(a, a.getString(R.string.intro_menu))
        tap(a, a.getString(R.string.intro_mark_start))
        h.idle(20_000)
        assertTrue(has(a, a.getString(R.string.intro_mark_end)))
        h.shot(a, "${shot}_notice")
        h.engine.seekTo(90_000, true)
        h.idle(600)
        tap(a, a.getString(R.string.intro_mark_end))
        assertEquals(30_000L, h.graph.playback().intro!!.startMs)
        assertNull(h.graph.playback().pendingIntroStart)
    }

    private fun bookmarkFlow(shot: String) {
        val a = open()
        h.engine.seekTo(600_000, true)
        h.idle(600)
        marks(a)
        h.shot(a, "${shot}_marks")
        tap(a, a.getString(R.string.bookmark_add))
        marks(a)
        fun top(id: Int): Int {
            val at = IntArray(2)
            texts(a).single { it.text.toString() == a.getString(id) }.getLocationInWindow(at)
            return at[1]
        }
        assertTrue(top(R.string.bookmark_add) < top(R.string.ab_repeat))
        val time = h.graph.playback().bookmarks.single().positionMs
        val delete = a.getString(R.string.bookmark_delete, app.onemore.player.core.formatTime(time))
        tap(a, delete)
        assertTrue(h.graph.playback().bookmarks.isEmpty())
        h.shot(a, "${shot}_undo")
        tap(a, a.getString(R.string.intro_return))
        assertEquals(listOf(time), h.graph.playback().bookmarks.map { it.positionMs })
        tap(a, delete)
        h.idle(7_000)
        assertTrue(!has(a, a.getString(R.string.intro_return)))
        assertNull(h.graph.playback().deletedBookmark)
    }

    private fun more(shot: String) {
        val a = open()
        tap(a, a.getString(R.string.more))
        h.shot(a, "${shot}_more")
    }

    @Test fun introEnglish() {
        RuntimeEnvironment.setQualifiers("+en")
        introFlow("comfort_en")
    }
    @Test fun bookmarkEnglish() {
        RuntimeEnvironment.setQualifiers("+en")
        bookmarkFlow("comfort_en")
    }
    @Test fun moreEnglish() {
        RuntimeEnvironment.setQualifiers("+en")
        more("comfort_en")
    }

    @Test fun introRussian() {
        RuntimeEnvironment.setQualifiers("+ru")
        introFlow("comfort_ru")
    }

    @Test fun moreRussian() {
        RuntimeEnvironment.setQualifiers("+ru")
        more("comfort_ru")
    }

    @Test fun bookmarkRussian() {
        RuntimeEnvironment.setQualifiers("+ru")
        bookmarkFlow("comfort_ru")
    }
}
