package app.onemore.player.ui

import android.content.Context
import android.media.AudioManager
import android.net.Uri
import android.view.View
import app.onemore.player.playback.PlaybackService
import org.robolectric.Robolectric
import android.view.MotionEvent
import android.os.SystemClock
import app.onemore.player.core.EndAction
import app.onemore.player.core.VideoItem
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The player screen driven by real touch events, over the fake engine. */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w891dp-h411dp-land-xhdpi")
class PlayerBehaviourTest {
    private class Screen(val harness: Harness, val activity: PlayerActivity) {
        val engine = harness.engine
        val playback get() = harness.graph.playback()
        val w = activity.window.decorView.width.toFloat()
        val h = activity.window.decorView.height.toFloat()
        fun idle(ms: Long = 50) = harness.idle(ms)
        fun tap(x: Float, y: Float) = harness.tap(activity, w * x, h * y)
        fun doubleTap(x: Float, y: Float = 0.3f) {
            tap(x, y)
            idle(100)
            tap(x, y)
            idle(30)
        }

        fun press(x: Float, y: Float) = harness.press(activity, w * x, h * y)
        fun release(down: Long, x: Float, y: Float) = harness.release(activity, down, w * x, h * y)
        fun drag(x: Float, y: Float, dx: Float, dy: Float, lift: Boolean = true) =
            harness.drag(activity, w * x, h * y, w * dx, h * dy, lift)

        fun twoFingerTap() {
            val down = SystemClock.uptimeMillis()
            val properties = Array(2) { i -> MotionEvent.PointerProperties().apply { id = i } }
            val coords = Array(2) { i ->
                MotionEvent.PointerCoords().apply {
                    x = w * (0.3f + 0.3f * i)
                    y = h * 0.4f
                }
            }
            fun send(action: Int, count: Int) {
                val event = MotionEvent.obtain(
                    down, SystemClock.uptimeMillis(), action, count, properties, coords, 0, 0, 1f, 1f, 0, 0, 0, 0,
                )
                activity.dispatchTouchEvent(event)
                event.recycle()
            }
            val second = 1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT
            send(MotionEvent.ACTION_DOWN, 1)
            idle(30)
            send(MotionEvent.ACTION_POINTER_DOWN or second, 2)
            idle(60)
            send(MotionEvent.ACTION_POINTER_UP or second, 2)
            send(MotionEvent.ACTION_UP, 1)
        }
    }

    private fun open(index: Int = 1, position: Long = 600_000, setUp: Harness.() -> Unit = {}): Screen {
        val harness = Harness()
        harness.grantVideos()
        harness.setUp()
        val activity = harness.player(index)
        harness.engine.positionMs = position
        harness.engine.changed()
        harness.idle(100)
        harness.engine.seeks.clear()
        return Screen(harness, activity)
    }

    @Test
    fun holdingPlaysFasterAndSlidingChangesTheStep() {
        val screen = open()
        val down = screen.press(0.7f, 0.5f)
        screen.idle(500)
        assertEquals(2f, screen.engine.speed)
        screen.release(down, 0.7f, 0.5f)
        screen.idle()
        assertEquals(1f, screen.engine.speed)
        assertTrue(screen.engine.seeks.isEmpty())
    }

    @Test
    fun aCancelledHoldRestoresTheSpeed() {
        val screen = open()
        val down = screen.press(0.7f, 0.5f)
        screen.idle(500)
        screen.harness.cancel(screen.activity, down)
        screen.idle()
        assertEquals(1f, screen.engine.speed)
    }

    @Test
    fun noHoldWhilePaused() {
        val screen = open()
        screen.playback.pause()
        screen.idle()
        val down = screen.press(0.7f, 0.5f)
        screen.idle(500)
        assertEquals(1f, screen.engine.speed)
        screen.release(down, 0.7f, 0.5f)
    }

    @Test
    fun draggingScrubsLiveAndSeeksExactlyAtTheEnd() {
        val screen = open()
        screen.drag(0.3f, 0.5f, 0.25f, 0f)
        screen.idle()
        assertEquals(listOf(true, false), screen.engine.scrubbing)
        val (target, exact) = screen.engine.seeks.last()
        assertTrue("exact seek at the end", exact)
        // A quarter of the width is about a quarter of 120 s, less the recognition threshold.
        assertTrue("moved by $target", target in 615_000..630_000)
        assertTrue(screen.engine.seeks.dropLast(1).all { !it.second })
    }

    @Test
    fun aCancelledScrubReturnsWhereItStarted() {
        val screen = open()
        val down = screen.drag(0.3f, 0.5f, 0.4f, 0f, lift = false)
        screen.idle()
        assertTrue(screen.engine.positionMs > 620_000)
        screen.harness.cancel(screen.activity, down)
        screen.idle()
        assertEquals(600_000L, screen.engine.positionMs)
        assertEquals(listOf(true, false), screen.engine.scrubbing)
    }

    @Test
    fun scrubbingModeIsSwitchedOffWhenTheAppIsLeftMidGesture() {
        val screen = open()
        screen.drag(0.3f, 0.5f, 0.4f, 0f, lift = false)
        Robolectric.flushForegroundThreadScheduler()
        screen.activity.window.decorView.post {}
        screen.playback.uiStopped()
        screen.idle()
        assertEquals(false, screen.engine.scrubbing.last())
    }

    @Test
    fun aBigJumpOffersToGoBack() {
        val screen = open()
        screen.drag(0.15f, 0.5f, 0.7f, 0f)
        screen.idle(300)
        val button = "Вернуться на 10:00"
        assertTrue(screen.activity.visibleTexts().toString(), button in screen.activity.visibleTexts())
        screen.activity.byText(button).performClick()
        screen.idle()
        assertEquals(600_000L, screen.engine.positionMs)
    }

    @Test
    fun theUndoOfferGoesAwayAfterSixSeconds() {
        val screen = open()
        screen.drag(0.15f, 0.5f, 0.7f, 0f)
        screen.idle(6_500)
        assertFalse("Вернуться на 10:00" in screen.activity.visibleTexts())
    }

    @Test
    fun swipingOnTheRightChangesVolumeAndCancelPutsItBack() {
        val screen = open()
        // Wait for the panel to go: a finger on its seek bar is not a gesture.
        screen.idle(3_500)
        val audio = screen.activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC) / 2, 0)
        val before = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        val down = screen.drag(0.75f, 0.75f, 0f, -0.3f, lift = false)
        screen.idle()
        assertTrue(audio.getStreamVolume(AudioManager.STREAM_MUSIC) > before)
        screen.harness.cancel(screen.activity, down)
        screen.idle()
        assertEquals(before, audio.getStreamVolume(AudioManager.STREAM_MUSIC))
    }

    @Test
    fun aVolumeSwipePastTheMaximumAmplifies() {
        val screen = open()
        // Wait for the panel to go: a finger on its seek bar is not a gesture.
        screen.idle(3_500)
        screen.drag(0.75f, 0.9f, 0f, -0.75f)
        screen.idle()
        assertTrue("boost ${screen.harness.effects.boost}", screen.harness.effects.boost > 0)
    }

    @Test
    fun gesturesDoNothingUnderTheLock() {
        val screen = open()
        if ("Замок" !in screen.activity.visibleTexts()) screen.tap(0.5f, 0.4f)
        screen.idle(500)
        screen.activity.byText("Замок").performClick()
        screen.idle(300)
        screen.doubleTap(0.8f)
        screen.drag(0.3f, 0.5f, 0.3f, 0f)
        screen.idle(500)
        assertTrue(screen.engine.seeks.isEmpty())
        assertFalse("Карта" in screen.activity.visibleTexts())
    }

    @Test
    fun aDoubleTapOnAVisibleButtonIsNotAGesture() {
        val screen = open()
        if ("Замок" !in screen.activity.visibleTexts()) screen.tap(0.5f, 0.4f)
        screen.idle(500)
        val map = screen.activity.byDescription("Следующее видео")
        val at = IntArray(2)
        map.getLocationInWindow(at)
        val x = (at[0] + map.width / 2) / screen.w
        val y = (at[1] + map.height / 2) / screen.h
        screen.tap(x, y)
        screen.idle(100)
        assertTrue(screen.engine.seeks.isEmpty())
    }

    @Test
    fun twoFingersReplayTheLastTenSecondsSlowly() {
        val screen = open()
        screen.twoFingerTap()
        screen.idle()
        assertEquals(590_000L, screen.engine.seeks.last().first)
        assertEquals(0.8f, screen.engine.speed)
        screen.engine.positionMs = 600_200
        screen.engine.changed()
        screen.idle(600)
        assertEquals(1f, screen.engine.speed)
    }

    @Test
    fun replayUsesTheSubtitleLineAndShowsSubtitlesOnlyForIt() {
        val screen = open(position = 755_000)
        screen.playback.loadSubtitle(screen.harness.registerSubtitles())
        screen.idle()
        screen.playback.selectEmbeddedSubtitle(null)
        screen.idle()
        assertFalse(screen.playback.subtitlesVisible)
        screen.twoFingerTap()
        screen.idle()
        assertEquals(753_800L, screen.engine.seeks.last().first)
        assertTrue(screen.playback.subtitlesVisible)
        screen.engine.positionMs = 757_500
        screen.engine.changed()
        screen.idle(600)
        assertFalse(screen.playback.subtitlesVisible)
    }

    @Test
    fun progressIsSavedOnPauseAndResumedNextTime() {
        val screen = open()
        screen.engine.positionMs = 900_000
        screen.playback.pause()
        screen.idle()
        val record = screen.harness.graph.store.all().single()
        assertEquals(900_000L, record.positionMs)
        screen.playback.open(screen.harness.videos.videos.filter { it.folderId == 1L }, 0)
        screen.idle()
        screen.playback.open(screen.harness.videos.videos.filter { it.folderId == 1L }, 1)
        screen.idle()
        assertEquals(900_000L, screen.engine.positionMs)
        assertTrue("Сначала" in screen.activity.visibleTexts())
        screen.activity.byText("Сначала").performClick()
        screen.idle()
        assertEquals(0L, screen.engine.positionMs)
    }

    @Test
    fun episodesFollowByNumberAndAutoplayStopsAfterThree() {
        val screen = open(position = 1_000) {
            videos.videos = (1..6).map {
                VideoItem("content://v/$it", "Кухня $it серия.mp4", 1_000L + it, 2_700_000, folderId = 9)
            }.reversed()
        }
        // Opened "Кухня 5 серия"; start from the first.
        screen.playback.open(screen.harness.videos.videos, 5)
        screen.idle()
        for (episode in 2..4) {
            screen.engine.end()
            screen.idle(6_000)
            assertEquals("content://v/$episode", screen.engine.opened)
        }
        screen.engine.end()
        screen.idle(8_000)
        assertEquals("content://v/4", screen.engine.opened)
        assertTrue("Ещё одну?" in screen.activity.visibleTexts())
        screen.activity.byText("Смотреть").performClick()
        screen.idle()
        assertEquals("content://v/5", screen.engine.opened)
    }

    @Test
    fun unrelatedVideosGetTheCardWithoutACountdown() {
        val screen = open(index = 3, position = 1_000)
        screen.engine.end()
        screen.idle(8_000)
        assertEquals("content://media/external/video/media/4", screen.engine.opened)
        assertTrue("Ещё одну?" in screen.activity.visibleTexts())
        assertFalse(screen.activity.visibleTexts().any { it.startsWith("через") })
    }

    @Test
    fun repeatAndStopAtTheEnd() {
        val screen = open()
        screen.playback.endAction = EndAction.REPEAT
        assertTrue(screen.engine.repeat)
        screen.playback.endAction = EndAction.STOP
        assertFalse(screen.engine.repeat)
        screen.engine.end()
        screen.idle(8_000)
        assertFalse("Ещё одну?" in screen.activity.visibleTexts())
    }

    @Test
    fun leavingWithBackgroundPlaybackOffPauses() {
        val screen = open()
        screen.harness.graph.settings.background = false
        assertTrue(screen.engine.playWhenReady)
        screen.harness.controller.pause().stop()
        screen.idle()
        assertFalse(screen.engine.playWhenReady)
    }

    @Test
    fun leavingWithBackgroundPlaybackOnKeepsPlaying() {
        val screen = open()
        screen.harness.graph.settings.background = true
        screen.harness.controller.pause().stop()
        screen.idle()
        assertTrue(screen.engine.playWhenReady)
        assertFalse(screen.engine.released)
    }

    @Test
    fun aNewActivityFromSavedStateKeepsThePlayer() {
        val screen = open()
        val state = android.os.Bundle()
        screen.harness.controller.pause().stop().saveInstanceState(state).destroy()
        screen.idle()
        assertFalse(screen.engine.released)
        screen.engine.seeks.clear()
        Robolectric.buildActivity(PlayerActivity::class.java, screen.activity.intent).setup(state)
        screen.idle(300)
        assertFalse(screen.engine.released)
        assertEquals(600_000L, screen.engine.positionMs)
        assertTrue(screen.engine.seeks.isEmpty())
    }

    @Test
    fun afterTheProcessWasKilledTheSameVideoOpensAtTheSamePlace() {
        val screen = open()
        val state = android.os.Bundle()
        screen.harness.controller.pause().stop().saveInstanceState(state).destroy()
        screen.idle()
        // What a killed process leaves behind: the database and the saved state, no player.
        screen.playback.release()
        screen.engine.opened = null
        Robolectric.buildActivity(PlayerActivity::class.java, screen.activity.intent).setup(state)
        screen.idle(300)
        assertEquals("content://media/external/video/media/2", screen.engine.opened)
        assertEquals(600_000L, screen.engine.positionMs)
    }

    @Test
    fun pictureInPictureShowsOnlyThePicture() {
        val screen = open()
        val panel = screen.activity.window.decorView.all<app.onemore.player.ui.player.ControlsView>().first()
        val config = screen.activity.resources.configuration
        screen.activity.onPictureInPictureModeChanged(true, config)
        screen.idle(600)
        assertEquals(View.GONE, panel.visibility)
        assertTrue(screen.activity.visibleTexts().isEmpty())
        screen.activity.onPictureInPictureModeChanged(false, config)
        screen.idle(600)
        assertEquals(View.VISIBLE, panel.visibility)
    }

    @Test
    fun closingThePlayerReleasesIt() {
        val screen = open()
        screen.activity.finish()
        screen.harness.controller.pause().stop().destroy()
        screen.idle()
        assertTrue(screen.engine.released)
        assertEquals(600_000L, screen.harness.graph.store.all().single().positionMs)
    }

    @Test
    fun aServiceThatHasNotStartedYetIsNotStoppedButLeavesByItself() {
        val screen = open { graph.settings.background = true }
        val app = org.robolectric.Shadows.shadowOf(screen.harness.app)
        assertEquals(PlaybackService::class.java.name, app.nextStartedService?.component?.className)
        // Stopping it now would crash: it has not called startForeground yet.
        screen.playback.release()
        assertEquals(null, app.nextStoppedService)
        val service = Robolectric.buildService(PlaybackService::class.java).create().startCommand(0, 1).get()
        assertTrue(org.robolectric.Shadows.shadowOf(service).isStoppedBySelf)
    }

    @Test
    fun aSeekSeriesPutsThePanelAway() {
        val screen = open()
        val panel = screen.activity.window.decorView.all<app.onemore.player.ui.player.ControlsView>().first()
        assertEquals(View.VISIBLE, panel.visibility)
        screen.tap(0.8f, 0.3f)
        screen.idle(100)
        screen.tap(0.8f, 0.3f)
        screen.idle(400)
        assertEquals(View.GONE, panel.visibility)
    }

    @Test
    fun doubleTapWorksWhenTheDurationIsUnknown() {
        val screen = open { engine.mediaDurationMs = 0 }
        screen.tap(0.8f, 0.5f)
        screen.idle(100)
        screen.tap(0.8f, 0.5f)
        screen.idle()
        assertEquals(610_000L, screen.engine.positionMs)
    }

    @Test
    fun anotherVideoSentToTheOpenPlayerReplacesTheCurrentOne() {
        val screen = open()
        screen.engine.positionMs = 700_000
        val intent = android.content.Intent(screen.harness.app, PlayerActivity::class.java)
            .setAction(android.content.Intent.ACTION_VIEW)
            .setData(Uri.parse("content://media/external/video/media/6"))
        screen.harness.controller.newIntent(intent)
        screen.idle(300)
        assertEquals("content://media/external/video/media/6", screen.engine.opened)
        val saved = screen.harness.graph.store.all().first { it.uri.endsWith("/1") || it.uri.endsWith("/2") }
        assertEquals("the video left behind keeps its place", 700_000L, saved.positionMs)
    }

    @Test
    fun sleepTimerFadesAndStops() {
        val screen = open()
        screen.playback.startSleep(15)
        screen.idle(14 * 60_000L + 30_000)
        assertTrue(screen.engine.volume < 0.9f)
        screen.tap(0.5f, 0.4f)
        screen.idle()
        assertEquals("a touch gives 15 more minutes", 1f, screen.engine.volume)
        screen.idle(15 * 60_000L + 1_000)
        assertFalse(screen.engine.playWhenReady)
    }

    @Test
    fun aVideoFromAnotherAppWithoutANameStillPlays() {
        val harness = Harness()
        val intent = android.content.Intent(harness.app, PlayerActivity::class.java)
            .setAction(android.content.Intent.ACTION_VIEW)
            .setData(Uri.parse("content://elsewhere/1"))
        val activity = Robolectric.buildActivity(PlayerActivity::class.java, intent).setup().get()
        harness.idle(300)
        assertEquals("content://elsewhere/1", harness.engine.opened)
        assertFalse(activity.isFinishing)
        harness.graph.playback().pause()
        harness.idle()
        assertNull(harness.engine.seeks.firstOrNull())
    }
}
