package app.onemore.player.engine

import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.TrackGroup
import androidx.media3.common.Tracks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Duration

/**
 * The real Media3 engine on the files of the QA plan. There are no codecs here, so this covers
 * reading containers, reporting tracks and reporting broken files, not decoding.
 */
@RunWith(RobolectricTestRunner::class)
class ExoPlayerEngineTest {
    @get:Rule
    val folder = TemporaryFolder()

    private class Events : PlayerEngine.Listener {
        var error: EngineError? = null
        var tracks = 0

        override fun onStateChanged() = Unit
        override fun onVideoSizeChanged() = Unit
        override fun onTracksChanged() {
            tracks++
        }

        override fun onError(error: EngineError) {
            this.error = error
        }
    }

    private fun file(name: String, asName: String = name): String {
        val bytes = javaClass.classLoader!!.getResourceAsStream("media/$name")!!.readBytes()
        val file = File(folder.root, asName)
        file.writeBytes(bytes)
        return Uri.fromFile(file).toString()
    }

    /** Loading happens on real threads, so this waits in real time while the clock advances. */
    private fun waitFor(done: () -> Boolean) {
        repeat(1_500) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(10))
            if (done()) return
            Thread.sleep(10)
        }
    }

    private fun open(uri: String): Pair<ExoPlayerEngine, Events> {
        val engine = ExoPlayerEngine(RuntimeEnvironment.getApplication())
        val events = Events()
        engine.addListener(events)
        engine.open(uri, 0, false)
        waitFor { events.error != null || engine.durationMs > 0 && events.tracks > 0 }
        return engine to events
    }

    private fun assertReads(uri: String) {
        val (engine, events) = open(uri)
        assertEquals(null, events.error)
        assertTrue("duration ${engine.durationMs}", engine.durationMs in 3_500..4_500)
        engine.setScrubbing(true)
        engine.seekTo(2_000, exact = false)
        engine.setScrubbing(false)
        engine.seekTo(2_500, exact = true)
        waitFor { false }
        assertEquals(2_500, engine.positionMs)
        engine.stop()
        engine.release()
    }

    /** Made with ffmpeg: H.264, AAC in Russian and English, Russian SubRip. */
    @Test
    fun listsTheTracksOfAnMkvAndSwitchesThem() {
        val (engine, events) = open(file("multi.mkv"))
        waitFor { engine.tracks().size >= 3 }
        assertEquals(null, events.error)
        val audio = engine.tracks().filter { it.kind == TrackKind.AUDIO }
        assertEquals(listOf("ru", "en"), audio.map { it.language })
        val text = engine.tracks().single { it.kind == TrackKind.TEXT }
        assertEquals("ru", text.language)
        assertEquals("application/x-subrip", text.mime)
        engine.selectTrack(TrackKind.TEXT, text.id)
        engine.selectTrack(TrackKind.AUDIO, audio[1].id)
        engine.selectTrack(TrackKind.TEXT, null)
        engine.skipSilence = true
        engine.speed = 2f
        engine.repeat = true
        waitFor { false }
        assertTrue(engine.skipSilence && engine.repeat && engine.speed == 2f)
        engine.release()
    }

    /** Made with ffmpeg: H.264 and SubRip marked both default and forced. */
    @Test
    fun aSubtitleTheFileMarksAsDefaultStaysOffUntilAskedFor() {
        val (engine, events) = open(file("subdef.mkv"))
        fun text() = engine.tracks().single { it.kind == TrackKind.TEXT }
        waitFor { engine.tracks().any { it.kind == TrackKind.TEXT } }
        waitFor { false }
        assertEquals(null, events.error)
        assertTrue(text().isDefault)
        assertTrue(!text().selected)
        engine.selectTrack(TrackKind.TEXT, text().id)
        waitFor { text().selected }
        assertTrue(text().selected)
        engine.selectTrack(TrackKind.TEXT, null)
        waitFor { !text().selected }
        assertTrue(!text().selected)
        engine.release()
    }

    /**
     * There are no codecs here, so which track gets selected cannot be asserted; only that the calls
     * of the recovery path are accepted by the real player and undone for the next file.
     */
    @Test
    fun soundCanBeSwitchedOffAndTheFilePreparedAgain() {
        val uri = file("multi.mkv")
        val (engine, events) = open(uri)
        waitFor { engine.tracks().size >= 3 }
        fun selected() = engine.tracks().filter { it.kind == TrackKind.AUDIO && it.selected }.map { it.language }
        val before = selected()
        engine.disableAudio()
        engine.recover()
        waitFor { selected().isEmpty() }
        assertEquals(emptyList<String?>(), selected())
        assertEquals(null, events.error)
        assertTrue("the file marks its default track", engine.tracks().count { it.isDefault } >= 1)
        engine.stop()
        engine.open(uri, 0, false)
        waitFor { engine.tracks().size >= 3 }
        waitFor { selected() == before }
        assertEquals(before, selected())
        engine.release()
    }

    /** Four seconds of silence as plain PCM, which needs no codec and so does get selected here. */
    private fun wav(): String {
        val samples = 8_000 * 4 * 2
        val bytes = ByteBuffer.allocate(44 + samples).order(ByteOrder.LITTLE_ENDIAN)
        bytes.put("RIFF".toByteArray()).putInt(36 + samples).put("WAVEfmt ".toByteArray())
        bytes.putInt(16).putShort(1).putShort(1).putInt(8_000).putInt(16_000).putShort(2).putShort(16)
        bytes.put("data".toByteArray()).putInt(samples)
        val file = File(folder.root, "silence.wav")
        file.writeBytes(bytes.array())
        return Uri.fromFile(file).toString()
    }

    /** Scrubbing switches sound decoding off; nobody may take that for a track that cannot play. */
    @Test
    fun aDragDoesNotReportThatNoSoundTrackIsSelected() {
        val (engine, opened) = open(wav())
        fun selected() = engine.tracks().count { it.kind == TrackKind.AUDIO && it.selected }
        waitFor { selected() == 1 }
        assertEquals("error ${opened.error}, tracks ${engine.tracks()}", 1, selected())
        val reported = mutableListOf<Int>()
        engine.addListener(object : PlayerEngine.Listener by Events() {
            override fun onTracksChanged() {
                reported += selected()
            }
        })
        engine.setScrubbing(true)
        waitFor { selected() == 0 }
        assertEquals("the real player drops the sound while dragging", 0, selected())
        engine.setScrubbing(false)
        waitFor { selected() == 1 }
        assertEquals(1, selected())
        assertTrue("reported $reported", reported.none { it == 0 })
        engine.release()
    }

    private fun hevc(support: Int): List<Tracks.Group> {
        val format = Format.Builder().setSampleMimeType("video/hevc").setWidth(2560).setHeight(1440).build()
        return listOf(Tracks.Group(TrackGroup(format), false, intArrayOf(support), booleanArrayOf(true)))
    }

    @Test
    fun aFilmHeavierThanTheDecoderPromisesIsNotCalledUnsupported() {
        assertNull(unsupportedCodec(hevc(C.FORMAT_HANDLED), C.TRACK_TYPE_VIDEO))
        assertNull(unsupportedCodec(hevc(C.FORMAT_EXCEEDS_CAPABILITIES), C.TRACK_TYPE_VIDEO))
        assertTrue(unsupportedCodec(hevc(C.FORMAT_UNSUPPORTED_SUBTYPE), C.TRACK_TYPE_VIDEO) != null)
    }

    @Test
    fun readsAnMp4AndSeeks() = assertReads(file("short4s.mp4"))

    @Test
    fun aNameWithHashPercentAndQuestionMarkOpens() =
        assertReads(file("short4s.mp4", "Серия 01 [1080p] #1 100% & финал?.mp4"))

    private fun errorFor(uri: String): EngineError? {
        val (engine, events) = open(uri)
        engine.release()
        return events.error
    }

    @Test
    fun anEmptyFileIsAnError() = assertTrue(errorFor(file("empty.mp4")) != null)

    @Test
    fun aGarbageFileIsAnError() =
        assertEquals(app.onemore.player.core.ErrorKind.UNSUPPORTED_CONTAINER, errorFor(file("garbage.mp4"))?.kind)

    @Test
    fun aTruncatedFileIsAnError() = assertTrue(errorFor(file("truncated.mp4")) != null)

    @Test
    fun aMissingFileIsReportedAsMissing() = assertEquals(
        app.onemore.player.core.ErrorKind.FILE_NOT_FOUND,
        errorFor(Uri.fromFile(File(folder.root, "no.mp4")).toString())?.kind,
    )
}
