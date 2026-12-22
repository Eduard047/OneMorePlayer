package app.onemore.player.ui

import android.os.Looper
import android.widget.ListView
import app.onemore.player.core.SortOrder
import app.onemore.player.core.VideoItem
import app.onemore.player.ui.library.FolderTile
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.library.ListRequest
import app.onemore.player.ui.library.prepareListing
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

/** Holds the work so that the test can run it apart from the main thread and leave it unmeasured. */
private class Background : AbstractExecutorService() {
    private val tasks = ArrayDeque<Runnable>()
    override fun execute(command: Runnable) = synchronized(tasks) { tasks.add(command) }.let {}

    /** On its own thread, as on a phone; returns when it has finished. */
    fun runAll(): Boolean {
        var ran = false
        while (true) {
            val task = synchronized(tasks) { tasks.removeFirstOrNull() } ?: return ran
            val thread = Thread(task)
            thread.start()
            thread.join()
            ran = true
        }
    }

    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w411dp-h891dp-port-xhdpi")
class ThirdRoundLibraryTest {
    private fun videos(count: Int): List<VideoItem> = List(count) {
        VideoItem(
            uri = "content://media/external/video/media/${it + 100}",
            name = "Запись ${count - it}.mp4",
            sizeBytes = 1_000_000L + it,
            durationMs = 600_000,
            addedSec = 1_600_000_000L - it,
            folderId = 1L + it % 3,
            folderName = "Папка ${it % 3}",
        )
    }

    /** A library screen whose main-thread time is counted, apart from the background work. */
    private class Screen(videoCount: List<VideoItem>) {
        val harness = Harness()
        val background = Background()
        var mainNanos = 0L
        lateinit var controller: ActivityController<LibraryActivity>

        init {
            harness.grantVideos()
            harness.videos.videos = videoCount
            harness.graph.io = background
        }

        fun main(block: () -> Unit) {
            val start = System.nanoTime()
            block()
            mainNanos += System.nanoTime() - start
        }

        fun settle() {
            do {
                main { shadowOf(Looper.getMainLooper()).idle() }
            } while (background.runAll())
        }

        fun open(): LibraryActivity {
            main { controller = Robolectric.buildActivity(LibraryActivity::class.java).setup() }
            settle()
            return controller.get()
        }

        /** Coming back to the library after one more video has appeared: the best of several. */
        fun showingCost(): Long {
            var best = Long.MAX_VALUE
            repeat(9) { round ->
                val extra = harness.videos.videos.first()
                    .copy(uri = "content://new/$round", name = "Новая $round.mp4", addedSec = 1_700_000_000L + round)
                harness.videos.videos = listOf(extra) + harness.videos.videos
                mainNanos = 0
                main { controller.pause().stop().start().resume() }
                settle()
                best = minOf(best, mainNanos)
            }
            return best
        }
    }

    private fun LibraryActivity.listView() = window.decorView.all<ListView>().first()

    @Test
    fun theMainThreadDoesNoMoreForFiveThousandVideosThanForFifty() {
        Screen(videos(50)).apply { open() }.showingCost()
        val small = Screen(videos(50)).apply { open() }.showingCost()
        val screen = Screen(videos(5000))
        val activity = screen.open()
        val large = screen.showingCost()
        assertTrue("all of them are listed", activity.listView().adapter.count > 2000)
        // Sorting and building the cards of 5000 on the main thread was many times this.
        assertTrue("50 videos: ${small / 1000} us, 5000 videos: ${large / 1000} us", large < small * 3 + 3_000_000)
    }

    @Test
    fun theListIsPreparedInTheBackground() {
        val screen = Screen(videos(50))
        screen.main { screen.controller = Robolectric.buildActivity(LibraryActivity::class.java).setup() }
        // The videos are read, but nothing has been sorted or shown yet.
        screen.background.runAll()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(0, screen.controller.get().listView().adapter.count)
        screen.settle()
        assertTrue(screen.controller.get().listView().adapter.count > 0)
    }

    @Test
    fun theScrollPositionStaysOnTheSameVideos() {
        val screen = Screen(videos(200))
        val activity = screen.open()
        val list = activity.listView()
        list.setSelection(20)
        screen.settle()
        fun top() = activity.window.decorView.all<android.widget.TextView>()
            .filter { it.isShown && it.text.startsWith("Запись ") }
            .map { it.text.toString() }.first()
        val before = top()

        // Coming back with nothing new.
        screen.controller.pause().stop().start().resume()
        screen.settle()
        assertEquals(before, top())

        // A download appears above: the videos in view stay, though their row has moved.
        val extra = List(2) {
            screen.harness.videos.videos.first()
                .copy(uri = "content://new/$it", name = "Новая $it.mp4", addedSec = 1_700_000_000L)
        }
        screen.harness.videos.videos = extra + screen.harness.videos.videos
        screen.controller.pause().stop().start().resume()
        screen.settle()
        assertEquals(before, top())
    }

    @Test
    fun preparationSortsSearchesAndGroups() {
        val all = videos(9)
        val folders = prepareListing(all, emptyMap(), ListRequest(SortOrder.NAME, foldersTab = true))
        assertEquals(listOf("Папка 0", "Папка 1", "Папка 2"), folders.grid.map { (it as FolderTile).name })
        val found = prepareListing(all, emptyMap(), ListRequest(SortOrder.NAME, searching = true, query = "запись 3"))
        assertEquals(1, found.grid.size)
        val gone = prepareListing(all, emptyMap(), ListRequest(SortOrder.DATE, folderId = 99))
        assertNull(gone.folderId)
        assertEquals(9, gone.grid.size)
    }
}
