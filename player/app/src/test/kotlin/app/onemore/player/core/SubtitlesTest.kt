package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Test

/** The first group reads the subtitle files of the QA plan, copied into the test resources. */
class SubtitlesTest {
    private fun load(name: String): List<Cue> {
        val bytes = javaClass.classLoader!!.getResourceAsStream("subtitles/$name")!!.readBytes()
        return SubtitleParser.parse(SubtitleDecoder.decode(bytes))
    }

    private val expected = listOf(
        Cue(1_000, 3_500, "Привет, это первая реплика"),
        Cue(5_000, 8_000, "Вторая реплика\nв две строки"),
        Cue(50_000, 55_000, "Последняя"),
    )

    @Test
    fun utf8() = assertEquals(expected, load("utf8.srt"))

    @Test
    fun windows1251() = assertEquals(expected, load("cp1251.srt"))

    @Test
    fun utf16WithByteOrderMark() = assertEquals(expected, load("utf16.srt"))

    @Test
    fun windowsLineEnds() = assertEquals(expected, load("crlf.srt"))

    @Test
    fun brokenFileYieldsNothingAndDoesNotThrow() = assertEquals(emptyList<Cue>(), load("broken.srt"))

    @Test
    fun webVttWithNoteAndSettings() = assertEquals(listOf(Cue(1_000, 3_000, "Короткое время")), load("short.vtt"))

    @Test
    fun byteOrderMarksAndBigEndian() {
        val text = "Ёж"
        assertEquals(text, SubtitleDecoder.decode(byteArrayOf(-17, -69, -65) + text.toByteArray(Charsets.UTF_8)))
        assertEquals(text, SubtitleDecoder.decode(byteArrayOf(-2, -1) + text.toByteArray(Charsets.UTF_16BE)))
        assertEquals("", SubtitleDecoder.decode(ByteArray(0)))
    }

    @Test
    fun missingBlankLineMarkupAndEntities() {
        val cues = SubtitleParser.parse(
            "1\n00:00:01,000 --> 00:00:02,000\n<font color=red>Раз</font> &amp; {\\an8}два\n2\n" +
                "1:00:02.5 --> 1:00:03.5\n<v Вася>3 < 4</v>\n",
        )
        assertEquals(listOf(Cue(1_000, 2_000, "Раз & два"), Cue(3_602_500, 3_603_500, "3 < 4")), cues)
    }

    @Test
    fun textAtPositionWithOverlapsAndShift() {
        val track = SubtitleTrack(listOf(Cue(1_000, 10_000, "длинная"), Cue(2_000, 3_000, "короткая")))
        assertEquals("", track.textAt(999))
        assertEquals("длинная\nкороткая", track.textAt(2_500))
        assertEquals("длинная", track.textAt(5_000))
        assertEquals("", track.textAt(10_000))
        track.shiftMs = 1_000
        assertEquals("", track.textAt(1_500))
        assertEquals("длинная", track.textAt(10_500))
        assertEquals("", SubtitleTrack(emptyList()).textAt(0))
    }
}
