package app.onemore.player.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import android.view.SurfaceView
import app.onemore.player.core.VideoItem
import app.onemore.player.data.ClipCutter
import app.onemore.player.data.ClipRequest
import app.onemore.player.data.ClipResult
import app.onemore.player.data.FrameGrabber
import app.onemore.player.data.FrameGrabberFactory
import app.onemore.player.data.ThumbnailSource
import app.onemore.player.data.VideoSource
import app.onemore.player.engine.EngineCue
import app.onemore.player.engine.EngineError
import app.onemore.player.engine.EngineTrack
import app.onemore.player.engine.PlayerEngine
import app.onemore.player.engine.TrackKind
import app.onemore.player.playback.AudioEffects
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit

/** Runs work at once, so that tests do not wait for threads. */
class DirectExecutor : AbstractExecutorService() {
    private var stopped = false
    override fun execute(command: Runnable) = command.run()
    override fun shutdown() {
        stopped = true
    }

    override fun shutdownNow(): MutableList<Runnable> {
        stopped = true
        return mutableListOf()
    }

    override fun isShutdown() = stopped
    override fun isTerminated() = stopped
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

class FakeEngine : PlayerEngine {
    private val listeners = mutableListOf<PlayerEngine.Listener>()
    private val main = Handler(Looper.getMainLooper())

    /** Every seek as (position, exact). */
    val seeks = mutableListOf<Pair<Long, Boolean>>()
    val scrubbing = mutableListOf<Boolean>()
    var opened: String? = null
    var released = false
    override var isSuppressed = false
    override var stoppedByOutside = false
    var audioDisabled = false
    var recovered = 0

    /** False for a file that opens but never takes the position it was sent to. */
    var takesStartPosition = true
    var mediaDurationMs = 2_700_000L

    override var isReady = false
    override var isBuffering = false
    override var isEnded = false
    override var playWhenReady = false
        set(value) {
            if (field == value) return
            field = value
            changed()
        }
    override val isPlaying: Boolean get() = isReady && playWhenReady && !isEnded
    override var positionMs = 0L
    override val durationMs: Long get() = if (isReady) mediaDurationMs else 0
    override var videoAspect = 16f / 9
    override var videoWidth = 0
    override var videoHeight = 0
    override var frameRate = 25f
    override var speed = 1f
    override var volume = 1f
    override var repeat = false
    override var skipSilence = false
    override var skippedSilenceMs = 0L
    override val audioSessionId = 1
    override var unsupportedAudio: String? = null
    override var unsupportedVideo: String? = null
    override var hasNoMedia = false

    var trackList = listOf(
        EngineTrack("a1", TrackKind.AUDIO, "ru", null, "audio/mp4a-latm", 6, supported = true, selected = true),
        EngineTrack("a2", TrackKind.AUDIO, "en", null, "audio/ac3", 2, supported = false, selected = false),
        EngineTrack("t1", TrackKind.TEXT, "ru", null, "application/x-subrip", 0, supported = true, selected = false),
    )

    fun changed() {
        main.post { listeners.toList().forEach { it.onStateChanged() } }
    }

    fun end() {
        positionMs = mediaDurationMs
        isEnded = true
        changed()
    }

    override fun open(uri: String, startPositionMs: Long, playWhenReady: Boolean) {
        opened = uri
        isReady = true
        isEnded = false
        positionMs = if (takesStartPosition) startPositionMs else 0
        this.playWhenReady = playWhenReady
        changed()
        main.post { tracksChanged() }
    }

    fun tracksChanged() = listeners.toList().forEach { it.onTracksChanged() }

    fun cues(vararg lines: String) = listeners.toList().forEach { l -> l.onCues(lines.map { EngineCue(text = it) }) }

    fun dropFrames(count: Int) = listeners.toList().forEach { it.onFramesDropped(count, 1_000) }

    fun fail(error: EngineError) = listeners.toList().forEach { it.onError(error) }

    override fun disableAudio() {
        audioDisabled = true
        trackList = trackList.map { if (it.kind == TrackKind.AUDIO) it.copy(selected = false) else it }
    }

    override fun recover() {
        recovered++
    }

    override fun seekTo(positionMs: Long, exact: Boolean) {
        seeks += positionMs to exact
        this.positionMs = positionMs
        listeners.toList().forEach { it.onPositionJump() }
        isEnded = false
        changed()
    }

    override fun setScrubbing(on: Boolean) {
        if (scrubbing.lastOrNull() != on && (on || scrubbing.isNotEmpty())) scrubbing += on
    }

    override fun tracks() = trackList
    override fun selectTrack(kind: TrackKind, id: String?) {
        trackList = trackList.map { if (it.kind == kind) it.copy(selected = it.id == id) else it }
    }

    override fun attach(view: SurfaceView) = Unit
    override fun detach(view: SurfaceView) = Unit
    override fun addListener(listener: PlayerEngine.Listener) {
        listeners += listener
    }

    override fun removeListener(listener: PlayerEngine.Listener) {
        listeners -= listener
    }

    override fun stop() {
        // Like the real player, a stopped one is idle: neither ready nor at the end.
        isReady = false
        isEnded = false
    }

    override fun release() {
        released = true
    }
}

class FakeVideos(var videos: List<VideoItem> = emptyList()) : VideoSource {
    override fun all() = videos
    override fun describe(uri: String, fallbackName: String): VideoItem =
        videos.firstOrNull { it.uri == uri } ?: VideoItem(uri, fallbackName)
}

/** A made-up picture whose colour depends on [seed]. */
fun picture(seed: Int, width: Int = 320, height: Int = 180): Bitmap {
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val hue = Math.floorMod(seed * 47, 360).toFloat()
    canvas.drawColor(Color.HSVToColor(floatArrayOf(hue, 0.45f, 0.55f)))
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.color = Color.HSVToColor(floatArrayOf((hue + 40) % 360, 0.4f, 0.8f))
    canvas.drawCircle(width * 0.3f, height * 0.55f, height * 0.28f, paint)
    return bitmap
}

class FakeThumbnails : ThumbnailSource {
    override fun load(uri: String, width: Int, height: Int, signal: android.os.CancellationSignal) =
        picture(uri.hashCode())
}

class FakeGrabbers : FrameGrabberFactory {
    override fun open(uri: String): FrameGrabber = object : FrameGrabber {
        override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean) =
            picture((timeMs / 1000).toInt())

        override fun close() = Unit
    }
}

class FakeEffects : AudioEffects {
    var night = false
    var boost = 0
    override fun setNightSound(on: Boolean): Boolean {
        night = on
        return true
    }

    override fun setBoost(millibels: Int): Boolean {
        boost = millibels
        return true
    }

    override fun release() = Unit
}

class FakeClips : ClipCutter {
    val requests = mutableListOf<ClipRequest>()

    override fun cut(request: ClipRequest, cancelled: () -> Boolean, progress: (Float) -> Unit): ClipResult {
        requests += request
        return ClipResult.Done(null, "clip.mp4", request.startMs, startMoved = false)
    }
}

