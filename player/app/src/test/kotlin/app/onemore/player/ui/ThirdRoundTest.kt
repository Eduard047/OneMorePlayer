package app.onemore.player.ui

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.ZoomMode
import app.onemore.player.data.FrameGrabber
import app.onemore.player.data.FrameGrabberFactory
import app.onemore.player.engine.EngineError
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.GestureGuide
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.SubtitleView
import app.onemore.player.ui.player.VideoLayout
import app.onemore.player.ui.settings.SettingsActivity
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

/** Frames with letterbox bars and a picture that differs with the time. */
private class Letterboxed : FrameGrabberFactory {
    var asked = 0

    override fun open(uri: String) = object : FrameGrabber {
        override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap {
            asked++
            val bitmap = Bitmap.createBitmap(192, 108, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.drawColor(Color.BLACK)
            val paint = Paint()
            val step = (timeMs / 1000 % 97).toInt()
            paint.color = Color.rgb(90 + step, 150, 200 - step)
            canvas.drawRect(0f, 14f, 192f, 94f, paint)
            paint.color = Color.WHITE
            canvas.drawCircle(20f + step, 54f, 25f, paint)
            return bitmap
        }

        override fun close() = Unit
    }
}

/** The third round: report, gesture overlay, embedded delay, black bars. */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w891dp-h411dp-land-xhdpi")
class ThirdRoundTest {
    private val harness = Harness()
    private val engine = harness.engine
    private val graph = harness.graph
    private val playback: PlaybackController get() = graph.playback()

    init {
        harness.grantVideos()
    }

    private fun idle(ms: Long = 100) = harness.idle(ms)
    private fun Activity.shows(text: String) = visibleTexts().any { it == text }
    private val PlayerActivity.guide get() = window.decorView.all<GestureGuide>().first()
    private val PlayerActivity.video get() = window.decorView.all<VideoLayout>().first()

    private fun moveTo(position: Long) {
        engine.positionMs = position
        engine.changed()
        idle()
    }

    // region first launch

    @Test
    fun theGesturesAreShownOnceAndTheFirstTouchAlreadyWorks() {
        graph.settings.guideSeen = false
        graph.hintShown = false
        val activity = harness.player()
        assertTrue(activity.guide.isShowing)
        assertTrue("the video plays meanwhile", engine.isPlaying)
        assertFalse("the panel is out of the way", activity.shows("Замок"))
        harness.shot(activity, "player_gestures_landscape")

        moveTo(60_000)
        engine.seeks.clear()
        val x = activity.window.decorView.width * 0.8f
        val y = activity.window.decorView.height * 0.4f
        harness.tap(activity, x, y)
        assertFalse(activity.guide.isShowing)
        idle()
        harness.tap(activity, x, y)
        idle(50)
        assertEquals("the dismissing tap counted as the first of two", listOf(70_000L to true), engine.seeks)

        harness.controller.pause().stop().destroy()
        assertTrue(graph.settings.guideSeen)
        assertFalse(harness.player().guide.isShowing)
    }

    @Test
    fun noNoticeLiesOverTheOverlay() {
        graph.settings.guideSeen = false
        harness.watchedTwoDaysAgo(0, 600_000)
        val activity = harness.player()
        assertTrue(activity.guide.isShowing)
        assertFalse(activity.shows("Сначала"))
        assertFalse(activity.shows("Напомнить, что было"))
        val down = harness.press(activity, 100f, 200f)
        harness.release(activity, down, 100f, 200f)
        idle(200)
        assertTrue("what was waiting is shown then", activity.shows("Напомнить, что было"))
    }

    @Test
    @Config(qualifiers = "w320dp-h533dp-port-hdpi")
    fun theOverlayFitsANarrowPhoneWithLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(1.3f)
        graph.settings.guideSeen = false
        val activity = harness.player()
        val guide = activity.guide
        for (view in guide.all<android.widget.TextView>()) {
            val layout = view.layout
            assertTrue("${view.text}", layout.height <= view.height && view.width > 0)
        }
        harness.shot(activity, "size_320font_gestures")
    }

    // endregion

    // region failure report

    @Test
    fun aCrashIsOfferedAtTheNextLaunchAndNothingIsSentByItself() {
        java.io.File(harness.app.noBackupFilesDir, "crash-new.txt").writeText("One More\njava.lang.Error")

        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        idle(500)
        assertTrue(activity.shows("Поделиться отчётом"))
        assertNull("nothing by itself", shadowOf(activity).nextStartedActivity)
        harness.shot(activity, "library_crash_notice")
        activity.byText("Поделиться отчётом").performClick()
        val chooser = shadowOf(activity).nextStartedActivity
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        @Suppress("DEPRECATION")
        val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
        assertTrue("java.lang.Error" in send.getStringExtra(Intent.EXTRA_TEXT)!!)
        assertFalse(activity.shows("Поделиться отчётом"))

        val again = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        idle(500)
        assertFalse(again.shows("Поделиться отчётом"))
    }

    @Test
    fun theReportOnDemandHoldsErrorsAndDecodersButNoNames() {
        harness.player()
        playback.onDecoder(video = true, "c2.android.avc.decoder")
        engine.fail(EngineError(ErrorKind.VIDEO_DECODER, "H.265", "ERROR_CODE_DECODER_INIT_FAILED"))
        idle()
        val settings = Robolectric.buildActivity(SettingsActivity::class.java).setup().get()
        idle()
        settings.byText("Отчёт о проблеме").performClick()
        idle()
        val chooser = shadowOf(settings).nextStartedActivity
        @Suppress("DEPRECATION")
        val text = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!.getStringExtra(Intent.EXTRA_TEXT)!!
        assertTrue(text, "c2.android.avc.decoder" in text)
        assertTrue(text, "error VIDEO_DECODER H.265 ERROR_CODE_DECODER_INIT_FAILED" in text)
        assertTrue(text, "API " in text)
        for (video in harness.videos.videos) assertFalse(video.title in text)
        assertFalse("content://" in text)
    }

    // endregion

    // region embedded subtitles

    private fun PlayerActivity.subtitles() = window.decorView.all<SubtitleView>().first().contentDescription?.toString().orEmpty()

    @Test
    fun embeddedSubtitlesCanOnlyBeDelayed() {
        val activity = harness.player()
        playback.selectEmbeddedSubtitle("t1")
        idle()
        activity.tracks()
        idle(300)
        assertTrue(activity.shows("Встроенные субтитры сдвигаются только позже"))
        val less = activity.byDescription("Убавить задержку на 0,1 с")
        assertFalse(less.isEnabled)
        less.performClick()
        assertEquals(0L, playback.embeddedDelayMs)
        repeat(10) { activity.byDescription("Позже на 0,1 с").performClick() }
        assertEquals(1_000L, playback.embeddedDelayMs)
        harness.shot(activity, "player_delay_landscape")

        moveTo(10_000)
        engine.cues("Привет")
        idle()
        assertEquals("", activity.subtitles())
        moveTo(11_100)
        assertEquals("Привет", activity.subtitles())

        // A jump makes what was held back out of date.
        playback.seekTo(60_000, offerUndo = false)
        idle()
        assertEquals("", activity.subtitles())
        assertEquals(1_000L, graph.settings.embeddedDelay(1))
    }

    // endregion

    // region narrow phone with large text

    @Test
    @Config(qualifiers = "w320dp-h533dp-port-hdpi")
    fun theNewNoticesAndControlsFitANarrowPhoneWithLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(1.3f)
        java.io.File(harness.app.noBackupFilesDir, "crash-new.txt").writeText("One More\njava.lang.Error")
        val library = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        idle(500)
        assertTrue(library.shows("Поделиться отчётом"))
        harness.shot(library, "size_320font_crash_notice")

        val settings = Robolectric.buildActivity(SettingsActivity::class.java).setup().get()
        idle()
        settings.window.decorView.all<android.widget.ScrollView>().first().let { it.scrollTo(0, it.getChildAt(0).height) }
        idle()
        assertTrue(settings.shows("Отчёт о проблеме"))
        harness.shot(settings, "size_320font_settings_report")

        val activity = harness.player()
        playback.selectEmbeddedSubtitle("t1")
        idle()
        activity.tracks()
        idle(300)
        val scroll = activity.window.decorView.all<android.widget.ScrollView>().last { it.isShown }
        scroll.scrollTo(0, scroll.getChildAt(0).height)
        idle()
        assertTrue(activity.shows("Встроенные субтитры сдвигаются только позже"))
        harness.shot(activity, "size_320font_delay")
    }

    @Test
    @Config(qualifiers = "w640dp-h320dp-land-hdpi")
    fun theBarsOfferFitsASmallPhoneWithLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(1.3f)
        graph.grabbers = Letterboxed()
        val activity = harness.player()
        idle(5_000)
        assertTrue(offered(activity))
        harness.shot(activity, "size_320font_bars_offer")
    }

    // endregion

    // region black bars

    private fun offered(activity: Activity) = activity.shows("Убрать чёрные полосы")

    @Test
    fun barsAreOfferedRemovedOnlyWhenAskedAndRememberedForTheFolder() {
        val frames = Letterboxed()
        graph.grabbers = frames
        val activity = harness.player()
        idle(5_000)
        assertTrue(offered(activity))
        assertEquals("nothing happens by itself", ZoomMode.FIT, activity.video.zoom.mode)
        harness.shot(activity, "player_bars_offer_landscape")
        activity.byText("Убрать чёрные полосы").performClick()
        idle()
        assertEquals(ZoomMode.CROP, activity.video.zoom.mode)
        assertTrue(activity.video.zoom.scale > 1.05f)
        assertEquals(true, graph.settings.barsChoice(1))

        // The next episode: the same choice, but only because its own frames show bars.
        playback.next()
        idle(200)
        assertEquals(ZoomMode.FIT, activity.video.zoom.mode)
        idle(5_000)
        assertEquals(ZoomMode.CROP, activity.video.zoom.mode)
        assertFalse(offered(activity))
        assertTrue(activity.shows("Чёрные полосы убраны"))

        playback.rememberZoom(ZoomMode.FIT, 1f)
        idle()
        assertEquals(false, graph.settings.barsChoice(1))
    }

    @Test
    fun aRefusalIsRememberedAndAVideoIsAskedAboutOnce() {
        graph.grabbers = Letterboxed()
        val activity = harness.player()
        idle(5_000)
        activity.byDescription("Закрыть").performClick()
        idle()
        assertEquals(false, graph.settings.barsChoice(1))
        assertEquals(ZoomMode.FIT, activity.video.zoom.mode)
        playback.next()
        idle(6_000)
        assertFalse(offered(activity))
    }

    @Test
    fun anOfferThatWentUnansweredIsNotRepeatedForTheSameVideo() {
        graph.grabbers = Letterboxed()
        val activity = harness.player()
        idle(5_000)
        assertTrue(offered(activity))
        idle(13_000)
        assertFalse(offered(activity))
        playback.next()
        idle(200)
        playback.previous()
        idle(6_000)
        assertFalse(offered(activity))
    }

    @Test
    fun aWeakPhoneIsLeftAlone() {
        val frames = Letterboxed()
        graph.grabbers = frames
        val manager = harness.app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        shadowOf(manager).setIsLowRamDevice(true)
        val activity = harness.player()
        idle(6_000)
        assertFalse(offered(activity))
        assertEquals(0, frames.asked)
    }

    // endregion
}
