package app.onemore.player.ui

import android.app.Activity
import android.view.View
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.ProgressKey
import app.onemore.player.data.ClipCutter
import app.onemore.player.data.ClipResult
import app.onemore.player.data.SleepNote
import app.onemore.player.engine.EngineError
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.PlayerEvent
import app.onemore.player.ui.common.PanelHost
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.settings.SettingsActivity
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/**
 * Every card, sheet and notice on narrow phones, also with large text: nothing a finger has to hit
 * is squeezed or outside the window, and no word is broken in two.
 */
@RunWith(RobolectricTestRunner::class)
class FitTest {
    private val problems = ArrayList<String>()
    private var suffix = ""

    private fun inspect(activity: Activity, name: String, root: View = activity.window.decorView) {
        val density = activity.resources.displayMetrics.density
        val minimum = (48 * density).toInt() - 1
        val width = activity.window.decorView.width
        val panels = activity.window.decorView.all<PanelHost>().firstOrNull()?.takeIf { it.isOpen }
        // Under an open sheet or panel nothing else can be touched.
        val scope = if (root === activity.window.decorView && panels != null) panels else root
        for (view in scope.all<View>().filter { it.isShown && it !== scope }) {
            val at = IntArray(2)
            view.getLocationInWindow(at)
            val text = (view as? TextView)?.text?.toString().orEmpty()
            val what = "$name: ${view.javaClass.simpleName} '${text.ifEmpty { view.contentDescription ?: "" }}'"
            if (view.isClickable) {
                if (view.width < minimum || view.height < minimum) {
                    problems += "$what is ${view.width / density}x${view.height / density} dp"
                }
                if (at[0] < 0 || at[0] + view.width > width) problems += "$what leaves the window"
            }
            if (view is TextView && text.isNotEmpty()) {
                val layout = view.layout ?: continue
                val needed = layout.height + view.compoundPaddingTop + view.compoundPaddingBottom
                if (needed > view.height + 1) {
                    problems += "$what has ${layout.lineCount} lines and room for less: $needed > ${view.height} px"
                }
                if (view.width < (24 * density).toInt() && text.length > 2) {
                    problems += "$what is only ${view.width / density} dp wide"
                }
                for (line in 0 until layout.lineCount) {
                    val pressed = view.isClickable || (view.parent as View).isClickable
                    if (layout.getEllipsisCount(line) > 0 && pressed) problems += "$what is cut off"
                    val end = layout.getLineEnd(line)
                    if (line < layout.lineCount - 1 && end in 1 until layout.text.length &&
                        layout.text[end - 1].isLetter() && layout.text[end].isLetter()
                    ) {
                        problems += "$what breaks a word: '${layout.text.substring(layout.getLineStart(line), end)}'"
                    }
                }
            }
        }
    }

    /** A text as the language under test has it. */
    private fun s(id: Int): String = RuntimeEnvironment.getApplication().getString(id)

    private fun Harness.look(activity: Activity, name: String, expect: String? = null) {
        idle(500)
        shot(activity, "fit_${suffix}_$name")
        if (expect != null && activity.visibleTexts().none { expect in it }) {
            problems += "$name: '$expect' is not on screen: ${activity.visibleTexts()}"
        }
        inspect(activity, name)
    }

    private var previous: Harness? = null

    /** A clean start: the player of the case before is closed and what it remembered is gone. */
    private fun harness(): Harness {
        previous?.let { old ->
            runCatching {
                old.controller.get().finish()
                old.controller.pause().stop().destroy()
            }
            old.graph.settings.sleepNote = null
            old.graph.store.all().forEach { old.graph.store.delete(it.key) }
            old.idle(200)
        }
        return Harness().also {
            it.grantVideos()
            previous = it
        }
    }

    private fun notices() {
        var h = harness()
        val other = h.videos.videos[0]
        val current = h.videos.videos[1]
        h.graph.settings.sleepNote = SleepNote(
            other.uri, ProgressKey.of(other.uri, other.name, other.sizeBytes), "Во все тяжкие S01E02", 2_590_000,
            ProgressKey.of(current.uri, current.name, current.sizeBytes),
        )
        h.look(h.player(1), "sleep_offer", s(R.string.return_there))

        h = harness()
        h.watchedTwoDaysAgo(1, 900_000)
        h.look(h.player(1), "recap", s(R.string.recap_dismiss))

        h = harness()
        var a = h.player(1)
        h.engine.unsupportedAudio = "Dolby Digital"
        h.engine.changed()
        h.look(a, "warning", s(R.string.next_video))

        fun event(name: String, event: PlayerEvent, expect: String) {
            h = harness()
            a = h.player(1)
            a.onPlayerEvent(event)
            h.look(a, name, expect)
        }
        event("resume", PlayerEvent.Resumed(3_754_000), s(R.string.from_start))
        event("undo", PlayerEvent.UndoOffer(3_754_000), "1:02:34")
        event("intro_skipped", PlayerEvent.IntroSkipped(3_000), s(R.string.intro_return))
        event("subtitle_offer", PlayerEvent.SubtitleOffer(refused = false), s(R.string.subtitles_offer))
        event("subtitle_offer_refused", PlayerEvent.SubtitleOffer(refused = true), s(R.string.subtitles_offer_refused))
        event(
            "clip_share",
            PlayerEvent.ClipFinished(ClipResult.Done(android.net.Uri.parse("content://c/1"), "c.mp4", 754_000, true)),
            s(R.string.share),
        )
        event("message", PlayerEvent.Message(R.string.cannot_keep_up), s(R.string.cannot_keep_up))

        h = harness()
        h.graph.hintShown = false
        a = h.player(1)
        h.look(a, "hint", s(R.string.hint_film_map))
    }

    private fun cards() {
        for (kind in listOf(ErrorKind.IO, ErrorKind.NO_PERMISSION)) {
            val h = harness()
            if (kind == ErrorKind.NO_PERMISSION) {
                shadowOf(h.app).denyPermissions(
                    android.Manifest.permission.READ_MEDIA_VIDEO,
                    android.Manifest.permission.READ_EXTERNAL_STORAGE,
                )
            }
            val a = h.player(1)
            h.graph.playback().onError(EngineError(kind))
            h.look(a, "error_$kind", s(R.string.retry))
        }

        var h = harness()
        var a = h.player(1)
        h.engine.end()
        h.look(a, "next_up", s(R.string.watch_now))

        h = harness()
        a = h.player(1)
        h.graph.playback().startSleep(15)
        h.idle(14 * 60_000L + 30_000)
        h.look(a, "sleep_prompt", s(R.string.sleep_prompt_title))

        h = harness()
        a = h.player(1)
        a.lock()
        h.look(a, "lock")

        h = harness()
        a = h.player(1)
        a.startFrameStep()
        h.look(a, "frame_step")
    }

    private fun sheets() {
        val h = harness()
        h.graph.clips = ClipCutter { request, _, _ -> ClipResult.Done(null, "c.mp4", request.startMs - 2_000, true) }
        h.engine.trackList = listOf(
            EngineTrack("a1", TrackKind.AUDIO, "ru", "Дубляж", "audio/ac3", 6, supported = true, selected = true),
            EngineTrack("a2", TrackKind.AUDIO, "en", null, "audio/vnd.dts", 8, supported = false, selected = false),
            EngineTrack("t1", TrackKind.TEXT, "ru", null, "application/x-subrip", 0, supported = true, selected = false),
        )
        val a = h.player(1)
        val playback = h.graph.playback()

        fun sheet(name: String, open: () -> Unit) {
            open()
            h.look(a, name)
            a.window.decorView.all<PanelHost>().first().close()
            h.idle(300)
        }
        fun tap(text: String) {
            a.byText(text).performClick()
            h.idle(400)
        }
        sheet("more") { a.more() }
        sheet("extra") {
            a.more()
            h.idle(300)
            tap(s(R.string.more_extra))
        }
        sheet("speed") { a.speed() }
        sheet("sleep") {
            a.more()
            h.idle(300)
            tap(s(R.string.sleep_timer))
        }
        sheet("tracks") { a.tracks() }
        sheet("tracks_shift") {
            playback.loadSubtitle(h.registerSubtitles())
            h.idle(200)
            a.tracks()
        }
        h.engine.positionMs = 3_600_000
        playback.addBookmark()
        playback.setAbStart()
        h.engine.positionMs = 3_660_000
        playback.setAbEnd()
        sheet("marks_bad_sound") {
            a.more()
            h.idle(300)
            tap(s(R.string.marks))
        }
        h.engine.trackList = h.engine.trackList.map { if (it.id == "a1") it.copy(mime = "audio/mp4a-latm") else it }
        playback.saveClip()
        sheet("marks_saved") {
            a.more()
            h.idle(300)
            tap(s(R.string.marks))
        }
        sheet("intro") {
            a.more()
            h.idle(300)
            tap(s(R.string.marks))
            tap(s(R.string.intro_menu))
        }
        sheet("lines") {
            a.more()
            h.idle(300)
            tap(s(R.string.more_extra))
            tap(s(R.string.line_search))
        }
        sheet("film_map") {
            a.toggleControls()
            h.idle(300)
            if (a.visibleTexts().none { it == s(R.string.film_map_short) }) a.toggleControls()
            h.idle(300)
            tap(s(R.string.film_map_short))
        }
    }

    private fun screens() {
        var h = harness()
        h.watchedTwoDaysAgo(0, 30_000)
        val library = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        h.look(library, "library")
        library.byDescription(s(R.string.sort)).performClick()
        h.look(library, "library_sort")

        h = harness()
        val settings = Robolectric.buildActivity(SettingsActivity::class.java).setup().get()
        h.look(settings, "settings")

        h = harness()
        h.graph.settings.guideSeen = false
        h.look(h.player(1), "guide", s(R.string.guide_taps))

        h = harness()
        shadowOf(h.app).denyPermissions(
            android.Manifest.permission.READ_MEDIA_VIDEO,
            android.Manifest.permission.READ_EXTERNAL_STORAGE,
        )
        val closed = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        h.look(closed, "no_access", s(R.string.grant))
    }

    private fun check(name: String, scale: Float, part: FitTest.() -> Unit) {
        suffix = name
        RuntimeEnvironment.setFontScale(scale)
        part()
        File(System.getProperty("test.outputDir") ?: ".", "fit_$name.txt").writeText(problems.joinToString("\n"))
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi") fun notices320() = check("320", 1f) { notices() }
    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun notices320big() = check("320f13", 1.3f) { notices() }
    @Test @Config(qualifiers = "w360dp-h780dp-port-xhdpi", fontScale = 1.3f) fun notices360big() = check("360f13", 1.3f) { notices() }
    @Test @Config(qualifiers = "w411dp-h891dp-port-xhdpi", fontScale = 1.3f) fun notices411big() = check("411f13", 1.3f) { notices() }
    @Test @Config(qualifiers = "w360dp-h780dp-port-xhdpi") fun notices360() = check("360", 1f) { notices() }
    @Test @Config(qualifiers = "w411dp-h891dp-port-xhdpi") fun notices411() = check("411", 1f) { notices() }

    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi") fun cards320() = check("320", 1f) { cards() }
    @Test @Config(qualifiers = "w360dp-h780dp-port-xhdpi") fun cards360() = check("360", 1f) { cards() }
    @Test @Config(qualifiers = "w411dp-h891dp-port-xhdpi") fun cards411() = check("411", 1f) { cards() }
    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun cards320big() = check("320f13", 1.3f) { cards() }
    @Test @Config(qualifiers = "w360dp-h780dp-port-xhdpi", fontScale = 1.3f) fun cards360big() = check("360f13", 1.3f) { cards() }
    @Test @Config(qualifiers = "w411dp-h891dp-port-xhdpi", fontScale = 1.3f) fun cards411big() = check("411f13", 1.3f) { cards() }
    @Test @Config(qualifiers = "w569dp-h320dp-land-xhdpi", fontScale = 1.3f) fun cardsSideways() = check("320landf13", 1.3f) { cards() }

    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun sheets320big() = check("320f13", 1.3f) { sheets() }
    @Test @Config(qualifiers = "w360dp-h780dp-port-xhdpi", fontScale = 1.3f) fun sheets360big() = check("360f13", 1.3f) { sheets() }
    @Test @Config(qualifiers = "w411dp-h891dp-port-xhdpi", fontScale = 1.3f) fun sheets411big() = check("411f13", 1.3f) { sheets() }

    @Test @Config(qualifiers = "w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun screens320big() = check("320f13", 1.3f) { screens() }

    @Test @Config(qualifiers = "en-rGB-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun notices320big_en() = check("320f13_en", 1.3f) { notices() }
    @Test @Config(qualifiers = "uk-rUA-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun notices320big_uk() = check("320f13_uk", 1.3f) { notices() }

    @Test @Config(qualifiers = "en-rGB-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun cards320big_en() = check("320f13_en", 1.3f) { cards() }
    @Test @Config(qualifiers = "uk-rUA-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun cards320big_uk() = check("320f13_uk", 1.3f) { cards() }

    @Test @Config(qualifiers = "en-rGB-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun sheets320big_en() = check("320f13_en", 1.3f) { sheets() }
    @Test @Config(qualifiers = "uk-rUA-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun sheets320big_uk() = check("320f13_uk", 1.3f) { sheets() }

    @Test @Config(qualifiers = "en-rGB-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun screens320big_en() = check("320f13_en", 1.3f) { screens() }
    @Test @Config(qualifiers = "uk-rUA-w320dp-h569dp-port-xhdpi", fontScale = 1.3f) fun screens320big_uk() = check("320f13_uk", 1.3f) { screens() }
}
