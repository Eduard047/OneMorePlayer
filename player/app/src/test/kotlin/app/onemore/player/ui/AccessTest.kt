package app.onemore.player.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_DENIED
import android.os.Looper
import android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS
import app.onemore.player.core.permissionDialogBlocked
import app.onemore.player.ui.library.LibraryActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class AccessTest {
    private fun library(harness: Harness): LibraryActivity {
        val activity = Robolectric.buildActivity(LibraryActivity::class.java).setup().get()
        shadowOf(Looper.getMainLooper()).idle()
        harness.idle(500)
        return activity
    }

    /** Taps «Разрешить» and answers no, with the given reason to explain before and after. */
    private fun refuse(harness: Harness, activity: LibraryActivity, before: Boolean, after: Boolean): Intent? {
        val packages = shadowOf(harness.app.packageManager)
        fun rationale(show: Boolean) {
            packages.setShouldShowRequestPermissionRationale(Manifest.permission.READ_MEDIA_VIDEO, show)
            packages.setShouldShowRequestPermissionRationale(Manifest.permission.READ_EXTERNAL_STORAGE, show)
        }
        rationale(before)
        activity.byText("Разрешить").performClick()
        val asked = shadowOf(activity).lastRequestedPermission
        // Robolectric records the request itself as a started screen.
        shadowOf(activity).nextStartedActivity
        rationale(after)
        activity.onRequestPermissionsResult(
            asked.requestCode,
            asked.requestedPermissions,
            IntArray(asked.requestedPermissions.size) { PERMISSION_DENIED },
        )
        harness.idle(100)
        return shadowOf(activity).nextStartedActivity
    }

    @Test
    fun onlyARefusalWithoutADialogCountsAsBlocked() {
        assertFalse("dismissed the first time", permissionDialogBlocked(false, false, false))
        assertFalse("first refusal", permissionDialogBlocked(false, false, true))
        assertFalse("dismissed after a refusal", permissionDialogBlocked(true, true, true))
        assertFalse("second refusal", permissionDialogBlocked(true, true, false))
        assertTrue("no dialog any more", permissionDialogBlocked(true, false, false))
    }

    @Test
    fun theButtonOpensTheSettingsOnceTheDialogStopsShowing() {
        val harness = Harness()
        harness.graph.settings.videoAccessRefused = false
        val activity = library(harness)
        assertNull("dismissed", refuse(harness, activity, before = false, after = false))
        assertNull("first refusal", refuse(harness, activity, before = false, after = true))
        assertNull("second refusal", refuse(harness, activity, before = true, after = false))
        assertEquals(ACTION_APPLICATION_DETAILS_SETTINGS, refuse(harness, activity, before = false, after = false)?.action)
    }

    @Test
    fun allowingForgetsTheRefusal() {
        val harness = Harness()
        harness.graph.settings.videoAccessRefused = true
        harness.grantVideos()
        library(harness)
        assertFalse(harness.graph.settings.videoAccessRefused)
    }

    @Test
    fun partialAccessWithNothingChosenAsksToChoose() {
        // Partial access exists from Android 14.
        if (android.os.Build.VERSION.SDK_INT < 34) return
        val harness = Harness()
        shadowOf(harness.app).grantPermissions(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        harness.videos.videos = emptyList()
        val activity = library(harness)
        val texts = activity.visibleTexts()
        assertTrue(texts.toString(), "Видео не выбраны" in texts)
        assertTrue(texts.toString(), "Выберите видео, которые показывать." in texts)
        assertFalse(texts.toString(), "Нет видео" in texts)
        activity.byText("Выбрать ещё").performClick()
        assertTrue(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED in shadowOf(activity).lastRequestedPermission.requestedPermissions)
        harness.shot(activity, "library_partial_empty")
    }
}
