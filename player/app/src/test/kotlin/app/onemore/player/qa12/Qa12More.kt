package app.onemore.player.qa12

import app.onemore.player.core.SubtitleMatch
import app.onemore.player.ui.Harness
import app.onemore.player.ui.all
import app.onemore.player.ui.byText
import app.onemore.player.ui.visibleTexts
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.VideoLayout
import app.onemore.player.core.ZoomMode
import android.widget.ListView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

class Queued : AbstractExecutorService() {
    val tasks = ArrayDeque<Runnable>()
    override fun execute(command: Runnable) { tasks.addLast(command) }
    fun drain() { while (tasks.isNotEmpty()) tasks.removeFirst().run() }
    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

@RunWith(RobolectricTestRunner::class)
class Qa12More {
    @Test
    fun subtitlesOfASequelAreNotTaken() {
        assertNull(SubtitleMatch.pick("Rocky.mkv", listOf("Rocky.II.srt" to false)))
    }

    /** Random taps while the list is still being prepared, and access taken away meanwhile. */
    @Test
    fun libraryRaces() {
        val h = Harness()
        h.grantVideos()
        val io = Queued()
        h.graph.io = io
        val c = Robolectric.buildActivity(LibraryActivity::class.java).setup()
        val a = c.get()
        fun step() { h.idle(50); io.drain(); h.idle(50) }
        step(); step()
        a.byText("Папки").performClick()
        a.byText("Видео").performClick()
        a.byText("Папки").performClick()
        step()
        println("FOLDERS " + a.visibleTexts().take(12))
        a.byText("Сериалы").performClick()
        // Every video of the folder goes away before the list is prepared.
        h.videos.videos = h.videos.videos.filter { it.folderId != 1L }
        c.pause().resume()
        step(); step()
        println("GONE " + a.visibleTexts().take(12))
        c.pause().resume()
        org.robolectric.Shadows.shadowOf(h.app).denyPermissions(
            android.Manifest.permission.READ_MEDIA_VIDEO, android.Manifest.permission.READ_EXTERNAL_STORAGE,
        )
        c.pause().resume()
        step(); step()
        println("DENIED " + a.visibleTexts().take(8))
        h.grantVideos()
        c.pause().resume()
        step(); step()
        println("BACK " + a.visibleTexts().take(8))
        c.recreate()
        step(); step()
        println("RECREATED " + c.get().visibleTexts().take(8))
    }

    /** Portrait: nothing can be cropped, yet the remembered zoom is dropped and a message shown. */
    @Test
    @org.robolectric.annotation.Config(qualifiers = "w360dp-h780dp-port-xhdpi")
    fun portraitSaysBarsRemovedThoughNothingChanges() {
        val h = Harness()
        h.grantVideos()
        h.graph.grabbers = BarredGrabbers()
        h.graph.settings.setBarsChoice(h.videos.videos[1].folderId, true)
        val a = h.player(1)
        h.idle(4_600)
        val zoom = a.window.decorView.all<VideoLayout>().first().zoom
        println("PORTRAIT mode=${zoom.mode} scale=${zoom.scale} " + a.visibleTexts())
        assertEquals(false, a.visibleTexts().any { it.contains("полосы") } && zoom.scale == 1f)
    }

    /** A double tap while the bars offer is up seeks and does not accept the offer. */
    @Test
    @org.robolectric.annotation.Config(qualifiers = "w800dp-h360dp-land-xhdpi")
    fun doubleTapWhileTheBarsOfferIsUp() {
        val h = Harness()
        h.grantVideos()
        h.graph.grabbers = BarredGrabbers()
        val a = h.player(1)
        h.idle(5_000)
        h.engine.positionMs = 100_000
        val w = a.window.decorView.width.toFloat()
        val ht = a.window.decorView.height.toFloat()
        h.tap(a, w * 0.8f, ht * 0.4f); h.idle(100); h.tap(a, w * 0.8f, ht * 0.4f); h.idle(100)
        assertEquals(110_000L, h.engine.positionMs)
        assertEquals(ZoomMode.FIT, a.window.decorView.all<VideoLayout>().first().zoom.mode)
    }
}
