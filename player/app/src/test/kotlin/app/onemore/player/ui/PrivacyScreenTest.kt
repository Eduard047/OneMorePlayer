package app.onemore.player.ui

import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import app.onemore.player.ui.settings.PrivacyActivity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class PrivacyScreenTest {
    private fun texts(view: View): List<String> = when (view) {
        is TextView -> listOf(view.text.toString())
        is ViewGroup -> (0 until view.childCount).flatMap { texts(view.getChildAt(it)) }
        else -> emptyList()
    }

    private fun check(title: String) {
        val activity = Robolectric.buildActivity(PrivacyActivity::class.java).setup().get()
        val shown = texts(activity.findViewById(android.R.id.content)).joinToString("\n")
        assertTrue(shown.startsWith(title))
        assertTrue(shown.contains("One More"))
        assertFalse(shown.contains("["))
    }

    @Test
    @Config(qualifiers = "en-rGB")
    fun english() = check("Privacy policy")

    @Test
    @Config(qualifiers = "ru-rRU")
    fun russian() = check("Конфиденциальность")

    @Test
    @Config(qualifiers = "uk-rUA")
    fun ukrainian() = check("Конфіденційність")
}
