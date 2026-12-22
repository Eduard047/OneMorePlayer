package app.onemore.player

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import app.onemore.player.core.Clock
import app.onemore.player.core.Journal
import app.onemore.player.core.VideoItem
import app.onemore.player.data.CheckedGrabbers
import app.onemore.player.data.ClipCutter
import app.onemore.player.data.CodecGrabber
import app.onemore.player.data.ContentIdentifier
import app.onemore.player.data.FileContentIdentifier
import app.onemore.player.data.SafSubtitleFolders
import app.onemore.player.data.SubtitleFolders
import app.onemore.player.data.FrameGrabberFactory
import app.onemore.player.data.LaunchGuard
import app.onemore.player.data.MediaOutput
import app.onemore.player.data.MediaStoreVideos
import app.onemore.player.data.MuxerClipCutter
import app.onemore.player.data.ProgressStore
import app.onemore.player.data.Record
import app.onemore.player.data.Reports
import app.onemore.player.data.RetrieverGrabber
import app.onemore.player.data.Settings
import app.onemore.player.data.SystemThumbnails
import app.onemore.player.data.ThumbnailSource
import app.onemore.player.data.VideoSource
import app.onemore.player.engine.EngineFactory
import app.onemore.player.engine.ExoPlayerEngine
import app.onemore.player.playback.AudioEffects
import app.onemore.player.playback.PlaybackController
import app.onemore.player.playback.PlatformAudioEffects
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Everything with a process-wide lifetime, in one replaceable object. Tests swap the parts before
 * launching a screen.
 */
class Graph(context: Context) {
    private val app = context.applicationContext

    var clock: Clock = object : Clock {
        override fun uptimeMs() = SystemClock.uptimeMillis()
        override fun wallMs() = System.currentTimeMillis()
    }
    var engineFactory = EngineFactory { ExoPlayerEngine(it) }
    var videos: VideoSource = MediaStoreVideos(app)
    var grabbers: FrameGrabberFactory = CheckedGrabbers({ RetrieverGrabber(app, it) }, { CodecGrabber(app, it) })
    var thumbnails: ThumbnailSource = SystemThumbnails(app)
    var clips: ClipCutter = MuxerClipCutter(app)
    var effects: (Int) -> AudioEffects = { PlatformAudioEffects(it) }
    var identifier: ContentIdentifier = FileContentIdentifier(app)
    var subtitleFolders: SubtitleFolders = SafSubtitleFolders(app)

    /** What the player did lately, for the failure report. */
    val journal = Journal()
    val reports = Reports(app, journal) { clock.uptimeMs() }

    /** This copy was installed over an earlier one. */
    val updatedInstall: Boolean by lazy {
        val info = runCatching { app.packageManager.getPackageInfo(app.packageName, 0) }.getOrNull()
        info != null && info.lastUpdateTime > info.firstInstallTime
    }

    /** Whether one of our screens is in front, so that the system lets a toast through. */
    var inForeground: () -> Boolean = {
        val state = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(state)
        state.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    /** The app crashed last time and the library has not yet been told to stop offering the report. */
    var crashOffer = false

    /** Database and file work, in order. */
    var io: ExecutorService = Executors.newSingleThreadExecutor()

    /** Frame decoding, so that it never delays the database. */
    var frameWorker: ExecutorService = Executors.newSingleThreadExecutor { task ->
        Thread(task, "frames").apply { priority = Thread.MIN_PRIORITY + 1 }
    }
    var thumbnailWorker: ExecutorService = Executors.newFixedThreadPool(2)

    /**
     * Reading other apps' files: content identity and subtitle search. A provider that hangs then
     * holds up neither the database nor the next video.
     */
    var fileWorker: ExecutorService = Executors.newCachedThreadPool()
    var clipWorker: ExecutorService = Executors.newSingleThreadExecutor()

    /** Clips being written right now; main thread. */
    var savingClips = 0

    /** Set by the service that keeps the process alive for them; called when the last one ends. */
    var clipsSaved: (() -> Unit)? = null

    /** One hint per launch is enough. */
    var hintShown = false

    /** The library's folder list, on its way to the player; too large for an intent. */
    var handoff: List<VideoItem> = emptyList()

    val main = Handler(Looper.getMainLooper())
    val settings by lazy { Settings(app) }
    val store by lazy { ProgressStore(app) }

    /** The running playback, if any. It outlives activities. */
    var playback: PlaybackController? = null
        private set

    fun playback(): PlaybackController =
        playback ?: PlaybackController(app, this).also { playback = it }

    private var contentRead = false

    /**
     * Once per launch, reads the files behind records that have no content identity yet (all of
     * version 1.0's), so that they are recognised later under another name or address.
     */
    fun readOldRecords() {
        if (contentRead) return
        contentRead = true
        io.execute { readNext(store.withoutContent().iterator()) }
    }

    /** One file at a time, so that the video being opened does not wait behind all of them. */
    private fun readNext(records: Iterator<Record>) {
        if (!records.hasNext()) return
        val record = records.next()
        fileWorker.execute {
            val content = identifier.identify(record.uri)
            io.execute {
                if (content != null) store.rememberContent(record, content)
                readNext(records)
            }
        }
    }

    fun forget(controller: PlaybackController) {
        if (playback === controller) playback = null
    }
}

open class App : Application() {
    lateinit var graph: Graph

    /** Outside [graph], so that the screen shown after early crashes needs nothing from it. */
    lateinit var launchGuard: LaunchGuard

    override fun onCreate() {
        super.onCreate()
        launchGuard = LaunchGuard(this) { SystemClock.uptimeMillis() }
        graph = Graph(this)
        graph.reports.installCrashHandler(launchGuard::crashed)
        removeUnfinished()
    }

    /** A process killed while saving leaves half a file; it is deleted and, for a clip, said. */
    internal fun removeUnfinished() {
        val left = runCatching { MediaOutput.unfinished(this) }.getOrDefault(emptyList())
        if (left.isEmpty()) return
        if (left.any(MediaOutput::isVideo)) graph.settings.pendingClipMessage = getString(R.string.clip_interrupted)
        graph.io.execute { MediaOutput.remove(this, left) }
    }
}

val Context.graph: Graph get() = (applicationContext as App).graph
