package app.onemore.player.ui

import android.view.View
import android.widget.GridView
import app.onemore.player.ui.common.roomy
import app.onemore.player.ui.library.Card
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.ControlsView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** What a tablet gets on top, and that a phone gets none of it. */
@RunWith(RobolectricTestRunner::class)
class TabletTest {
    private val h = Harness().apply { grantVideos() }

    private fun controls() = h.player(1).window.decorView.all<ControlsView>().first()

    /** Widths of the tiles in "continue watching" and in the grid. */
    private fun tileWidths(): Set<Int> {
        h.watchedTwoDaysAgo(0, 30_000)
        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        h.idle(600)
        return activity.window.decorView.all<Card>().filter { it.width > 0 }.map { it.width }.toSet()
    }

    @Test
    @Config(qualifiers = "sw800dp-w1280dp-h800dp-land-mdpi")
    fun tabletPlayerIsLarger() {
        val view = controls()
        assertNotSame(view.context, view.context.applicationContext)
        assertEquals(1.3f, view.resources.displayMetrics.density, 0.01f)
        val activity = h.player(1)
        assertNotSame(activity, activity.roomy())
    }

    @Test
    @Config(qualifiers = "w914dp-h411dp-land-mdpi")
    fun phonePlayerIsUntouched() {
        val activity = h.player(1)
        assertSame(activity, activity.roomy())
        assertSame(activity, activity.window.decorView.all<ControlsView>().first().context)
    }

    @Test
    @Config(qualifiers = "sw800dp-w1280dp-h800dp-land-mdpi")
    fun tabletTilesLineUp() {
        val widths = tileWidths()
        // Rounding of the weights leaves at most a pixel between columns.
        assertTrue("$widths", widths.isNotEmpty() && widths.max() - widths.min() <= 1)
        assertTrue("$widths", widths.min() in 1280 / 6..1280 / 4)
    }

    @Test
    @Config(qualifiers = "sw800dp-w1280dp-h800dp-land-mdpi")
    fun tabletFilmMapShowsEveryFrame() {
        val activity = h.player(1)
        h.engine.positionMs = 754_000
        h.engine.changed()
        h.idle(300)
        val decor = activity.window.decorView
        if (decor.all<ControlsView>().first().visibility != View.VISIBLE) {
            h.tap(activity, decor.width * 0.5f, decor.height * 0.4f)
            h.idle(600)
        }
        activity.byDescription("Карта").performClick()
        h.idle(600)
        h.shot(activity, "tablet_film_map")
        val grid = decor.all<GridView>().first()
        assertEquals(5, grid.numColumns)
        assertEquals(grid.adapter.count, grid.childCount)
        assertTrue(grid.getChildAt(grid.childCount - 1).bottom <= grid.height)
    }
}
