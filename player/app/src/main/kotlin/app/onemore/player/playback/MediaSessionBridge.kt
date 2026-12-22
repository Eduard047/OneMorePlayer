package app.onemore.player.playback

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.SystemClock
import app.onemore.player.R

/** Framework media session: headset buttons, lock screen and system media controls. */
class MediaSessionBridge(private val context: Context, private val controller: PlaybackController) {
    private val session = MediaSession(context, "playback")
    private var released = false

    /** A frame of the current video for the notification and lock screen. */
    var artwork: Bitmap? = null

    val token: MediaSession.Token get() = session.sessionToken

    /** An inactive session gets no media buttons. */
    var isActive: Boolean
        get() = !released && session.isActive
        set(value) {
            if (!released) session.isActive = value
        }

    init {
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = act { play() }
            override fun onPause() = act { pause() }
            override fun onStop() = act { pause() }
            override fun onSeekTo(pos: Long) = act { seekTo(pos) }
            override fun onSkipToNext() = act { next() }
            override fun onSkipToPrevious() = act { previous() }
            override fun onFastForward() = act { seekBy(STEP_MS) }
            override fun onRewind() = act { seekBy(-STEP_MS) }
            override fun onCustomAction(action: String, extras: android.os.Bundle?) = act {
                when (action) {
                    ACTION_BACK -> seekBy(-STEP_MS)
                    ACTION_FORWARD -> seekBy(STEP_MS)
                }
            }
        })
        session.isActive = true
    }

    private fun act(block: PlaybackController.() -> Unit) {
        if (released || controller.released || controller.ignoresMediaButtons) return
        // While the sleep timer fades out, the first press only means "still awake".
        if (controller.userActive()) return
        controller.block()
    }

    fun updateState() {
        if (released) return
        val state = when {
            controller.error != null -> PlaybackState.STATE_ERROR
            controller.engine.isBuffering -> PlaybackState.STATE_BUFFERING
            controller.isPlayRequested -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        val builder = PlaybackState.Builder()
            .setActions(
                PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
                    PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_SKIP_TO_NEXT or
                    PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_FAST_FORWARD or
                    PlaybackState.ACTION_REWIND or PlaybackState.ACTION_STOP,
            )
            .setState(state, controller.positionMs, controller.engine.speed, SystemClock.elapsedRealtime())
            .addCustomAction(ACTION_BACK, context.getString(R.string.back_10), R.drawable.ic_replay_10)
            .addCustomAction(ACTION_FORWARD, context.getString(R.string.forward_10), R.drawable.ic_forward_10)
        session.setPlaybackState(builder.build())
    }

    fun updateMetadata() {
        if (released) return
        val item = controller.item ?: return
        val builder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, item.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, item.folderName)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, controller.durationMs)
        artwork?.let { builder.putBitmap(MediaMetadata.METADATA_KEY_ART, it) }
        session.setMetadata(builder.build())
        updateState()
    }

    fun release() {
        released = true
        session.isActive = false
        session.release()
    }

    private companion object {
        const val STEP_MS = 10_000L
        const val ACTION_BACK = "back10"
        const val ACTION_FORWARD = "forward10"
    }
}
