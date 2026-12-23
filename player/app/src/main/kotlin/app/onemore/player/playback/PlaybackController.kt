package app.onemore.player.playback

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioManager
import android.net.Uri
import android.os.SystemClock
import android.os.Build
import app.onemore.player.App
import app.onemore.player.Graph
import app.onemore.player.R
import app.onemore.player.core.AbRepeat
import app.onemore.player.core.AudioChoice
import app.onemore.player.core.AutoplayStreak
import app.onemore.player.core.Bars
import app.onemore.player.core.ClipRules
import app.onemore.player.core.CueDelay
import app.onemore.player.core.EndAction
import app.onemore.player.core.EpisodeOrder
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.FailureReport
import app.onemore.player.core.Feature
import app.onemore.player.core.FolderMemory
import app.onemore.player.core.FolderPaths
import app.onemore.player.core.FrameStep
import app.onemore.player.core.Intro
import app.onemore.player.core.LagDetector
import app.onemore.player.core.PauseRewind
import app.onemore.player.core.PlayQueue
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.Recap
import app.onemore.player.core.Replay
import app.onemore.player.core.ResumeGate
import app.onemore.player.core.ResumeRules
import app.onemore.player.core.SaveRules
import app.onemore.player.core.ShakeDetector
import app.onemore.player.core.SleepGuard
import app.onemore.player.core.SleepTimer
import app.onemore.player.core.Throttle
import app.onemore.player.core.SoundRules
import app.onemore.player.core.Speed
import app.onemore.player.core.SubtitleMatch
import app.onemore.player.core.SubtitleTrack
import app.onemore.player.core.TrackMatch
import app.onemore.player.core.UndoSeek
import app.onemore.player.core.VideoItem
import app.onemore.player.core.VolumeLevel
import app.onemore.player.core.ZoomMode
import app.onemore.player.core.clampPosition
import app.onemore.player.core.codecName
import app.onemore.player.data.BarScan
import app.onemore.player.data.Bookmark
import app.onemore.player.data.ClipRequest
import app.onemore.player.data.ClipResult
import app.onemore.player.data.LaunchGuard
import app.onemore.player.data.Record
import app.onemore.player.data.Resolution
import app.onemore.player.data.SleepNote
import app.onemore.player.data.SubtitleFile
import app.onemore.player.data.SubtitleFiles
import app.onemore.player.data.clipMessage
import app.onemore.player.engine.EngineCue
import app.onemore.player.engine.EngineError
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.PlayerEngine
import app.onemore.player.engine.TrackKind
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/** Something that happened once and deserves a short-lived notice. */
sealed interface PlayerEvent {
    data class Resumed(val fromMs: Long) : PlayerEvent
    data class UndoOffer(val fromMs: Long) : PlayerEvent
    data class RecapOffer(val times: List<Long>) : PlayerEvent
    data class IntroSkipped(val fromMs: Long) : PlayerEvent
    data class ClipFinished(val result: ClipResult) : PlayerEvent
    data class Message(val text: Int, val argument: String? = null) : PlayerEvent

    /** Burned-in black bars were found. Nothing is done until the user asks. */
    data class BarsOffer(val bars: Bars) : PlayerEvent

    /** Bars have just been left out of the picture by the folder's earlier answer. */
    data class BarsRemoved(val bars: Bars) : PlayerEvent

    /** The resume that was announced turned out to belong to another file. */
    object ResumeWithdrawn : PlayerEvent

    /** Access to the folder would let subtitles attach by themselves; [refused] by the system. */
    data class SubtitleOffer(val refused: Boolean) : PlayerEvent
}

interface PlaybackListener {
    /** Anything persistent changed: the screen re-reads what it shows. */
    fun onPlaybackChanged()
    fun onPlayerEvent(event: PlayerEvent) = Unit
}

/**
 * One playback session: the engine, the folder queue and every rule about them. It survives
 * activity recreation and picture-in-picture, and is released when nobody needs it.
 */
class PlaybackController(private val context: Context, private val graph: Graph) : PlayerEngine.Listener {
    val engine: PlayerEngine = graph.engineFactory.create(context)
    private val settings = graph.settings
    private val clock = graph.clock
    private val effects = graph.effects(engine.audioSessionId)
    private val listeners = mutableListOf<PlaybackListener>()
    private val session = MediaSessionBridge(context, this)
    private val audio = context.getSystemService(AudioManager::class.java)

    var item: VideoItem? = null
        private set
    var queue: PlayQueue? = null
        private set
    @Volatile var released = false
        private set

    /** The screen currently showing this playback; a newer one takes over. */
    var owner: Any? = null
        set(value) {
            field = value
            changed()
        }

    /** Grows with every jump, so that a double-tap series notices jumps made by others. */
    var seekSerial = 0
        private set

    /** Identity under which progress and bookmarks are stored. */
    var itemKey = ""
        private set

    /** True once the current item has been playable, so its position is meaningful. */
    var loaded = false
        private set
    @Volatile var error: EngineError? = null
        private set
    var embeddedCues: List<EngineCue> = emptyList()
        private set
    private val delayedCues = CueDelay<List<EngineCue>>()

    /** Embedded subtitles can only be shown later than the file says, never earlier. */
    var embeddedDelayMs = 0L
        private set
    var bookmarks: List<Bookmark> = emptyList()
        private set
    var furthestMs = 0L
        private set

    val ab = AbRepeat()
    val sleep = SleepTimer()
    private val replay = Replay()

    /** External subtitle file of the current video, if one was picked. */
    var externalFile: SubtitleFile? = null
        private set
    var external: SubtitleTrack? = null
        private set
    var externalOn = false
        private set

    var nextUpDeadline: Long? = null
        private set

    /** The "one more?" card is up; it counts down only within a series. */
    var nextUpOffered = false
        private set

    /** The queue holds the episodes of one series, in watching order. */
    var isSeries = false
        private set
    private val autoplay = AutoplayStreak()

    private var scrubStartedAt: Long? = null
    private var lastFrameAt = 0L
    private var frameNoted = false

    /** 1 normally, falling to 0 while the sleep timer fades playback out. */
    var sleepFade = 1f
        private set
    var sleepOffer: SleepNote? = null
        private set
    var intro: Intro? = null
        private set
    var pendingIntroStart: Long? = null
        private set
    var introVisible = false
        private set
    var holdSpeed: Float? = null
        private set
    var uiVisible = false
        private set

    /** The screen has been left and has not come back. */
    private var away = false

    /** A panel or sheet lies over the video. */
    var screenCovered = false
        set(value) {
            field = value
            if (value) holdNextUp()
        }

    /** Only the picture is on screen, so notices are not seen. */
    var inPip = false

    /** Whether the video now being opened is to play once it is there. */
    private var startPlaying = true
    private var engineWanted = false

    /** "Play" was asked with the screen away and waits for the foreground service. */
    private var playOnService = false
    private var artworkAsked = false

    private var record: Record? = null
    @Volatile private var generation = 0
    private var barsScanDue = false

    /** How long the picture has been there, steadily, towards searching it for bars. */
    private var steadyMs = 0L
    private var steadyAt = 0L
    private var hasPlayed = false

    /** The screen was left before the search, in a folder where bars are to be removed. */
    private var barsInterrupted = false

    /** The zoom the user set by hand on this video; no earlier answer may replace it. */
    var handZoom: Pair<ZoomMode, Float>? = null
        private set

    /** Bars being left out of the picture now, by the user's choice. */
    var removedBars: Bars? = null
        private set
    private var lastSaveAt = 0L
    private var introAutoDone = false
    private var tempExternal = false
    private var tempEmbedded = false
    private var endHandled = false
    private var serviceRunning = false
    private var notificationHost: (() -> Unit)? = null
    private var lastAction: SleepNote? = null
    private val volume = VolumeLevel(systemVolume())

    /** What saving and late identification need to know about one opened video. */
    private class Opening(val video: VideoItem, val nameKey: String, val explicit: Boolean) {
        /** The user asked for this video; it did not follow by itself. */
        var byUser = false

        var byName = false
        var identified = false
        var openedAt = 0L
        var startedMs = 0L
        var userMoved = false

        /** The record playback started from. */
        var startKey = ""
        var gate = ResumeGate()

        /** A save held back until the identity is known. */
        var pending: Record? = null
    }

    private var opening: Opening? = null

    /** The folder whose choices apply, 0 when the video has none. */
    var memoryFolder = 0L
        private set
    var folderMemory = FolderMemory()
        private set

    /** Grows when the folder's choices have been read, so that the screen applies its zoom. */
    var folderSerial = 0
        private set
    private var folderPath: String? = null
    private var folderTracksDue = false
    private var audioChosen = false
    private var subtitlesChosen = false

    private val rewind = PauseRewind()
    private var wasRunning = false

    private val failedAudio = HashSet<String>()
    private var audioOff = false
    private var soundTold = false

    /** Codec of the sound that was given up on, while the picture plays on. */
    var silentAudio: String? = null
        private set
    private val lag = LagDetector()

    /** Null until the granted folders have been looked at. */
    private var folderAccess: Boolean? = null
    private var tracksSeen = false
    private var subtitleOffered = false

    private val shake = ShakeDetector()
    private var shakeListener: SensorEventListener? = null

    /** Progress from 0 to 1 while a clip is being written, null otherwise. */
    var clipProgress: Float? = null
        private set
    var clipResult: ClipResult? = null
        private set
    private var clipCancel: AtomicBoolean? = null

    private val ticker = Runnable {
        tick()
        scheduleTick()
    }

    init {
        engine.addListener(this)
        applyRepeat()
        engine.speed = settings.speed
        if (settings.nightSound) effects.setNightSound(true)
        graph.readOldRecords()
        // A player that has lived this long was not a crash at launch either.
        graph.main.postDelayed((context.applicationContext as App).launchGuard::survived, LaunchGuard.EARLY_MS)
        // Someone who updates the app and has watched videos in it knows the player already.
        // Queued ahead of opening the first video, so it is decided before the guide could show.
        if (!settings.guideSeen && graph.updatedInstall) {
            graph.io.execute { if (graph.store.all().any { it.playedAt > 0 }) settings.guideSeen = true }
        }
    }

    fun addListener(listener: PlaybackListener) {
        listeners += listener
    }

    fun removeListener(listener: PlaybackListener) {
        listeners -= listener
    }

    private fun changed() {
        // The ticker stands still while paused, and the skip button belongs to the position.
        if (!released && !engine.isPlaying) introVisible = loaded && introCovers(positionMs)
        listeners.toList().forEach { it.onPlaybackChanged() }
    }

    private fun emit(event: PlayerEvent) {
        listeners.toList().forEach { it.onPlayerEvent(event) }
    }

    // region opening

    /** [items] is the folder in the order the library showed it. */
    fun open(items: List<VideoItem>, index: Int, startAt: Long? = null, playWhenReady: Boolean = true) {
        if (items.isEmpty()) return
        val current = items[index.coerceIn(0, items.lastIndex)]
        val episodes = EpisodeOrder.series(items, current) { it.name }
        isSeries = episodes != null
        queue = if (episodes != null) {
            PlayQueue(episodes, episodes.indexOf(current))
        } else {
            PlayQueue(items, index)
        }
        openCurrent(startAt, playWhenReady)
    }

    /** Replaces a one-item queue with the whole folder once it is known. */
    fun adoptFolder(items: List<VideoItem>) {
        val current = items.firstOrNull { it.uri == queue?.current?.uri } ?: return
        val episodes = EpisodeOrder.series(items, current) { it.name }
        isSeries = episodes != null
        if (queue?.replace(episodes ?: items) == true) changed()
        adopted = current
        adoptPlace()
    }

    /** Videos handed over by another app learn their folder from the library. */
    private var adopted: VideoItem? = null

    private fun adoptPlace() {
        val known = adopted ?: return
        // Not before the video itself has been described: its own folder comes first.
        if (opening == null || known.uri != item?.uri || memoryFolder != 0L || known.folderId == 0L) return
        val mine = generation
        graph.io.execute {
            val memory = graph.store.folder(known.folderId)
            graph.main.post {
                if (mine != generation || released || memoryFolder != 0L) return@post
                useFolder(known.folderId, known.folderPath, memory)
                applyFolderTracks()
                applySpeed()
                findSubtitles()
                changed()
            }
        }
    }

    private fun useFolder(folder: Long, path: String?, memory: FolderMemory) {
        memoryFolder = folder
        folderMemory = memory
        // Set by hand before the folder was known: it outranks what the folder remembers.
        handZoom?.let { (mode, scale) -> rememberHandZoom(mode, scale) }
        if (folder != 0L) embeddedDelayMs = settings.embeddedDelay(folder)
        folderPath = path
        folderTracksDue = true
        folderSerial++
    }

    private fun openCurrent(startAt: Long? = null, playWhenReady: Boolean = true, byUser: Boolean = true) {
        val video = queue?.current ?: return
        saveProgress()
        val mine = ++generation
        seekSerial++
        opening = null
        resetItemState()
        note("open")
        startPlaying = playWhenReady
        playOnService = false
        item = video
        itemKey = ProgressKey.of(video.uri, video.name, video.sizeBytes)
        engine.stop()
        changed()
        graph.io.execute {
            val full = if (video.sizeBytes > 0 && video.name.isNotEmpty()) {
                video
            } else {
                val found = graph.videos.describe(video.uri, context.getString(R.string.video_fallback_name))
                video.copy(
                    name = video.name.ifEmpty { found.name },
                    sizeBytes = found.sizeBytes,
                    durationMs = if (video.durationMs > 0) video.durationMs else found.durationMs,
                    folderId = found.folderId,
                    folderPath = found.folderPath ?: video.folderPath,
                )
            }
            val key = ProgressKey.of(full.uri, full.name, full.sizeBytes)
            val match = graph.store.match(key, full.uri, full.sizeBytes)
            val stored = match?.record
            val identity = stored?.key ?: key
            val memory = if (full.folderId != 0L) graph.store.folder(full.folderId) else FolderMemory()
            val marks = graph.store.bookmarks(identity)
            val folderIntro = if (full.folderId != 0L) graph.store.intro(full.folderId) else null
            val subtitle = stored?.subtitleUri?.let { SubtitleFiles.load(context, it) }
            val next = Opening(full, key, explicit = startAt != null)
            next.byUser = byUser
            next.startKey = identity
            next.byName = match?.byName == true
            graph.main.post {
                if (mine == generation && !released) {
                    opening = next
                    start(full, identity, stored, marks, folderIntro, memory, subtitle, startAt)
                }
            }
            // Playback does not wait for this.
            identify(next, mine)
        }
    }

    private fun identify(of: Opening, mine: Int) {
        graph.fileWorker.execute {
            val content = graph.identifier.identify(of.video.uri)
            graph.main.post { resolve(of, mine, content) }
        }
    }

    private fun resolve(of: Opening, mine: Int, content: String?) {
        graph.io.execute {
            val video = of.video
            val resolution = graph.store.identify(of.nameKey, video.uri, video.sizeBytes, content)
            val marks = graph.store.bookmarks(resolution.key)
            // Read only for another record; the one playback started from has its file loaded.
            val subtitle = resolution.record?.takeIf { it.key != of.startKey }?.subtitleUri
                ?.let { SubtitleFiles.load(context, it) }
            graph.main.post { adopt(of, mine, resolution, marks, subtitle) }
        }
    }

    /** The identity is settled; if it is another record than assumed, playback follows it. */
    private fun adopt(of: Opening, mine: Int, found: Resolution, marks: List<Bookmark>, subtitle: SubtitleFile?) {
        of.identified = true
        val pending = of.pending
        of.pending = null
        if (mine != generation || released || opening !== of) {
            if (pending != null) writeLate(found.key, pending, of.userMoved)
            return
        }
        if (found.key == itemKey) {
            // A second record of the same file may just have been merged into this one.
            found.record?.let { merged ->
                record = record?.let { it.copy(watched = it.watched || merged.watched) } ?: merged
                furthestMs = maxOf(furthestMs, merged.furthestMs)
                if (marks != bookmarks) {
                    bookmarks = marks
                    changed()
                }
            }
            if (pending != null) saveProgress()
            return
        }
        lastAction?.takeIf { it.key == itemKey }?.let {
            lastAction = it.copy(key = found.key, stoppedKey = found.key)
        }
        itemKey = found.key
        val stored = found.record
        record = stored
        bookmarks = marks
        furthestMs = if (found.differentFile) stored?.furthestMs ?: 0 else maxOf(furthestMs, stored?.furthestMs ?: 0)
        if (found.differentFile && !subtitlesChosen) {
            // The subtitles remembered for the other file do not belong to this one.
            external = null
            externalFile = null
            externalOn = false
        }
        if (!of.explicit) applyLate(of, stored, found.differentFile)
        // The record's own file and shift outrank one found by name a moment ago.
        if (subtitle != null && !subtitlesChosen) useSubtitle(subtitle, stored?.subtitleShiftMs ?: 0)
        takeSleepNote(found.key, stored)
        if (pending != null) saveProgress()
        changed()
    }

    private fun applyLate(of: Opening, stored: Record?, differentFile: Boolean) {
        val duration = stored?.durationMs?.takeIf { it > 0 } ?: durationMs
        val resume = ResumeRules.resumePosition(stored?.positionMs ?: 0, duration)
        val position = if (loaded) positionMs else of.startedMs
        when (val late = SaveRules.late(of.startedMs, position, resume, of.userMoved, differentFile)) {
            SaveRules.Late.Keep -> Unit
            is SaveRules.Late.Offer -> emit(PlayerEvent.UndoOffer(late.toMs))
            is SaveRules.Late.Seek -> {
                of.startedMs = late.toMs
                of.gate = ResumeGate(late.toMs)
                seekSerial++
                engine.seekTo(late.toMs, exact = true)
                lastAction?.takeIf { it.uri == of.video.uri }?.let { lastAction = it.copy(positionMs = late.toMs) }
                if (late.toMs > 0) announceResume(late.toMs, stored) else emit(PlayerEvent.ResumeWithdrawn)
            }
        }
    }

    private fun announceResume(resume: Long, stored: Record?) {
        emit(PlayerEvent.Resumed(resume))
        if (stored != null && settings.isEnabled(Feature.RECAP) && sleepOffer == null &&
            Recap.shouldOffer(stored.playedAt, clock.wallMs(), resume)
        ) {
            emit(PlayerEvent.RecapOffer(Recap.times(resume).toList()))
        }
    }

    /** A held-back save of a video that has been left meanwhile. */
    private fun writeLate(key: String, pending: Record, userMoved: Boolean) {
        graph.io.execute {
            val old = graph.store.row(key)
            val oldResume = ResumeRules.resumePosition(old?.positionMs ?: 0, old?.durationMs ?: 0)
            graph.store.save(
                pending.copy(
                    key = key,
                    positionMs = SaveRules.merged(old?.positionMs ?: 0, oldResume, pending.positionMs, userMoved),
                    furthestMs = maxOf(pending.furthestMs, old?.furthestMs ?: 0),
                    watched = pending.watched || old?.watched == true,
                    subtitleUri = pending.subtitleUri ?: old?.subtitleUri,
                    subtitleShiftMs = if (pending.subtitleUri != null) pending.subtitleShiftMs else old?.subtitleShiftMs ?: 0,
                ),
            )
        }
    }

    private fun resetItemState() {
        loaded = false
        error = null
        clearCues()
        embeddedDelayMs = 0
        removedBars = null
        barsScanDue = true
        steadyMs = 0
        steadyAt = 0
        hasPlayed = false
        barsInterrupted = false
        handZoom = null
        frameNoted = false
        bookmarks = emptyList()
        forgetDeletedBookmark()
        record = null
        furthestMs = 0
        ab.clear()
        endReplay(restoreSubtitles = false)
        external = null
        externalFile = null
        externalOn = false
        dropNextUp()
        scrubStartedAt = null
        engine.setScrubbing(false)
        clipResult = null
        session.artwork = null
        artworkAsked = false
        sleepOffer = null
        intro = null
        pendingIntroStart = null
        introVisible = false
        introAutoDone = false
        endHandled = false
        memoryFolder = 0
        folderMemory = FolderMemory()
        folderPath = null
        folderTracksDue = false
        audioChosen = false
        subtitlesChosen = false
        rewind.reset()
        wasRunning = false
        failedAudio.clear()
        audioOff = false
        soundTold = false
        silentAudio = null
        lag.reset()
        folderAccess = null
        tracksSeen = false
        subtitleOffered = false
    }

    private fun start(
        video: VideoItem,
        identity: String,
        stored: Record?,
        marks: List<Bookmark>,
        folderIntro: Intro?,
        memory: FolderMemory,
        subtitle: SubtitleFile?,
        startAt: Long?,
    ) {
        item = video
        itemKey = identity
        record = stored
        bookmarks = marks
        intro = folderIntro
        furthestMs = stored?.furthestMs ?: 0
        val duration = stored?.durationMs?.takeIf { it > 0 } ?: video.durationMs
        val resume = startAt ?: ResumeRules.resumePosition(stored?.positionMs ?: 0, duration)
        opening?.let {
            it.startedMs = resume
            it.gate = ResumeGate(resume)
            it.openedAt = clock.uptimeMs()
        }
        useFolder(video.folderId, video.folderPath, memory)
        lag.settle(clock.uptimeMs())
        // With the screen gone, sound starts only once the foreground service holds it.
        val wanted = startPlaying
        val now = wanted && (!away || notificationHost != null)
        wasRunning = now
        engine.open(video.uri, resume, now)
        if (sleep.isOn && opening?.byUser == true) {
            lastAction = SleepNote(video.uri, identity, video.title, resume, identity)
        }
        applySpeed()
        if (subtitle != null) {
            useSubtitle(subtitle, stored?.subtitleShiftMs ?: 0)
        } else if (stored?.subtitleUri != null) {
            emit(PlayerEvent.Message(R.string.subtitle_lost))
        }
        takeSleepNote(identity, stored)
        session.updateMetadata()
        changed()
        if (startAt == null && resume > 0) announceResume(resume, stored)
        findSubtitles()
        adoptPlace()
        if (wanted && !now) play()
    }

    private fun takeSleepNote(identity: String, stored: Record?) {
        val note = settings.sleepNote ?: return
        if (!settings.isEnabled(Feature.SLEEP_GUARD)) return
        if (note.key != identity && note.stoppedKey != identity) return
        settings.sleepNote = null
        val sameVideo = note.key == identity
        if (!sameVideo || SleepGuard.shouldOffer(note.positionMs, stored?.positionMs ?: 0)) sleepOffer = note
    }

    // endregion

    // region engine callbacks

    override fun onStateChanged() {
        if (released) return
        noteState()
        if (engine.isReady && !loaded) {
            loaded = true
            lastSaveAt = clock.uptimeMs()
            opening?.gate?.observe(positionMs)
        }
        val wantedBefore = engineWanted
        engineWanted = engine.playWhenReady
        // Unplugged headphones or another app while the file is still being read.
        if (opening == null && wantedBefore && !engine.playWhenReady && engine.stoppedByOutside) startPlaying = false
        if (!engine.playWhenReady || engine.isSuppressed) holdNextUp()
        watchPauses()
        if (engine.isEnded) {
            // A finger dragging past the end has not finished the video: nothing that follows the
            // end may start under it.
            if (!endHandled && scrubStartedAt == null) {
                endHandled = true
                onEnded()
            }
        } else {
            endHandled = false
        }
        if (!engine.playWhenReady) saveProgress()
        dropStaleBoost()
        session.updateState()
        syncService()
        loadArtwork()
        watchForBars()
        scheduleTick()
        changed()
    }

    override fun onVideoSizeChanged() = changed()

    override fun onTracksChanged() {
        if (externalOn) engine.selectTrack(TrackKind.TEXT, null)
        applyFolderTracks()
        keepSound()
        if (engine.tracks().isNotEmpty()) tracksSeen = true
        offerSubtitleAccess()
        val audioCodec = engine.unsupportedAudio
        if (engine.unsupportedVideo != null && audioCodec != null) {
            error = EngineError(ErrorKind.VIDEO_DECODER, engine.unsupportedVideo.orEmpty())
        }
        changed()
    }

    override fun onCues(cues: List<EngineCue>) {
        embeddedCues = cues
        delayedCues.push(positionMs, cues, embeddedDelayMs + CUE_HISTORY_MS)
        changed()
    }

    override fun onPositionJump() = delayedCues.clear()

    private val skipUpdates = Throttle(SKIP_UPDATE_GAP_MS)
    private val publishSkippedPosition = Runnable { session.updateState() }

    /** The lock screen counts on from the last state it was given, so it has to hear of skips. */
    override fun onSilenceSkipped() {
        val wait = skipUpdates.request(SystemClock.elapsedRealtime()) ?: return
        graph.main.postDelayed(publishSkippedPosition, wait)
    }

    override fun onFramesDropped(count: Int, elapsedMs: Long) {
        if (!loaded || scrubStartedAt != null) return
        if (lag.add(clock.uptimeMs(), count, engine.speed)) emit(PlayerEvent.Message(R.string.cannot_keep_up))
    }

    override fun onDecoder(video: Boolean, name: String) {
        if (video) graph.journal.videoDecoder = name else graph.journal.audioDecoder = name
        note((if (video) "video decoder " else "audio decoder ") + FailureReport.word(name))
    }

    override fun onFirstFrame() {
        if (!frameNoted) {
            frameNoted = true
            note("first frame")
        }
        lastFrameAt = clock.uptimeMs()
        session.updateMetadata()
    }

    override fun onError(error: EngineError) {
        noteError(error)
        if (recoverSound(error)) return
        this.error = error
        dropNextUp()
        endReplay()
        session.updateState()
        syncService()
        changed()
    }

    // region black bars

    /** The search waits until the video has played, steadily and on screen, for a while. */
    private fun watchForBars() {
        if (!barsScanDue) return
        val now = clock.uptimeMs()
        val last = steadyAt
        val steady = loaded && opening != null && error == null && uiVisible && !inPip &&
            !engine.isBuffering && scrubStartedAt == null &&
            // Coming back finds the video paused: an answer already given is still carried out.
            (engine.isPlaying || barsInterrupted && engine.isReady)
        if (!steady) {
            steadyMs = 0
            steadyAt = 0
            return
        }
        if (engine.isPlaying) hasPlayed = true
        steadyAt = now
        if (last != 0L) steadyMs += now - last
        if (steadyMs < BAR_SCAN_DELAY_MS) {
            graph.main.removeCallbacks(barsTick)
            graph.main.postDelayed(barsTick, TICK_MS)
            return
        }
        barsScanDue = false
        scanForBars(generation)
    }

    private val barsTick = Runnable { if (!released) watchForBars() }

    /** Not on weak phones, where a second decoder beside the video is too much to ask. */
    private fun scanForBars(mine: Int) {
        val video = item ?: return
        if (engine.unsupportedVideo != null) return
        if (context.getSystemService(ActivityManager::class.java)?.isLowRamDevice == true) return
        val choice = if (memoryFolder != 0L) settings.barsChoice(memoryFolder) else null
        if (choice == false || choice == null && settings.barsOffered(itemKey)) return
        if (handZoom != null || choice == true && folderMemory.zoom.let { it != null && it != ZoomMode.FIT }) return
        val aspect = engine.videoAspect
        val duration = durationMs
        if (aspect <= 0f || duration < BAR_SCAN_MIN_MS) return
        // A second decoder for very large video could take the playing one's resources. Files from
        // other apps are not described by the library, so the player's own picture says their size.
        val side = maxOf(maxOf(video.width, video.height), maxOf(engine.videoWidth, engine.videoHeight))
        if (side <= 0 || side > BAR_SCAN_MAX_SIDE) return
        val key = itemKey
        val known = settings.barsScan(key)
        if (known != null) {
            val parts = known.split(' ').mapNotNull { it.toFloatOrNull() }
            if (parts.size == 2) useBars(Bars(parts[0], parts[1]))
            return
        }
        settings.setBarsScan(key, "")
        val cancelled = { mine != generation || released }
        val failing = { error != null }
        BarScan(graph.grabbers, graph.frameWorker, video.uri, duration, aspect > 1f, cancelled, failing, clock::uptimeMs) { found ->
            val left = cancelled()
            graph.main.post {
                when {
                    found != null -> {
                        settings.setBarsScan(key, "${found.top} ${found.side}")
                        if (!cancelled()) useBars(found)
                    }
                    // Left before it was through: the next time it may run.
                    left -> settings.setBarsScan(key, null)
                }
            }
        }.start()
    }

    private fun useBars(bars: Bars) {
        // A zoom set by hand while the search ran is the newer wish.
        if (handZoom != null) return
        // A choice made earlier for this folder applies only to bars seen in this very file.
        when (if (memoryFolder != 0L) settings.barsChoice(memoryFolder) else null) {
            true -> {
                removedBars = bars
                changed()
                emit(PlayerEvent.BarsRemoved(bars))
            }
            null -> if (!settings.barsOffered(itemKey)) emit(PlayerEvent.BarsOffer(bars))
            false -> Unit
        }
    }

    /** The user's answer to the offer, remembered for the folder. */
    fun answerBars(bars: Bars, remove: Boolean) {
        if (memoryFolder != 0L) settings.setBarsChoice(memoryFolder, remove)
        if (remove) {
            removedBars = bars
            // This answer is newer than any zoom set by hand before it.
            handZoom = null
            remember { if (it.zoom == null) it else it.copy(zoom = ZoomMode.FIT, zoomScale = 1f) }
        }
        changed()
    }

    /** It has been on screen: it is not made again for this video. */
    fun barsOfferShown() = settings.rememberBarsOffered(itemKey)

    // endregion

    // region journal

    private var notedState = ""

    private fun note(text: String) = graph.journal.add(clock.uptimeMs(), text)

    private fun noteState() {
        val state = when {
            engine.isEnded -> "ended"
            engine.isBuffering -> "buffering"
            engine.isReady -> "ready"
            else -> "idle"
        } + if (engine.playWhenReady) " play" else " pause"
        if (state == notedState) return
        notedState = state
        note(state)
    }

    /** Kept on disk too: an error is often followed by closing the app. */
    private fun noteError(error: EngineError) {
        val line = listOf("error", error.kind.name, FailureReport.word(error.codec), FailureReport.word(error.detail))
            .filter { it.isNotEmpty() }.joinToString(" ")
        note(line)
        val at = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.ROOT)
            .format(java.util.Date(clock.wallMs()))
        graph.io.execute { graph.reports.rememberError("$at  $line") }
    }

    // endregion

    private fun onEnded() {
        if (engine.hasNoMedia) {
            error = EngineError(ErrorKind.DAMAGED)
            return
        }
        val loopStart = ab.startMs
        // "Until the end of the video" outranks every kind of repeating.
        if (ab.isActive && loopStart != null && !sleep.atEndOfVideo) {
            engine.seekTo(loopStart, exact = true)
            return
        }
        saveProgress()
        endReplay()
        when {
            sleep.atEndOfVideo -> sleepExpired()
            settings.endAction == EndAction.NEXT && queue?.hasNext == true -> {
                nextUpOffered = true
                if (isSeries && autoplay.mayContinue && mayCountDown) nextUpDeadline = clock.uptimeMs() + NEXT_UP_MS
            }
        }
    }

    // endregion

    // region transport

    val positionMs: Long get() = engine.positionMs

    val durationMs: Long get() = engine.durationMs.takeIf { it > 0 } ?: item?.durationMs ?: 0

    /** What the play button should show. */
    val isPlayRequested: Boolean get() = engine.playWhenReady && !engine.isEnded && error == null

    fun play() {
        startPlaying = true
        if (!maySoundNow()) return
        if (engine.isEnded) {
            rewind.reset()
            engine.seekTo(0, exact = true)
        }
        dropNextUp()
        engine.playWhenReady = true
    }

    fun pause() {
        startPlaying = false
        playOnService = false
        holdNextUp()
        engine.playWhenReady = false
    }

    /** Media buttons must not reach a player that is out of sight and not allowed to sound there. */
    val ignoresMediaButtons: Boolean get() = away && !settings.background

    /**
     * With the screen away, sound needs the background setting and a running service. When the
     * service still has to be started, "play" happens once it is up.
     */
    private fun maySoundNow(): Boolean {
        if (!away) return true
        if (!settings.background) return false
        if (notificationHost != null) return true
        playOnService = wantsService && startService()
        return false
    }

    fun togglePlay() {
        if (isPlayRequested) pause() else play()
    }

    /** A jump made on purpose: offers the way back when it was a long one. */
    fun seekTo(positionMs: Long, offerUndo: Boolean = true) {
        val from = this.positionMs
        val target = clampPosition(positionMs, durationMs)
        seekSerial++
        onUserSeek()
        engine.seekTo(target, exact = true)
        userActed()
        session.updateState()
        // The system may kill us at any moment, so a deliberate jump is saved at once.
        saveProgress()
        changed()
        if (offerUndo) offerUndo(from, target)
    }

    fun offerUndo(fromMs: Long, toMs: Long) {
        if (UndoSeek.shouldOffer(fromMs, toMs)) emit(PlayerEvent.UndoOffer(fromMs))
    }

    fun seekBy(deltaMs: Long) = seekTo(positionMs + deltaMs, offerUndo = false)

    private fun onUserSeek() {
        userChosePlace()
        dropNextUp()
        endReplay()
    }

    private fun dropNextUp() {
        nextUpDeadline = null
        nextUpOffered = false
    }

    /** The card stays, but the next video now waits to be asked for. */
    private fun holdNextUp() {
        if (nextUpDeadline == null) return
        nextUpDeadline = null
        changed()
    }

    private val mayCountDown: Boolean
        get() = engine.playWhenReady && !engine.isSuppressed && !screenCovered && (!away || settings.background)

    fun scrubStart() {
        seekSerial++
        onUserSeek()
        scrubStartedAt = clock.uptimeMs()
        engine.setScrubbing(true)
    }

    /** False when the video itself does not follow the finger, so a thumbnail has to. */
    val liveScrubWorks: Boolean
        get() {
            val since = scrubStartedAt ?: return true
            if (engine.unsupportedVideo != null) return false
            return lastFrameAt > since || clock.uptimeMs() - since < LIVE_FRAME_GRACE_MS
        }

    fun scrubTo(positionMs: Long) {
        if (scrubStartedAt == null) return
        engine.seekTo(clampPosition(positionMs, durationMs), exact = false)
    }

    fun scrubEnd(fromMs: Long, toMs: Long) {
        // A drag that began on another video has nothing to say about this one.
        if (scrubStartedAt == null) return
        val target = clampPosition(toMs, durationMs)
        // Still a drag until the last exact seek is asked for: switching the mode off may report the
        // end that the finger has just left.
        engine.setScrubbing(false)
        engine.seekTo(target, exact = true)
        scrubStartedAt = null
        userActed()
        session.updateState()
        saveProgress()
        offerUndo(fromMs, target)
    }

    fun next() {
        if (queue?.moveNext() == null) return
        openCurrent()
    }

    /** The series going on by itself. */
    private fun advance() {
        if (queue?.moveNext() == null) return
        openCurrent(byUser = false)
    }

    fun previous() {
        val q = queue ?: return
        if (q.previousRestarts(positionMs)) {
            seekTo(0, offerUndo = false)
        } else if (q.movePrevious() != null) {
            openCurrent()
        }
    }

    val hasNext: Boolean get() = queue?.hasNext == true
    val hasPrevious: Boolean get() = queue?.hasPrevious == true

    /** Seconds left on the "next video" card, null when there is none. */
    val nextUpSeconds: Int?
        get() = nextUpDeadline?.let { ((it - clock.uptimeMs() + 999) / 1000).toInt().coerceAtLeast(0) }

    fun cancelNextUp() {
        dropNextUp()
        changed()
    }

    fun frameStep(direction: Int) {
        pause()
        seekTo(positionMs + direction * FrameStep.durationMs(engine.frameRate), offerUndo = false)
    }

    fun retry() {
        val at = if (loaded) positionMs else null
        openCurrent(at)
    }

    // endregion

    // region speed

    /** A folder that has its own speed keeps it; elsewhere the last general choice applies. */
    val baseSpeed: Float get() = folderMemory.speed?.let(Speed::snap) ?: settings.speed

    fun setSpeed(speed: Float) {
        endReplay()
        // Lectures watched fast must not make films fast.
        if (memoryFolder != 0L) remember { it.copy(speed = Speed.snap(speed)) } else settings.speed = Speed.snap(speed)
        applySpeed()
        session.updateState()
        changed()
    }

    /** Temporary speed while a finger is held down; null restores the previous one. */
    fun setHoldSpeed(speed: Float?) {
        val ended = speed == null && holdSpeed != null
        holdSpeed = speed
        applySpeed()
        if (ended) userActed()
    }

    private fun applySpeed() {
        val normal = baseSpeed
        engine.speed = holdSpeed ?: if (replay.active != null) minOf(Replay.SPEED, normal) else normal
    }

    // endregion

    // region subtitles

    val embeddedTextSelected: Boolean
        get() = engine.tracks().any { it.kind == TrackKind.TEXT && it.selected }

    val subtitlesVisible: Boolean get() = externalOn || embeddedTextSelected

    fun tracks(kind: TrackKind): List<EngineTrack> = engine.tracks().filter { it.kind == kind }

    fun externalText(): String = if (externalOn) external?.textAt(positionMs).orEmpty() else ""

    fun selectAudio(id: String?) {
        audioChosen = true
        // Picking a track by hand gives it another chance.
        silentAudio = null
        audioOff = false
        failedAudio.remove(id)
        tracks(TrackKind.AUDIO).firstOrNull { it.id == id }?.let { track ->
            remember { it.copy(audioLanguage = track.language, audioLabel = track.label) }
        }
        engine.selectTrack(TrackKind.AUDIO, id)
        changed()
    }

    fun selectEmbeddedSubtitle(id: String?) {
        subtitlesChosen = true
        val track = tracks(TrackKind.TEXT).firstOrNull { it.id == id }
        remember {
            if (id == null) {
                it.copy(subtitlesOn = false)
            } else {
                it.copy(subtitlesOn = true, subtitleLanguage = track?.language, subtitleLabel = track?.label)
            }
        }
        tempExternal = false
        tempEmbedded = false
        externalOn = false
        clearCues()
        engine.selectTrack(TrackKind.TEXT, id)
        changed()
    }

    fun showExternalSubtitle() {
        if (external == null) return
        subtitlesChosen = true
        remember { it.copy(subtitlesOn = true, subtitleLanguage = null, subtitleLabel = null) }
        tempExternal = false
        tempEmbedded = false
        externalOn = true
        clearCues()
        engine.selectTrack(TrackKind.TEXT, null)
        changed()
    }

    /** Reads a picked file and remembers it for this video. */
    fun loadSubtitle(uri: String) {
        val mine = generation
        graph.io.execute {
            val file = SubtitleFiles.load(context, uri)
            graph.main.post {
                if (mine != generation || released) return@post
                if (file == null) {
                    emit(PlayerEvent.Message(R.string.subtitle_failed))
                } else {
                    subtitlesChosen = true
                    remember { it.copy(subtitlesOn = true, subtitleLanguage = null, subtitleLabel = null) }
                    useSubtitle(file, 0)
                    saveProgress()
                    changed()
                }
            }
        }
    }

    private fun useSubtitle(file: SubtitleFile, shiftMs: Long) {
        externalFile = file
        val shift = if (shiftMs != 0L) shiftMs else folderMemory.shiftMs ?: 0
        external = SubtitleTrack(file.cues).also { it.shiftMs = shift }
        // A file is kept at hand but stays hidden where subtitles are switched off.
        externalOn = subtitlesChosen || folderMemory.subtitlesOn != false && rememberedSubtitle() == null
        if (externalOn) {
            clearCues()
            engine.selectTrack(TrackKind.TEXT, null)
        }
    }

    /** The embedded cues to show now. */
    fun shownCues(): List<EngineCue> =
        if (embeddedDelayMs == 0L) embeddedCues else delayedCues.at(positionMs, embeddedDelayMs).orEmpty()

    fun delayEmbedded(deltaMs: Long) {
        embeddedDelayMs = (embeddedDelayMs + deltaMs).coerceIn(0, CueDelay.MAX_DELAY_MS)
        if (memoryFolder != 0L) settings.setEmbeddedDelay(memoryFolder, embeddedDelayMs)
        changed()
    }

    private fun clearCues() {
        embeddedCues = emptyList()
        delayedCues.clear()
    }

    fun shiftSubtitles(deltaMs: Long) {
        val track = external ?: return
        track.shiftMs += deltaMs
        remember { it.copy(shiftMs = track.shiftMs) }
        saveProgress()
        changed()
    }

    // endregion

    // region "what did they say"

    val isReplaying: Boolean get() = replay.active != null

    fun replayLastLine() {
        if (!loaded || error != null) return
        val plan = replay.trigger(positionMs, external?.cues, external?.shiftMs ?: 0)
        showSubtitlesForReplay()
        seekSerial++
        userChosePlace()
        dropNextUp()
        engine.seekTo(plan.fromMs, exact = true)
        userActed()
        engine.playWhenReady = true
        applySpeed()
        session.updateState()
        changed()
    }

    private fun showSubtitlesForReplay() {
        if (subtitlesVisible) return
        if (external != null) {
            tempExternal = true
            externalOn = true
            return
        }
        val text = tracks(TrackKind.TEXT).filter { it.supported }
        val best = text.firstOrNull { it.language?.startsWith(Locale.getDefault().language) == true } ?: text.firstOrNull() ?: return
        tempEmbedded = true
        engine.selectTrack(TrackKind.TEXT, best.id)
    }

    private fun endReplay(restoreSubtitles: Boolean = true) {
        val wasActive = replay.active != null
        replay.clear()
        if (restoreSubtitles && tempExternal) externalOn = false
        if (restoreSubtitles && tempEmbedded) {
            engine.selectTrack(TrackKind.TEXT, null)
            clearCues()
        }
        tempExternal = false
        tempEmbedded = false
        if (wasActive) applySpeed()
    }

    // endregion

    // region pauses

    private fun watchPauses() {
        if (!loaded) return
        val running = engine.playWhenReady && !engine.isSuppressed
        if (running == wasRunning) {
            // A call may arrive while already paused.
            if (!running && engine.stoppedByOutside) rewind.paused(positionMs, clock.uptimeMs(), byOutside = true)
            return
        }
        wasRunning = running
        if (engine.isEnded) return
        if (!running) {
            rewind.paused(positionMs, clock.uptimeMs(), engine.stoppedByOutside)
        } else {
            val target = rewind.resumed(positionMs, clock.uptimeMs()) ?: return
            seekSerial++
            lag.settle(clock.uptimeMs())
            engine.seekTo(target, exact = true)
        }
    }

    private fun userChosePlace() {
        opening?.let {
            it.userMoved = true
            it.gate.userMoved()
        }
        rewind.reset()
        // A place chosen during a pause is where to go on from.
        if (!engine.playWhenReady) wasRunning = false
        lag.settle(clock.uptimeMs())
    }

    // endregion

    // region folder memory

    private fun remember(change: (FolderMemory) -> FolderMemory) {
        val folder = memoryFolder
        if (folder == 0L) return
        val updated = change(folderMemory)
        if (updated == folderMemory) return
        folderMemory = updated
        graph.io.execute { graph.store.saveFolder(folder, updated) }
    }

    fun rememberZoom(mode: ZoomMode, scale: Float) {
        // Two fingers that did not move leave the bars removed, as they were.
        if (mode == ZoomMode.CROP) return
        // Two fingers that leave the normal picture at its normal scale have chosen nothing.
        val before = handZoom?.first ?: folderMemory.zoom ?: ZoomMode.FIT
        if (mode == ZoomMode.FIT && before == ZoomMode.FIT && removedBars == null) return
        // A zoom set by hand takes the place of removing the bars. Pinching removed bars back into
        // view is an answer for the folder too.
        if (mode == ZoomMode.FIT && removedBars != null && memoryFolder != 0L) {
            settings.setBarsChoice(memoryFolder, false)
        }
        removedBars = null
        handZoom = mode to scale
        rememberHandZoom(mode, scale)
    }

    private fun rememberHandZoom(mode: ZoomMode, scale: Float) {
        // Only another scale takes back the folder's answer: a pinch that ends at the normal one is
        // as likely an accident, and says nothing about the other videos there.
        if (mode != ZoomMode.FIT && memoryFolder != 0L && settings.barsChoice(memoryFolder) == true) {
            settings.setBarsChoice(memoryFolder, false)
        }
        remember { it.copy(zoom = mode, zoomScale = scale) }
    }

    /** The embedded track chosen in this folder, when this file has it too. */
    private fun rememberedSubtitle(): String? {
        if (folderMemory.subtitlesOn != true) return null
        val candidates = tracks(TrackKind.TEXT).map { TrackMatch.Candidate(it.id, it.language, it.label, it.supported) }
        return TrackMatch.best(candidates, folderMemory.subtitleLanguage, folderMemory.subtitleLabel)
    }

    /** Once the tracks are known, those chosen for this folder are selected. */
    private fun applyFolderTracks() {
        if (!folderTracksDue || engine.tracks().isEmpty()) return
        folderTracksDue = false
        val memory = folderMemory
        fun candidates(kind: TrackKind) =
            tracks(kind).map { TrackMatch.Candidate(it.id, it.language, it.label, it.supported) }
        if (!audioChosen) {
            TrackMatch.best(candidates(TrackKind.AUDIO), memory.audioLanguage, memory.audioLabel)?.let { id ->
                if (tracks(TrackKind.AUDIO).none { it.id == id && it.selected }) engine.selectTrack(TrackKind.AUDIO, id)
            }
        }
        if (subtitlesChosen) return
        when (memory.subtitlesOn) {
            false -> {
                externalOn = false
                clearCues()
                engine.selectTrack(TrackKind.TEXT, null)
            }
            true -> {
                val remembered = rememberedSubtitle()
                if (external != null && remembered == null) {
                    externalOn = true
                    engine.selectTrack(TrackKind.TEXT, null)
                } else {
                    externalOn = false
                    val id = remembered ?: tracks(TrackKind.TEXT).firstOrNull { it.supported }?.id
                    if (id != null) engine.selectTrack(TrackKind.TEXT, id)
                }
            }
            null -> Unit
        }
    }

    // endregion

    // region sound

    private fun soundTracks() = tracks(TrackKind.AUDIO).map {
        SoundRules.Track(it.id, it.supported, it.selected, it.isDefault, it.language, codecName(it.mime).ifEmpty { "?" })
    }

    /** Switches away from a track this phone cannot play, and says so. */
    private fun keepSound() {
        if (audioOff) return
        when (val decision = SoundRules.decide(soundTracks(), failedAudio)) {
            SoundRules.Decision.Fine -> Unit
            is SoundRules.Decision.Switch -> {
                engine.selectTrack(TrackKind.AUDIO, decision.id)
                tellSwitched(decision.codec)
            }
            is SoundRules.Decision.Substituted -> if (!audioChosen) tellSwitched(decision.codec)
            // Nothing is playable: the warning about the file stays on screen.
            is SoundRules.Decision.Silent -> Unit
        }
    }

    private fun tellSwitched(codec: String) {
        if (soundTold) return
        soundTold = true
        emit(PlayerEvent.Message(R.string.audio_switched, codec))
    }

    /** A track the phone claimed to play has failed: try another one, at last none. */
    private fun recoverSound(error: EngineError): Boolean {
        val decoder = error.kind == ErrorKind.AUDIO_DECODER
        if (!decoder && error.kind != ErrorKind.AUDIO_OUTPUT) return false
        if (audioOff) return false
        val tracks = soundTracks()
        val selected = tracks.firstOrNull { it.selected } ?: return false
        failedAudio += selected.id
        val codec = error.codec.ifEmpty { selected.codec }
        val next = SoundRules.decide(tracks.map { it.copy(selected = false) }, failedAudio)
        if (next is SoundRules.Decision.Switch) {
            engine.selectTrack(TrackKind.AUDIO, next.id)
            soundTold = true
            emit(PlayerEvent.Message(R.string.audio_switched, codec))
        } else if (decoder) {
            audioOff = true
            silentAudio = codec
            engine.disableAudio()
        } else {
            return false
        }
        engine.recover()
        changed()
        return true
    }

    // endregion

    // region subtitles found by themselves

    /** Looks in a granted folder for a file named like the video; [announce] reports a miss. */
    private fun findSubtitles(announce: Boolean = false) {
        val video = item ?: return
        if (!settings.findSubtitles || externalFile != null) return
        val path = folderPath
        val chosen = folderMemory.tree
        val mine = generation
        graph.fileWorker.execute {
            val folders = graph.subtitleFolders
            val tree = folders.access(chosen, path)
            val file = tree?.let {
                val files = folders.list(it, path)
                val best = SubtitleMatch.pick(video.name, files.map { f -> f.name to f.inSubtitleFolder }, Locale.getDefault().language)
                best?.let { index -> SubtitleFiles.load(context, files[index].uri) }
            }
            graph.main.post {
                if (mine != generation || released) return@post
                folderAccess = tree != null
                if (file != null && externalFile == null) {
                    useSubtitle(file, 0)
                    saveProgress()
                    changed()
                } else if (file == null && announce) {
                    emit(PlayerEvent.Message(R.string.subtitles_none_found))
                }
                offerSubtitleAccess()
            }
        }
    }

    /** At most once per folder, and only for something long enough to need subtitles. */
    private fun offerSubtitleAccess() {
        val path = folderPath ?: return
        if (subtitleOffered || !tracksSeen || folderAccess != false || memoryFolder == 0L) return
        if (!settings.findSubtitles || folderMemory.offered || externalFile != null) return
        if (tracks(TrackKind.TEXT).isNotEmpty() || durationMs < SUBTITLE_OFFER_MIN_MS) return
        subtitleOffered = true
        emit(PlayerEvent.SubtitleOffer(FolderPaths.isRefused(path, Build.VERSION.SDK_INT)))
    }

    /** The offer has been on screen: it is not made again for this folder. */
    fun subtitleOfferShown() = remember { it.copy(offered = true) }

    val videoFolderPath: String? get() = folderPath

    /** [folder] is the video folder the question was asked about. */
    fun subtitleFolderGranted(tree: String, folder: Long = memoryFolder) {
        graph.subtitleFolders.persist(tree)
        if (folder != memoryFolder) return
        remember { it.copy(tree = tree) }
        findSubtitles(announce = true)
    }

    // endregion

    // region repeat, bookmarks, intro

    var endAction: EndAction
        get() = settings.endAction
        set(value) {
            settings.endAction = value
            applyRepeat()
            if (value != EndAction.NEXT) dropNextUp()
            changed()
        }

    fun setAbStart() {
        ab.setStart(positionMs)
        changed()
    }

    fun setAbEnd(): Boolean = ab.setEnd(positionMs).also { changed() }

    fun clearAb() {
        ab.clear()
        changed()
    }

    fun addBookmark() {
        val position = positionMs
        val key = itemKey
        val mine = generation
        graph.io.execute {
            graph.store.addBookmark(key, position)
            reloadBookmarks(key, mine)
        }
    }

    /** The bookmark removed last, while it can still be brought back. */
    var deletedBookmark: Bookmark? = null
        private set
    private val forget = Runnable {
        deletedBookmark = null
        changed()
    }

    private fun forgetDeletedBookmark() {
        graph.main.removeCallbacks(forget)
        deletedBookmark = null
    }

    fun deleteBookmark(id: Long) {
        val key = itemKey
        val mine = generation
        forgetDeletedBookmark()
        deletedBookmark = bookmarks.firstOrNull { it.id == id }
        graph.main.postDelayed(forget, BOOKMARK_UNDO_MS)
        graph.io.execute {
            graph.store.deleteBookmark(id)
            reloadBookmarks(key, mine)
        }
    }

    fun restoreBookmark() {
        val mark = deletedBookmark ?: return
        val key = itemKey
        val mine = generation
        forgetDeletedBookmark()
        graph.io.execute {
            graph.store.addBookmark(key, mark.positionMs)
            reloadBookmarks(key, mine)
        }
    }

    private fun reloadBookmarks(key: String, mine: Int) {
        val marks = graph.store.bookmarks(key)
        graph.main.post {
            if (mine == generation) {
                bookmarks = marks
                changed()
            }
        }
    }

    /** Intros are remembered per folder, so the video must come from one. */
    val canMarkIntro: Boolean get() = (item?.folderId ?: 0) != 0L

    /** Returns true when an intro is now complete and saved. */
    fun markIntroStart(): Boolean {
        val position = positionMs
        val current = intro
        pendingIntroStart = position
        if (current != null && Intro.isValid(position, current.endMs)) {
            saveIntro(Intro(position, current.endMs, itemKey))
            return true
        }
        changed()
        return false
    }

    fun markIntroEnd(): Boolean {
        val start = pendingIntroStart ?: intro?.startMs ?: return false
        val end = positionMs
        if (!Intro.isValid(start, end)) return false
        saveIntro(Intro(start, end, itemKey))
        return true
    }

    fun deleteIntro() = saveIntro(null)

    private fun saveIntro(value: Intro?) {
        val folder = item?.folderId ?: return
        if (folder == 0L) return
        intro = value
        pendingIntroStart = null
        introVisible = false
        graph.io.execute { graph.store.saveIntro(folder, value) }
        changed()
    }

    fun skipIntro() {
        val end = intro?.endMs ?: return
        introVisible = false
        seekTo(end, offerUndo = false)
    }

    private fun introCovers(position: Long): Boolean =
        intro?.let { it.appliesTo(itemKey, durationMs) && it.covers(position) } == true

    private fun updateIntro(position: Long) {
        val current = intro
        val visible = introCovers(position)
        if (current != null && visible && settings.introAutoSkip && !introAutoDone) {
            // Only once per video, so that going back to watch the intro works.
            introAutoDone = true
            introVisible = false
            engine.seekTo(current.endMs, exact = true)
            emit(PlayerEvent.IntroSkipped(position))
            return
        }
        if (visible != introVisible) {
            introVisible = visible
            changed()
        }
    }

    /** The player never reaches the end while it repeats, so that timer switches repeating off. */
    private fun applyRepeat() {
        engine.repeat = settings.endAction == EndAction.REPEAT && !sleep.atEndOfVideo
    }

    // endregion

    // region sleep timer

    fun startSleep(minutes: Int) {
        sleep.start(minutes, clock.uptimeMs())
        onSleepChanged()
    }

    fun startSleepUntilEnd() {
        sleep.startUntilEnd()
        onSleepChanged()
    }

    fun cancelSleep() {
        sleep.cancel()
        onSleepChanged()
    }

    private fun onSleepChanged() {
        applyRepeat()
        rememberAction()
        setSleepFade(1f)
        scheduleTick()
        changed()
    }

    /** Call after whatever the user did, so that the note holds where it led. */
    private fun userActed() {
        if (sleep.isOn) rememberAction()
    }

    private fun rememberAction() {
        val video = item ?: return
        // While a video is opening there is no place to note yet; [start] does that.
        if (!loaded) return
        lastAction = SleepNote(video.uri, itemKey, video.title, positionMs, itemKey)
    }

    /**
     * The user touched the screen or a button, or shook the phone. Returns true when that only
     * meant "I am awake" and should do nothing else.
     */
    fun userActive(): Boolean {
        autoplay.touched()
        if (!sleep.isOn) return false
        rememberAction()
        if (sleepFade >= 1f) return false
        sleep.start(SleepGuard.EXTEND_MINUTES, clock.uptimeMs())
        applyRepeat()
        setSleepFade(1f)
        emit(PlayerEvent.Message(R.string.sleep_extended))
        changed()
        return true
    }

    fun dismissSleepOffer(goBack: Boolean) {
        val note = sleepOffer ?: return
        sleepOffer = null
        settings.sleepNote = null
        if (goBack) {
            if (note.key == itemKey) {
                seekTo(note.positionMs)
                play()
            } else {
                openNoted(note)
            }
        }
        changed()
    }

    private fun openNoted(note: SleepNote) {
        val q = queue
        val at = q?.items?.indexOfFirst { it.uri == note.uri } ?: -1
        if (q != null && at >= 0) {
            open(q.items, at, note.positionMs)
        } else {
            open(listOf(VideoItem(note.uri, "")), 0, note.positionMs)
        }
    }

    private fun updateSleep(position: Long) {
        if (!sleep.isOn) return
        val now = clock.uptimeMs()
        val guard = settings.isEnabled(Feature.SLEEP_GUARD)
        if (sleep.expire(now)) {
            sleepExpired()
            return
        }
        val duration = durationMs
        val remaining = sleep.remainingMs(now)
            ?: if (duration > 0) ((duration - position) / engine.speed).toLong() else return
        setSleepFade(if (guard && engine.playWhenReady) SleepGuard.fadeLevel(remaining) else 1f)
    }

    private fun sleepExpired() {
        val wasPlaying = engine.playWhenReady || engine.isEnded
        sleep.cancel()
        dropNextUp()
        endReplay()
        pause()
        applyRepeat()
        setSleepFade(1f)
        val action = lastAction
        if (wasPlaying && action != null && settings.isEnabled(Feature.SLEEP_GUARD)) {
            val note = action.copy(stoppedKey = itemKey)
            if (note.key != itemKey || SleepGuard.shouldOffer(note.positionMs, positionMs)) {
                settings.sleepNote = note
                sleepOffer = note
            }
        }
        lastAction = null
        saveProgress()
        changed()
    }

    private fun setSleepFade(level: Float) {
        listenForShake(level < 1f)
        if (level == sleepFade) return
        sleepFade = level
        engine.volume = level
        changed()
    }

    private fun listenForShake(on: Boolean) {
        val sensors = context.getSystemService(SensorManager::class.java) ?: return
        if (!on) {
            shakeListener?.let { sensors.unregisterListener(it) }
            shakeListener = null
            return
        }
        if (shakeListener != null) return
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                val (x, y, z) = event.values
                if (shake.sample(x, y, z, clock.uptimeMs())) userActive()
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        sensors.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
        shakeListener = listener
    }

    // endregion

    // region sound

    private fun systemVolume(): Float {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return if (max > 0) audio.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max else 0f
    }

    val volumeLevel: VolumeLevel
        get() {
            followSystemVolume()
            return volume
        }

    /** The hardware keys may have moved the system volume meanwhile; the boost goes with it. */
    private fun followSystemVolume() {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max > 0 && audio.getStreamVolume(AudioManager.STREAM_MUSIC) != volume.streamIndex(max)) {
            volume.set(systemVolume())
            effects.setBoost(0)
        }
    }

    private fun dropStaleBoost() {
        if (volume.level > 1f) followSystemVolume()
    }

    /** 0..2, above 1 is the boost. Returns true when it crossed 100 % or hit an end, for haptics. */
    fun setVolume(value: Float): Boolean {
        val notable = volume.dragTo(value)
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        try {
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, volume.streamIndex(max), 0)
        } catch (e: SecurityException) {
            // Do-not-disturb may forbid volume changes.
        }
        if (!effects.setBoost(volume.boostMillibels)) volume.set(volume.level.coerceAtMost(1f))
        return notable
    }

    val nightSound: Boolean get() = settings.nightSound

    /** The effect exists from Android 9; below that the option is not offered. */
    val nightSoundAvailable: Boolean get() = Build.VERSION.SDK_INT >= 28

    fun setNightSound(on: Boolean): Boolean {
        val ok = effects.setNightSound(on)
        settings.nightSound = on && ok
        changed()
        return ok
    }

    fun setSkipSilence(on: Boolean) {
        engine.skipSilence = on
        changed()
    }

    // endregion

    // region clip

    /** The sound track being listened to, null when nothing is. */
    private fun listenedAudio(): AudioChoice? {
        val tracks = tracks(TrackKind.AUDIO)
        val selected = tracks.firstOrNull { it.selected } ?: return null
        val mime = selected.mime ?: return null
        val alike = tracks.filter { it.mime == mime }
        val sameLanguage = alike.filter { it.language == selected.language }
        return AudioChoice(
            mime,
            selected.language,
            nthOfLanguage = sameLanguage.indexOfFirst { it.id == selected.id },
            nthOfMime = alike.indexOfFirst { it.id == selected.id },
        )
    }

    /** Codec of the sound being listened to when an MP4 cannot take it, so that no clip is made. */
    val clipAudioProblem: String?
        get() = listenedAudio()?.mime?.takeUnless { ClipRules.canCopyAudio(it) }?.let { codecName(it) }

    /** Writes the A–B range into its own file in the background; leaving the player lets it finish. */
    fun saveClip(): Boolean {
        val video = item ?: return false
        val start = ab.startMs ?: return false
        val end = ab.endMs ?: return false
        if (clipCancel != null || end - start < ClipRules.MIN_LENGTH_MS || clipAudioProblem != null) return false
        val cancel = AtomicBoolean()
        val mine = generation
        val audio = listenedAudio()
        clipCancel = cancel
        clipResult = null
        clipProgress = 0f
        graph.savingClips++
        graph.fileWorker.execute {
            // Access granted by another app ends with the player; an open file stays readable.
            val held = runCatching { context.contentResolver.openAssetFileDescriptor(Uri.parse(video.uri), "r") }
                .getOrNull()
            graph.clipWorker.execute {
                val request = ClipRequest(video.uri, video.title, start, end, audio, held)
                val result = graph.clips.cut(request, cancel::get) { done ->
                    graph.main.post {
                        if (clipCancel === cancel && !released) {
                            clipProgress = done
                            changed()
                        }
                    }
                }
                runCatching { held?.close() }
                graph.main.post { finishClip(cancel, mine, result) }
            }
        }
        changed()
        return true
    }

    private fun finishClip(cancel: AtomicBoolean, mine: Int, result: ClipResult) {
        if (clipCancel !== cancel) return
        clipCancel = null
        clipProgress = null
        if (--graph.savingClips == 0) graph.clipsSaved?.invoke()
        // With nothing on screen to say it, the system says it.
        if (result !is ClipResult.Cancelled && (released || away || inPip)) {
            announceClip(context, clipMessage(context, result))
        }
        if (released) return
        if (mine == generation) clipResult = result
        emit(PlayerEvent.ClipFinished(result))
        changed()
    }

    fun cancelClip() {
        clipCancel?.set(true)
    }

    // endregion

    // region ticking and saving

    private fun scheduleTick() {
        graph.main.removeCallbacks(ticker)
        if (released) return
        if (engine.isPlaying || sleep.isOn || nextUpDeadline != null) graph.main.postDelayed(ticker, TICK_MS)
    }

    /** All time-dependent rules in one place. */
    fun tick() {
        if (released) return
        watchForBars()
        val position = positionMs
        if (engine.isPlaying) {
            opening?.gate?.observe(position)
            if (!sleep.atEndOfVideo) ab.loopTarget(position)?.let { engine.seekTo(it, exact = true) }
            if (replay.isFinished(position)) {
                endReplay()
                changed()
            }
            updateIntro(position)
            if (position > furthestMs) furthestMs = position
            if (clock.uptimeMs() - lastSaveAt >= ResumeRules.SAVE_INTERVAL_MS) saveProgress()
        }
        updateSleep(position)
        dropStaleBoost()
        if (!mayCountDown) holdNextUp()
        val next = nextUpDeadline
        if (next != null) {
            if (clock.uptimeMs() >= next) {
                autoplay.advanced()
                dropNextUp()
                advance()
            } else {
                changed()
            }
        }
    }

    fun saveProgress() {
        val video = item ?: return
        if (!loaded || released) return
        val current = opening ?: return
        current.gate.observe(positionMs)
        // Never before the resume has really happened: that would write over the saved place.
        if (!current.gate.isOpen) return
        lastSaveAt = clock.uptimeMs()
        val duration = durationMs
        val position = if (engine.isEnded && duration > 0) duration else positionMs
        furthestMs = maxOf(furthestMs, position)
        val finished = engine.isEnded || ResumeRules.isFinished(position, duration)
        val updated = Record(
            key = itemKey,
            uri = video.uri,
            name = video.name,
            sizeBytes = video.sizeBytes,
            durationMs = duration,
            positionMs = position,
            furthestMs = furthestMs,
            watched = finished || record?.watched == true,
            playedAt = clock.wallMs(),
            subtitleUri = externalFile?.uri,
            subtitleShiftMs = external?.shiftMs ?: 0,
        )
        record = updated
        if (!SaveRules.mayWrite(current.identified, current.byName, clock.uptimeMs() - current.openedAt)) {
            current.pending = updated
            return
        }
        graph.io.execute { graph.store.save(updated) }
    }

    // endregion

    // region lifetime

    fun uiStarted() {
        note("screen shown")
        uiVisible = true
        away = false
        playOnService = false
        session.isActive = true
        syncService()
        watchForBars()
    }

    fun uiStopped() {
        note("screen left")
        if (barsScanDue && hasPlayed && memoryFolder != 0L && settings.barsChoice(memoryFolder) == true) {
            barsInterrupted = true
        }
        steadyMs = 0
        steadyAt = 0
        uiVisible = false
        away = true
        // Scrubbing mode must never outlive the gesture that switched it on.
        scrubStartedAt = null
        engine.setScrubbing(false)
        if (!settings.background) {
            holdNextUp()
            session.isActive = false
        }
        saveProgress()
        protectClip()
    }

    /** With the screen gone the process may be killed, and a clip being written with it. */
    private fun protectClip() {
        if (clipCancel == null) return
        try {
            context.startForegroundService(Intent(context, ClipService::class.java))
        } catch (e: IllegalStateException) {
            // Refused from the background: the clip goes on unprotected.
        }
    }

    fun onBackgroundSettingChanged() {
        syncService()
        loadArtwork()
        changed()
    }

    /** A small frame of the video for the notification and the lock screen. */
    private fun loadArtwork() {
        if (artworkAsked || !loaded || !settings.background) return
        val video = item ?: return
        artworkAsked = true
        val mine = generation
        val at = maxOf(positionMs, durationMs / 10)
        graph.frameWorker.execute {
            val picture = runCatching {
                val grabber = graph.grabbers.open(video.uri)
                try {
                    grabber.frame(at, ARTWORK_WIDTH, ARTWORK_HEIGHT, exact = false)
                } finally {
                    grabber.close()
                }
            }.getOrNull() ?: return@execute
            graph.main.post {
                if (mine != generation || released) return@post
                session.artwork = picture
                session.updateMetadata()
                notificationHost?.invoke()
            }
        }
    }

    val wantsService: Boolean get() = !released && settings.background && item != null && error == null

    /** The foreground service exists only while background playback is wanted. */
    private fun syncService() {
        if (!wantsService) {
            if (serviceRunning) stopService()
            return
        }
        // Android 12+ only allows this while a screen of ours is visible.
        if (!serviceRunning && uiVisible && engine.playWhenReady) startService()
        notificationHost?.invoke()
    }

    /** False when the system refuses to start it from where we are. */
    private fun startService(): Boolean {
        if (serviceRunning) return true
        serviceRunning = try {
            context.startForegroundService(Intent(context, PlaybackService::class.java))
            true
        } catch (e: IllegalStateException) {
            false
        }
        return serviceRunning
    }

    private fun stopService() {
        serviceRunning = false
        // Stopping a service that was started but has not yet called startForeground crashes the
        // app. Such a start is left alone: the service sees it is unwanted and stops itself.
        if (notificationHost == null) return
        notificationHost = null
        context.stopService(Intent(context, PlaybackService::class.java))
    }

    fun serviceAttached(refresh: () -> Unit) {
        serviceRunning = true
        notificationHost = refresh
        if (playOnService) {
            playOnService = false
            play()
        }
    }

    fun serviceDetached() {
        serviceRunning = false
        notificationHost = null
    }

    /** The notification was swiped away. */
    fun dismiss() {
        pause()
        stopService()
    }

    val sessionBridge: MediaSessionBridge get() = session

    fun release() {
        if (released) return
        saveProgress()
        note("closed")
        released = true
        generation++
        graph.main.removeCallbacks(ticker)
        graph.main.removeCallbacks(barsTick)
        listenForShake(false)
        // A clip being written goes on and reports by itself.
        if (serviceRunning) stopService()
        session.release()
        effects.release()
        engine.removeListener(this)
        engine.release()
        listeners.clear()
        graph.forget(this)
    }

    // endregion

    private companion object {
        const val BOOKMARK_UNDO_MS = 6_000L
        private const val SKIP_UPDATE_GAP_MS = 1_000L

        const val TICK_MS = 200L
        /** Kept beyond the current delay, so that it can still be turned up. */
        const val CUE_HISTORY_MS = 3_000L
        const val BAR_SCAN_DELAY_MS = 4_000L
        const val BAR_SCAN_MIN_MS = 60_000L
        const val BAR_SCAN_MAX_SIDE = 2048
        const val SUBTITLE_OFFER_MIN_MS = 15 * 60_000L
        const val NEXT_UP_MS = 5_000L
        const val LIVE_FRAME_GRACE_MS = 700L
        const val ARTWORK_WIDTH = 320
        const val ARTWORK_HEIGHT = 180
    }
}
