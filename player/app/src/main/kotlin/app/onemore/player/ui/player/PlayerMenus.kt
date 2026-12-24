package app.onemore.player.ui.player

import android.content.Context
import android.view.Gravity
import android.widget.SeekBar
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.ClipRules
import app.onemore.player.core.EndAction
import app.onemore.player.core.Feature
import app.onemore.player.core.Speed
import app.onemore.player.core.codecName
import app.onemore.player.core.formatTime
import app.onemore.player.data.Bookmark
import app.onemore.player.data.ClipResult
import app.onemore.player.data.Settings
import app.onemore.player.data.clipMessage
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.common.LabelledRow
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.PanelHost
import app.onemore.player.ui.common.roomy
import app.onemore.player.ui.common.Sheet
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.pillButton
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.shiftText
import app.onemore.player.ui.common.speedText
import app.onemore.player.ui.common.textLocale
import java.util.Locale

/** Every sheet of the player. Rarely used functions live here, not on the panel. */
class PlayerMenus(private val host: Host) {
    interface Host {
        val context: Context
        val playback: PlaybackController
        val settings: Settings
        val panels: PanelHost

        /** The same clock the sleep timer runs on. */
        val now: Long
        fun withStoragePermission(action: () -> Unit)
        fun backgroundEnabled()
        fun notice(text: CharSequence)
        fun hint(feature: Feature)
        /** Offers to mark the end without going through the menu again. */
        fun introStartMarked()
        /** What the subtitles look like now, from the user's choice or the system's captions. */
        val subtitleScale: Float
        val subtitleBoxed: Boolean
        val pipSupported: Boolean
        val rotateSupported: Boolean
        fun rotate()
        fun enterPip()
        fun pickSubtitleFile()
        fun openSettings()
        fun takeSnapshot()
        fun startFrameStep()
        fun showLines()
        fun shareClip(result: ClipResult.Done)
        fun subtitleStyleChanged()
    }

    private val context get() = host.context
    private val playback get() = host.playback
    private val settings get() = host.settings
    private fun text(id: Int, vararg args: Any) = context.getString(id, *args)

    private fun show(title: Int, fill: Sheet.() -> Unit) {
        host.panels.show(Sheet(context.roomy(), text(title), fill))
    }

    private fun close() = host.panels.close()

    fun more() = show(R.string.more) {
        item(text(R.string.speed), R.drawable.ic_speed, context.speedText(playback.baseSpeed)) { speed() }
        item(text(R.string.sleep_timer), R.drawable.ic_timer, sleepValue()) { sleep() }
        if (playback.nightSoundAvailable) {
            toggle(text(R.string.night_sound), R.drawable.ic_night, on = playback.nightSound) {
                val on = !playback.nightSound
                if (!playback.setNightSound(on)) {
                    host.notice(text(R.string.night_unsupported))
                } else if (on) {
                    host.hint(Feature.NIGHT_SOUND)
                }
                refresh()
            }
        }
        item(text(R.string.marks), R.drawable.ic_bookmark, abValue()) { marks() }
        header(text(R.string.at_end))
        choices(
            listOf(text(R.string.end_next), text(R.string.end_repeat), text(R.string.end_stop)),
            playback.endAction.ordinal,
        ) {
            playback.endAction = EndAction.entries[it]
            refresh()
        }
        item(text(R.string.more_extra), R.drawable.ic_more) { extra() }
    }

    /** What is needed now and then. */
    private fun extra() = show(R.string.more_extra) {
        item(text(R.string.snapshot), R.drawable.ic_camera) {
            close()
            host.takeSnapshot()
        }
        item(text(R.string.frame_step), R.drawable.ic_frame_next) {
            close()
            host.startFrameStep()
        }
        val saved = playback.engine.skippedSilenceMs
        toggle(
            text(R.string.skip_silence),
            R.drawable.ic_silence,
            on = playback.engine.skipSilence,
            // Only what the audio processor really removed; nothing is estimated.
            value = if (saved >= 1000) text(R.string.skipped_total, formatTime(saved)) else null,
        ) {
            val on = !playback.engine.skipSilence
            playback.setSkipSilence(on)
            if (on) host.hint(Feature.SKIP_SILENCE)
            refresh()
        }
        item(text(R.string.line_search), R.drawable.ic_line_search) {
            close()
            if (playback.external == null) host.notice(text(R.string.line_search_needs)) else host.showLines()
        }
        if (host.rotateSupported) {
            item(text(R.string.rotate), R.drawable.ic_rotate) {
                close()
                host.rotate()
            }
        }
        if (host.pipSupported) {
            item(text(R.string.pip), R.drawable.ic_pip) {
                close()
                host.enterPip()
            }
        }
        toggle(text(R.string.background_play), R.drawable.ic_headphones, on = settings.background) {
            settings.background = !settings.background
            playback.onBackgroundSettingChanged()
            if (settings.background) host.backgroundEnabled()
            refresh()
        }
        item(text(R.string.settings), R.drawable.ic_settings) {
            close()
            host.openSettings()
        }
    }

    private fun sleepValue(): String {
        val timer = playback.sleep
        val remaining = timer.remainingMs(host.now)
        return when {
            remaining != null -> text(R.string.sleep_left, formatTime(remaining))
            timer.atEndOfVideo -> text(R.string.sleep_end)
            else -> text(R.string.off)
        }
    }

    private fun sleep() = show(R.string.sleep_timer) {
        val timer = playback.sleep
        item(text(R.string.off), checked = !timer.isOn) {
            playback.cancelSleep()
            close()
        }
        for (minutes in SLEEP_MINUTES) {
            item(
                context.resources.getQuantityString(R.plurals.minutes, minutes, minutes),
                checked = timer.minutes == minutes,
            ) {
                playback.startSleep(minutes)
                close()
                if (settings.isEnabled(Feature.SLEEP_GUARD)) host.hint(Feature.SLEEP_GUARD)
            }
        }
        item(text(R.string.sleep_end), checked = timer.atEndOfVideo) {
            playback.startSleepUntilEnd()
            close()
            if (settings.isEnabled(Feature.SLEEP_GUARD)) host.hint(Feature.SLEEP_GUARD)
        }
    }

    private fun abValue(): String? {
        val start = playback.ab.startMs ?: return null
        val end = playback.ab.endMs ?: return text(R.string.range, formatTime(start), "…")
        return text(R.string.range, formatTime(start), formatTime(end))
    }

    /** A–B repeat, cutting the same range into a file, bookmarks and the series intro. */
    fun marks(): Unit = show(R.string.marks) {
        tag = MARKS
        header(text(R.string.bookmarks))
        item(text(R.string.bookmark_add), R.drawable.ic_bookmark) {
            host.notice(text(R.string.bookmark_added, formatTime(playback.positionMs)))
            playback.addBookmark()
            close()
        }
        // The offer to undo stands where the deleted bookmark was.
        var deleted = playback.deletedBookmark
        fun undoRow(mark: Bookmark) {
            val name = context.label(text(R.string.bookmark_deleted, formatTime(mark.positionMs)), 16f)
            val undo = context.pillButton(text(R.string.intro_return), false) { playback.restoreBookmark() }
            undo.layoutParams = linear(WRAP, context.dp(48))
            val line = LabelledRow(context, name, undo)
            line.setPadding(context.dp(20), context.dp(2), context.dp(12), context.dp(2))
            custom(line)
        }
        for (mark in playback.bookmarks) {
            deleted?.takeIf { it.positionMs < mark.positionMs }?.let {
                undoRow(it)
                deleted = null
            }
            val line = context.row()
            val time = item(formatTime(mark.positionMs)) {
                playback.seekTo(mark.positionMs)
                close()
            }
            (time.parent as android.view.ViewGroup).removeView(time)
            line.addView(time, linear(0, WRAP, 1f))
            line.addView(
                context.iconButton(R.drawable.ic_close, R.string.close) { playback.deleteBookmark(mark.id) }.also {
                    it.contentDescription = text(R.string.bookmark_delete, formatTime(mark.positionMs))
                },
            )
            custom(line)
        }
        deleted?.let { undoRow(it) }
        header(text(R.string.ab_repeat))
        val ab = playback.ab
        item(text(R.string.ab_set_a), value = ab.startMs?.let { formatTime(it) }) {
            playback.setAbStart()
            refresh()
        }
        item(text(R.string.ab_set_b), value = ab.endMs?.let { formatTime(it) }, enabled = ab.startMs != null) {
            if (!playback.setAbEnd()) host.notice(text(R.string.ab_bad_end))
            refresh()
        }
        if (ab.startMs != null) {
            item(text(R.string.ab_clear), R.drawable.ic_close) {
                playback.clearAb()
                refresh()
            }
        }
        clipRows(this)
        item(text(R.string.intro_menu), R.drawable.ic_skip, introValue()) {
            if (playback.canMarkIntro) {
                intro()
                host.hint(Feature.INTRO)
            } else {
                close()
                host.notice(text(R.string.intro_need_folder))
            }
        }
    }

    private fun clipRows(sheet: Sheet): Unit = with(sheet) {
        val running = playback.clipProgress
        if (running != null) {
            note(text(R.string.clip_saving) + " " + text(R.string.percent, (running * 100).toInt()))
            item(text(R.string.cancel)) {
                playback.cancelClip()
                refresh()
            }
            return
        }
        val start = playback.ab.startMs
        val end = playback.ab.endMs
        val ready = start != null && end != null && end - start >= ClipRules.MIN_LENGTH_MS
        // Said before saving, not after: this sound cannot go into the file.
        val sound = playback.clipAudioProblem
        item(text(R.string.clip_save), R.drawable.ic_cut, enabled = ready && sound == null) {
            host.hint(Feature.CLIP)
            host.withStoragePermission { if (playback.saveClip()) refresh() }
        }
        if (sound != null) note(text(R.string.clip_audio_codec, sound) + ". " + text(R.string.clip_other_track))
        if (start != null && end != null && !ready) note(text(R.string.clip_too_short))
        val result = playback.clipResult
        if (result is ClipResult.Done) {
            note(clipMessage(context, result))
            if (result.uri != null) item(text(R.string.share), R.drawable.ic_share) { host.shareClip(result) }
        } else if (result != null) {
            note(clipMessage(context, result))
        }
    }

    private fun introValue(): String? = playback.intro?.let {
        text(R.string.range, formatTime(it.startMs), formatTime(it.endMs))
    }

    private fun intro() = show(R.string.intro_menu) {
        val intro = playback.intro
        val pending = playback.pendingIntroStart
        val current = pending?.let { text(R.string.range, formatTime(it), "…") } ?: introValue()
        if (current != null) note(current)
        item(text(R.string.intro_mark_start), R.drawable.ic_bookmark) {
            if (playback.markIntroStart()) {
                host.notice(text(R.string.intro_saved))
            } else {
                host.introStartMarked()
            }
            close()
        }
        item(text(R.string.intro_mark_end), R.drawable.ic_skip) {
            host.notice(text(if (playback.markIntroEnd()) R.string.intro_saved else R.string.intro_bad))
            close()
        }
        if (intro != null) {
            item(text(R.string.intro_delete), R.drawable.ic_close) {
                playback.deleteIntro()
                refresh()
            }
        }
    }

    /** One sheet for everything about what is heard and read. */
    fun tracks() = show(R.string.audio_and_subtitles) {
        audioRows(this)
        header(text(R.string.subtitles))
        item(text(R.string.subtitles_off), checked = !playback.subtitlesVisible) {
            playback.selectEmbeddedSubtitle(null)
            refresh()
        }
        playback.tracks(TrackKind.TEXT).forEachIndexed { index, track ->
            item(
                trackName(track, index),
                value = if (track.supported) null else text(R.string.track_unsupported),
                checked = track.selected && !playback.externalOn,
                enabled = track.supported,
            ) {
                playback.selectEmbeddedSubtitle(track.id)
                refresh()
            }
        }
        playback.externalFile?.let { file ->
            item(file.name, R.drawable.ic_subtitles, checked = playback.externalOn) {
                playback.showExternalSubtitle()
                refresh()
            }
        }
        item(text(R.string.subtitles_open), R.drawable.ic_folder) {
            close()
            host.pickSubtitleFile()
        }
        val external = playback.external
        if (external != null && (playback.externalOn || !playback.embeddedTextSelected)) {
            custom(
                stepper(
                    text(R.string.subtitle_shift),
                    text(R.string.subtitle_shift_value, context.shiftText(external.shiftMs)),
                    R.string.shift_earlier,
                    R.string.shift_later,
                    minus = { playback.shiftSubtitles(-100); refresh() },
                    plus = { playback.shiftSubtitles(100); refresh() },
                ),
            )
        } else if (playback.embeddedTextSelected) {
            val delay = playback.embeddedDelayMs
            custom(
                stepper(
                    text(R.string.subtitle_delay),
                    text(R.string.subtitle_shift_value, context.shiftText(delay)),
                    R.string.delay_less,
                    R.string.shift_later,
                    minus = { playback.delayEmbedded(-100); refresh() },
                    plus = { playback.delayEmbedded(100); refresh() },
                    canLessen = delay > 0,
                ),
            )
            note(text(R.string.delay_only))
        }
        custom(
            stepper(
                text(R.string.subtitle_size),
                text(R.string.percent, Math.round(host.subtitleScale * 100)),
                R.string.smaller,
                R.string.bigger,
                minus = { resize(-0.1f); refresh() },
                plus = { resize(0.1f); refresh() },
            ),
        )
        toggle(text(R.string.subtitle_background), on = host.subtitleBoxed) {
            settings.subtitleBackground = !host.subtitleBoxed
            host.subtitleStyleChanged()
            refresh()
        }
    }

    private fun resize(delta: Float) {
        settings.subtitleScale = Math.round((host.subtitleScale + delta) * 10) / 10f
        host.subtitleStyleChanged()
    }

    private fun stepper(
        title: CharSequence,
        value: CharSequence,
        lessDescription: Int,
        moreDescription: Int,
        minus: () -> Unit,
        plus: () -> Unit,
        canLessen: Boolean = true,
    ): android.view.View {
        val name = context.label(title, 16f)
        val number = context.label(value, 15f).bold()
        number.gravity = Gravity.CENTER
        number.minWidth = context.dp(64)
        val less = stepButton("−", lessDescription, minus)
        less.isEnabled = canLessen
        less.alpha = if (canLessen) 1f else 0.4f
        val more = stepButton("+", moreDescription, plus)
        val line = LabelledRow(context, name, context.row(less, number, more))
        line.setPadding(context.dp(20), context.dp(4), context.dp(12), context.dp(4))
        return line
    }

    private fun stepButton(symbol: String, description: Int, onClick: () -> Unit): TextView {
        val button = context.pillButton(symbol, false) { onClick() }
        button.textSize = 20f
        button.minimumWidth = context.dp(48)
        button.setPadding(0, 0, 0, 0)
        button.layoutParams = linear(context.dp(48), context.dp(48))
        button.contentDescription = text(description)
        return button
    }

    private fun audioRows(sheet: Sheet) = with(sheet) {
        header(text(R.string.section_audio))
        val tracks = playback.tracks(TrackKind.AUDIO)
        if (tracks.isEmpty()) note(text(R.string.no_audio_tracks))
        tracks.forEachIndexed { index, track ->
            val codec = codecName(track.mime)
            val channels = when (track.channels) {
                0 -> ""
                1 -> text(R.string.channels_mono)
                2 -> text(R.string.channels_stereo)
                else -> context.resources.getQuantityString(R.plurals.channels, track.channels, track.channels)
            }
            val details = listOf(codec, channels).filter { it.isNotEmpty() }.joinToString(", ")
            item(
                trackName(track, index),
                value = if (track.supported) details else "$codec — ${text(R.string.track_unsupported)}",
                checked = track.selected,
                enabled = track.supported,
            ) {
                playback.selectAudio(track.id)
                refresh()
            }
        }
    }

    private fun trackName(track: EngineTrack, index: Int): String {
        val locale = context.textLocale
        val language = track.language?.takeIf { it != "und" }?.let { code ->
            Locale.forLanguageTag(code).getDisplayLanguage(locale).replaceFirstChar { it.titlecase(locale) }
        }
        return listOfNotNull(language, track.label).filter { it.isNotBlank() }.distinct().joinToString(" · ")
            .ifEmpty { text(R.string.track_n, index + 1) }
    }

    fun speed() = show(R.string.speed) {
        val value = context.label(context.speedText(playback.baseSpeed), 28f, context.accent).bold()
        value.gravity = Gravity.CENTER
        custom(value)
        val slider = SeekBar(context)
        slider.max = Speed.STEPS
        slider.progress = Speed.toStep(playback.baseSpeed)
        slider.contentDescription = text(R.string.speed)
        val presets = ArrayList<TextView>()
        fun mark(speed: Float) {
            value.text = context.speedText(speed)
            presets.forEach { it.setTextColor(context.getColor(if (it.tag == speed) R.color.accent else R.color.text)) }
        }
        slider.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser) return
                playback.setSpeed(Speed.fromStep(progress))
                mark(playback.baseSpeed)
            }

            override fun onStartTrackingTouch(bar: SeekBar) = Unit
            override fun onStopTrackingTouch(bar: SeekBar) = Unit
        })
        fun choose(speed: Float) {
            playback.setSpeed(speed)
            slider.progress = Speed.toStep(speed)
            mark(playback.baseSpeed)
        }
        val slower = stepButton("−", R.string.slower) { choose(playback.baseSpeed - Speed.STEP) }
        val faster = stepButton("+", R.string.faster) { choose(playback.baseSpeed + Speed.STEP) }
        val line = context.row(slower, slider, faster)
        line.setPadding(context.dp(16), context.dp(8), context.dp(16), context.dp(8))
        slider.layoutParams = linear(0, WRAP, 1f)
        custom(line)
        for (chunk in Speed.PRESETS.toList().chunked(4)) {
            val buttons = context.row()
            buttons.setPadding(context.dp(12), context.dp(2), context.dp(12), context.dp(2))
            for (preset in chunk) {
                val button = context.pillButton(context.speedText(preset), false) { choose(preset) }
                button.tag = preset
                button.minimumWidth = 0
                button.setPadding(0, 0, 0, 0)
                presets += button
                buttons.addView(button, linear(0, context.dp(48), 1f).also { it.setMargins(context.dp(4), context.dp(2), context.dp(4), context.dp(2)) })
            }
            custom(buttons)
        }
        mark(playback.baseSpeed)
    }

    companion object {
        /** Tag of the sheet that follows clip progress and bookmarks. */
        const val MARKS = "marks"
        private val SLEEP_MINUTES = intArrayOf(15, 30, 45, 60)
    }
}
