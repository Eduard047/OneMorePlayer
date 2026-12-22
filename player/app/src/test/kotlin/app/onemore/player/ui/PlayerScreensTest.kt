package app.onemore.player.ui

import android.view.View
import app.onemore.player.ui.player.ControlsView
import app.onemore.player.ui.player.PlayerActivity
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Screenshots of the player in one orientation; subclasses choose it. */
abstract class PlayerScreens(private val suffix: String) {
    private fun Harness.open(seek: Boolean = true): PlayerActivity {
        grantVideos()
        val activity = player(1)
        if (seek) {
            engine.positionMs = 754_000
            engine.changed()
        }
        idle(300)
        return activity
    }

    private val PlayerActivity.width get() = window.decorView.width.toFloat()
    private val PlayerActivity.height get() = window.decorView.height.toFloat()

    private fun Harness.showPanel(activity: PlayerActivity) {
        val panel = activity.window.decorView.all<ControlsView>().first()
        if (panel.visibility != View.VISIBLE) tap(activity, activity.width * 0.5f, activity.height * 0.4f)
        idle(600)
    }

    @Test
    fun controls() {
        val harness = Harness()
        val activity = harness.open()
        harness.showPanel(activity)
        harness.shot(activity, "player_controls_$suffix")
    }

    @Test
    fun ripple() {
        val harness = Harness()
        val activity = harness.open()
        val x = activity.width * 0.8f
        val y = activity.height * 0.45f
        harness.tap(activity, x, y)
        harness.idle(100)
        harness.tap(activity, x, y)
        harness.idle(100)
        harness.tap(activity, x, y)
        harness.idle(150)
        harness.shot(activity, "player_seek_ripple_$suffix")
    }

    @Test
    fun menuSpeedAndTracks() {
        val harness = Harness()
        val activity = harness.open()
        harness.showPanel(activity)
        activity.byDescription("Ещё").performClick()
        harness.idle(600)
        harness.shot(activity, "player_menu_$suffix")
        activity.byText("Скорость").performClick()
        harness.idle(600)
        harness.shot(activity, "player_speed_$suffix")
        activity.onBackPressed()
        activity.onBackPressed()
        harness.idle(600)
        harness.showPanel(activity)
        activity.byDescription("Звук и субтитры").performClick()
        harness.idle(600)
        harness.shot(activity, "player_tracks_$suffix")
    }

    @Test
    fun filmMap() {
        val harness = Harness()
        val activity = harness.open()
        harness.showPanel(activity)
        activity.byText("Карта").performClick()
        harness.idle(600)
        harness.shot(activity, "player_film_map_$suffix")
    }

    @Test
    fun replicaSearch() {
        val harness = Harness()
        val activity = harness.open()
        harness.graph.playback().loadSubtitle(harness.registerSubtitles())
        harness.idle(300)
        harness.showPanel(activity)
        activity.byDescription("Ещё").performClick()
        harness.idle(600)
        activity.byText("Дополнительно").performClick()
        harness.idle(600)
        harness.shot(activity, "player_menu_extra_$suffix")
        activity.byText("Поиск по репликам").performClick()
        harness.idle(600)
        harness.shot(activity, "player_line_search_$suffix")
    }

    @Test
    fun recap() {
        val harness = Harness()
        harness.watchedTwoDaysAgo(1, 754_000)
        val activity = harness.open(seek = false)
        harness.idle(600)
        harness.shot(activity, "player_recap_$suffix")
    }

    @Test
    fun sleepPromptAndEndCard() {
        val harness = Harness()
        val activity = harness.open()
        harness.graph.playback().startSleep(15)
        harness.idle(15 * 60_000L - 10_000)
        harness.shot(activity, "player_sleep_prompt_$suffix")
    }

    @Test
    fun endCard() {
        val harness = Harness()
        val activity = harness.open()
        harness.engine.end()
        harness.idle(1_200)
        harness.shot(activity, "player_next_card_$suffix")
    }

    @Test
    fun lockAndHint() {
        val harness = Harness()
        harness.graph.hintShown = false
        val activity = harness.open()
        harness.showPanel(activity)
        harness.shot(activity, "player_hint_$suffix")
        activity.byDescription("Замок").performClick()
        harness.idle(400)
        harness.shot(activity, "player_lock_$suffix")
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w891dp-h411dp-land-xhdpi")
class PlayerLandscapeTest : PlayerScreens("landscape")

@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "w411dp-h891dp-port-xhdpi")
class PlayerPortraitTest : PlayerScreens("portrait")
