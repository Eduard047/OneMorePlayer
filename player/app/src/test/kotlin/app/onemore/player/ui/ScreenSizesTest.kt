package app.onemore.player.ui

import android.view.View
import app.onemore.player.core.VideoItem
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.ControlsView
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Small phones, big fonts, split screen, foldables and tablets: the panel and menus must fit. */
@RunWith(RobolectricTestRunner::class)
class ScreenSizesTest {
    private fun screens(suffix: String, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.player(1)
        harness.engine.positionMs = 754_000
        harness.engine.changed()
        harness.idle(300)
        showPanel(harness, activity)
        harness.shot(activity, "size_${suffix}_controls")
        assertPanelFits(activity)
        activity.byDescription("Ещё").performClick()
        harness.idle(600)
        harness.shot(activity, "size_${suffix}_menu")
    }

    private fun showPanel(harness: Harness, activity: PlayerActivity) {
        val decor = activity.window.decorView
        if (decor.all<ControlsView>().first().visibility != View.VISIBLE) {
            harness.tap(activity, decor.width * 0.5f, decor.height * 0.4f)
        }
        harness.idle(600)
    }

    /** Every control of the panel is inside the window and at least 48 dp to the touch. */
    private fun assertPanelFits(activity: PlayerActivity) {
        val decor = activity.window.decorView
        val minimum = (48 * activity.resources.displayMetrics.density).toInt()
        val names = listOf("Назад", "Звук и субтитры", "Ещё", "Пауза", "Что он сказал?", "Карта", "Замок")
        for (name in names) {
            val view = activity.byDescription(name)
            val at = IntArray(2)
            view.getLocationInWindow(at)
            assertTrue("$name outside: ${at.toList()} ${view.width}x${view.height}", at[0] >= 0 && at[1] >= 0)
            assertTrue("$name outside", at[0] + view.width <= decor.width && at[1] + view.height <= decor.height)
            assertTrue("$name small: ${view.width}x${view.height}", view.width >= minimum && view.height >= minimum)
        }
    }

    @Test
    @Config(qualifiers = "w320dp-h533dp-port-hdpi")
    fun smallPhone() = screens("320")

    @Test
    @Config(qualifiers = "w533dp-h320dp-land-hdpi")
    fun smallPhoneSideways() = screens("320land")

    @Test
    @Config(qualifiers = "w411dp-h914dp-port-xhdpi")
    fun bigFont() = screens("font13", 1.3f)

    @Test
    @Config(qualifiers = "w914dp-h411dp-land-xhdpi")
    fun bigFontSideways() = screens("font13land", 1.3f)

    @Test
    @Config(qualifiers = "w411dp-h420dp-port-xhdpi")
    fun splitScreen() = screens("split")

    @Test
    @Config(qualifiers = "sw673dp-w673dp-h841dp-port-xhdpi")
    fun unfolded() = screens("fold")

    @Test
    @Config(qualifiers = "sw800dp-w1280dp-h800dp-land-mdpi")
    fun tablet() = screens("tablet")

    private fun library(suffix: String, count: Int = 0, fontScale: Float = 1f): Harness {
        RuntimeEnvironment.setFontScale(fontScale)
        val harness = Harness()
        harness.grantVideos()
        if (count > 0) {
            harness.videos.videos = (1..count).map {
                VideoItem("content://v/$it", "Видео номер $it.mp4", 1_000_000L * it, 60_000, it.toLong(), it % 40L + 1, "Папка ${it % 40}")
            }
        }
        harness.watchedTwoDaysAgo(0, 30_000)
        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        harness.idle(600)
        harness.shot(activity, "size_${suffix}_library")
        return harness
    }

    @Test
    @Config(qualifiers = "w411dp-h891dp-port-xhdpi")
    fun libraryWithTwoThousandVideos() {
        library("2000", count = 2_000)
    }

    @Test
    @Config(qualifiers = "w320dp-h533dp-port-hdpi")
    fun librarySmallWithBigFont() {
        library("320font", fontScale = 1.3f)
    }

    @Test
    @Config(qualifiers = "sw800dp-w1280dp-h800dp-land-mdpi")
    fun libraryTablet() {
        library("tablet")
    }
}
