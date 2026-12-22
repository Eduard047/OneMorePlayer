package app.onemore.player.ui

import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.ErrorKind
import app.onemore.player.engine.EngineError
import app.onemore.player.ui.common.LabelledRow
import app.onemore.player.ui.common.Sheet
import app.onemore.player.ui.common.SwitchMark
import app.onemore.player.ui.common.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Switch rows, one left edge per sheet, and an error card without controls that do nothing. */
@RunWith(RobolectricTestRunner::class)
class SheetAndErrorTest {
    private val h = Harness()

    @Test
    @Suppress("DEPRECATION")
    fun `switch rows show and announce both states`() {
        val activity = h.player()
        lateinit var on: View
        lateinit var off: View
        Sheet(activity, "t") {
            on = toggle("A", on = true) {}
            off = toggle("B", on = false) {}
        }
        for ((row, state) in listOf(on to true, off to false)) {
            assertEquals(state, row.all<SwitchMark>().single().on)
            val info: AccessibilityNodeInfo = row.createAccessibilityNodeInfo()
            assertEquals("android.widget.Switch", info.className)
            assertTrue(info.isCheckable)
            assertEquals(state, info.isChecked)
        }
    }

    @Test
    fun `texts of a sheet with an icon start at one place`() {
        val activity = h.player()
        lateinit var plain: View
        lateinit var switch: View
        lateinit var stepper: View
        val mixed = Sheet(activity, "t") {
            plain = item("A") {}
            switch = toggle("B", on = false) {}
            stepper = LabelledRow(activity, TextView(activity), View(activity))
            stepper.setPadding(activity.dp(20), 0, 0, 0)
            custom(stepper)
            item("C", R.drawable.ic_folder) {}
        }
        val indent = activity.dp(20) + activity.dp(40)
        assertEquals(listOf(indent, indent, indent), listOf(plain, switch, stepper).map { it.paddingLeft })
        // Rebuilt rows are moved once, not twice.
        mixed.refresh()
        assertEquals(indent, plain.paddingLeft)

        Sheet(activity, "t") { plain = item("A") {} }
        assertEquals(activity.dp(20), plain.paddingLeft)
    }

    @Test
    fun `an error card leaves only back, the name and the menu`() {
        val activity = h.player()
        fun shown(id: Int) = activity.window.decorView.all<View>()
            .any { it.isShown && it.contentDescription == activity.getString(id) }
        val useless = listOf(R.string.what_said, R.string.lock_short, R.string.audio_and_subtitles, R.string.next_video)
        assertTrue(useless.all { shown(it) })

        h.engine.fail(EngineError(ErrorKind.DAMAGED))
        h.idle()
        // The card has its own "next" as a text button, without a description.
        for (id in useless + R.string.play + R.string.pause + R.string.film_map_short) assertFalse(activity.getString(id), shown(id))
        assertTrue(shown(R.string.back))
        assertTrue(shown(R.string.more))

        h.graph.playback().retry()
        h.idle()
        assertTrue(useless.all { shown(it) })
    }
}
