package app.onemore.player.engine

import android.content.Context
import android.graphics.Bitmap
import android.view.SurfaceView
import app.onemore.player.core.ErrorKind

enum class TrackKind { AUDIO, TEXT }

data class EngineTrack(
    val id: String,
    val kind: TrackKind,
    val language: String?,
    val label: String?,
    val mime: String?,
    val channels: Int,
    val supported: Boolean,
    val selected: Boolean,
    /** Marked by the file as the one to play. */
    val isDefault: Boolean = false,
)

/**
 * A piece of an embedded subtitle: text, or an image for formats such as PGS. Positions are
 * fractions of the video frame, negative when the format does not specify them.
 */
data class EngineCue(
    val text: CharSequence? = null,
    val bitmap: Bitmap? = null,
    val x: Float = -1f,
    val y: Float = -1f,
    val width: Float = -1f,
    val height: Float = -1f,
)

/** [detail] holds names of error codes and exception classes only, never messages or paths. */
data class EngineError(val kind: ErrorKind, val codec: String = "", val detail: String = "")

/** Everything the app needs from a media player. Only the implementation knows about Media3. */
interface PlayerEngine {
    interface Listener {
        fun onStateChanged() {}
        fun onVideoSizeChanged() {}
        fun onTracksChanged() {}
        fun onCues(cues: List<EngineCue>) {}

        /** The position was moved, by a seek or by starting over. */
        fun onPositionJump() {}

        /** Skipping silence moved the position forward. Can come many times a second. */
        fun onSilenceSkipped() {}
        fun onError(error: EngineError) {}
        fun onFirstFrame() {}

        /** The decoder that was started for the picture or the sound. */
        fun onDecoder(video: Boolean, name: String) {}

        /** [count] frames were not shown in time over the last [elapsedMs]. */
        fun onFramesDropped(count: Int, elapsedMs: Long) {}
    }

    val isReady: Boolean
    val isBuffering: Boolean
    val isEnded: Boolean
    var playWhenReady: Boolean

    /** Held back although playback is wanted: a call or another app has the sound. */
    val isSuppressed: Boolean

    /** The last hold or pause came from outside: a call, another app or unplugged headphones. */
    val stoppedByOutside: Boolean

    /** True only while the position is actually advancing. */
    val isPlaying: Boolean
    val positionMs: Long

    /** 0 while unknown. */
    val durationMs: Long

    /** Displayed width / height, 0 while unknown. */
    val videoAspect: Float

    /** Decoded size of the picture being played, 0 while unknown. */
    val videoWidth: Int get() = 0
    val videoHeight: Int get() = 0
    val frameRate: Float

    var speed: Float
    var volume: Float
    var repeat: Boolean
    var skipSilence: Boolean

    /** Media time removed by [skipSilence] since the current item was opened; 0 if not measured. */
    val skippedSilenceMs: Long
    val audioSessionId: Int

    /** Codec name when the file has audio (video) but nothing on this phone can play it. */
    val unsupportedAudio: String?
    val unsupportedVideo: String?

    /** True when the file turned out to contain neither picture nor sound. */
    val hasNoMedia: Boolean

    fun open(uri: String, startPositionMs: Long, playWhenReady: Boolean)
    fun seekTo(positionMs: Long, exact: Boolean)

    /** While on, frequent inexact seeks are cheap and playback is held. */
    fun setScrubbing(on: Boolean)

    fun tracks(): List<EngineTrack>

    /** Goes on without any sound, for files whose audio cannot be played. */
    fun disableAudio()

    /** Starts again from the current position after an error. */
    fun recover()

    /** A null id switches text off, or returns audio to the default choice. */
    fun selectTrack(kind: TrackKind, id: String?)

    fun attach(view: SurfaceView)
    fun detach(view: SurfaceView)
    fun addListener(listener: Listener)
    fun removeListener(listener: Listener)
    fun stop()
    fun release()
}

fun interface EngineFactory {
    fun create(context: Context): PlayerEngine
}
