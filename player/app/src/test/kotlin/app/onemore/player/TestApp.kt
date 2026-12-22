package app.onemore.player

import org.robolectric.RuntimeEnvironment

/**
 * Robolectric takes this in place of [App]. The tests read the Russian texts unless one of them
 * names a language of its own; to get English it names one other than the default en-US.
 */
class TestApp : App() {
    override fun onCreate() {
        val locale = resources.configuration.locales[0]
        if (locale.language == "en" && locale.country == "US") RuntimeEnvironment.setQualifiers("+ru-rRU")
        super.onCreate()
    }
}
