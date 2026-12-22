package app.onemore.player.ui

import android.app.NotificationManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Intent
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Build
import app.onemore.player.R
import app.onemore.player.core.ClipRules
import app.onemore.player.core.ZoomMode
import app.onemore.player.data.MediaOutput
import app.onemore.player.playback.ClipService
import app.onemore.player.playback.PlaybackController
import java.io.File
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What only a real phone would otherwise have shown first. */
@RunWith(RobolectricTestRunner::class)
class PhoneTest {
    private val h = Harness().apply { grantVideos() }

    /** A media store with a single item in it. */
    class OneItemStore : ContentProvider() {
        var pending = 1
        var deleted = 0

        override fun onCreate() = true
        override fun insert(uri: Uri, values: ContentValues?): Uri = Uri.withAppendedPath(uri, "7")
        override fun query(uri: Uri, columns: Array<String>?, where: String?, args: Array<String>?, order: String?): Cursor =
            MatrixCursor(columns).apply { addRow(arrayOf<Any>(pending)) }
        override fun delete(uri: Uri, where: String?, args: Array<String>?) = 1.also { deleted++ }
        override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<String>?) = 1
        override fun getType(uri: Uri): String? = null
    }

    /** Runs nothing until told to, like work that takes its time. */
    private class Later : AbstractExecutorService() {
        private val queue = ArrayList<Runnable>()
        override fun execute(command: Runnable) {
            queue += command
        }

        fun run() {
            while (queue.isNotEmpty()) queue.removeAt(0).run()
        }

        override fun shutdown() = Unit
        override fun shutdownNow(): MutableList<Runnable> = queue
        override fun isShutdown() = false
        override fun isTerminated() = false
        override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
    }

    private fun playback(): PlaybackController = h.graph.playback!!

    // region a clip saved after the player was left

    private fun startClip(): Later {
        val worker = Later()
        h.graph.clipWorker = worker
        h.player(1)
        h.engine.positionMs = 10_000
        playback().setAbStart()
        h.engine.positionMs = 20_000
        playback().setAbEnd()
        assertTrue(playback().saveClip())
        return worker
    }

    private fun startedServices(): List<String> =
        generateSequence { shadowOf(h.app).nextStartedService }.mapNotNull { it.component?.className }.toList()

    private fun clipService() =
        Robolectric.buildService(ClipService::class.java, Intent(h.app, ClipService::class.java)).create()

    @Test
    fun leavingWhileAClipIsSavedKeepsTheProcessUntilItIsDone() {
        val worker = startClip()
        assertFalse(ClipService::class.java.name in startedServices())
        h.controller.pause().stop()
        assertTrue(ClipService::class.java.name in startedServices())
        val service = clipService().startCommand(0, 1).get()
        assertNotNull(shadowOf(service).lastForegroundNotification)
        assertFalse(shadowOf(service).isStoppedBySelf)
        worker.run()
        h.idle(100)
        assertTrue(shadowOf(service).isStoppedBySelf)
        assertEquals(0, h.graph.savingClips)
    }

    @Test
    fun leavingWithoutAClipStartsNothingForIt() {
        h.player(1)
        h.controller.pause().stop()
        assertFalse(ClipService::class.java.name in startedServices())
    }

    @Test
    fun aClipServiceThatStartsTooLateStillGoesForegroundAndStops() {
        val worker = startClip()
        h.controller.pause().stop()
        worker.run()
        h.idle(100)
        val service = clipService().startCommand(0, 1).get()
        assertTrue(shadowOf(service).isStoppedBySelf)
    }

    @Test
    @Config(sdk = [35])
    fun theClipServiceStopsWhenTheSystemSaysItsTimeIsUp() {
        startClip()
        h.controller.pause().stop()
        val service = clipService().startCommand(0, 1).get()
        service.onTimeout(1)
        assertTrue(shadowOf(service).isStoppedBySelf)
        assertNull(shadowOf(h.app.getSystemService(NotificationManager::class.java)).getNotification(3))
    }

    @Test
    @Config(sdk = [29, 35])
    fun aPendingItemLeftByAKilledProcessIsDeletedAndSaid() {
        MediaOutput.video(h.app, "clip.mp4")
        h.app.removeUnfinished()
        val deleted = shadowOf(h.app.contentResolver).deleteStatements.map { it.uri.toString() }
        assertEquals(1, deleted.size)
        assertEquals(h.app.getString(R.string.clip_interrupted), h.graph.settings.pendingClipMessage)
        assertTrue(MediaOutput.unfinished(h.app).isEmpty())
    }

    @Test
    fun aClipPublishedJustBeforeTheProcessWasKilledIsKept() {
        if (Build.VERSION.SDK_INT < 29) return
        val store = Robolectric.buildContentProvider(OneItemStore::class.java).create("media").get()
        MediaOutput.video(h.app, "whole.mp4")
        val left = MediaOutput.unfinished(h.app)
        assertEquals(1, left.size)
        store.pending = 0
        MediaOutput.remove(h.app, left)
        assertEquals(0, store.deleted)
        assertTrue(MediaOutput.unfinished(h.app).isEmpty())
        store.pending = 1
        MediaOutput.remove(h.app, left)
        assertEquals(1, store.deleted)
    }

    @Test
    @Config(sdk = [29, 35])
    fun aFinishedOrDiscardedOutputIsNotTouchedAtTheNextLaunch() {
        MediaOutput.video(h.app, "a.mp4").commit()
        MediaOutput.picture(h.app, "b.png").discard()
        assertTrue(MediaOutput.unfinished(h.app).isEmpty())
    }

    @Test
    @Config(sdk = [26, 28])
    fun beforeAndroid10AHalfWrittenClipIsNeverAVideoFile() {
        val output = MediaOutput.video(h.app, "clip.mp4")
        val part = output.file!!
        assertTrue(part.name.startsWith(".") && part.name.endsWith(".part"))
        output.open().close()
        assertTrue(part.exists())
        h.app.removeUnfinished()
        assertFalse(part.exists())
        assertEquals(h.app.getString(R.string.clip_interrupted), h.graph.settings.pendingClipMessage)
    }

    @Test
    @Config(sdk = [28])
    fun beforeAndroid10AFinishedClipTakesItsNameWithoutReplacingAnother() {
        val first = MediaOutput.video(h.app, "clip.mp4")
        first.open().close()
        File(first.file!!.parentFile, "clip.mp4").writeText("earlier")
        first.commit()
        assertEquals("clip (2).mp4", first.file!!.name)
        assertTrue(first.file!!.exists())
        assertEquals("earlier", File(first.file!!.parentFile, "clip.mp4").readText())
        assertTrue(MediaOutput.unfinished(h.app).isEmpty())
    }

    @Test
    fun aFileShorterThanItsSamplesIsNotAWholeClip() {
        assertFalse(ClipRules.isWhole(999, 1_000))
        assertTrue(ClipRules.isWhole(1_200, 1_000))
        assertTrue(ClipRules.isWhole(-1, 1_000))
    }

    // endregion

    // region dragging

    private fun episode() {
        h.player(1)
        h.graph.playback!!
    }

    @Test
    fun draggingPastTheEndDoesNotStartTheNextEpisodeUnderTheFinger() {
        episode()
        playback().scrubStart()
        playback().scrubTo(h.engine.mediaDurationMs)
        h.engine.end()
        h.idle(8_000)
        assertNull(playback().nextUpSeconds)
        assertEquals(1, h.videos.videos.indexOfFirst { it.uri == h.engine.opened })
        playback().scrubEnd(0, 600_000)
        h.idle(100)
        assertNull(playback().nextUpSeconds)
        assertEquals(600_000L to true, h.engine.seeks.last())
    }

    @Test
    fun lettingGoAtTheEndStillEndsTheVideo() {
        episode()
        playback().scrubStart()
        playback().scrubEnd(0, h.engine.mediaDurationMs)
        h.engine.end()
        h.idle(100)
        assertNotNull(playback().nextUpSeconds)
    }

    // endregion

    // region two fingers and black bars

    @Test
    fun aPinchThatEndsAtTheNormalScaleIsNotAChoiceForTheFolder() {
        h.player(1)
        val folder = playback().memoryFolder
        h.graph.settings.setBarsChoice(folder, true)
        playback().rememberZoom(ZoomMode.FIT, 1f)
        assertEquals(true, h.graph.settings.barsChoice(folder))
        assertNull(playback().handZoom)
        assertNull(playback().folderMemory.zoom)
    }

    @Test
    fun goingBackFromFilledToNormalIsRememberedWithoutRefusingTheBars() {
        h.player(1)
        val folder = playback().memoryFolder
        playback().rememberZoom(ZoomMode.FILL, 1.2f)
        h.graph.settings.setBarsChoice(folder, true)
        playback().rememberZoom(ZoomMode.FIT, 1f)
        assertEquals(ZoomMode.FIT, playback().folderMemory.zoom)
        assertEquals(true, h.graph.settings.barsChoice(folder))
    }

    // endregion
}
