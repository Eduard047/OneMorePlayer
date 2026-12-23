package app.onemore.player.ui.player

import android.annotation.SuppressLint
import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.CaptioningManager
import app.onemore.player.R
import app.onemore.player.core.Bars
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.Feature
import app.onemore.player.core.LibraryLogic
import app.onemore.player.core.NoticeKind
import app.onemore.player.core.PanelVisibility
import app.onemore.player.core.UndoSeek
import app.onemore.player.core.VideoItem
import app.onemore.player.core.ZoomMode
import app.onemore.player.core.codecName
import app.onemore.player.core.formatTime
import app.onemore.player.data.Bookmark
import app.onemore.player.data.ClipResult
import app.onemore.player.data.MediaOutput
import app.onemore.player.data.SafSubtitleFolders
import app.onemore.player.data.Settings
import app.onemore.player.data.clipMessage
import app.onemore.player.graph
import app.onemore.player.playback.PlaybackController
import app.onemore.player.playback.PlaybackListener
import app.onemore.player.playback.PlayerEvent
import app.onemore.player.ui.common.VIEW_FADE_MS
import app.onemore.player.ui.common.BackHandling
import app.onemore.player.ui.common.PanelHost
import app.onemore.player.ui.common.Sheet
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.fadeTo
import app.onemore.player.ui.common.speedText
import app.onemore.player.ui.common.useAppLanguage
import app.onemore.player.ui.settings.SettingsActivity

/**
 * The player screen. It only shows what the [PlaybackController] holds and passes the user's
 * wishes on, so it can be destroyed and recreated at any moment.
 */
class PlayerActivity :
    Activity(),
    PlayerScreen.Actions,
    SeekBarView.Listener,
    PlaybackListener,
    PlayerGestures.Stage,
    PlayerMenus.Host {
    private lateinit var screen: PlayerScreen
    private lateinit var playerWindow: PlayerWindow
    private lateinit var gestureActions: PlayerGestures
    private lateinit var features: PlayerFeatures
    private lateinit var menus: PlayerMenus
    private lateinit var backHandling: BackHandling

    override lateinit var playback: PlaybackController
        private set
    override val settings: Settings get() = graph.settings
    override val context: Context get() = this
    override val panels: PanelHost get() = screen.panels
    override val now: Long get() = graph.clock.uptimeMs()

    override var isLocked = false
        private set
    private val panel = PanelVisibility()
    private var controlsShown = false
    private var started = false
    private var bare = false
    private var shownUri: String? = null
    private var warningDismissed = false
    /** The video whose warning was closed before the activity was recreated. */
    private var warningClosedFor: String? = null
    private var swallowTouch = false
    private var resumeAfterDialog = false
    private var pendingStorage: (() -> Unit)? = null
    private var scrubFrom = 0L
    private var folderSerial = -1
    private var shownMarks: List<Bookmark> = emptyList()
    private var shownDeleted: Bookmark? = null
    /** The intro start the end has been offered for; closing the offer keeps it from coming back. */
    private var introEndFor: Long? = null
    private var zoomFolder = 0L
    private var shownBars: Bars? = null
    private var barsOfferSeen = false
    private val dismissBarsOffer = Runnable { screen.notices.dismiss(NoticeKind.BARS) }
    private var subtitleOfferSeen = false
    private val dismissSubtitleOffer = Runnable { screen.notices.dismiss(NoticeKind.SUBTITLES) }
    private var wasInPip = false

    /** The video a file or folder was asked for, and the folder it was in. */
    private var pickedFor: String? = null
    private var pickedFolder = 0L
    private var recapHintDue = false
    private var guideLeftMs = 0L
    private var guideSeenAt = 0L

    private val autoHide = Runnable {
        panel.tick(graph.clock.uptimeMs())
        applyPanel()
    }
    private val timeLoop = object : Runnable {
        override fun run() {
            if (!started || playback.released) return
            renderTime()
            timeGuide()
            screen.postDelayed(this, if (playback.engine.isPlaying) 100 else 500)
        }
    }

    // region lifecycle

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        useAppLanguage()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        volumeControlStream = AudioManager.STREAM_MUSIC
        playerWindow = PlayerWindow(this)
        playerWindow.prepare()
        if (!openFrom(intent, savedInstanceState)) {
            finish()
            return
        }
        playback = graph.playback()
        screen = PlayerScreen(this, graph.clock, this)
        setContentView(screen)
        gestureActions = PlayerGestures(screen, this)
        screen.gestures.host = gestureActions
        features = PlayerFeatures(this, graph, screen) { playback }
        menus = PlayerMenus(this)
        backHandling = BackHandling(this) { closeTopLayer() }
        screen.controls.seekBar.listener = this
        screen.panels.onVisibilityChanged = { open ->
            playback.screenCovered = open
            updateBack()
            holdPanel(open)
            renderSpeedTag()
        }
        screen.notices.onShow = {
            applyNoticeViews()
            if (it == NoticeKind.SUBTITLES) subtitleOfferShown()
            if (it == NoticeKind.BARS) barsOfferShown()
            // Said once the recap is out of the way, so that the two do not fight for the spot.
            if (it == NoticeKind.RECAP) recapHintDue = true
            if (recapHintDue && !screen.notices.isPending(NoticeKind.RECAP)) screen.post(recapHint)
        }
        screen.lock.onReveal = { screen.lock.renderTime(playback.positionMs, playback.durationMs) }
        screen.controls.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> placeBottom() }
        screen.controls.visibility = View.GONE
        if (savedInstanceState != null) {
            playerWindow.restoreOrientation(
                OrientationMode.entries.getOrElse(savedInstanceState.getInt(STATE_ORIENTATION)) { OrientationMode.BY_VIDEO },
                savedInstanceState.getInt(STATE_FLIPPED),
            )
            playerWindow.brightness = savedInstanceState.getFloat(STATE_BRIGHTNESS, -1f)
            pickedFor = savedInstanceState.getString(STATE_PICKED_FOR)
            pickedFolder = savedInstanceState.getLong(STATE_PICKED_FOLDER)
            warningClosedFor = savedInstanceState.getString(STATE_WARNING_CLOSED)
        }
        subtitleStyleChanged()
        playback.addListener(this)
        playback.owner = this
        playback.screenCovered = false
        playback.inPip = false
        // The first video starts bare: the gestures are shown over it instead.
        // After an update the guide may turn out not to be due; if it is, it hides them again.
        if (!guideDue || graph.updatedInstall) showControls()
        if (savedInstanceState?.getBoolean(STATE_LOCKED) == true) lock()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!openFrom(intent, null)) return
        val current = graph.playback()
        if (current !== playback) {
            playback.removeListener(this)
            playback = current
            folderSerial = -1
            playback.addListener(this)
            playback.owner = this
            if (started) {
                playback.engine.attach(screen.video.surface)
                playback.uiStarted()
            }
        }
        panels.close()
        render()
        showControls()
    }

    override fun onStart() {
        super.onStart()
        started = true
        if (playback.released) {
            // The notification or the system ended the session while the screen was away.
            finish()
            return
        }
        playback.engine.attach(screen.video.surface)
        playback.owner = this
        playback.uiStarted()
        screen.gestures.step = settings.seekStepSec
        subtitleStyleChanged()
        render()
        // An offer that came up while the screen was away is only now being seen.
        if (screen.notices.shown == NoticeKind.SUBTITLES) subtitleOfferShown()
        if (screen.notices.shown == NoticeKind.BARS) barsOfferShown()
        guideSeenAt = now
        screen.post(timeLoop)
        showPendingClip()
    }

    /** A clip that was finished where the system let nothing be said. */
    private fun showPendingClip() {
        val text = settings.pendingClipMessage ?: return
        settings.pendingClipMessage = null
        val result = playback.clipResult
        if (result != null) clipFinished(result) else notice(text)
    }

    override fun onResume() {
        super.onResume()
        playerWindow.setBars(controlsShown)
        if (resumeAfterDialog) {
            resumeAfterDialog = false
            playback.play()
        }
        schedulePanel()
    }

    override fun onPause() {
        super.onPause()
        if (::screen.isInitialized) {
            screen.gestures.cancelGestures()
            screen.controls.seekBar.cancel()
            playback.saveProgress()
        }
    }

    override fun onStop() {
        super.onStop()
        started = false
        if (!::screen.isInitialized) return
        screen.removeCallbacks(timeLoop)
        if (isChangingConfigurations || playback.released || playback.owner !== this) return
        playback.uiStopped()
        if (isFinishing) {
            playback.release()
            return
        }
        // Stopped while the window says it is no longer a PiP one means the user closed it.
        val pipClosed = wasInPip && !isInPictureInPictureMode
        if (!settings.background || pipClosed) playback.pause()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (!::screen.isInitialized) return
        screen.removeCallbacks(autoHide)
        screen.removeCallbacks(dismissSubtitleOffer)
        screen.removeCallbacks(dismissBarsOffer)
        screen.removeCallbacks(recapHint)
        playback.removeListener(this)
        features.release()
        if (!playback.released) {
            playback.engine.detach(screen.video.surface)
            if (playback.owner === this) {
                if (isFinishing) playback.release() else playback.owner = null
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (!::screen.isInitialized) return
        playback.item?.let {
            outState.putString(STATE_URI, it.uri)
            outState.putString(STATE_NAME, it.name)
            if (playback.loaded) outState.putLong(STATE_POSITION, playback.positionMs)
            // Leaving pauses unless background playback is on, so coming back finds it paused.
            outState.putBoolean(STATE_PAUSED, !settings.background || !playback.isPlayRequested)
        }
        if (warningDismissed) outState.putString(STATE_WARNING_CLOSED, shownUri)
        outState.putString(STATE_PICKED_FOR, pickedFor)
        outState.putLong(STATE_PICKED_FOLDER, pickedFolder)
        outState.putInt(STATE_ORIENTATION, playerWindow.orientationMode.ordinal)
        outState.putInt(STATE_FLIPPED, playerWindow.flippedOrientation)
        outState.putFloat(STATE_BRIGHTNESS, playerWindow.brightness)
        outState.putBoolean(STATE_LOCKED, isLocked)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (!::screen.isInitialized) return
        // A sheet is placed for one orientation; full-screen panels lay themselves out again.
        if (panels.current is Sheet) panels.close()
        screen.requestApplyInsets()
        render()
    }

    // endregion

    // region what to play

    /** Starts what [intent] asks for; false when there is nothing to show. */
    private fun openFrom(intent: Intent, saved: Bundle?): Boolean {
        val running = graph.playback
        if (saved != null) {
            if (running?.item != null) return true
            // The process was killed: rebuild from what was saved.
            val uri = saved.getString(STATE_URI) ?: return false
            val position = if (saved.containsKey(STATE_POSITION)) saved.getLong(STATE_POSITION) else null
            val item = VideoItem(uri, saved.getString(STATE_NAME).orEmpty())
            graph.playback().open(listOf(item), 0, position, playWhenReady = !saved.getBoolean(STATE_PAUSED))
            adoptFolder(item)
            return true
        }
        val uri = requestedUri(intent) ?: return running?.item != null
        if (running?.item?.uri == uri && running.error == null) return true
        val handoff = graph.handoff
        val index = handoff.indexOfFirst { it.uri == uri }
        if (index >= 0) {
            graph.handoff = emptyList()
            graph.playback().open(handoff, index)
        } else {
            val item = VideoItem(uri, "")
            graph.playback().open(listOf(item), 0)
            adoptFolder(item)
        }
        return true
    }

    private fun requestedUri(intent: Intent): String? {
        if (intent.action == Intent.ACTION_SEND) {
            val stream: Uri? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            return (stream ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri)?.toString()
        }
        return intent.data?.toString()
    }

    /** A video from the gallery brings its folder along as the queue, if we may look. */
    private fun adoptFolder(item: VideoItem) {
        val graph = graph
        val controller = graph.playback()
        val scheme = Uri.parse(item.uri).scheme
        if (scheme != ContentResolver.SCHEME_CONTENT) return
        val order = graph.settings.sortOrder
        graph.io.execute {
            val all = runCatching { graph.videos.all() }.getOrDefault(emptyList())
            val known = graph.videos.describe(item.uri, getString(R.string.video_fallback_name))
            val match = all.firstOrNull { it.uri == item.uri }
                ?: all.firstOrNull { known.sizeBytes > 0 && it.name == known.name && it.sizeBytes == known.sizeBytes }
                ?: return@execute
            val folder = LibraryLogic.sort(all.filter { it.folderId == match.folderId }, order)
                .map { if (it.uri == match.uri) it.copy(uri = item.uri) else it }
            graph.main.post { if (!controller.released) controller.adoptFolder(folder) }
        }
    }

    // endregion

    // region rendering

    override fun onPlaybackChanged() = render()

    private fun render() {
        if (playback.released) {
            finish()
            return
        }
        val item = playback.item ?: return
        if (item.uri != shownUri) {
            shownUri = item.uri
            warningDismissed = item.uri == warningClosedFor
            warningClosedFor = null
            features.itemChanged()
            // Every open panel lists times, tracks or frames of the video that has just gone.
            panels.close()
            screen.notices.clear()
            gestureActions.videoChanged()
            screen.controls.seekBar.cancel()
            screen.bubble.hide()
            screen.frameStep.visibility = View.GONE
            updateBack()
            recapHintDue = false
            subtitleOfferSeen = false
            screen.removeCallbacks(dismissSubtitleOffer)
            barsOfferSeen = false
            screen.removeCallbacks(dismissBarsOffer)
        }
        applyBars(folderZoomRestored = applyFolderZoom())
        val controls = screen.controls
        controls.title.text = item.title
        controls.render(playback.isPlayRequested, playback.hasNext)
        controls.seekBar.setMarks(playback.bookmarks.map { it.positionMs }, playback.ab.startMs, playback.ab.endMs)
        controls.filmMapButton.visibility = if (playback.durationMs > 0) View.VISIBLE else View.INVISIBLE
        screen.video.aspect = playback.engine.videoAspect
        screen.keepScreenOn = playback.isPlayRequested
        screen.dim.alpha = (1 - playback.sleepFade) * 0.85f
        panel.setPlaying(playback.isPlayRequested, graph.clock.uptimeMs())
        applyPanel()
        renderGuide()
        renderError()
        renderOverlays()
        renderTime()
        renderSpeedTag()
        followMarksSheet()
        playerWindow.applyOrientation(playback.engine.videoAspect)
        updatePip()
        if (controlsShown) offerPanelHints()
    }

    /** Screen readers have gestures of their own. */
    private val guideDue: Boolean
        get() = !settings.guideSeen && getSystemService(AccessibilityManager::class.java)?.isTouchExplorationEnabled != true

    /** Once ever, when the first video is there. It neither pauses nor delays anything. */
    private fun renderGuide() {
        val guide = screen.guide
        if (guide.isShowing) {
            // A card that needs an answer takes its place.
            if (playback.error != null || playback.nextUpOffered) guide.dismiss()
            return
        }
        if (!guideDue || !started || bare || isLocked || panels.isOpen) return
        if (!playback.loaded || playback.error != null || playback.nextUpOffered) return
        settings.guideSeen = true
        // It is this launch's tip.
        graph.hintShown = true
        hideControls()
        guide.show(settings.seekStepSec)
        guideLeftMs = GUIDE_MS
        guideSeenAt = now
    }

    /** Only time during which the video plays counts towards the guide leaving by itself. */
    private fun timeGuide() {
        if (!screen.guide.isShowing) return
        val at = now
        // Capped: a gap in the calls is not time the guide was watched.
        if (playback.engine.isPlaying) guideLeftMs -= minOf(at - guideSeenAt, 500L)
        guideSeenAt = at
        if (guideLeftMs <= 0) dismissGuide()
    }

    private fun dismissGuide() {
        if (!screen.guide.isShowing) return
        screen.guide.dismiss()
        renderOverlays()
        renderSpeedTag()
    }

    /** The marks sheet shows clip progress and bookmarks, which change after it was opened. */
    private fun followMarksSheet() {
        val marks = playback.bookmarks
        val deleted = playback.deletedBookmark
        val changed = marks != shownMarks || deleted != shownDeleted
        shownMarks = marks
        shownDeleted = deleted
        val sheet = (panels.current as? Sheet)?.takeIf { it.tag == PlayerMenus.MARKS } ?: return
        if (changed || playback.clipProgress != null) sheet.refresh()
    }

    /** A folder's zoom is restored once it is known; another folder does not inherit it. */
    private fun applyFolderZoom(): Boolean {
        if (playback.folderSerial == folderSerial) return false
        folderSerial = playback.folderSerial
        val memory = playback.folderMemory
        val hand = playback.handZoom
        val mode = hand?.first ?: memory.zoom
        val scale = hand?.second ?: memory.zoomScale
        if (mode != null) {
            // What the fingers have just set stays as it is, moved aside included.
            val zoom = screen.video.zoom
            if (hand == null || zoom.mode != mode || zoom.scale != scale) screen.video.restore(mode, scale)
        } else if (zoomFolder != 0L && playback.memoryFolder != zoomFolder) {
            screen.video.restore(ZoomMode.FIT, 1f)
        }
        zoomFolder = playback.memoryFolder
        return true
    }

    private fun applyBars(folderZoomRestored: Boolean) {
        val bars = playback.removedBars
        if (bars != null) {
            // Only on a change, or a pinch under way would be undone by the next redraw.
            if (bars != shownBars || folderZoomRestored) screen.video.removeBars(bars)
        } else if (screen.video.zoom.mode == ZoomMode.CROP) {
            val memory = playback.folderMemory
            screen.video.restore(memory.zoom ?: ZoomMode.FIT, memory.zoomScale)
        }
        shownBars = bars
    }

    /** Offered only where it would make the picture noticeably larger. */
    private fun offerBars(bars: Bars) {
        // Not over a zoom already chosen for this folder.
        if (screen.video.zoom.mode != ZoomMode.FIT || screen.video.zoom.cropScale(bars) < MIN_BARS_GAIN) return
        screen.notices.show(
            NoticeKind.BARS,
            "",
            getString(R.string.bars_remove),
            durationMs = null,
            closable = true,
            onClose = { playback.answerBars(bars, remove = false) },
        ) { playback.answerBars(bars, remove = true) }
    }

    private fun barsOfferShown() {
        if (barsOfferSeen || !started || bare) return
        barsOfferSeen = true
        playback.barsOfferShown()
        screen.postDelayed(dismissBarsOffer, SUBTITLE_OFFER_MS)
    }

    private val recapHint = Runnable {
        if (recapHintDue && !bare && !isLocked && started && screen.notices.isEmpty) {
            recapHintDue = false
            hint(Feature.RECAP)
        }
    }

    private fun subtitleOfferShown() {
        // Seen only when it is really in front of somebody.
        if (subtitleOfferSeen || !started || bare) return
        subtitleOfferSeen = true
        playback.subtitleOfferShown()
        screen.postDelayed(dismissSubtitleOffer, SUBTITLE_OFFER_MS)
    }

    private fun visible(on: Boolean) = if (on) View.VISIBLE else View.GONE

    private fun renderSpeedTag() {
        val speed = playback.baseSpeed
        screen.speedTag.text = speedText(speed)
        screen.speedTag.contentDescription = getString(R.string.speed) + " " + speedText(speed)
        screen.speedTag.visibility = visible(speed != 1f && !bare && !isLocked && !panels.isOpen && !screen.guide.isShowing)
    }

    /** Cards and notices; none of them belong in the PiP window or under the lock. */
    private fun renderOverlays() {
        val free = !bare && !isLocked
        val engine = playback.engine
        val error = playback.error
        screen.spinner.visibility = visible(!bare && error == null && (engine.isBuffering || !playback.loaded))
        val next = playback.queue?.let { it.items.getOrNull(it.index + 1) }
        val offerNext = free && playback.nextUpOffered && next != null
        if (offerNext) {
            screen.nextUp.show(next.title, playback.nextUpSeconds)
        } else {
            screen.nextUp.visibility = View.GONE
        }
        val fading = !bare && playback.sleepFade < 1f
        screen.sleepPrompt.visibility = visible(fading)

        val notices = screen.notices
        notices.waiting = screen.guide.isShowing
        notices.suppressed = !free || offerNext || fading
        if (error != null) notices.claim(NoticeKind.ERROR) else notices.dismiss(NoticeKind.ERROR)
        val audio = engine.unsupportedAudio ?: playback.silentAudio
        val video = engine.unsupportedVideo
        if (!warningDismissed && error == null && (audio != null || video != null)) {
            val text = if (audio != null) {
                getString(R.string.unsupported_audio, audio)
            } else {
                getString(R.string.unsupported_video, video)
            }
            screen.warning.show(text, playback.hasNext)
            notices.claim(NoticeKind.WARNING)
        } else {
            notices.dismiss(NoticeKind.WARNING)
        }
        val introStart = playback.pendingIntroStart
        if (introStart == null) {
            introEndFor = null
            notices.dismiss(NoticeKind.INTRO_END)
        } else if (introStart != introEndFor) {
            offerIntroEnd(introStart)
        }
        // While a new intro is being marked, the old one is not offered for skipping.
        if (playback.introVisible && introStart == null) {
            notices.claim(NoticeKind.INTRO)
        } else {
            notices.dismiss(NoticeKind.INTRO)
        }
        renderSleepOffer()
        applyNoticeViews()
        if (playback.external != null) hint(Feature.LINE_SEARCH)
    }

    /** The notices that have views of their own follow the board's choice. */
    private fun applyNoticeViews() {
        val shown = screen.notices.shown
        screen.warning.visibility = visible(shown == NoticeKind.WARNING)
        screen.introButton.visibility = visible(shown == NoticeKind.INTRO)
        screen.recap.visibility = visible(shown == NoticeKind.RECAP)
    }

    private fun renderSleepOffer() {
        val offer = playback.sleepOffer
        val notices = screen.notices
        if (offer == null) {
            notices.dismiss(NoticeKind.SLEEP)
            return
        }
        if (notices.isPending(NoticeKind.SLEEP)) return
        val text = if (offer.key == playback.itemKey) {
            getString(R.string.sleep_offer, formatTime(offer.positionMs))
        } else {
            getString(R.string.sleep_offer_other, formatTime(offer.positionMs), offer.name)
        }
        notices.show(
            NoticeKind.SLEEP,
            text,
            getString(R.string.return_there),
            durationMs = null,
            closable = true,
            onClose = { playback.dismissSleepOffer(goBack = false) },
        ) { playback.dismissSleepOffer(goBack = true) }
    }

    private fun renderError() {
        val error = playback.error
        if (screen.controls.setFailed(error != null)) placeBottom()
        if (error == null || bare) {
            screen.error.visibility = View.GONE
            return
        }
        if (isLocked) unlock()
        val codec = codecName(error.codec).ifEmpty { error.codec }
        val message = when (error.kind) {
            ErrorKind.FILE_NOT_FOUND -> getString(R.string.error_not_found)
            ErrorKind.NO_PERMISSION -> getString(R.string.error_permission)
            ErrorKind.IO -> getString(R.string.error_io)
            ErrorKind.UNSUPPORTED_CONTAINER -> getString(R.string.error_container)
            ErrorKind.DAMAGED -> getString(R.string.error_damaged)
            ErrorKind.VIDEO_DECODER -> getString(R.string.error_video_decoder, codec)
            ErrorKind.AUDIO_DECODER -> getString(R.string.error_audio_decoder, codec)
            ErrorKind.DECODER -> getString(R.string.error_decoder)
            ErrorKind.AUDIO_OUTPUT -> getString(R.string.error_audio_output)
            ErrorKind.UNKNOWN -> getString(R.string.error_unknown)
        }.replace(" .", ".")
        val actions = ArrayList<Pair<CharSequence, () -> Unit>>()
        if (error.kind == ErrorKind.NO_PERMISSION && checkSelfPermission(readPermission) != PackageManager.PERMISSION_GRANTED) {
            actions += getString(R.string.grant) to { requestPermissions(arrayOf(readPermission), REQUEST_READ) }
        }
        if (playback.hasNext) actions += getString(R.string.next_video) to { playback.next() }
        actions += getString(R.string.retry) to { playback.retry() }
        actions += getString(R.string.close) to { finish() }
        screen.error.show(message, actions.take(3))
    }

    private val readPermission: String
        get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO else Manifest.permission.READ_EXTERNAL_STORAGE

    /** The parts that change while playing. */
    private fun renderTime() {
        val position = playback.positionMs
        val duration = playback.durationMs
        if (controlsShown && !screen.controls.seekBar.isScrubbing) {
            screen.controls.renderTime(position, duration, settings.showTotalTime)
        }
        screen.subtitles.show(playback.externalText(), if (playback.externalOn) emptyList() else playback.shownCues())
        if (isLocked) screen.lock.renderTime(position, duration)
        (panels.current as? LinesPanel)?.update(position)
    }

    private fun updatePip() {
        val playing = playback.isPlayRequested
        playerWindow.updatePip(
            playing,
            autoEnter = playing && !isFinishing,
            playback.engine.videoAspect,
            screen.video.globalPictureRect(),
        )
    }

    override fun onPlayerEvent(event: PlayerEvent) {
        when (event) {
            is PlayerEvent.Resumed -> screen.notices.show(
                NoticeKind.RESUME,
                getString(R.string.resumed, formatTime(event.fromMs)),
                getString(R.string.from_start),
                durationMs = 5_000,
            ) { playback.seekTo(0, offerUndo = false) }
            is PlayerEvent.UndoOffer -> screen.notices.show(
                NoticeKind.UNDO,
                "",
                getString(R.string.return_to, formatTime(event.fromMs)),
                durationMs = UndoSeek.VISIBLE_MS,
            ) { playback.seekTo(event.fromMs, offerUndo = false) }
            is PlayerEvent.RecapOffer -> features.showRecap(event.times)
            is PlayerEvent.IntroSkipped -> screen.notices.show(
                NoticeKind.MESSAGE,
                getString(R.string.intro_skipped),
                getString(R.string.intro_return),
                durationMs = 5_000,
            ) { playback.seekTo(event.fromMs, offerUndo = false) }
            is PlayerEvent.ClipFinished -> clipFinished(event.result)
            PlayerEvent.ResumeWithdrawn -> {
                screen.notices.dismiss(NoticeKind.RESUME)
                features.closeRecap()
            }
            is PlayerEvent.SubtitleOffer -> offerSubtitles(event.refused)
            is PlayerEvent.BarsOffer -> offerBars(event.bars)
            // Said only when the picture really grew: on an upright screen there is nothing to gain.
            is PlayerEvent.BarsRemoved -> if (screen.video.zoom.cropScale(event.bars) > 1.005f) {
                notice(getString(R.string.bars_removed))
            }
            is PlayerEvent.Message -> notice(
                if (event.argument == null) getString(event.text) else getString(event.text, event.argument),
            )
        }
    }

    /** Waits for the spot; it counts as made only once it has been on screen. */
    private fun offerSubtitles(refused: Boolean) {
        screen.notices.show(
            NoticeKind.SUBTITLES,
            getString(if (refused) R.string.subtitles_offer_refused else R.string.subtitles_offer),
            getString(if (refused) R.string.subtitles_offer_pick else R.string.subtitles_offer_grant),
            durationMs = null,
            closable = true,
        ) { if (refused) pickSubtitleFile() else pickSubtitleFolder() }
    }

    private fun clipFinished(result: ClipResult) {
        (panels.current as? Sheet)?.takeIf { it.tag == PlayerMenus.MARKS }?.refresh()
        if (result is ClipResult.Cancelled) return
        val shareable = (result as? ClipResult.Done)?.takeIf { it.uri != null }
        screen.notices.show(
            NoticeKind.MESSAGE,
            clipMessage(this, result),
            shareable?.let { getString(R.string.share) },
            durationMs = 8_000,
        ) { shareable?.let { shareClip(it) } }
    }

    private fun offerIntroEnd(start: Long) {
        introEndFor = start
        screen.notices.show(
            NoticeKind.INTRO_END,
            getString(R.string.intro_start_marked, formatTime(start)),
            getString(R.string.intro_mark_end),
            durationMs = null,
            closable = true,
        ) {
            if (playback.markIntroEnd()) {
                notice(getString(R.string.intro_saved))
            } else {
                notice(getString(R.string.intro_bad))
                offerIntroEnd(start)
            }
        }
    }

    override fun introStartMarked() {
        introEndFor = null
        render()
    }

    override fun notice(text: CharSequence) {
        screen.notices.show(NoticeKind.MESSAGE, text)
    }

    /** At most one tip per launch, and only when nothing else is waiting for the spot. */
    override fun hint(feature: Feature) {
        val graph = graph
        if (!started || bare || isLocked || screen.guide.isShowing || graph.hintShown || !screen.notices.isEmpty) return
        if (!settings.takeHint(feature)) return
        graph.hintShown = true
        val text = when (feature) {
            Feature.FILM_MAP -> R.string.hint_film_map
            Feature.REPLAY -> R.string.hint_replay
            Feature.SLEEP_GUARD -> R.string.hint_sleep
            Feature.RECAP -> R.string.hint_recap
            Feature.INTRO -> R.string.hint_intro
            Feature.NIGHT_SOUND -> R.string.hint_night
            Feature.SKIP_SILENCE -> R.string.hint_silence
            Feature.LINE_SEARCH -> R.string.hint_lines
            Feature.CLIP -> R.string.hint_clip
        }
        screen.notices.show(NoticeKind.HINT, getString(text), durationMs = 7_000, closable = true)
    }

    // endregion

    // region controls and lock

    override fun toggleControls() {
        if (controlsShown) hideControls() else showControls()
    }

    private fun showControls() {
        if (isLocked || bare || screen.guide.isShowing) return
        val now = graph.clock.uptimeMs()
        val accessibility = getSystemService(AccessibilityManager::class.java)
        // Screen reader users need the panel to stay.
        panel.setTouchExploration(accessibility?.isTouchExplorationEnabled == true, now)
        panel.show(now)
        applyPanel()
        offerPanelHints()
    }

    private fun offerPanelHints() {
        if (!playback.loaded) return
        hint(Feature.FILM_MAP)
        hint(Feature.REPLAY)
    }

    private fun hideControls() {
        panel.hide()
        applyPanel()
    }

    /** Brings the views in line with [panel] and arranges the next automatic hide. */
    private fun applyPanel() {
        if (panel.visible != controlsShown) {
            controlsShown = panel.visible
            screen.controls.fadeTo(controlsShown)
            playerWindow.setBars(controlsShown)
            if (controlsShown) {
                renderTime()
                screen.post { placeBottom() }
            } else {
                // Not before the panel has faded out, or a subtitle would lie over its buttons.
                screen.postDelayed({ placeBottom() }, VIEW_FADE_MS)
            }
        }
        schedulePanel()
    }

    private fun schedulePanel() {
        screen.removeCallbacks(autoHide)
        val due = panel.deadline ?: return
        screen.postDelayed(autoHide, maxOf(0, due - graph.clock.uptimeMs()))
    }

    private fun holdPanel(held: Boolean) {
        panel.setHeld(held || panels.isOpen, graph.clock.uptimeMs())
        schedulePanel()
    }

    override fun hideControlsForGesture() {
        hideControls()
        features.closeRecap()
    }

    private fun placeBottom() {
        screen.placeBottom(if (controlsShown) screen.controls.bottomHeight else 0)
    }

    override fun lock() {
        screen.guide.dismiss()
        panels.close()
        screen.gestures.cancelGestures()
        closeFrameStep()
        hideControls()
        features.closeRecap()
        isLocked = true
        renderTime()
        screen.lock.visibility = View.VISIBLE
        screen.lock.showButton()
        renderOverlays()
        renderSpeedTag()
        updateBack()
    }

    override fun unlock() {
        if (!isLocked) return
        isLocked = false
        screen.lock.reset()
        screen.lock.visibility = View.GONE
        updateBack()
        render()
        showControls()
    }

    private fun updateBack() {
        backHandling.active = panels.isOpen || isLocked || screen.frameStep.visibility == View.VISIBLE
    }

    private fun closeTopLayer() {
        when {
            panels.isOpen -> panels.close()
            isLocked -> screen.lock.showButton()
            else -> closeFrameStep()
        }
    }

    /** Only reached before Android 13; newer versions use the callback in [BackHandling]. */
    @SuppressLint("GestureBackNavigation")
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        @Suppress("DEPRECATION")
        if (!::backHandling.isInitialized || !backHandling.onBackPressed()) super.onBackPressed()
    }

    // endregion

    // region input

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (!::screen.isInitialized || playback.released) return super.dispatchTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            // While the sleep timer fades out, a touch only says "I am awake".
            swallowTouch = playback.userActive()
            holdPanel(true)
        }
        val ended = event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL
        val handled = if (swallowTouch) true else super.dispatchTouchEvent(event)
        // Only after the touch has been handed on: it is already a gesture.
        if (event.actionMasked == MotionEvent.ACTION_DOWN) dismissGuide()
        if (ended) holdPanel(false)
        return handled
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN && ::screen.isInitialized && !playback.released) {
            playback.userActive()
            dismissGuide()
        }
        return super.dispatchKeyEvent(event)
    }

    // endregion

    // region panel buttons

    override fun back() = finish()

    override fun tracks() = menus.tracks()

    override fun more() = menus.more()

    override fun speed() = menus.speed()

    override fun next() = playback.next()

    override fun playPause() = playback.togglePlay()

    override fun toggleTimeMode() {
        settings.showTotalTime = !settings.showTotalTime
        renderTime()
    }

    override val pipSupported: Boolean get() = playerWindow.pipSupported

    override val rotateSupported: Boolean get() = playerWindow.rotateSupported

    override fun rotate() {
        screen.badge.flash(getString(playerWindow.nextOrientation(playback.engine.videoAspect)))
    }

    override fun enterPip() {
        if (!tryPip()) notice(getString(R.string.pip_refused, getString(R.string.app_name)))
    }

    private fun tryPip(): Boolean =
        playerWindow.enterPip(playback.isPlayRequested, playback.engine.videoAspect, screen.video.globalPictureRect())

    override fun filmMap() {
        features.showFilmMap()
        hint(Feature.FILM_MAP)
    }

    override fun whatSaid() = gestureActions.replay()

    override fun nextUpWatch() = playback.next()

    override fun nextUpCancel() = playback.cancelNextUp()

    override fun warningClosed() {
        warningDismissed = true
        renderOverlays()
    }

    override fun recapPicked(timeMs: Long) {
        features.closeRecap()
        playback.seekTo(timeMs, offerUndo = false)
        playback.play()
    }

    override fun recapClosed() = features.closeRecap()

    override fun skipIntro() = playback.skipIntro()

    override fun insetsChanged() = placeBottom()

    // endregion

    // region seek bar

    override fun onScrubStart() {
        scrubFrom = playback.positionMs
        screen.bubble.setFrame(null)
        playback.scrubStart()
    }

    override fun onScrub(positionMs: Long, x: Float, rate: Float) {
        playback.scrubTo(positionMs)
        preview(positionMs)
        screen.controls.position.text = formatTime(positionMs)
        val bar = IntArray(2)
        val root = IntArray(2)
        screen.controls.seekBar.getLocationInWindow(bar)
        screen.getLocationInWindow(root)
        val height = if (screen.bubble.height > 0) screen.bubble.height else dp(120)
        gestureActions.placeBubble(bar[0] - root[0] + x, bar[1] - root[1] - height - dp(8))
        val fine = when {
            rate >= 1f -> ""
            rate >= 0.5f -> " · ½"
            else -> " · ¼"
        }
        screen.bubble.show(formatTime(positionMs) + fine)
    }

    override fun onScrubEnd(positionMs: Long, commit: Boolean) {
        screen.bubble.hide()
        playback.scrubEnd(scrubFrom, if (commit) positionMs else scrubFrom)
    }

    override fun onStep(direction: Int) {
        playback.seekBy(direction * settings.seekStepSec * 1000L)
    }

    /** The video follows the finger; the small thumbnail only stands in when it cannot. */
    override fun preview(positionMs: Long) {
        if (playback.liveScrubWorks) screen.bubble.setFrame(null) else features.preview(positionMs)
    }

    // endregion

    // region brightness

    override var brightness: Float
        get() = playerWindow.brightness
        set(value) {
            playerWindow.brightness = value
        }

    override fun currentBrightness(): Float = playerWindow.currentBrightness()

    // endregion

    // region menu actions

    override fun takeSnapshot() = withStoragePermission { features.snapshot() }

    override fun startFrameStep() {
        playback.pause()
        hideControls()
        screen.frameStep.visibility = View.VISIBLE
        updateBack()
    }

    override fun frameStep(direction: Int) = playback.frameStep(direction)

    override fun closeFrameStep() {
        if (screen.frameStep.visibility != View.VISIBLE) return
        screen.frameStep.visibility = View.GONE
        updateBack()
        showControls()
    }

    override fun showLines() = features.showLines()

    override fun shareClip(result: ClipResult.Done) = features.share(result)

    /** Until changed here, subtitles look as the system's caption settings say. */
    override val subtitleScale: Float
        get() = settings.subtitleScale
            ?: (captioning?.fontScale ?: 1f).coerceIn(Settings.SUBTITLE_MIN, Settings.SUBTITLE_MAX)

    override val subtitleBoxed: Boolean
        get() = settings.subtitleBackground ?: captioning?.let {
            val style = it.userStyle
            it.isEnabled && style.hasBackgroundColor() && Color.alpha(style.backgroundColor) > 0
        } ?: false

    private val captioning: CaptioningManager? get() = getSystemService(CaptioningManager::class.java)

    override fun subtitleStyleChanged() {
        screen.subtitles.scale = subtitleScale
        screen.subtitles.boxed = subtitleBoxed
    }

    override fun openSettings() {
        startActivity(Intent(this, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION))
        playback.pause()
        updatePip()
    }

    override fun pickSubtitleFile() {
        val pick = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            // Subtitle files are reported under all sorts of types.
            .setType("*/*")
            .addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        askedFor()
        resumeAfterDialog = playback.isPlayRequested
        playback.pause()
        updatePip()
        try {
            startActivityForResult(pick, REQUEST_SUBTITLE)
        } catch (e: ActivityNotFoundException) {
            notice(getString(R.string.no_file_picker))
        }
    }

    private fun pickSubtitleFolder() {
        val pick = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        playback.videoFolderPath?.let {
            pick.putExtra(DocumentsContract.EXTRA_INITIAL_URI, SafSubtitleFolders.initialUri(it))
        }
        askedFor()
        resumeAfterDialog = playback.isPlayRequested
        playback.pause()
        updatePip()
        try {
            startActivityForResult(pick, REQUEST_FOLDER)
        } catch (e: ActivityNotFoundException) {
            notice(getString(R.string.no_file_picker))
        }
    }

    /** A headset can change the video while a picker is open; its answer is for this one. */
    private fun askedFor() {
        pickedFor = playback.item?.uri
        pickedFolder = playback.memoryFolder
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null || !::screen.isInitialized) return
        if (requestCode == REQUEST_FOLDER) playback.subtitleFolderGranted(uri.toString(), pickedFolder)
        if (requestCode != REQUEST_SUBTITLE) return
        // Without this the file could not be read the next time the video is opened.
        runCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        if (pickedFor != null && pickedFor != playback.item?.uri) {
            notice(getString(R.string.subtitle_other_video))
            return
        }
        playback.loadSubtitle(uri.toString())
    }

    override fun withStoragePermission(action: () -> Unit) {
        if (!MediaOutput.needsWritePermission ||
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        ) {
            action()
            return
        }
        val video = playback.item?.uri
        pendingStorage = { if (playback.item?.uri == video) action() }
        // Paused so that the dialog is not taken for leaving the app (which would start PiP).
        resumeAfterDialog = playback.isPlayRequested
        playback.pause()
        updatePip()
        requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_STORAGE)
    }

    /** Asked once; playing in the background works without it, only the notification is hidden. */
    override fun backgroundEnabled() {
        if (Build.VERSION.SDK_INT < 33 || settings.askedNotifications) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        settings.askedNotifications = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (!::screen.isInitialized) return
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQUEST_STORAGE -> {
                val action = pendingStorage
                pendingStorage = null
                if (granted) action?.invoke() else notice(getString(R.string.storage_denied))
            }
            REQUEST_READ -> if (granted) playback.retry()
        }
    }

    // endregion

    // region picture-in-picture

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12+ enters by itself (setAutoEnterEnabled).
        if (Build.VERSION.SDK_INT >= 31 || !::screen.isInitialized) return
        if (playback.isPlayRequested) tryPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (!::screen.isInitialized) return
        bare = isInPictureInPictureMode
        playback.inPip = bare
        if (bare) screen.guide.dismiss()
        if (isInPictureInPictureMode) {
            wasInPip = true
            panels.close()
            screen.gestures.cancelGestures()
            features.closeRecap()
            hideControls()
            screen.setBare(true)
            render()
        } else {
            screen.setBare(false)
            if (started) {
                wasInPip = false
                render()
                showControls()
                showPendingClip()
            } else if (!playback.released) {
                // Closed with the cross: the user is done watching.
                playback.pause()
                finish()
            }
        }
    }

    // endregion

    companion object {
        private const val REQUEST_SUBTITLE = 1
        private const val REQUEST_STORAGE = 2
        private const val REQUEST_READ = 3
        private const val REQUEST_NOTIFICATIONS = 4
        private const val REQUEST_FOLDER = 5
        private const val SUBTITLE_OFFER_MS = 12_000L
        private const val GUIDE_MS = 6_000L
        private const val MIN_BARS_GAIN = 1.05f
        private const val STATE_URI = "uri"
        private const val STATE_NAME = "name"
        private const val STATE_POSITION = "position"
        private const val STATE_ORIENTATION = "orientation"
        private const val STATE_FLIPPED = "flipped"
        private const val STATE_BRIGHTNESS = "brightness"
        private const val STATE_LOCKED = "locked"
        private const val STATE_PAUSED = "paused"
        private const val STATE_PICKED_FOR = "picked_for"
        private const val STATE_WARNING_CLOSED = "warningClosed"
        private const val STATE_PICKED_FOLDER = "picked_folder"

        fun intent(context: Context, item: VideoItem): Intent =
            Intent(context, PlayerActivity::class.java).setAction(Intent.ACTION_VIEW).setData(Uri.parse(item.uri))
    }
}
