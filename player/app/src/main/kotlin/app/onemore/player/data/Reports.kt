package app.onemore.player.data

import android.content.Context
import android.content.Intent
import android.os.Build
import java.io.File
import app.onemore.player.R
import app.onemore.player.core.CrashHandler
import app.onemore.player.core.FailureReport
import app.onemore.player.core.Journal
import app.onemore.player.core.ReportFiles

/** The report about a failure: written on a crash or on demand, sent only by the user. */
class Reports(context: Context, private val journal: Journal, private val now: () -> Long) {
    private val app = context.applicationContext
    private val files = ReportFiles(app.noBackupFilesDir)

    /** Asked in advance, so that the crash handler has nothing to look up. */
    private val device: String = run {
        val info = runCatching { app.packageManager.getPackageInfo(app.packageName, 0) }.getOrNull()
        @Suppress("DEPRECATION")
        val code = info?.let { if (Build.VERSION.SDK_INT >= 28) it.longVersionCode else it.versionCode.toLong() }
        "One More ${info?.versionName} ($code)\n" +
            "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})\n" +
            "${Build.MANUFACTURER} ${Build.MODEL}"
    }

    /** [alsoOnCrash] runs first and on its own: a report that cannot be written does not stop it. */
    fun installCrashHandler(alsoOnCrash: () -> Unit = {}) {
        var previous = Thread.getDefaultUncaughtExceptionHandler()
        // Once only, however often the application object is created.
        while (previous is CrashHandler) previous = previous.previous
        Thread.setDefaultUncaughtExceptionHandler(
            CrashHandler(previous) { error ->
                runCatching { alsoOnCrash() }
                files.writeCrash(FailureReport.build(device, journal, now(), emptyList(), error))
            },
        )
    }

    fun takeNewCrash(): Boolean = files.takeNewCrash()

    fun lastCrash(): String? = files.lastCrash()

    /** For the line in Settings: the phone as it is now, with the last crash if there was one. */
    fun onDemand(): String {
        val current = FailureReport.build(device, journal, now(), files.errors(), null)
        val crash = files.lastCrash() ?: return current
        return "$current\nПрошлый сбой:\n$crash"
    }

    /** Blocking: call from a background thread. */
    fun rememberError(line: String) = files.addError(line)
}

/** Counts the crashes that came within seconds of a launch, one after another. */
class LaunchGuard(context: Context, private val now: () -> Long) {
    private val file = File(context.noBackupFilesDir, "early_crashes")
    private var startedAt = now()
    private var started = false

    /** Twice in a row: the next launch shows the screen that depends on nothing. */
    val tripped: Boolean get() = count() >= 2

    private fun count() = runCatching { file.readText().trim().toInt() }.getOrDefault(0)

    /** The library is coming up. True the first time in this process: the seconds count from here. */
    fun starting(): Boolean {
        if (started) return false
        started = true
        startedAt = now()
        return true
    }

    fun crashed() {
        if (now() - startedAt < EARLY_MS) file.writeText((count() + 1).toString()) else survived()
    }

    fun survived() {
        file.delete()
    }

    companion object {
        const val EARLY_MS = 10_000L
    }
}

/** Hands [report] to the system's share sheet; false when nothing can take it. */
fun shareReport(context: Context, report: String): Boolean {
    val title = context.getString(R.string.report_problem)
    val send = Intent(Intent.ACTION_SEND)
        .setType("text/plain")
        .putExtra(Intent.EXTRA_SUBJECT, title)
        .putExtra(Intent.EXTRA_TEXT, report)
    return runCatching { context.startActivity(Intent.createChooser(send, title)) }.isSuccess
}
