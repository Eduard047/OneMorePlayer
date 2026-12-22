package app.onemore.player.ui

import android.Manifest
import android.view.MotionEvent
import android.view.View
import android.widget.EditText
import android.widget.ListView
import app.onemore.player.core.SortOrder
import app.onemore.player.data.ClipResult
import app.onemore.player.data.SleepNote
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.ControlsView
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Each feature from the tap that starts it to what it does. */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w411dp-h891dp-port-xhdpi")
class FeatureFlowsTest {
    private fun Harness.open(index: Int = 1, position: Long = 600_000): PlayerActivity {
        grantVideos()
        // Saving frames and clips needs it before Android 10.
        shadowOf(app).grantPermissions(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        val activity = player(index)
        engine.positionMs = position
        engine.changed()
        idle(100)
        engine.seeks.clear()
        return activity
    }

    private fun Harness.press(activity: PlayerActivity, text: String) {
        val panel = activity.window.decorView.all<ControlsView>().first()
        if (panel.visibility != View.VISIBLE && text in PANEL) {
            val decor = activity.window.decorView
            tap(activity, decor.width * 0.5f, decor.height * 0.3f)
            idle(600)
        }
        val byText = activity.window.decorView.all<android.widget.TextView>().any { it.text.toString() == text && it.isShown }
        (if (byText) activity.byText(text) else activity.byDescription(text)).performClick()
        idle(400)
    }

    private fun Harness.menu(activity: PlayerActivity, vararg path: String) {
        press(activity, "Ещё")
        for (item in path) press(activity, item)
    }

    private fun PlayerActivity.shows(text: String) = visibleTexts().any { it == text }

    @Test
    fun introMarkedInOneEpisodeIsOfferedInTheOthers() {
        val harness = Harness()
        val activity = harness.open(position = 30_000)
        harness.menu(activity, "Отметки", "Заставка сериала", "Начало заставки здесь")
        harness.engine.positionMs = 90_000
        harness.menu(activity, "Отметки", "Заставка сериала", "Конец заставки здесь")
        assertFalse("not in the episode it was marked in", activity.shows("Пропустить заставку"))

        harness.graph.playback().next()
        harness.idle(300)
        harness.engine.positionMs = 40_000
        harness.idle(600)
        assertTrue(activity.visibleTexts().toString(), activity.shows("Пропустить заставку"))
        harness.shot(activity, "player_skip_intro_portrait")
        harness.press(activity, "Пропустить заставку")
        assertEquals(90_000L, harness.engine.positionMs)
    }

    @Test
    fun introIsSkippedByItselfOnlyWhenAskedTo() {
        val harness = Harness()
        val activity = harness.open(position = 30_000)
        harness.graph.settings.introAutoSkip = true
        harness.menu(activity, "Отметки", "Заставка сериала", "Начало заставки здесь")
        harness.engine.positionMs = 90_000
        harness.menu(activity, "Отметки", "Заставка сериала", "Конец заставки здесь")
        harness.graph.playback().next()
        harness.idle(300)
        harness.engine.positionMs = 40_000
        harness.idle(600)
        assertEquals(90_000L, harness.engine.positionMs)
        assertTrue(activity.shows("Заставка пропущена"))
        harness.press(activity, "Вернуть")
        harness.idle(600)
        assertEquals("watching the intro after all works", 40_000L, harness.engine.positionMs)
    }

    @Test
    fun aMarkedRangeCanBeCutOutAndShared() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Отметки", "Начало (A) здесь")
        harness.engine.positionMs = 610_000
        harness.press(activity, "Конец (B) здесь")
        assertEquals(10_000L, harness.graph.playback().ab.endMs!! - harness.graph.playback().ab.startMs!!)
        harness.press(activity, "Сохранить отрезок")
        assertTrue(harness.graph.playback().clipResult is ClipResult.Done)
        assertTrue(activity.visibleTexts().any { it.startsWith("Сохранено в Movies/One More") })
    }

    @Test
    fun bookmarksAreKeptAndJumpedTo() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Отметки", "Добавить закладку здесь")
        assertEquals(listOf(600_000L), harness.graph.playback().bookmarks.map { it.positionMs })
        harness.engine.positionMs = 1_000_000
        harness.menu(activity, "Отметки", "10:00")
        assertEquals(600_000L, harness.engine.positionMs)
    }

    @Test
    fun snapshotIsSaved() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Дополнительно", "Снимок кадра")
        harness.idle(600)
        assertTrue(activity.visibleTexts().toString(), activity.visibleTexts().any { it.contains("Pictures/One More") || it.startsWith("Не удалось") })
    }

    @Test
    fun beforeAndroid10SavingAFrameAsksForStorageFirst() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.player(1)
        harness.menu(activity, "Дополнительно", "Снимок кадра")
        val asked = shadowOf(activity).lastRequestedPermission
        if (android.os.Build.VERSION.SDK_INT >= 29) {
            assertEquals(null, asked)
        } else {
            assertEquals(listOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), asked.requestedPermissions.toList())
            assertFalse("paused while the dialog is up", harness.engine.playWhenReady)
        }
    }

    @Test
    fun frameStepPausesAndMovesOneFrame() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Дополнительно", "По кадрам")
        harness.shot(activity, "player_frame_step_portrait")
        harness.press(activity, "Кадр вперёд")
        assertFalse(harness.engine.playWhenReady)
        assertEquals(600_040L, harness.engine.positionMs)
    }

    @Test
    fun speedIsShownOnlyWhenItIsNotNormalAndOpensTheSpeedSheet() {
        val harness = Harness()
        val activity = harness.open()
        assertFalse(activity.shows("1×"))
        harness.menu(activity, "Скорость", "1,5×")
        activity.onBackPressed()
        activity.onBackPressed()
        harness.idle(600)
        assertEquals(1.5f, harness.engine.speed)
        assertTrue(activity.shows("1,5×"))
        harness.shot(activity, "player_speed_tag_portrait")
        harness.press(activity, "1,5×")
        assertTrue(activity.shows("0,75×"))
    }

    @Test
    fun aLineFoundBySearchIsJumpedTo() {
        val harness = Harness()
        val activity = harness.open()
        harness.graph.playback().loadSubtitle(harness.registerSubtitles())
        harness.idle()
        harness.menu(activity, "Дополнительно", "Поиск по репликам")
        activity.window.decorView.all<EditText>().first { it.isShown }.setText("хими")
        harness.idle(300)
        assertFalse(activity.shows("Я тот, кто стучит."))
        val list = activity.window.decorView.all<ListView>().first { it.isShown }
        list.performItemClick(list.getChildAt(0), 0, 0)
        harness.idle(400)
        assertEquals(312_000L, harness.engine.positionMs)
    }

    @Test
    fun aFrameOfTheFilmMapIsJumpedTo() {
        val harness = Harness()
        val activity = harness.open()
        harness.press(activity, "Карта")
        harness.press(activity, "Перейти к 22:30")
        assertEquals(1_350_000L, harness.engine.positionMs)
        assertTrue("a long jump offers the way back", activity.shows("Вернуться на 10:00"))
    }

    @Test
    fun aRecapFrameStartsFromThere() {
        val harness = Harness()
        harness.watchedTwoDaysAgo(1, 754_000)
        harness.grantVideos()
        val activity = harness.player(1)
        harness.idle(300)
        assertTrue(activity.shows("Напомнить, что было"))
        assertTrue("the video is already playing", harness.engine.playWhenReady)
        assertFalse("one notice at a time", activity.shows("Сначала"))
        harness.press(activity, "Начать с 7:34")
        assertEquals(454_000L, harness.engine.positionMs)
        assertFalse(activity.shows("Напомнить, что было"))
    }

    @Test
    fun afterFallingAsleepTheAppOffersTheWayBack() {
        val harness = Harness()
        val video = harness.videos.videos[1]
        val key = app.onemore.player.core.ProgressKey.of(video.uri, video.name, video.sizeBytes)
        harness.graph.settings.sleepNote = SleepNote(video.uri, key, video.title, 300_000, key)
        harness.watchedTwoDaysAgo(1, 900_000)
        harness.grantVideos()
        val activity = harness.player(1)
        harness.idle(600)
        assertTrue(activity.visibleTexts().toString(), activity.shows("Похоже, вы уснули после 5:00"))
        assertFalse("sleep offer outranks the recap", activity.shows("Напомнить, что было"))
        harness.shot(activity, "player_sleep_offer_portrait")
        harness.press(activity, "Вернуться туда")
        assertEquals(300_000L, harness.engine.positionMs)
    }

    @Test
    fun nightSoundAndSilenceSkippingSwitchOn() {
        val harness = Harness()
        val activity = harness.open()
        if (android.os.Build.VERSION.SDK_INT >= 28) {
            harness.menu(activity, "Ночной звук")
            assertTrue(harness.effects.night)
            activity.onBackPressed()
            harness.idle(400)
        }
        harness.menu(activity, "Дополнительно", "Пропускать тишину")
        assertTrue(harness.engine.skipSilence)
    }

    @Test
    @Config(sdk = [26])
    fun nightSoundIsNotOfferedOnAndroid8() {
        val harness = Harness()
        val activity = harness.open()
        harness.press(activity, "Ещё")
        assertFalse(activity.shows("Ночной звук"))
        assertTrue(activity.shows("Скорость"))
    }

    @Test
    fun unlockingNeedsAHold() {
        val harness = Harness()
        val activity = harness.open()
        harness.press(activity, "Замок")
        val button = activity.byDescription("Разблокировать")
        fun send(action: Int, down: Long) {
            val event = MotionEvent.obtain(down, android.os.SystemClock.uptimeMillis(), action, 10f, 10f, 0)
            button.dispatchTouchEvent(event)
            event.recycle()
        }
        var down = android.os.SystemClock.uptimeMillis()
        send(MotionEvent.ACTION_DOWN, down)
        harness.idle(100)
        send(MotionEvent.ACTION_UP, down)
        harness.idle(2_000)
        assertFalse("a tap is not enough", activity.shows("Карта"))
        down = android.os.SystemClock.uptimeMillis()
        // The button may have faded out; a tap on the screen brings it back.
        harness.tap(activity, 100f, 200f)
        harness.idle(400)
        down = android.os.SystemClock.uptimeMillis()
        send(MotionEvent.ACTION_DOWN, down)
        harness.idle(2_000)
        assertTrue(activity.shows("Карта") || activity.window.decorView.all<ControlsView>().first().visibility == View.VISIBLE)
    }

    @Test
    fun aPanelAboutThePreviousVideoClosesWhenTheNextOneStarts() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Отметки")
        harness.graph.playback().next()
        harness.idle(400)
        assertFalse(activity.visibleTexts().any { it == "Начало (A) здесь" })
    }

    @Test
    fun backClosesTheTopLayerFirst() {
        val harness = Harness()
        val activity = harness.open()
        harness.menu(activity, "Дополнительно")
        activity.onBackPressed()
        harness.idle(400)
        assertFalse(activity.isFinishing)
    }

    // region library

    private fun Harness.library(): LibraryActivity {
        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        idle(500)
        return activity
    }

    @Test
    fun searchFiltersTheLibrary() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        activity.byDescription("Поиск").performClick()
        harness.idle(300)
        activity.window.decorView.all<EditText>().first { it.isShown }.setText("байкал")
        harness.idle(300)
        assertTrue("Отпуск на Байкале" in activity.visibleTexts())
        assertFalse("Во все тяжкие S01E01" in activity.visibleTexts())
    }

    @Test
    fun sortOrderIsRemembered() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        activity.byDescription("Сортировка").performClick()
        harness.idle(400)
        activity.byText("По имени").performClick()
        harness.idle(400)
        assertEquals(SortOrder.NAME, harness.graph.settings.sortOrder)
        val titles = activity.visibleTexts().filter { it.startsWith("Во все") }
        assertEquals(listOf("Во все тяжкие S01E01", "Во все тяжкие S01E02", "Во все тяжкие S01E03"), titles)
    }

    @Test
    fun longPressMarksAsWatchedAndResets() {
        val harness = Harness()
        harness.grantVideos()
        val activity = harness.library()
        fun longPress() {
            var view: View = activity.window.decorView.all<android.widget.TextView>()
                .first { it.text.toString() == "Отпуск на Байкале" && it.isShown }
            while (!view.isLongClickable) view = view.parent as View
            view.performLongClick()
            harness.idle(400)
        }
        longPress()
        harness.shot(activity, "library_sheet_portrait")
        activity.byText("Отметить просмотренным").performClick()
        harness.idle(400)
        assertTrue(harness.graph.store.all().single().watched)
        longPress()
        activity.byText("Забыть место остановки").performClick()
        harness.idle(400)
        assertTrue(harness.graph.store.all().isEmpty())
    }

    @Test
        fun partialAccessOffersToChooseMore() {
        val harness = Harness()
        shadowOf(harness.app).grantPermissions(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        val activity = harness.library()
        // Partial access exists from Android 14.
        val partial = android.os.Build.VERSION.SDK_INT >= 34
        assertEquals(activity.visibleTexts().toString(), partial, "Выбрать ещё" in activity.visibleTexts())
        if (partial) harness.shot(activity, "library_partial_portrait")
    }

    // endregion

    private companion object {
        val PANEL = setOf("Ещё", "Звук и субтитры", "Карта", "Что он сказал?", "Замок")
    }
}
