package app.onemore.player.ui

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.TextView
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.VideoItem
import app.onemore.player.core.ZoomMode
import app.onemore.player.data.ContentIdentifier
import app.onemore.player.data.FolderFile
import app.onemore.player.data.Record
import app.onemore.player.data.SubtitleFolders
import app.onemore.player.engine.EngineError
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.player.ControlsView
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.VideoLayout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

/** Holds work until told, like a slow provider. */
private class HeldExecutor : AbstractExecutorService() {
    val tasks = ArrayDeque<Runnable>()
    override fun execute(command: Runnable) {
        tasks.add(command)
    }

    fun runAll() {
        while (tasks.isNotEmpty()) tasks.removeFirst().run()
    }

    override fun shutdown() = Unit
    override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

private class FakeFolders : SubtitleFolders {
    var granted: String? = null
    var files = listOf<FolderFile>()
    override fun access(chosen: String?, path: String?) = granted
    override fun list(tree: String, path: String?) = files
    override fun persist(tree: String) {
        granted = tree
    }
}

/** The second round: place kept, sound, pauses, folder memory, found subtitles, lock. */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w891dp-h411dp-land-xhdpi")
class SecondRoundTest {
    private val harness = Harness()
    private val engine = harness.engine
    private val playback: PlaybackController get() = harness.graph.playback()
    private val store get() = harness.graph.store
    private val folders = FakeFolders()

    /** Content by address; anything else cannot be read. */
    private val contents = HashMap<String, String>()

    init {
        harness.grantVideos()
        harness.graph.identifier = ContentIdentifier { contents[it] }
        harness.graph.subtitleFolders = folders
    }

    private val videos get() = harness.videos.videos
    private val series get() = videos.filter { it.folderId == 1L }.sortedBy { it.name }

    private fun open(index: Int = 1): PlayerActivity = harness.player(index).also { idle(100) }
    private fun idle(ms: Long = 50) = harness.idle(ms)

    private fun moveTo(position: Long) {
        engine.positionMs = position
        engine.changed()
        idle(100)
    }

    private fun play(video: VideoItem) {
        playback.open(listOf(video), 0)
        idle(200)
    }

    private fun Activity.shows(text: String) = visibleTexts().any { it == text }

    private fun record(video: VideoItem, position: Long, name: String = video.name) = Record(
        key = "f:${video.sizeBytes}:$name",
        uri = video.uri,
        name = name,
        sizeBytes = video.sizeBytes,
        durationMs = video.durationMs,
        positionMs = position,
        furthestMs = position,
        playedAt = harness.graph.clock.wallMs() - 1_000,
    )

    // region the position is never lost

    private val fromMessenger
        get() = VideoItem("content://messenger/17", "video_2026.mp4", videos[1].sizeBytes, videos[1].durationMs)

    @Test
    fun theSameFileFromAMessengerContinuesWhereItWas() {
        contents[videos[1].uri] = "c:1:x"
        contents[fromMessenger.uri] = "c:1:x"
        open()
        moveTo(900_000)
        playback.pause()
        idle()
        play(videos[0])
        play(fromMessenger)
        assertEquals(900_000L, engine.positionMs)
        moveTo(950_000)
        playback.pause()
        idle()
        // Back under the first name: one shared place.
        play(videos[1])
        assertEquals(950_000L, engine.positionMs)
    }

    @Test
    fun playbackStartsBeforeTheFileIsReadAndNothingIsOverwrittenMeanwhile() {
        val held = HeldExecutor()
        store.save(record(videos[1], 900_000, "original.mkv").copy(uri = "content://gone/1"))
        store.identify("f:${videos[1].sizeBytes}:original.mkv", "content://gone/1", videos[1].sizeBytes, "c:1:x")
        contents[videos[1].uri] = "c:1:x"
        harness.graph.fileWorker = held
        val activity = open()
        assertEquals("playback did not wait", videos[1].uri, engine.opened)
        moveTo(3_000)
        playback.pause()
        idle()
        assertEquals("nothing written while the identity is unknown", 1, store.all().size)
        held.runAll()
        idle(200)
        assertEquals(900_000L, engine.positionMs)
        assertTrue(activity.shows("Сначала"))
        assertEquals(900_000L, store.all().single().positionMs)
    }

    @Test
    fun leavingBeforeTheFileIsReadDoesNotLoseTheOldPlace() {
        val held = HeldExecutor()
        store.save(record(videos[1], 900_000, "original.mkv").copy(uri = "content://gone/1"))
        store.identify("f:${videos[1].sizeBytes}:original.mkv", "content://gone/1", videos[1].sizeBytes, "c:1:x")
        contents[videos[1].uri] = "c:1:x"
        harness.graph.fileWorker = held
        open()
        moveTo(3_000)
        playback.release()
        held.runAll()
        idle(200)
        assertEquals(900_000L, store.all().single().positionMs)
    }

    @Test
    fun aPlayerThatNeverReachedThePlaceDoesNotWriteOverIt() {
        store.save(record(videos[1], 900_000))
        engine.takesStartPosition = false
        open()
        moveTo(20_000)
        playback.pause()
        idle()
        assertEquals(900_000L, store.all().single().positionMs)
        // The user's own jump counts again.
        playback.seekTo(120_000)
        idle()
        assertEquals(120_000L, store.all().single().positionMs)
    }

    @Test
    fun recordsOfVersionOneAreRecognisedAfterARename() {
        store.save(record(videos[1], 900_000))
        contents[videos[1].uri] = "c:${videos[1].sizeBytes}:x"
        contents[fromMessenger.uri] = "c:${videos[1].sizeBytes}:x"
        harness.graph.readOldRecords()
        idle()
        harness.graph.handoff = emptyList()
        harness.graph.playback().open(listOf(fromMessenger), 0)
        idle(200)
        assertEquals(900_000L, engine.positionMs)
    }

    // endregion

    // region sound

    private fun audio(id: String, supported: Boolean, selected: Boolean, mime: String, isDefault: Boolean = false) =
        EngineTrack(id, TrackKind.AUDIO, "ru", null, mime, 2, supported, selected, isDefault)

    @Test
    fun aTrackThePhoneCannotPlayIsReplacedWithANotice() {
        engine.trackList = listOf(
            audio("a1", supported = false, selected = false, "audio/eac3", isDefault = true),
            audio("a2", supported = true, selected = false, "audio/mp4a-latm"),
        )
        val activity = open()
        assertTrue(engine.trackList.single { it.id == "a2" }.selected)
        assertTrue(activity.visibleTexts().toString(), activity.shows("Устройство не воспроизводит звук Dolby Digital Plus. Включил другую дорожку"))
    }

    @Test
    fun aDecoderThatFailsLeadsToAnotherTrackAndThenToThePictureAlone() {
        engine.trackList = listOf(
            audio("a1", supported = true, selected = true, "audio/eac3"),
            audio("a2", supported = true, selected = false, "audio/mp4a-latm"),
        )
        val activity = open()
        engine.fail(EngineError(ErrorKind.AUDIO_DECODER, "Dolby Digital Plus"))
        idle(200)
        assertTrue(engine.trackList.single { it.id == "a2" }.selected)
        assertEquals(1, engine.recovered)
        assertEquals(null, playback.error)
        assertTrue(activity.shows("Устройство не воспроизводит звук Dolby Digital Plus. Включил другую дорожку"))
        engine.fail(EngineError(ErrorKind.AUDIO_DECODER, "AAC"))
        idle(5_000)
        assertTrue(engine.audioDisabled)
        assertEquals(null, playback.error)
        assertTrue(activity.visibleTexts().toString(), activity.shows("Устройство не воспроизводит звук AAC. Видео пойдёт без звука"))
        // A third failure is not looped over.
        engine.fail(EngineError(ErrorKind.AUDIO_DECODER, "AAC"))
        idle(200)
        assertTrue(playback.error != null)
    }

    @Test
    fun aPhoneThatCannotKeepUpSaysSoOnce() {
        val activity = open()
        val text = "Устройство не успевает показывать это видео и пропускает кадры"
        idle(4_000)
        engine.dropFrames(60)
        idle(1_000)
        assertFalse(activity.shows(text))
        engine.dropFrames(60)
        idle(500)
        assertTrue(activity.shows(text))
        idle(30_000)
        engine.dropFrames(200)
        engine.dropFrames(200)
        idle(500)
        assertFalse(activity.shows(text))
    }

    // endregion

    // region pauses

    @Test
    fun aLongPauseStepsBackWithoutAMessage() {
        val activity = open()
        moveTo(600_000)
        playback.pause()
        idle(2 * 60_000L)
        val before = activity.visibleTexts()
        engine.seeks.clear()
        playback.play()
        idle(200)
        assertEquals(listOf(597_000L to true), engine.seeks)
        assertTrue("no message", activity.visibleTexts().none { it !in before && it.contains("ернуть") })
        playback.pause()
        idle(5_000)
        playback.play()
        idle(200)
        assertEquals("a short pause", 1, engine.seeks.size)
    }

    @Test
    fun aCallStepsBackEvenWhenShort() {
        open()
        moveTo(600_000)
        engine.seeks.clear()
        engine.isSuppressed = true
        engine.stoppedByOutside = true
        engine.changed()
        idle(3_000)
        engine.isSuppressed = false
        engine.stoppedByOutside = false
        engine.changed()
        idle(200)
        assertEquals(595_000L, engine.positionMs)
    }

    @Test
    fun aPlaceChosenDuringThePauseIsKept() {
        open()
        moveTo(600_000)
        playback.pause()
        idle(100)
        playback.seekTo(300_000)
        idle(2 * 60_000L)
        engine.seeks.clear()
        playback.play()
        idle(200)
        assertTrue(engine.seeks.isEmpty())
    }

    // endregion

    // region folder memory

    private fun twoVoices(vararg labels: String) = labels.mapIndexed { i, label ->
        EngineTrack("a$i", TrackKind.AUDIO, "ru", label, "audio/mp4a-latm", 2, supported = true, selected = i == 0)
    } + EngineTrack("t1", TrackKind.TEXT, "ru", null, "application/x-subrip", 0, supported = true, selected = true)

    @Test
    fun choicesMadeInOneEpisodeApplyToTheNextAndNotElsewhere() {
        harness.graph.settings.speed = 1f
        engine.trackList = twoVoices("Дубляж", "LostFilm")
        open()
        playback.selectAudio("a1")
        playback.selectEmbeddedSubtitle(null)
        playback.setSpeed(1.25f)
        idle()
        // The next episode lists its tracks in another order.
        engine.trackList = twoVoices("LostFilm", "Дубляж").map { it.copy(selected = it.id != "a1") }
        play(series[2])
        assertEquals("LostFilm", engine.trackList.single { it.kind == TrackKind.AUDIO && it.selected }.label)
        assertFalse(engine.trackList.single { it.kind == TrackKind.TEXT }.selected)
        assertEquals(1.25f, engine.speed)
        // A film from another folder keeps its own.
        engine.trackList = twoVoices("Дубляж", "LostFilm")
        play(videos.first { it.folderId == 2L })
        assertEquals(1f, engine.speed)
        assertEquals("Дубляж", engine.trackList.single { it.kind == TrackKind.AUDIO && it.selected }.label)
        assertEquals("the general speed is untouched", 1f, harness.graph.settings.speed)
    }

    @Test
    fun anEmbeddedSubtitleChosenInTheFolderOutranksAFileFoundByName() {
        videosAt("Movies/Show")
        engine.trackList = twoVoices("Дубляж")
        store.saveFolder(1, app.onemore.player.core.FolderMemory(subtitlesOn = true, subtitleLanguage = "ru"))
        folders.granted = "content://tree/show"
        folders.files = listOf(FolderFile(videos[1].name.replace(".mkv", ".srt"), harness.registerSubtitles(), false))
        open()
        assertFalse(playback.externalOn)
        assertTrue(engine.trackList.single { it.kind == TrackKind.TEXT }.selected)
        assertTrue(playback.externalFile != null)
    }

    @Test
    fun aFoldersSpeedWinsOverTheGeneralOne() {
        harness.graph.settings.speed = 2f
        store.saveFolder(1, app.onemore.player.core.FolderMemory(speed = 1.5f))
        open()
        assertEquals(1.5f, engine.speed)
    }

    @Test
    fun theZoomOfAFolderComesBackAndDoesNotSpread() {
        store.saveFolder(1, app.onemore.player.core.FolderMemory(zoom = ZoomMode.FILL))
        val activity = open()
        val video = activity.window.decorView.all<VideoLayout>().single()
        assertEquals(ZoomMode.FILL, video.zoom.mode)
        play(videos.first { it.folderId == 2L })
        assertEquals(ZoomMode.FIT, video.zoom.mode)
    }

    @Test
    fun aSubtitleShiftIsRememberedForTheFolder() {
        open()
        playback.loadSubtitle(harness.registerSubtitles())
        idle()
        playback.shiftSubtitles(-200)
        idle()
        play(series[2])
        playback.loadSubtitle(harness.registerSubtitles())
        idle()
        assertEquals(-200L, playback.external!!.shiftMs)
    }

    // endregion

    // region subtitles found by themselves

    private fun videosAt(path: String) {
        harness.videos.videos = videos.map { it.copy(folderPath = path) }
        engine.trackList = engine.trackList.filter { it.kind == TrackKind.AUDIO }
    }

    private val offer = "Подключать субтитры из этой папки?"

    @Test
    fun accessIsAskedForOncePerFolderAndThenSubtitlesAttach() {
        videosAt("Movies/Show")
        val activity = open()
        assertTrue(activity.visibleTexts().toString(), activity.shows(offer))
        harness.shot(activity, "player_subtitle_offer_landscape")
        activity.byText("Дать доступ").performClick()
        idle()
        val asked = shadowOf(activity).nextStartedActivityForResult
        assertEquals(Intent.ACTION_OPEN_DOCUMENT_TREE, asked.intent.action)
        folders.files = listOf(FolderFile(videos[1].name.replace(".mkv", ".srt"), harness.registerSubtitles(), false))
        shadowOf(activity).receiveResult(
            asked.intent,
            Activity.RESULT_OK,
            Intent().setData(Uri.parse("content://tree/show")),
        )
        idle(300)
        assertTrue(playback.externalOn)
        assertEquals("content://tree/show", folders.granted)
        // The next episode needs nothing from the user.
        folders.files = listOf(FolderFile(series[2].name.replace(".mkv", ".srt"), harness.registerSubtitles(), true))
        play(series[2])
        assertTrue(playback.externalOn)
        assertFalse(activity.shows(offer))
    }

    @Test
    @Config(qualifiers = "w320dp-h640dp-port-xhdpi")
    fun theOfferFitsANarrowScreen() {
        videosAt("Movies/Show")
        val activity = open()
        val action = activity.byText("Дать доступ")
        val close = activity.byDescription("Закрыть")
        for (view in listOf(action, close)) {
            val at = IntArray(2)
            view.getLocationInWindow(at)
            assertTrue(view.width >= 48 * 2)
            assertTrue(at[0] + view.width <= activity.window.decorView.width)
        }
        harness.shot(activity, "size_320_subtitle_offer")
    }

    @Test
    fun aDeclinedOfferIsNotRepeated() {
        videosAt("Movies/Show")
        val activity = open()
        assertTrue(activity.shows(offer))
        idle(13_000)
        assertFalse("it leaves by itself", activity.shows(offer))
        play(series[2])
        idle(6_000)
        assertFalse(activity.shows(offer))
    }

    @Test
    fun aFolderTheSystemRefusesLeadsToPickingTheFile() {
        videosAt("Download")
        val activity = open()
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            activity.byText("Выбрать файл").performClick()
            idle()
            assertEquals(Intent.ACTION_OPEN_DOCUMENT, shadowOf(activity).nextStartedActivityForResult.intent.action)
        } else {
            assertTrue(activity.shows(offer))
        }
    }

    @Test
    fun switchedOffNothingIsAskedOrLookedFor() {
        videosAt("Movies/Show")
        folders.granted = "content://tree/show"
        folders.files = listOf(FolderFile(videos[1].name.replace(".mkv", ".srt"), harness.registerSubtitles(), false))
        harness.graph.settings.findSubtitles = false
        val activity = open()
        assertFalse(playback.externalOn)
        assertFalse(activity.shows(offer))
    }

    @Test
    fun foundSubtitlesStayHiddenWhereTheyWereSwitchedOff() {
        videosAt("Movies/Show")
        store.saveFolder(1, app.onemore.player.core.FolderMemory(subtitlesOn = false))
        folders.granted = "content://tree/show"
        folders.files = listOf(FolderFile(videos[1].name.replace(".mkv", ".srt"), harness.registerSubtitles(), false))
        open()
        assertFalse(playback.externalOn)
        assertTrue("but at hand", playback.externalFile != null)
    }

    // endregion

    @Test
    fun underTheLockATapShowsTheTimeButNothingToTouch() {
        val activity = open()
        moveTo(755_000)
        if (!activity.shows("Замок")) harness.tap(activity, 900f, 300f)
        idle(500)
        activity.byText("Замок").performClick()
        idle(4_000)
        val time = "12:35 / 48:20"
        assertFalse(activity.shows(time))
        harness.tap(activity, 900f, 300f)
        idle(400)
        engine.mediaDurationMs = 2_900_000
        idle(600)
        assertTrue(activity.visibleTexts().toString(), activity.shows(time))
        harness.shot(activity, "player_lock_landscape_time")
        val label = activity.window.decorView.all<TextView>().first { it.text.toString() == time }
        var view: View = label
        while (view.parent is View && view !is app.onemore.player.ui.player.LockOverlay) {
            assertFalse(view.isClickable)
            view = view.parent as View
        }
        engine.seeks.clear()
        val at = IntArray(2)
        label.getLocationInWindow(at)
        harness.drag(activity, at[0] + 10f, at[1] + 5f, 500f, 0f)
        idle(300)
        assertTrue(engine.seeks.isEmpty())
        idle(4_000)
        assertFalse(activity.shows(time))
    }

    @Test
    fun theChoicesAtTheEndAreCapitalised() {
        val activity = open()
        val panel = activity.window.decorView.all<ControlsView>().first()
        if (panel.visibility != View.VISIBLE) harness.tap(activity, 900f, 300f)
        idle(600)
        activity.byDescription("Ещё").performClick()
        idle(400)
        for (word in listOf("Дальше", "Повтор", "Стоп")) assertTrue(word, activity.shows(word))
    }
}
