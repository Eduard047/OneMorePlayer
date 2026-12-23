package app.onemore.player.engine

import android.content.Context
import android.media.AudioManager
import android.net.Uri
import android.view.SurfaceView
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessorChain
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.SilenceSkippingAudioProcessor
import app.onemore.player.core.ErrorKind
import app.onemore.player.core.SkippedSilence
import app.onemore.player.core.codecName
import java.nio.ByteBuffer

@OptIn(UnstableApi::class)
class ExoPlayerEngine(context: Context) : PlayerEngine, Player.Listener {
    private var pausedByOutside = false
    private val analytics = object : AnalyticsListener {
        override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime, droppedFrames: Int, elapsedMs: Long) =
            emit { it.onFramesDropped(droppedFrames, elapsedMs) }

        override fun onVideoDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) = emit { it.onDecoder(video = true, decoderName) }

        override fun onAudioDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) = emit { it.onDecoder(video = false, decoderName) }
    }

    private val skipped = SkippedSilence()
    private val chain = MeasuringChain(skipped)
    private val listeners = mutableListOf<PlayerEngine.Listener>()
    private var surface: SurfaceView? = null
    private var scrubbing = false

    /** Scrubbing switches sound decoding off, and the tracks then say that none is selected. */
    private var soundMayBeHidden = false

    private val player: ExoPlayer

    override val audioSessionId: Int

    init {
        val renderers = object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioOutputPlaybackParams: Boolean,
            ): AudioSink = DefaultAudioSink.Builder(context).setAudioProcessorChain(chain).build()
        }.setEnableDecoderFallback(true)
        val attributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()
        player = ExoPlayer.Builder(context, renderers)
            .setAudioAttributes(attributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
        audioSessionId = context.getSystemService(AudioManager::class.java).generateAudioSessionId()
        if (audioSessionId > 0) player.setAudioSessionId(audioSessionId)
        player.addListener(this)
        player.addAnalyticsListener(analytics)
    }

    override val isReady: Boolean get() = player.playbackState == Player.STATE_READY
    override val isBuffering: Boolean get() = player.playbackState == Player.STATE_BUFFERING
    override val isEnded: Boolean get() = player.playbackState == Player.STATE_ENDED

    override var playWhenReady: Boolean
        get() = player.playWhenReady
        set(value) {
            player.playWhenReady = value
        }

    override val isSuppressed: Boolean
        get() = player.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS

    override val stoppedByOutside: Boolean get() = isSuppressed || pausedByOutside

    override val isPlaying: Boolean get() = player.isPlaying
    override val positionMs: Long get() = player.currentPosition.coerceAtLeast(0)
    override val durationMs: Long
        get() = player.duration.let { if (it == C.TIME_UNSET || it < 0) 0 else it }

    override val videoWidth: Int get() = player.videoSize.width
    override val videoHeight: Int get() = player.videoSize.height

    override val videoAspect: Float
        get() {
            val size = player.videoSize
            if (size.width <= 0 || size.height <= 0) return 0f
            return size.width * size.pixelWidthHeightRatio / size.height
        }

    override val frameRate: Float get() = player.videoFormat?.frameRate ?: 0f

    override var speed: Float
        get() = player.playbackParameters.speed
        set(value) {
            // Pitch stays at 1, so voices keep their height.
            player.playbackParameters = PlaybackParameters(value)
        }

    override var volume: Float
        get() = player.volume
        set(value) {
            player.volume = value
        }

    override var repeat: Boolean
        get() = player.repeatMode == Player.REPEAT_MODE_ONE
        set(value) {
            player.repeatMode = if (value) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        }

    override var skipSilence: Boolean
        get() = player.skipSilenceEnabled
        set(value) {
            player.skipSilenceEnabled = value
        }

    override val skippedSilenceMs: Long get() = skipped.totalMs

    override val unsupportedAudio: String? get() = unsupported(C.TRACK_TYPE_AUDIO)
    override val unsupportedVideo: String? get() = unsupported(C.TRACK_TYPE_VIDEO)

    override val hasNoMedia: Boolean
        get() = player.currentTracks.groups.none {
            it.type == C.TRACK_TYPE_AUDIO || it.type == C.TRACK_TYPE_VIDEO
        }

    private fun unsupported(type: Int): String? = unsupportedCodec(player.currentTracks.groups, type)

    override fun open(uri: String, startPositionMs: Long, playWhenReady: Boolean) {
        skipped.reset()
        setScrubbing(false)
        soundMayBeHidden = false
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearOverrides()
            // Subtitles inside the file stay off until asked for, whatever the file marks as default or
            // forced. Switched off here, before the first frame, none of them can flash up.
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
            .build()
        player.setMediaItem(MediaItem.fromUri(Uri.parse(uri)), startPositionMs.coerceAtLeast(0))
        player.playWhenReady = playWhenReady
        player.prepare()
    }

    override fun seekTo(positionMs: Long, exact: Boolean) {
        player.setSeekParameters(if (exact) SeekParameters.EXACT else SeekParameters.CLOSEST_SYNC)
        player.seekTo(positionMs.coerceAtLeast(0))
    }

    override fun setScrubbing(on: Boolean) {
        if (scrubbing == on) return
        scrubbing = on
        if (on) soundMayBeHidden = true
        player.isScrubbingModeEnabled = on
    }

    override fun tracks(): List<EngineTrack> {
        val result = mutableListOf<EngineTrack>()
        player.currentTracks.groups.forEachIndexed { groupIndex, group ->
            val kind = kindOf(group.type) ?: return@forEachIndexed
            for (i in 0 until group.length) {
                val format = group.getTrackFormat(i)
                result += EngineTrack(
                    id = "$groupIndex:$i",
                    kind = kind,
                    language = format.language,
                    label = format.label,
                    // Subtitles are converted during extraction; the original type is in codecs.
                    mime = format.codecs?.takeIf { kind == TrackKind.TEXT } ?: format.sampleMimeType,
                    channels = format.channelCount.coerceAtLeast(0),
                    supported = group.isTrackSupported(i, EVEN_IF_HEAVY),
                    selected = group.isTrackSelected(i),
                    isDefault = format.selectionFlags and C.SELECTION_FLAG_DEFAULT != 0,
                )
            }
        }
        return result
    }

    private fun kindOf(type: Int): TrackKind? = when (type) {
        C.TRACK_TYPE_AUDIO -> TrackKind.AUDIO
        C.TRACK_TYPE_TEXT -> TrackKind.TEXT
        else -> null
    }

    override fun selectTrack(kind: TrackKind, id: String?) {
        val type = if (kind == TrackKind.AUDIO) C.TRACK_TYPE_AUDIO else C.TRACK_TYPE_TEXT
        val builder = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(type)
            .setTrackTypeDisabled(type, id == null && kind == TrackKind.TEXT)
        if (id != null) {
            val (groupIndex, trackIndex) = id.split(':').map { it.toInt() }
            val group: Tracks.Group = player.currentTracks.groups.getOrNull(groupIndex) ?: return
            builder.setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, trackIndex))
        }
        player.trackSelectionParameters = builder.build()
    }

    override fun disableAudio() {
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
            .build()
    }

    override fun recover() = player.prepare()

    override fun attach(view: SurfaceView) {
        surface = view
        player.setVideoSurfaceView(view)
    }

    override fun detach(view: SurfaceView) {
        // A recreated activity may already have attached its own view.
        if (surface !== view) return
        surface = null
        player.clearVideoSurfaceView(view)
    }

    override fun addListener(listener: PlayerEngine.Listener) {
        listeners += listener
    }

    override fun removeListener(listener: PlayerEngine.Listener) {
        listeners -= listener
    }

    override fun stop() {
        player.stop()
        player.clearMediaItems()
    }

    override fun release() {
        listeners.clear()
        surface = null
        player.removeListener(this)
        player.removeAnalyticsListener(analytics)
        player.release()
    }

    private inline fun emit(block: (PlayerEngine.Listener) -> Unit) = listeners.toList().forEach(block)

    override fun onPlaybackStateChanged(playbackState: Int) = emit { it.onStateChanged() }
    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        pausedByOutside = !playWhenReady && (
            reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY ||
                reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS
            )
        emit { it.onStateChanged() }
    }

    override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) = emit { it.onStateChanged() }
    override fun onIsPlayingChanged(isPlaying: Boolean) = emit { it.onStateChanged() }
    override fun onVideoSizeChanged(videoSize: VideoSize) = emit { it.onVideoSizeChanged() }
    override fun onTracksChanged(tracks: Tracks) {
        if (soundMayBeHidden) {
            val sound = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
            when {
                sound.any { it.isSelected } -> soundMayBeHidden = scrubbing
                // Not switched off by the app (these parameters leave out what scrubbing adds), so
                // it is only the drag: listeners must not take it for a track that cannot be played.
                sound.any { it.isSupported(EVEN_IF_HEAVY) } &&
                    C.TRACK_TYPE_AUDIO !in player.trackSelectionParameters.disabledTrackTypes -> return
            }
        }
        emit { it.onTracksChanged() }
    }
    override fun onRenderedFirstFrame() = emit { it.onFirstFrame() }

    override fun onPositionDiscontinuity(
        oldPosition: Player.PositionInfo,
        newPosition: Player.PositionInfo,
        reason: Int,
    ) {
        if (reason == Player.DISCONTINUITY_REASON_SEEK || reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION) {
            emit { it.onPositionJump() }
        } else if (reason == Player.DISCONTINUITY_REASON_SILENCE_SKIP) {
            // Playback carries on, but positions handed out earlier are now behind.
            emit { it.onSilenceSkipped() }
        }
    }

    override fun onCues(cueGroup: CueGroup) {
        val cues = cueGroup.cues.map(::convert)
        emit { it.onCues(cues) }
    }

    private fun convert(cue: Cue): EngineCue {
        val bitmap = cue.bitmap ?: return EngineCue(text = cue.text)
        fun value(v: Float) = if (v == Cue.DIMEN_UNSET) -1f else v
        return EngineCue(
            bitmap = bitmap,
            x = value(cue.position),
            y = if (cue.lineType == Cue.LINE_TYPE_FRACTION) value(cue.line) else -1f,
            width = value(cue.size),
            height = value(cue.bitmapHeight),
        )
    }

    override fun onPlayerError(error: PlaybackException) {
        val converted = convert(error)
        emit { it.onError(converted) }
    }

    private fun convert(error: PlaybackException): EngineError {
        val mime = (error as? ExoPlaybackException)
            ?.takeIf { it.type == ExoPlaybackException.TYPE_RENDERER }
            ?.rendererFormat?.sampleMimeType
        val decoder = when {
            mime?.startsWith("audio/") == true -> ErrorKind.AUDIO_DECODER
            mime?.startsWith("video/") == true -> ErrorKind.VIDEO_DECODER
            else -> ErrorKind.DECODER
        }
        val kind = when (error.errorCode) {
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND -> ErrorKind.FILE_NOT_FOUND
            PlaybackException.ERROR_CODE_IO_NO_PERMISSION -> ErrorKind.NO_PERMISSION
            PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE -> ErrorKind.DAMAGED
            in 2000..2999 -> if (hasCause<SecurityException>(error)) ErrorKind.NO_PERMISSION else ErrorKind.IO
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
            -> ErrorKind.UNSUPPORTED_CONTAINER
            in 3000..3999 -> ErrorKind.DAMAGED
            in 4000..4999 -> decoder
            in 5000..5999 -> ErrorKind.AUDIO_OUTPUT
            else -> ErrorKind.UNKNOWN
        }
        val cause = error.cause?.javaClass?.simpleName.orEmpty()
        return EngineError(kind, codecName(mime), "${error.errorCodeName} $cause".trim())
    }

    private inline fun <reified T : Throwable> hasCause(error: Throwable): Boolean =
        generateSequence(error as Throwable?) { it.cause }.take(8).any { it is T }

    /** Remembers the PCM sample rate without touching the audio. */
    private class RateProbe : BaseAudioProcessor() {
        @Volatile var sampleRate = 0

        override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
            sampleRate = inputAudioFormat.sampleRate
            return AudioProcessor.AudioFormat.NOT_SET
        }

        // Never active, so no audio is ever queued here.
        override fun queueInput(inputBuffer: ByteBuffer) = Unit
    }

    /** The default chain, additionally reporting how much silence was really removed. */
    private class MeasuringChain(private val skipped: SkippedSilence) : AudioProcessorChain {
        private val probe = RateProbe()
        private val base = DefaultAudioSink.DefaultAudioProcessorChain(
            arrayOf<AudioProcessor>(probe),
            SilenceSkippingAudioProcessor(),
            SonicAudioProcessor(),
        )

        override fun getAudioProcessors(): Array<AudioProcessor> = base.audioProcessors

        override fun applyPlaybackParameters(playbackParameters: PlaybackParameters): PlaybackParameters =
            base.applyPlaybackParameters(playbackParameters)

        override fun applySkipSilenceEnabled(skipSilenceEnabled: Boolean): Boolean =
            base.applySkipSilenceEnabled(skipSilenceEnabled)

        override fun getMediaDuration(playoutDuration: Long): Long = base.getMediaDuration(playoutDuration)

        override fun getSkippedOutputFrameCount(): Long =
            base.skippedOutputFrameCount.also { skipped.update(it, probe.sampleRate) }
    }
}

/**
 * A film beyond what the decoder promises (size, frame rate) is still chosen by the player and
 * usually plays. If it does not, the decoder reports an error of its own.
 */
private const val EVEN_IF_HEAVY = true

/** Codec name when there are tracks of this [type] but no decoder for any of them. */
internal fun unsupportedCodec(groups: List<Tracks.Group>, type: Int): String? {
    val own = groups.filter { it.type == type }
    if (own.isEmpty() || own.any { it.isSupported(EVEN_IF_HEAVY) }) return null
    return codecName(own.first().getTrackFormat(0).sampleMimeType).ifEmpty { "?" }
}
