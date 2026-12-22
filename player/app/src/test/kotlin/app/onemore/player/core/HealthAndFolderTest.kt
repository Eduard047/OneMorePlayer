package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HealthAndFolderTest {
    private fun track(
        id: String,
        supported: Boolean = true,
        selected: Boolean = false,
        isDefault: Boolean = false,
        language: String? = null,
    ) = SoundRules.Track(id, supported, selected, isDefault, language, "codec-$id")

    private fun decide(vararg tracks: SoundRules.Track, failed: Set<String> = emptySet()) =
        SoundRules.decide(tracks.toList(), failed)

    @Test
    fun aFileWithoutSoundTracksIsNotReported() = assertEquals(SoundRules.Decision.Fine, decide())

    @Test
    fun aPlayableSelectionIsLeftAlone() {
        assertEquals(SoundRules.Decision.Fine, decide(track("1", selected = true), track("2", supported = false)))
    }

    @Test
    fun aSilentSelectionIsReplacedPreferringTheSameLanguage() {
        assertEquals(
            SoundRules.Decision.Switch("3", "codec-1"),
            decide(
                track("1", supported = false, selected = true, language = "ru"),
                track("2", language = "en"),
                track("3", language = "ru"),
            ),
        )
        assertEquals(SoundRules.Decision.Switch("2", "codec-1"), decide(track("1", supported = false), track("2")))
    }

    @Test
    fun aMainTrackPassedOverSilentlyIsStillMentioned() {
        assertEquals(
            SoundRules.Decision.Substituted("codec-2"),
            decide(track("1", selected = true), track("2", supported = false, isDefault = true)),
        )
    }

    @Test
    fun whenNothingPlaysThePictureGoesOnAlone() {
        assertEquals(SoundRules.Decision.Silent("codec-1"), decide(track("1", supported = false, selected = true)))
        assertEquals(SoundRules.Decision.Silent("codec-1"), decide(track("1", selected = true), failed = setOf("1")))
    }

    @Test
    fun droppedFramesAreReportedOnce() {
        val lag = LagDetector()
        assertFalse("one hiccup", lag.add(1_000, 50, 1f))
        assertTrue(lag.add(9_000, 50, 1f))
        assertFalse(lag.add(10_000, 500, 1f))
    }

    @Test
    fun fastPlaybackJumpsAndRareDropsDoNotCount() {
        val lag = LagDetector()
        lag.add(1_000, 80, 1f)
        assertFalse("fast playback drops frames by nature", lag.add(2_000, 80, 2f))
        assertFalse(lag.add(3_000, 80, 1f))
        lag.settle(4_000)
        assertFalse(lag.add(5_000, 80, 1f))
        assertFalse(lag.add(10_000, 60, 1f))
        assertFalse("too far apart", lag.add(40_000, 60, 1f))
    }

    private fun candidate(id: String, language: String?, label: String?, supported: Boolean = true) =
        TrackMatch.Candidate(id, language, label, supported)

    @Test
    fun theSameTrackIsFoundByNameAndLanguageNotByNumber() {
        val tracks = listOf(
            candidate("0", "en", "Original"),
            candidate("1", "ru", "Дубляж"),
            candidate("2", "ru", "LostFilm"),
        )
        assertEquals("2", TrackMatch.best(tracks, "ru", "lostfilm"))
        assertEquals("1", TrackMatch.best(tracks, "ru", "NewStudio"))
        assertEquals("0", TrackMatch.best(tracks, null, "Original"))
        assertNull(TrackMatch.best(tracks, "de", "Deutsch"))
        assertNull(TrackMatch.best(tracks, null, null))
        assertNull(TrackMatch.best(listOf(candidate("0", "ru", null, supported = false)), "ru", null))
    }

    @Test
    fun folderPathsAndWhatAndroidRefuses() {
        assertEquals("Movies/Show", FolderPaths.ofFile("/storage/emulated/0/Movies/Show/a.mkv"))
        assertEquals("", FolderPaths.ofFile("/sdcard/a.mkv"))
        assertEquals("Video", FolderPaths.ofFile("/storage/1A2B-3C4D/Video/a.mkv"))
        assertNull(FolderPaths.ofFile("/data/user/0/app/a.mkv"))
        assertTrue(FolderPaths.isRefused("", 30))
        assertTrue(FolderPaths.isRefused("Download", 33))
        assertFalse(FolderPaths.isRefused("Download/Show", 33))
        assertFalse(FolderPaths.isRefused("Download", 29))
        assertTrue(FolderPaths.covers("Movies", "Movies/Show"))
        assertTrue(FolderPaths.covers("", "Movies"))
        assertFalse(FolderPaths.covers("Movies/Sh", "Movies/Show"))
    }

    private fun pick(video: String, vararg files: String): String? =
        SubtitleMatch.pick(video, files.map { it to false })?.let { files[it] }

    @Test
    fun subtitlesWithTheVideosNameAreChosen() {
        assertEquals("Show.S01E01.srt", pick("Show.S01E01.mkv", "Show.S01E02.srt", "Show.S01E01.srt"))
        assertEquals("show.s01e01.VTT", pick("Show.S01E01.mkv", "show.s01e01.VTT"))
        assertEquals("Фильм.ru.srt", pick("Фильм.mp4", "Фильм.en.srt", "Фильм.ru.srt"))
        assertEquals("Film.eng.srt", pick("Film.mp4", "Film.eng.forced.srt", "Film.eng.srt"))
        assertEquals("Film [rus].srt", pick("Film.mp4", "Film [rus].srt"))
    }

    @Test
    fun anotherTitleThatStartsTheSameWayIsNotMistakenForIt() {
        assertNull(pick("Серия 1.mp4", "Серия 10.srt", "Серия 1 продолжение.srt"))
        assertNull(pick("Movie.mp4", "Movie 2.srt", "Movie Two.srt", "Movie-Trailer.srt", "Movie.txt", "Other.srt"))
        assertNull(pick("Alien.mkv", "Alien.Resurrection.srt"))
    }

    @Test
    fun onlyLanguagesAndMarkersMayFollowTheVideosName() {
        val table = listOf(
            "Rocky.srt" to true,
            "Rocky.ru.srt" to true,
            "Rocky.RU.srt" to true,
            "Rocky.rus.forced.srt" to true,
            "Rocky.en.sdh.srt" to true,
            "Rocky.eng.cc.vtt" to true,
            "Rocky.pt-BR.srt" to true,
            "Rocky.en_US.srt" to true,
            "Rocky.vi.srt" to true,
            "Rocky [rus].srt" to true,
            "Rocky (forced).srt" to true,
            "Rocky.II.srt" to false,
            "Rocky.ii.srt" to false,
            "Rocky.III.srt" to false,
            "Rocky.IV.srt" to false,
            "Rocky.VI.srt" to false,
            "Rocky.II.ru.srt" to false,
            "Rocky II.srt" to false,
            "Rocky.2.srt" to false,
            "Rocky.Balboa.srt" to false,
            "Rocky.us.srt" to false,
            "Rockyru.srt" to false,
        )
        for ((file, belongs) in table) assertEquals(file, if (belongs) file else null, pick("Rocky.mkv", file))
    }

    @Test
    fun aFileBesideTheVideoComesBeforeOneInTheSubtitleFolder() {
        val files = listOf("a.srt" to true, "a.srt" to false)
        assertEquals(1, SubtitleMatch.pick("a.mp4", files))
        assertTrue(SubtitleMatch.isSubtitleFolder("Subs"))
        assertFalse(SubtitleMatch.isSubtitleFolder("Season 1"))
    }

    @Test
    fun aRememberedZoomFitsTheNewGeometry() {
        val zoom = Zoom()
        zoom.restore(ZoomMode.FILL, 1f)
        zoom.setGeometry(2000f, 1000f, 16f / 9)
        assertEquals(zoom.fillScale, zoom.scale, 0.001f)
        zoom.restore(ZoomMode.FREE, 2.5f)
        zoom.setGeometry(2000f, 1000f, 16f / 9)
        assertEquals(2.5f, zoom.scale, 0.001f)
    }

    @Test
    fun subtitlesInTheLanguageOfThePhoneComeFirst() {
        val files = listOf("a.rus.srt", "a.eng.srt", "a.ukr.srt", "a.de.srt").map { it to false }
        assertEquals(listOf(0, 1, 2, 3), listOf("ru", "en", "uk", "de").map { SubtitleMatch.pick("a.mp4", files, it) })
    }
}
