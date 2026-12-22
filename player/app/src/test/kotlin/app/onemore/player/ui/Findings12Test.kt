package app.onemore.player.ui

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.graphics.Bitmap
import android.graphics.Color
import app.onemore.player.core.FolderMemory
import app.onemore.player.core.NoticeBoard
import app.onemore.player.core.NoticeKind
import app.onemore.player.core.VideoItem
import app.onemore.player.core.ZoomMode
import app.onemore.player.data.FrameGrabber
import app.onemore.player.data.FrameGrabberFactory
import app.onemore.player.data.LaunchGuard
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.GestureGuide
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.VideoLayout
import app.onemore.player.ui.safe.SafeActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowToast

private const val SAVED = "Сохранено в Movies/One More"

/** Frames with bars at top and bottom; [working] frames are handed out before they stop coming. */
private class Barred(var working: Int = Int.MAX_VALUE, var onFrame: () -> Unit = {}) : FrameGrabberFactory {
    var opened = 0
    var frames = 0
    override fun open(uri: String): FrameGrabber {
        opened++
        return object : FrameGrabber {
            override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap? {
                onFrame()
                if (frames++ >= working) return null
                val pixels = IntArray(192 * 108) { index ->
                    val x = index % 192
                    val y = index / 192
                    when {
                        y < 13 || y >= 95 -> Color.BLACK
                        x in (frames * 7)..(frames * 7 + 30) -> Color.WHITE
                        else -> Color.rgb(150, 120, 90)
                    }
                }
                return Bitmap.createBitmap(pixels, 192, 108, Bitmap.Config.ARGB_8888)
            }

            override fun close() = Unit
        }
    }
}

/** Work waits until the test lets it go. */
private class Held : java.util.concurrent.AbstractExecutorService() {
    private val tasks = ArrayDeque<Runnable>()
    override fun execute(command: Runnable) = tasks.addLast(command)
    fun run() {
        while (tasks.isNotEmpty()) tasks.removeFirst().run()
    }

    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: java.util.concurrent.TimeUnit) = true
}

/** The findings of the 1.2 check that had no test of their own. */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w800dp-h360dp-land-xhdpi")
class Findings12Test {
    private fun PlayerActivity.zoom() = window.decorView.all<VideoLayout>().first().zoom
    private fun PlayerActivity.guide() = window.decorView.all<GestureGuide>().first()

    private fun harness(grabbers: FrameGrabberFactory? = null) = Harness().also {
        it.grantVideos()
        if (grabbers != null) it.graph.grabbers = grabbers
    }

    private fun Harness.updatedInstall() {
        shadowOf(app.packageManager).getInternalMutablePackageInfo(app.packageName).apply {
            firstInstallTime = 1_000
            lastUpdateTime = 2_000
        }
    }

    private fun Harness.folder() = videos.videos[1].folderId

    // region gesture guide

    @Test
    fun someoneWhoUpdatesAndHasWatchedVideosNeverSeesTheGuide() {
        val h = harness()
        h.updatedInstall()
        h.graph.settings.guideSeen = false
        h.watchedTwoDaysAgo(2, 100_000)
        val a = h.player(1)
        assertFalse(a.guide().isShowing)
        assertTrue(h.graph.settings.guideSeen)
    }

    @Test
    fun someoneWhoUpdatesWithoutHavingWatchedAnythingStillSeesIt() {
        val h = harness()
        h.updatedInstall()
        h.graph.settings.guideSeen = false
        assertTrue(h.player(1).guide().isShowing)
    }

    @Test
    fun theGuideStaysWhileTheVideoIsPausedAndCountsOnlyPlayback() {
        val h = harness()
        h.graph.settings.guideSeen = false
        val a = h.player(1)
        h.graph.playback!!.pause()
        h.idle(30_000)
        assertTrue(a.guide().isShowing)
        h.graph.playback!!.play()
        h.idle(4_000)
        assertTrue(a.guide().isShowing)
        h.idle(3_000)
        assertFalse(a.guide().isShowing)
    }

    @Test
    fun heldNoticesGetTheirFullTimeAfterwards() {
        val board = NoticeBoard()
        board.post(NoticeKind.RESUME, 0, 5_000)
        board.hold(true, 1_000)
        board.post(NoticeKind.UNDO, 2_000, 6_000)
        assertEquals(NoticeKind.UNDO, board.current(60_000))
        assertNull(board.nextExpiry())
        board.hold(false, 60_000)
        assertEquals(NoticeKind.UNDO, board.current(64_999))
        board.dismiss(NoticeKind.UNDO)
        assertEquals(NoticeKind.RESUME, board.current(64_999))
        assertNull(board.current(65_000))
    }

    // endregion

    // region black bars

    @Test
    fun aZoomByHandEndsTheFoldersAnswer() {
        val h = harness(Barred())
        h.graph.settings.setBarsChoice(h.folder(), true)
        h.player(1)
        h.graph.playback!!.rememberZoom(ZoomMode.FREE, 2f)
        assertEquals(false, h.graph.settings.barsChoice(h.folder()))
    }

    @Test
    fun aZoomByHandBeforeTheFileIsReadOutlastsTheFoldersMemory() {
        val h = harness(Barred())
        h.graph.settings.setBarsChoice(h.folder(), true)
        h.graph.store.saveFolder(h.folder(), FolderMemory(zoom = ZoomMode.FILL))
        val io = Held()
        h.graph.io = io
        val a = h.player(1)
        h.graph.playback!!.rememberZoom(ZoomMode.FREE, 2f)
        repeat(4) {
            io.run()
            h.idle(100)
        }
        h.idle(6_000)
        io.run()
        assertEquals(ZoomMode.FREE, a.zoom().mode)
        assertEquals(2f, h.graph.playback!!.folderMemory.zoomScale)
        assertEquals(false, h.graph.settings.barsChoice(h.folder()))
    }

    @Test
    fun theSearchRunsOncePerFileAndItsAnswerIsKept() {
        val grabbers = Barred()
        val h = harness(grabbers)
        h.graph.settings.setBarsChoice(h.folder(), true)
        val a = h.player(1)
        h.idle(6_000)
        assertEquals(1, grabbers.opened)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
        h.graph.playback!!.retry()
        h.idle(6_000)
        assertEquals(1, grabbers.opened)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
    }

    @Test
    fun theSearchWaitsForPlayback() {
        val grabbers = Barred()
        val h = harness(grabbers)
        h.player(1)
        h.idle(2_000)
        h.graph.playback!!.pause()
        h.idle(20_000)
        assertEquals(0, grabbers.opened)
        h.graph.playback!!.play()
        h.idle(3_000)
        assertEquals(0, grabbers.opened)
        h.idle(2_000)
        assertEquals(1, grabbers.opened)
    }

    @Test
    fun theFirstMissingFrameEndsTheSearchQuietly() {
        val grabbers = Barred(working = 2)
        val h = harness(grabbers)
        val a = h.player(1)
        h.idle(10_000)
        assertEquals(3, grabbers.frames)
        assertFalse(a.visibleTexts().any { it.contains("полосы") })
    }

    @Test
    fun aSlowSearchIsGivenUp() {
        val grabbers = Barred()
        val h = harness(grabbers)
        var late = 0L
        val clock = h.graph.clock
        h.graph.clock = object : app.onemore.player.core.Clock {
            override fun uptimeMs() = clock.uptimeMs() + late
            override fun wallMs() = clock.wallMs()
        }
        grabbers.onFrame = { late += 6_000 }
        val a = h.player(1)
        h.idle(10_000)
        assertTrue("frames ${grabbers.frames}", grabbers.frames in 1..3)
        assertFalse(a.visibleTexts().any { it.contains("полосы") })
    }

    @Test
    fun aSearchCutShortByLeavingRunsAgainAndTheChoiceStays() {
        val grabbers = Barred()
        val h = harness(grabbers)
        val worker = Held()
        h.graph.settings.setBarsChoice(h.folder(), true)
        h.graph.frameWorker = worker
        val a = h.player(1)
        h.idle(5_000)
        // The next video starts before the search has looked at anything.
        h.graph.playback!!.next()
        repeat(30) { worker.run() }
        h.idle(200)
        assertEquals(true, h.graph.settings.barsChoice(h.folder()))
        h.graph.playback!!.previous()
        h.graph.playback!!.previous()
        h.idle(6_000)
        repeat(30) { worker.run() }
        h.idle(200)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
    }

    @Test
    fun anEpisodeStartedWithTheScreenOffIsSearchedOnReturn() {
        val h = harness(Barred())
        h.graph.settings.background = true
        h.graph.settings.setBarsChoice(h.folder(), true)
        val a = h.player(1)
        h.idle(1_000)
        h.controller.pause().stop()
        h.graph.playback!!.next()
        h.graph.playback!!.play()
        h.idle(8_000)
        h.controller.restart().start().resume()
        h.graph.playback!!.play()
        h.idle(8_000)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
    }

    @Test
    fun aSmallFileFromAnotherAppIsSearchedByTheSizeThePlayerSees() {
        for ((width, expected) in listOf(1920 to 1, 3840 to 0, 0 to 0)) {
            val grabbers = Barred()
            val h = harness(grabbers)
            h.engine.videoWidth = width
            h.engine.videoHeight = width * 9 / 16
            h.videos.videos = listOf(VideoItem("content://other.files/$width.mkv", "$width.mkv", sizeBytes = 9_000, durationMs = 5_400_000))
            h.player(0)
            h.idle(8_000)
            assertEquals("width $width", expected, grabbers.opened)
            h.graph.playback!!.release()
        }
    }

    // endregion

    // region clip finished out of sight

    private fun leaveWhileSaving(h: Harness) {
        val worker = Held()
        h.graph.clipWorker = worker
        h.graph.inForeground = { false }
        h.player(1)
        val p = h.graph.playback!!
        h.engine.positionMs = 10_000
        p.setAbStart()
        h.engine.positionMs = 20_000
        p.setAbEnd()
        assertTrue(p.saveClip())
        h.controller.pause().stop()
        ShadowToast.reset()
        worker.run()
        h.idle(200)
    }

    private fun Harness.notifications(): List<String> =
        shadowOf(app.getSystemService(NotificationManager::class.java)).allNotifications
            .map { it.extras.getCharSequence(Notification.EXTRA_TEXT).toString() }

    @Test
    @Config(sdk = [33])
    fun withoutThePermissionTheResultWaitsForTheNextOpening() {
        val h = harness()
        leaveWhileSaving(h)
        assertEquals(0, ShadowToast.shownToastCount())
        assertTrue(h.notifications().none { it == SAVED })
        assertEquals(SAVED, h.graph.settings.pendingClipMessage)
        assertNull(shadowOf(h.controller.get()).lastRequestedPermission)
        Robolectric.buildActivity(LibraryActivity::class.java).setup()
        assertEquals(SAVED, ShadowToast.getTextOfLatestToast())
        assertNull(h.graph.settings.pendingClipMessage)
    }

    @Test
    @Config(sdk = [33])
    fun returningToThePlayerShowsTheWaitingResult() {
        val h = harness()
        leaveWhileSaving(h)
        h.idle(20_000)
        h.controller.restart().start().resume()
        h.idle(300)
        assertTrue(h.controller.get().visibleTexts().contains(SAVED))
        assertNull(h.graph.settings.pendingClipMessage)
    }

    @Test
    @Config(sdk = [33])
    fun withThePermissionANotificationSaysIt() {
        val h = harness()
        shadowOf(h.app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        leaveWhileSaving(h)
        assertEquals(listOf(SAVED), h.notifications())
        assertNull(h.graph.settings.pendingClipMessage)
    }

    @Test
    @Config(sdk = [29])
    fun beforeAndroid13AToastStillSaysIt() {
        val h = harness()
        leaveWhileSaving(h)
        assertEquals(SAVED, ShadowToast.getTextOfLatestToast())
    }

    // endregion

    // region crashes at launch

    private fun library(anyway: Boolean = false): LibraryActivity {
        val intent = android.content.Intent(org.robolectric.RuntimeEnvironment.getApplication(), LibraryActivity::class.java)
        if (anyway) intent.putExtra(LibraryActivity.EXTRA_ANYWAY, true)
        return Robolectric.buildActivity(LibraryActivity::class.java, intent).create().get()
    }

    @Test
    fun onlyCrashesSoonAfterLaunchAndInARowCount() {
        val h = harness()
        var now = 0L
        val guard = LaunchGuard(h.app) { now }
        guard.crashed()
        assertFalse(guard.tripped)
        now = 60_000
        guard.crashed()
        guard.starting()
        guard.crashed()
        assertFalse(guard.tripped)
        guard.crashed()
        assertTrue(guard.tripped)
        guard.survived()
        assertFalse(guard.tripped)
    }

    @Test
    fun afterTwoSuchCrashesTheMinimalScreenComesUpBeforeAnythingIsLoaded() {
        val h = harness()
        h.graph.videos = object : app.onemore.player.data.VideoSource {
            override fun all(): List<VideoItem> = error("the library is broken")
            override fun describe(uri: String, fallbackName: String): VideoItem = error("broken")
        }
        h.app.launchGuard.crashed()
        h.app.launchGuard.crashed()
        val library = library()
        assertTrue(library.isFinishing)
        val next = shadowOf(library).nextStartedActivity
        assertEquals(SafeActivity::class.java.name, next.component!!.className)

        val safe = Robolectric.buildActivity(SafeActivity::class.java).setup().get()
        safe.byText("Поделиться отчётом").performClick()
        assertEquals(android.content.Intent.ACTION_CHOOSER, shadowOf(safe).nextStartedActivity.action)
        safe.byText("Открыть приложение").performClick()
        val open = shadowOf(safe).nextStartedActivity
        assertTrue(open.getBooleanExtra(LibraryActivity.EXTRA_ANYWAY, false))
    }

    @Test
    fun openingAnywayAndSurvivingForgetsTheCrashes() {
        val h = harness()
        h.app.launchGuard.crashed()
        h.app.launchGuard.crashed()
        assertFalse(library(anyway = true).isFinishing)
        assertTrue(h.app.launchGuard.tripped)
        h.idle(LaunchGuard.EARLY_MS + 500)
        assertFalse(h.app.launchGuard.tripped)
    }

    @Test
    fun aPlayerThatLivedForAWhileAlsoEndsTheRowOfCrashes() {
        val h = harness()
        h.app.launchGuard.crashed()
        h.app.launchGuard.crashed()
        h.player(1)
        h.idle(LaunchGuard.EARLY_MS + 500)
        assertFalse(h.app.launchGuard.tripped)
    }

    @Test
    fun theCrashHandlerCountsTheCrash() {
        val h = harness()
        val before = Thread.getDefaultUncaughtExceptionHandler()
        // Nothing behind it, so that the test runner is not told of these crashes.
        Thread.setDefaultUncaughtExceptionHandler { _, _ -> }
        try {
            h.graph.reports.installCrashHandler(h.app.launchGuard::crashed)
            val handler = Thread.getDefaultUncaughtExceptionHandler() as app.onemore.player.core.CrashHandler
            handler.uncaughtException(Thread.currentThread(), RuntimeException())
            assertFalse(h.app.launchGuard.tripped)
            h.graph.reports.installCrashHandler(h.app.launchGuard::crashed)
            Thread.getDefaultUncaughtExceptionHandler()!!.uncaughtException(Thread.currentThread(), RuntimeException())
            assertTrue(h.app.launchGuard.tripped)
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(before)
        }
    }

    // endregion

    // region screens

    private fun safeShot(name: String) {
        val h = harness()
        val a = Robolectric.buildActivity(SafeActivity::class.java).setup().get()
        h.idle(100)
        h.shot(a, name)
    }

    @Test
    @Config(qualifiers = "w320dp-h568dp-port-xhdpi")
    fun safeScreenNarrow() = safeShot("safe-320")

    @Test
    @Config(qualifiers = "w411dp-h891dp-port-xhdpi")
    fun safeScreenWide() = safeShot("safe-411")

    // endregion
}
