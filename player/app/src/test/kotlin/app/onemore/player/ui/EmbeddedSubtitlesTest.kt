package app.onemore.player.ui

import android.widget.TextView
import app.onemore.player.core.FolderMemory
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.settings.LicensesActivity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class EmbeddedSubtitlesTest {
    private val harness = Harness()
    private val engine = harness.engine

    private fun selected() = engine.trackList.single { it.kind == TrackKind.TEXT }.selected

    private fun play(): PlaybackController {
        harness.grantVideos()
        harness.player()
        harness.idle(500)
        engine.tracksChanged()
        return harness.graph.playback!!
    }

    @Test
    fun nothingIsShownUntilSubtitlesAreChosen() {
        val playback = play()
        assertFalse(selected())
        assertFalse(playback.subtitlesVisible)
    }

    @Test
    fun whatDidHeSayShowsThemForTheReplayOnly() {
        val playback = play()
        playback.seekTo(60_000, false)
        playback.replayLastLine()
        harness.idle(50)
        assertTrue(selected())
        engine.positionMs = 61_000
        harness.idle(1_000)
        assertFalse(playback.isReplaying)
        assertFalse(selected())
    }

    @Test
    fun aChoiceMadeInTheFolderComesBack() {
        harness.graph.store.saveFolder(1, FolderMemory(subtitlesOn = true, subtitleLanguage = "ru"))
        play()
        assertTrue(selected())
    }

    @Test
    fun theLicencesScreenHasTheLibrariesAndTheFullText() {
        val activity = Robolectric.buildActivity(LicensesActivity::class.java).setup().get()
        val shown = activity.window.decorView.all<TextView>().joinToString("\n") { it.text }
        assertTrue(shown.contains("AndroidX Media3"))
        assertTrue(shown.contains("END OF TERMS AND CONDITIONS"))
    }
}
