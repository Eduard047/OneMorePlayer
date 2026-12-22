package app.onemore.player.qa12

import app.onemore.player.core.ZoomMode
import app.onemore.player.ui.Harness
import app.onemore.player.ui.all
import app.onemore.player.ui.visibleTexts
import app.onemore.player.ui.player.GestureGuide
import app.onemore.player.ui.player.VideoLayout
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w800dp-h360dp-land-xhdpi")
class Qa12Rest {
    /** State written by the player of 1.1 (Make11), opened by 1.2. */
    @Test
    fun upgradeFrom11() {
        val h = Harness()
        val state = File(javaClass.classLoader!!.getResource("qa12/state-1.1/prefs.txt")!!.toURI()).parentFile
        val db = h.app.getDatabasePath("progress.db")
        db.parentFile!!.mkdirs()
        File(state, "progress.db").copyTo(db, overwrite = true)
        val edit = h.app.getSharedPreferences("settings", 0).edit()
        File(state, "prefs.txt").readLines().forEach {
            val (key, type, value) = it.split('\t')
            when (type) {
                "Integer" -> edit.putInt(key, value.toInt())
                "Boolean" -> edit.putBoolean(key, value.toBoolean())
                "Float" -> edit.putFloat(key, value.toFloat())
                "Long" -> edit.putLong(key, value.toLong())
                else -> edit.putString(key, value)
            }
        }
        edit.commit()
        h.grantVideos()
        val a = h.player(1)
        h.idle(500)
        assertEquals(1_234_000L, h.engine.positionMs)
        assertEquals(listOf(600_000L), h.graph.playback!!.bookmarks.map { it.positionMs })
        assertEquals(1.25f, h.engine.speed)
        assertEquals(ZoomMode.FILL, a.window.decorView.all<VideoLayout>().first().zoom.mode)
        assertEquals(30, h.graph.settings.seekStepSec)
        assertTrue(h.graph.settings.background && h.graph.settings.introAutoSkip)
    }

    private fun barred(): Harness = Harness().also {
        it.grantVideos()
        it.graph.grabbers = BarredGrabbers()
    }

    @Test
    fun holdAndSlideAreNotBrokenByTheBarsArriving() {
        val h = barred()
        h.graph.settings.setBarsChoice(h.videos.videos[1].folderId, true)
        val a = h.player(1)
        val w = a.window.decorView.width.toFloat()
        val ht = a.window.decorView.height.toFloat()
        h.idle(2_500)
        h.engine.positionMs = 100_000
        val down = h.press(a, w * 0.7f, ht * 0.5f)
        h.idle(2_500)
        assertEquals("hold speed", 2f, h.engine.speed)
        h.release(a, down, w * 0.7f, ht * 0.5f)
        h.idle(100)
        assertEquals("speed back", 1f, h.engine.speed)
        assertEquals(ZoomMode.CROP, a.window.decorView.all<VideoLayout>().first().zoom.mode)
        h.drag(a, w * 0.3f, ht * 0.5f, w * 0.3f, 0f)
        h.idle(200)
        assertTrue("slid to ${h.engine.positionMs}", h.engine.positionMs > 110_000)
        assertEquals(false, h.engine.scrubbing.lastOrNull())
    }

    @Test
    fun lockHidesTheBarsOfferAndKeepsIt() {
        val h = barred()
        val a = h.player(1)
        a.lock()
        h.idle(30_000)
        println("LOCKED " + a.visibleTexts())
        assertTrue(a.visibleTexts().none { it.contains("полосы") })
        a.unlock()
        h.idle(500)
        assertTrue("offer lost after unlock: " + a.visibleTexts(), a.visibleTexts().any { it.contains("полосы") })
    }

    /** The very first touch is a hold: the guide goes and the hold works. */
    @Test
    fun firstTouchHold() {
        val h = Harness()
        h.grantVideos()
        h.graph.settings.guideSeen = false
        val a = h.player(1)
        val w = a.window.decorView.width.toFloat()
        val ht = a.window.decorView.height.toFloat()
        val down = h.press(a, w * 0.7f, ht * 0.5f)
        h.idle(900)
        assertTrue(!a.window.decorView.all<GestureGuide>().first().isShowing)
        assertEquals(2f, h.engine.speed)
        h.release(a, down, w * 0.7f, ht * 0.5f)
        h.idle(100)
        assertEquals(1f, h.engine.speed)
    }
}
