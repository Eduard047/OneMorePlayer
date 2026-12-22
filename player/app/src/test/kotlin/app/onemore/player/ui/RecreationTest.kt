package app.onemore.player.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** A new display or text size rebuilds the player, which must not interrupt the video. */
@RunWith(RobolectricTestRunner::class)
class RecreationTest {
    private fun keepsPlaying(change: () -> Unit) {
        val harness = Harness()
        harness.grantVideos()
        val first = harness.player(1)
        val playback = harness.graph.playback()
        harness.engine.positionMs = 300_000
        harness.idle(100)
        change()
        harness.controller.configurationChange()
        harness.idle(300)
        assertNotSame(first, harness.controller.get())
        assertFalse(harness.controller.get().isFinishing)
        assertSame(playback, harness.graph.playback())
        assertFalse(harness.engine.released)
        assertEquals(300_000, harness.engine.positionMs)
        assertTrue(harness.engine.playWhenReady)
    }

    @Test
    fun aNewDisplaySizeKeepsTheVideoPlaying() = keepsPlaying { RuntimeEnvironment.setQualifiers("+560dpi") }

    @Test
    fun aNewTextSizeKeepsTheVideoPlaying() = keepsPlaying { RuntimeEnvironment.setFontScale(1.3f) }
}
