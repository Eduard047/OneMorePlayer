package app.onemore.player.ui

import android.content.Intent
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.settings.SettingsActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w411dp-h891dp-port-xhdpi")
class SmokeTest {
    private fun Harness.library(): LibraryActivity {
        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        idle(500)
        return activity
    }

    @Test
    fun libraryWithoutPermissionExplainsAndOffersSettings() {
        val harness = Harness()
        val activity = harness.library()
        assertTrue("Нет доступа к видео" in activity.visibleTexts())
        assertTrue("Открыть настройки" in activity.visibleTexts())
        harness.shot(activity, "library_no_permission_portrait")
    }

    @Test
    fun emptyLibrary() {
        val harness = Harness()
        harness.grantVideos()
        harness.videos.videos = emptyList()
        val activity = harness.library()
        assertTrue("Нет видео" in activity.visibleTexts())
        harness.shot(activity, "library_empty_portrait")
    }

    @Test
    fun libraryShowsVideosAndOpensOne() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        assertTrue("Отпуск на Байкале" in activity.visibleTexts())
        harness.shot(activity, "library_portrait")

        activity.byText("Отпуск на Байкале").performClick()
        val started = shadowOf(activity).nextStartedActivity
        assertEquals(Intent.ACTION_VIEW, started.action)
        assertEquals("content://media/external/video/media/6", started.dataString)
        assertEquals(2, harness.graph.handoff.size)

        activity.byText("Папки").performClick()
        harness.idle(300)
        assertTrue("3 видео" in activity.visibleTexts())
        harness.shot(activity, "library_folders_portrait")
    }

    @Test
    @Config(qualifiers = "w891dp-h411dp-land-xhdpi")
    fun libraryLandscape() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        harness.shot(activity, "library_landscape")
    }

    @Test
    @Config(qualifiers = "w320dp-h533dp-port-hdpi")
    fun libraryOnASmallScreen() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        harness.shot(activity, "library_320dp")
    }

    @Test
    fun doubleTapOnTheRightSeeksTenThenTwentySeconds() {
        val harness = Harness()
        val activity = harness.player()
        harness.engine.positionMs = 60_000
        harness.engine.seeks.clear()
        val x = activity.window.decorView.width * 0.8f
        val y = activity.window.decorView.height * 0.3f

        harness.tap(activity, x, y)
        harness.idle(100)
        harness.tap(activity, x, y)
        harness.idle(30)
        assertEquals(listOf(70_000L to true), harness.engine.seeks)

        harness.idle(200)
        // The position lags behind during a series: the target must not be taken from it.
        harness.engine.positionMs = 70_000
        harness.tap(activity, x, y)
        harness.idle(30)
        assertEquals(listOf(70_000L to true, 80_000L to true), harness.engine.seeks)
        val ripple = activity.window.decorView.all<app.onemore.player.ui.player.SeekRippleView>().first()
        assertTrue("the wave is on screen", ripple.isShown)
    }

    @Test
    fun russianPluralsEvenOnAnEnglishPhone() {
        val harness = Harness()
        val activity = harness.player()
        val resources = activity.resources
        val minutes = app.onemore.player.R.plurals.minutes
        assertEquals("21 минута", resources.getQuantityString(minutes, 21, 21))
        assertEquals("3 минуты", resources.getQuantityString(minutes, 3, 3))
        assertEquals("15 минут", resources.getQuantityString(minutes, 15, 15))
    }

    @Test
    fun settingsOpen() {
        val harness = Harness()
        val activity = Robolectric.buildActivity(SettingsActivity::class.java).setup().get()
        harness.idle()
        assertTrue("One More Player" in activity.visibleTexts())
        harness.shot(activity, "settings_portrait")
    }
}
