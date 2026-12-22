package app.onemore.player.ui.common

import android.app.Activity
import android.os.Build
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher

/**
 * Intercepts "back" only while there is something to close, so that the system's predictive back
 * animation works the rest of the time. Activities below API 33 call [onBackPressed].
 */
class BackHandling(private val activity: Activity, private val close: () -> Unit) {
    private var callback: Any? = null

    var active = false
        set(value) {
            if (field == value) return
            field = value
            if (Build.VERSION.SDK_INT >= 33) if (value) register() else unregister()
        }

    /** Returns true when the press was consumed. */
    fun onBackPressed(): Boolean {
        if (!active) return false
        close()
        return true
    }

    private fun register() {
        if (Build.VERSION.SDK_INT < 33) return
        val value = OnBackInvokedCallback { close() }
        activity.onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, value)
        callback = value
    }

    private fun unregister() {
        if (Build.VERSION.SDK_INT < 33) return
        (callback as? OnBackInvokedCallback)?.let { activity.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
        callback = null
    }
}
