package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Real-world file names: which folders are series, and in what order their episodes go. */
class EpisodeOrderTest {
    /** [names] are listed in watching order. */
    private fun assertSeries(vararg names: String) {
        val shuffled = names.reversed()
        for (current in shuffled) {
            assertEquals(names.toList(), EpisodeOrder.series(shuffled, current) { it })
        }
    }

    private fun assertNotSeries(vararg names: String) {
        for (current in names) assertNull("$current of ${names.toList()}", EpisodeOrder.series(names.toList(), current) { it })
    }

    @Test
    fun seasonAndEpisodeMarks() {
        assertSeries(
            "Breaking.Bad.S01E01.Pilot.1080p.mkv",
            "Breaking.Bad.S01E02.Cat's.in.the.Bag.1080p.mkv",
            "Breaking.Bad.S01E10.720p.mkv",
            "Breaking.Bad.S02E01.1080p.mkv",
        )
        assertSeries("Друзья 1x01.avi", "Друзья 1x02.avi", "Друзья 2x01.avi")
        assertSeries("show_s1e9.mp4", "show_s1e10.mp4", "show_s1e11.mp4")
    }

    @Test
    fun russianNames() {
        assertSeries("Кухня 1 серия.mp4", "Кухня 2 серия.mp4", "Кухня 10 серия.mp4")
        assertSeries("Шерлок. 1-я серия.avi", "Шерлок. 2-я серия.avi")
        assertSeries("Серия 1.mkv", "Серия 2.mkv", "Серия 3.mkv")
        assertSeries("Метод 1 сезон 1 серия.mp4", "Метод 1 сезон 2 серия.mp4", "Метод 2 сезон 1 серия.mp4")
        assertSeries(
            "Лекция 2. Пределы.mp4",
            "Лекция 3. Производная.mp4",
            "Лекция 11. Интеграл.mp4",
        )
        assertSeries("Урок №1.mp4", "Урок №2.mp4")
        assertSeries("Ну, погоди! Выпуск 1.mp4", "Ну, погоди! Выпуск 2.mp4")
        assertSeries(
            "Серия 01 [1080p] #1 100% & финал?.mp4",
            "Серия 02 [1080p] #1 100% & финал?.mp4",
        )
    }

    @Test
    fun numberedLists() {
        assertSeries("01. Введение.mp4", "02. Основы.mp4", "10. Итоги.mp4")
        assertSeries("01 Начало.mkv", "02 Продолжение.mkv")
        assertSeries("Наруто - 001.mkv", "Наруто - 002.mkv", "Наруто - 100.mkv")
        assertSeries("[Group] Title - 01 [1A2B3C4D].mkv", "[Group] Title - 02 [5E6F7A8B].mkv")
        assertSeries("ep1.mp4", "ep2.mp4", "ep12.mp4")
    }

    @Test
    fun titlesThatBeginLikeCameraNames() {
        assertSeries("Vida 01.mkv", "Vida 02.mkv")
        assertSeries("Movie night 1.mp4", "Movie night 2.mp4")
        assertSeries("Record of Ragnarok 01.mkv", "Record of Ragnarok 02.mkv")
        assertSeries("Screenwriting 1.mp4", "Screenwriting 2.mp4")
        assertSeries("Video lesson 1.mp4", "Video lesson 2.mp4")
        assertSeries("Telegram bots 1.mp4", "Telegram bots 2.mp4")
        assertSeries("Видеокурс 1.mp4", "Видеокурс 2.mp4")
        assertSeries("Запись концерта 1.mp4", "Запись концерта 2.mp4")
    }

    @Test
    fun longRunningSeriesWithFourDigitNumbers() {
        assertSeries("One Piece - 999.mkv", "One Piece - 1000.mkv", "One Piece - 1001.mkv")
        assertSeries("One Piece - 1000.mkv", "One Piece - 1001.mkv")
        assertSeries("Ван-Пис 1100 серия.mp4", "Ван-Пис 1101 серия.mp4")
        assertSeries("Санта-Барбара. Серия 1500.avi", "Санта-Барбара. Серия 1501.avi")
    }

    @Test
    fun dottedLectureNumbers() {
        assertSeries("Лекция 2.0.mp4", "Лекция 2.1.mp4", "Лекция 2.2.mp4")
        assertSeries("Лекция 1.9.mp4", "Лекция 2.0.mp4", "Лекция 2.1.mp4")
        assertSeries("Урок 5.1.mp4", "Урок 5.2.mp4")
    }

    @Test
    fun russianAndAnimeStyleNames() {
        assertSeries(
            "[SubsPlease] Sousou no Frieren - 01 (1080p) [1A2B3C4D].mkv",
            "[SubsPlease] Sousou no Frieren - 02 (1080p) [5E6F7A8B].mkv",
        )
        assertSeries("[AniLibria] Vinland Saga - 01 [WEBRip 1080p HEVC].mkv", "[AniLibria] Vinland Saga - 02 [WEBRip 1080p HEVC].mkv")
        assertSeries("Клинок, рассекающий демонов - 01 [AniDub].mp4", "Клинок, рассекающий демонов - 02 [AniDub].mp4")
        assertSeries("Атака титанов TV-2 - 01.mkv", "Атака титанов TV-2 - 02.mkv", "Атака титанов TV-2 - 12.mkv")
        assertSeries("Интерны 1 сезон 1 серия.avi", "Интерны 1 сезон 2 серия.avi")
        assertSeries("Мажор.S01E01.2014.WEB-DL.1080p.mkv", "Мажор.S01E02.2014.WEB-DL.1080p.mkv")
        assertSeries("Слово пацана 01.mp4", "Слово пацана 02.mp4")
    }

    @Test
    fun recorderAndCameraFilesStayApart() {
        assertNotSeries("VID_20261201_183000.mp4", "VID_20261201_183500.mp4")
        assertNotSeries("MOV_0001.mp4", "MOV_0002.mp4")
        assertNotSeries("MVI_1234.MOV", "MVI_1235.MOV")
        assertNotSeries("GOPR0001.MP4", "GOPR0002.MP4")
        assertNotSeries("DSC_0001.MOV", "DSC_0002.MOV")
        assertNotSeries("DJI_0001.MP4", "DJI_0002.MP4")
        assertNotSeries("SAM_1001.MP4", "SAM_1002.MP4")
        assertNotSeries("_MG_1001.MOV", "_MG_1002.MOV")
        assertNotSeries("100_1001.MOV", "100_1002.MOV")
        assertNotSeries("C0001.MP4", "C0002.MP4")
        assertNotSeries("VID-20261201-WA0001.mp4", "VID-20261201-WA0002.mp4")
        assertNotSeries("Screen recording 1.mp4", "Screen recording 2.mp4")
        assertNotSeries("Screen_Recording_20261201_101010.mp4", "Screen_Recording_20261201_111111.mp4")
        assertNotSeries("Screenrecorder-2026-12-01-10-10-10-123.mp4", "Screenrecorder-2026-12-01-11-11-11-456.mp4")
        assertNotSeries("screen-20261201-101010.mp4", "screen-20261201-111111.mp4")
        assertNotSeries("Запись экрана 1.mp4", "Запись экрана 2.mp4")
        assertNotSeries("Record_1.mp4", "Record_2.mp4")
        assertNotSeries("video_2026-12-01_10-00-00.mp4", "video_2026-12-01_11-00-00.mp4")
        assertNotSeries("Фильм 5.1.mkv", "Фильм 2.0.mkv")
    }

    @Test
    fun resolutionYearAndCameraNumbersDoNotCount() {
        assertNotSeries("Фильм 1080p.mp4", "Фильм 720p.mp4")
        assertNotSeries("Отпуск 2019.mp4", "Отпуск 2020.mp4")
        assertNotSeries("VID_20261201_183000.mp4", "VID_20261202_101500.mp4")
        assertNotSeries("IMG_0001.MOV", "IMG_0002.MOV")
        assertNotSeries("PXL_1.mp4", "PXL_2.mp4")
        assertNotSeries("2026-12-01 18.30.00.mp4", "2026-12-02 10.15.00.mp4")
        assertNotSeries("WhatsApp Video 2026-01-01 at 10.00.00.mp4", "WhatsApp Video 2026-01-02 at 11.00.00.mp4")
    }

    @Test
    fun unrelatedFilmsAreNotASeries() {
        assertNotSeries("Брат.mkv", "Брат 2.mkv")
        assertNotSeries("12 стульев.avi", "13 друзей Оушена.avi")
        assertNotSeries("Один дома.mp4", "Отпуск на Байкале.mp4")
        assertNotSeries("Серия 5.mp4")
        assertNotSeries("Кухня 1 серия.mp4", "Шерлок 2 серия.mp4")
    }

    @Test
    fun onlyTheSeriesOfTheCurrentVideoIsQueued() {
        val folder = listOf("B S01E02.mkv", "A S01E02.mkv", "A S01E01.mkv", "фильм.mp4")
        assertEquals(listOf("A S01E01.mkv", "A S01E02.mkv"), EpisodeOrder.series(folder, "A S01E02.mkv") { it })
        assertNull(EpisodeOrder.series(folder, "фильм.mp4") { it })
        assertNull(EpisodeOrder.series(folder, "нет такого") { it })
        assertNull(EpisodeOrder.series(emptyList<String>(), "x") { it })
    }
}
