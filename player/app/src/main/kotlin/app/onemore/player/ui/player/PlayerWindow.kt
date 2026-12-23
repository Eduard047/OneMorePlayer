package app.onemore.player.ui.player

import android.app.Activity
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.provider.Settings
import android.util.Rational
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import app.onemore.player.R
import app.onemore.player.playback.PlaybackActions

enum class OrientationMode { BY_VIDEO, LOCKED, FLIPPED }

/** Everything about the window itself: system bars, orientation, brightness, picture-in-picture. */
class PlayerWindow(private val activity: Activity) {
    private val window get() = activity.window

    var orientationMode = OrientationMode.BY_VIDEO
        private set

    /** The orientation requested in [OrientationMode.FLIPPED]. */
    var flippedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        private set

    /** Lays the content out under the bars and into the cutout. Call before setContentView. */
    fun prepare() {
        if (Build.VERSION.SDK_INT >= 28) {
            val attributes = window.attributes
            attributes.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = attributes
        }
    }

    fun setBars(visible: Boolean) {
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
            val controller = window.insetsController ?: return
            controller.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            if (visible) controller.show(WindowInsets.Type.systemBars()) else controller.hide(WindowInsets.Type.systemBars())
        } else {
            var flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            if (!visible) {
                flags = flags or View.SYSTEM_UI_FLAG_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            }
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = flags
        }
    }

    // region orientation

    /** From Android 16 a large screen ignores the orientation an app asks for: nothing to offer there. */
    val rotateSupported: Boolean
        get() = Build.VERSION.SDK_INT < 36 || activity.resources.configuration.smallestScreenWidthDp < 600

    /** Large screens (tablets, unfolded phones) are left as the user holds them. */
    fun applyOrientation(aspect: Float) {
        val wanted = when (orientationMode) {
            OrientationMode.BY_VIDEO -> when {
                activity.resources.configuration.smallestScreenWidthDp >= 600 -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                aspect <= 0f -> return
                aspect >= 1f -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                else -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
            }
            OrientationMode.LOCKED -> ActivityInfo.SCREEN_ORIENTATION_LOCKED
            OrientationMode.FLIPPED -> flippedOrientation
        }
        if (activity.requestedOrientation != wanted) activity.requestedOrientation = wanted
    }

    /** Cycles by video -> fixed as is -> the other way round. Returns the label to show. */
    fun nextOrientation(aspect: Float): Int {
        val landscape = activity.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val next = OrientationMode.entries[(orientationMode.ordinal + 1) % OrientationMode.entries.size]
        val flipped = if (landscape) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        } else {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        }
        restoreOrientation(next, flipped)
        applyOrientation(aspect)
        return when (next) {
            OrientationMode.BY_VIDEO -> R.string.orientation_auto
            OrientationMode.LOCKED -> R.string.orientation_locked
            OrientationMode.FLIPPED -> if (landscape) R.string.orientation_portrait else R.string.orientation_landscape
        }
    }

    fun restoreOrientation(mode: OrientationMode, flipped: Int) {
        orientationMode = mode
        flippedOrientation = flipped
    }

    // endregion

    // region brightness

    /** The window override, negative while following the system. */
    var brightness: Float
        get() = window.attributes.screenBrightness
        set(value) {
            val attributes = window.attributes
            attributes.screenBrightness = value
            window.attributes = attributes
        }

    fun currentBrightness(): Float {
        if (brightness >= 0) return brightness
        val system = Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128)
        return (system / 255f).coerceIn(0.01f, 1f)
    }

    // endregion

    // region picture-in-picture

    val pipSupported: Boolean
        get() = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private var pipState: Any? = null

    private fun params(playing: Boolean, autoEnter: Boolean, aspect: Float, source: Rect?): PictureInPictureParams {
        // The system refuses anything outside this range.
        val ratio = (if (aspect > 0) aspect else 16f / 9).coerceIn(0.42f, 2.38f)
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
            .setActions(
                listOf(
                    action(R.drawable.ic_replay_10, R.string.back_10, PlaybackActions.BACK),
                    if (playing) {
                        action(R.drawable.ic_pause, R.string.pause, PlaybackActions.TOGGLE)
                    } else {
                        action(R.drawable.ic_play, R.string.play, PlaybackActions.TOGGLE)
                    },
                    action(R.drawable.ic_forward_10, R.string.forward_10, PlaybackActions.FORWARD),
                ),
            )
        if (source != null) builder.setSourceRectHint(source)
        if (Build.VERSION.SDK_INT >= 31) builder.setAutoEnterEnabled(autoEnter)
        return builder.build()
    }

    private fun action(icon: Int, title: Int, action: String): RemoteAction {
        val text = activity.getString(title)
        return RemoteAction(Icon.createWithResource(activity, icon), text, text, PlaybackActions.pending(activity, action))
    }

    fun updatePip(playing: Boolean, autoEnter: Boolean, aspect: Float, source: Rect?) {
        if (!pipSupported) return
        val state = listOf(playing, autoEnter, aspect, source?.flattenToString())
        if (state == pipState) return
        pipState = state
        runCatching { activity.setPictureInPictureParams(params(playing, autoEnter, aspect, source)) }
    }

    fun enterPip(playing: Boolean, aspect: Float, source: Rect?): Boolean {
        if (!pipSupported) return false
        // Refused when the user has switched picture-in-picture off for the app.
        return runCatching {
            activity.enterPictureInPictureMode(params(playing, playing, aspect, source))
        }.getOrDefault(false)
    }

    // endregion
}
