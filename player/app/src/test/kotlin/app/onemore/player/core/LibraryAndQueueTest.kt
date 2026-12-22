package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LibraryAndQueueTest {
    private fun video(name: String, size: Long = 1, duration: Long = 60_000, added: Long = 0, folder: Long = 1) =
        VideoItem("content://v/$name", name, size, duration, added, folder, "Папка $folder")

    private fun names(videos: List<VideoItem>) = videos.map { it.name }

    @Test
    fun resumeRules() {
        assertEquals(0, ResumeRules.resumePosition(10_000, 600_000))
        assertEquals(10_001, ResumeRules.resumePosition(10_001, 600_000))
        assertEquals(0, ResumeRules.resumePosition(586_000, 600_000))
        assertEquals(0, ResumeRules.resumePosition(9_600_000, 10_000_000))
        assertEquals(50_000, ResumeRules.resumePosition(50_000, 0))
        assertFalse(ResumeRules.isFinished(100_000, 0))
        assertTrue(ResumeRules.isFinished(590_000, 600_000))
        // A short clip is not finished just because less than 15 s of it remain.
        assertFalse(ResumeRules.isFinished(1_000, 12_000))
        assertEquals(0.5f, ResumeRules.progressFraction(300_000, 600_000, false))
        assertEquals(1f, ResumeRules.progressFraction(0, 600_000, true))
        assertEquals(0f, ResumeRules.progressFraction(5_000, 600_000, false))
    }

    @Test
    fun namesSortAsAPersonWould() {
        val list = listOf(video("Серия 10"), video("серия 2"), video("Ёлка"), video("Ежи"), video("Серия 1"))
        assertEquals(
            listOf("Ежи", "Ёлка", "Серия 1", "серия 2", "Серия 10"),
            names(LibraryLogic.sort(list, SortOrder.NAME)),
        )
    }

    @Test
    fun otherSortOrders() {
        val list = listOf(video("a", size = 1, duration = 3, added = 2), video("b", size = 3, duration = 1, added = 1))
        assertEquals(listOf("a", "b"), names(LibraryLogic.sort(list, SortOrder.DATE)))
        assertEquals(listOf("b", "a"), names(LibraryLogic.sort(list, SortOrder.SIZE)))
        assertEquals(listOf("a", "b"), names(LibraryLogic.sort(list, SortOrder.DURATION)))
    }

    @Test
    fun searchIgnoresCaseAndYo() {
        val list = listOf(video("Ёжик в тумане.mp4"), video("Кот.mp4"))
        assertEquals(listOf("Ёжик в тумане.mp4"), names(LibraryLogic.search(list, "  ежик ")))
        assertEquals(2, LibraryLogic.search(list, "").size)
        assertTrue(LibraryLogic.search(list, "пёс").isEmpty())
    }

    @Test
    fun foldersContinueWatchingAndNew() {
        val a = video("a", folder = 2)
        val b = video("b", folder = 1, duration = 600_000)
        val c = video("c", folder = 2, duration = 600_000)
        assertEquals(listOf(1L, 2L), LibraryLogic.folders(listOf(a, b, c)).map { it.id })
        val progress = mapOf(
            a.uri to Progress(1_000, 60_000, false, 3),
            b.uri to Progress(100_000, 0, false, 1),
            c.uri to Progress(100_000, 600_000, false, 2),
        )
        assertEquals(listOf("c", "b"), names(LibraryLogic.continueWatching(listOf(a, b, c), progress)))
        assertEquals(listOf("c"), names(LibraryLogic.continueWatching(listOf(a, b, c), progress, limit = 1)))
        val now = 1_000_000L
        assertTrue(LibraryLogic.isNew(video("n", added = now - 100), everOpened = false, nowSec = now))
        assertFalse(LibraryLogic.isNew(video("n", added = now - 100), everOpened = true, nowSec = now))
        assertFalse(LibraryLogic.isNew(video("n", added = now - 8 * 86_400), everOpened = false, nowSec = now))
        assertFalse(LibraryLogic.isNew(video("n"), everOpened = false, nowSec = now))
    }

    @Test
    fun progressKeyFallsBackToTheUri() {
        assertEquals("f:5:x.mp4", ProgressKey.of("content://a", "x.mp4", 5))
        assertEquals("u:content://a", ProgressKey.of("content://a", "", 5))
        assertEquals("u:content://a", ProgressKey.of("content://a", "x.mp4", 0))
        assertTrue(ProgressKey.sameFile(0, 7))
        assertFalse(ProgressKey.sameFile(5, 7))
    }

    /** The awkward file name from the QA media. */
    @Test
    fun oddFileName() {
        val name = "Серия 01 [1080p] #1 100% & финал?.mp4"
        assertEquals("Серия 01 [1080p] #1 100% & финал?", video(name).title)
        assertEquals("f:9:$name", ProgressKey.of("file:///x", name, 9))
        val clip = ClipRules.fileName(video(name).title, 1_000, 5_000)
        assertEquals("Серия 01 [1080p] #1 100% & финал 0.01-0.05.mp4", clip)
        assertEquals("Серия 01 [1080p] #1 100% & финал 1.02.png", ClipRules.snapshotName(video(name).title, 62_000))
    }

    @Test
    fun queueMovesAndAdoptsTheFolder() {
        val queue = PlayQueue(listOf(video("b")), 0)
        assertNull(queue.moveNext())
        assertNull(queue.movePrevious())
        assertTrue(queue.replace(listOf(video("a"), video("b"), video("c"))))
        assertEquals(1, queue.index)
        assertEquals("c", queue.moveNext()?.name)
        assertFalse(queue.hasNext)
        assertEquals("b", queue.movePrevious()?.name)
        assertFalse(queue.replace(listOf(video("z"))))
        assertTrue(queue.previousRestarts(6_000))
        assertFalse(queue.previousRestarts(1_000))
        assertNull(PlayQueue(emptyList(), 3).current)
        assertNotEquals(null, PlayQueue(listOf(video("a")), 9).current)
    }
}
