package app.onemore.player.ui

import app.onemore.player.R
import app.onemore.player.ui.common.sizeText
import app.onemore.player.ui.common.speedText
import app.onemore.player.ui.settings.SettingsActivity
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The screens follow the phone's language, and fall back to English. */
@RunWith(RobolectricTestRunner::class)
class LanguageTest {
    private fun screen() = Robolectric.buildActivity(SettingsActivity::class.java).setup().get()

    private fun expect(language: String, minutes: String, size: String, speed: String) {
        val a = screen()
        assertEquals(language, a.getString(R.string.ui_language))
        assertEquals(minutes, a.resources.getQuantityString(R.plurals.minutes, 2, 2))
        assertEquals(size, a.sizeText(1_300_000_000))
        assertEquals(speed, a.speedText(1.25f))
    }

    @Test @Config(qualifiers = "en-rGB") fun english() = expect("en", "2 minutes", "1.3 GB", "1.25×")

    @Test @Config(qualifiers = "ru-rRU") fun russian() = expect("ru", "2 минуты", "1,3 ГБ", "1,25×")

    @Test @Config(qualifiers = "uk-rUA") fun ukrainian() = expect("uk", "2 хвилини", "1,3 ГБ", "1,25×")

    /** No German texts: English ones, with English numbers rather than German. */
    @Test @Config(qualifiers = "de-rDE") fun anotherLanguage() = expect("en", "2 minutes", "1.3 GB", "1.25×")
}
