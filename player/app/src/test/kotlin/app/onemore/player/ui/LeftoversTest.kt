package app.onemore.player.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.view.View
import app.onemore.player.R
import app.onemore.player.core.AudioChoice
import app.onemore.player.core.Feature
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.PlaybackService
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * State left over when the video changes, actions that reach a player out of sight, and the
 * cases of the check report that no test of the tester covers.
 */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w411dp-h891dp-port-xhdpi")
class LeftoversTest {
    private lateinit var h: Harness

    @Before
    fun setUp() {
        h = Harness()
        h.grantVideos()
    }

    private val playback get() = h.graph.playback()

    private fun nextVideo() {
        playback.next()
        h.idle(400)
    }

    private fun Activity.openSheet(vararg path: String) {
        (this as PlayerActivity).more()
        h.idle(300)
        for (step in path) {
            byText(step).performClick()
            h.idle(400)
        }
    }

    private fun sounds(selected: String, mime: String = "audio/mp4a-latm") = listOf(
        EngineTrack("a1", TrackKind.AUDIO, "en", null, "audio/mp4a-latm", 2, supported = true, selected = selected == "a1"),
        EngineTrack("a2", TrackKind.AUDIO, "ru", null, mime, 2, supported = true, selected = selected == "a2"),
    )

    private fun markRange() {
        h.engine.positionMs = 600_000
        playback.setAbStart()
        h.engine.positionMs = 660_000
        playback.setAbEnd()
        h.idle(100)
    }

    @Test
    fun theClipCarriesTheSoundBeingListenedTo() {
        h.player(1)
        h.engine.trackList = sounds(selected = "a2")
        markRange()
        assertTrue(playback.saveClip())
        h.idle(200)
        val request = h.graph.clips.let { it as FakeClips }.requests.single()
        assertEquals(AudioChoice("audio/mp4a-latm", "ru", 0, 1), request.audio)
    }

    @Test
    fun soundThatCannotBeCopiedIsNamedBeforeSaving() {
        val a = h.player(1)
        h.engine.trackList = sounds(selected = "a2", mime = "audio/ac3")
        markRange()
        a.openSheet("Отметки")
        assertTrue(a.visibleTexts().toString(), a.visibleTexts().any { "Dolby Digital" in it })
        a.byText("Сохранить отрезок").performClick()
        h.idle(200)
        assertFalse(playback.saveClip())
        assertTrue((h.graph.clips as FakeClips).requests.isEmpty())
    }

    @Test
    fun theResultOfAClipIsNotShownUnderAnotherVideo() {
        h.player(1)
        markRange()
        assertTrue(playback.saveClip())
        h.idle(200)
        assertNotNull(playback.clipResult)
        nextVideo()
        assertNull(playback.clipResult)
    }

    @Test
    fun theFrameStepBarGoesWithItsVideo() {
        val a = h.player(1)
        a.startFrameStep()
        h.idle(300)
        nextVideo()
        assertFalse("−кадр" in a.visibleTexts())
        assertTrue(a.window.decorView.all<View>().none { it.isShown && it.contentDescription == "Следующий кадр" })
    }

    @Test
    fun scrubbingModeEndsWithItsVideo() {
        h.player(1)
        playback.scrubStart()
        nextVideo()
        assertEquals(false, h.engine.scrubbing.last())
        playback.scrubTo(100_000)
        playback.scrubEnd(0, 100_000)
        assertTrue(h.engine.seeks.none { it.first == 100_000L })
    }

    @Test
    fun aSubtitleFilePickedForTheLastVideoIsNotPutOnThisOne() {
        val a = h.player(1)
        val file = h.registerSubtitles()
        a.pickSubtitleFile()
        h.idle(100)
        val asked = shadowOf(a).nextStartedActivityForResult
        nextVideo()
        shadowOf(a).receiveResult(asked.intent, Activity.RESULT_OK, Intent().setData(Uri.parse(file)))
        h.idle(300)
        assertNull(playback.externalFile)
        assertTrue(a.getString(R.string.subtitle_other_video) in a.visibleTexts())
    }

    @Test
    fun untilTheEndOfTheVideoIsNotHeldUpByARepeatedRange() {
        h.player(1)
        markRange()
        playback.startSleepUntilEnd()
        h.engine.seeks.clear()
        h.engine.positionMs = 660_100
        h.idle(600)
        assertTrue("the range is left to run to the end", h.engine.seeks.none { it.first == 600_000L })
        h.engine.end()
        h.idle(300)
        assertFalse(h.engine.playWhenReady)
        assertFalse(playback.sleep.isOn)
    }

    @Test
    fun noHintIsUsedUpWhileNobodyIsLooking() {
        val a = h.player(1)
        h.controller.pause().stop()
        h.graph.hintShown = false
        a.hint(Feature.CLIP)
        h.idle(100)
        assertFalse(h.graph.hintShown)
        assertTrue("the hint is still unused", h.graph.settings.takeHint(Feature.CLIP))
    }

    @Test
    fun aBoostGoesWhenTheVolumeKeysTurnTheSoundDown() {
        h.player(1)
        playback.setVolume(1.8f)
        assertTrue(h.effects.boost > 0)
        val audio = h.app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC) / 2, 0)
        h.idle(600)
        assertEquals(0, h.effects.boost)
    }

    @Test
    fun aRefusedSmallWindowIsExplained() {
        val a = h.player(1)
        // The phone's setting for this app is off: the system answers "no".
        shadowOf(h.app.packageManager).setSystemFeature(android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE, false)
        a.enterPip()
        h.idle(300)
        assertTrue(
            a.visibleTexts().toString(),
            a.getString(R.string.pip_refused, a.getString(R.string.app_name)) in a.visibleTexts(),
        )
    }

    // With background playback on, the screen being away changes nothing for the user.

    @Test
    fun withBackgroundPlaybackOnLeavingDuringLoadingStillStartsOnceTheServiceIsUp() {
        h.graph.settings.background = true
        val held = SlowDisk()
        h.player(1)
        h.graph.io = held
        nextVideo()
        h.controller.pause().stop()
        held.run()
        h.idle(300)
        assertFalse("nothing sounds without the service", h.engine.playWhenReady)
        assertEquals(PlaybackService::class.java.name, shadowOf(h.app).nextStartedService?.component?.className)
        playback.serviceAttached {}
        h.idle(100)
        assertTrue(h.engine.playWhenReady)
    }

    @Test
    fun aPauseWhileLoadingIsKept() {
        val held = SlowDisk()
        h.player(1)
        h.graph.io = held
        nextVideo()
        playback.pause()
        held.run()
        h.idle(300)
        assertFalse(h.engine.playWhenReady)
    }

    @Test
    fun withBackgroundPlaybackOnARestoredVideoStillPlays() {
        h.graph.settings.background = true
        h.player(1)
        val state = android.os.Bundle()
        h.controller.saveInstanceState(state)
        h.controller.pause().stop().destroy()
        playback.release()
        val again = Robolectric.buildActivity(PlayerActivity::class.java).setup(state)
        h.idle(400)
        assertNotNull(again.get())
        assertTrue(h.engine.playWhenReady)
    }
}

/** Keeps work until told to run it, like a slow disk. */
private class SlowDisk : java.util.concurrent.AbstractExecutorService() {
    private val waiting = ArrayDeque<Runnable>()
    private var holding = true

    override fun execute(command: Runnable) {
        if (holding) waiting.add(command) else command.run()
    }

    fun run() {
        holding = false
        while (waiting.isNotEmpty()) waiting.removeFirst().run()
    }

    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: java.util.concurrent.TimeUnit) = true
}
