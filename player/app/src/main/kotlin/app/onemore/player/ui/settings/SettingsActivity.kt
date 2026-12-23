package app.onemore.player.ui.settings

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import app.onemore.player.R
import app.onemore.player.core.EndAction
import app.onemore.player.core.Feature
import app.onemore.player.data.Settings
import app.onemore.player.data.shareReport
import app.onemore.player.graph
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.padForSystemBars
import app.onemore.player.ui.common.pillButton
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.useAppLanguage

class SettingsActivity : Activity() {
    private lateinit var content: LinearLayout
    private val settings: Settings get() = graph.settings

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        useAppLanguage()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val back = iconButton(R.drawable.ic_back, R.string.back) { finish() }
        val title = label(getString(R.string.settings), 22f).bold()
        if (Build.VERSION.SDK_INT >= 28) title.isAccessibilityHeading = true
        val bar = row(back, title)
        bar.setPadding(dp(8), dp(4), dp(8), dp(4))
        bar.minimumHeight = dp(56)
        title.layoutParams = linear(0, WRAP, 1f).margins(left = dp(8))
        content = column()
        content.setPadding(0, 0, 0, dp(24))
        val scroll = ScrollView(this)
        scroll.addView(content)
        val root = column(bar, scroll)
        bar.layoutParams = linear(MATCH, WRAP)
        scroll.layoutParams = linear(MATCH, 0, 1f)
        root.setBackgroundColor(getColor(R.color.black))
        root.padForSystemBars()
        setContentView(root)
        fill()
    }

    private fun fill() {
        content.removeAllViews()
        seekStep()

        // Switches exist only for what the app does on its own.
        section(R.string.section_playback)
        toggle(R.string.autoplay_next, settings.endAction == EndAction.NEXT) { on ->
            val action = if (on) EndAction.NEXT else EndAction.STOP
            val playback = graph.playback
            if (playback != null) playback.endAction = action else settings.endAction = action
        }
        toggle(R.string.feature_recap, settings.isEnabled(Feature.RECAP)) { settings.setEnabled(Feature.RECAP, it) }
        toggle(R.string.intro_auto, settings.introAutoSkip) { settings.introAutoSkip = it }
        toggle(R.string.find_subtitles, settings.findSubtitles) { settings.findSubtitles = it }
        toggle(R.string.feature_sleep, settings.isEnabled(Feature.SLEEP_GUARD)) {
            settings.setEnabled(Feature.SLEEP_GUARD, it)
        }
        toggle(R.string.background_play, settings.background, R.string.background_summary) {
            settings.background = it
            graph.playback?.onBackgroundSettingChanged()
            if (it) askNotifications()
        }

        section(R.string.section_about)
        about()
    }

    private fun section(name: Int) {
        val title = label(getString(name), 14f, accent).bold()
        if (Build.VERSION.SDK_INT >= 28) title.isAccessibilityHeading = true
        content.addView(title, linear(MATCH, WRAP).margins(left = dp(20), top = dp(20), bottom = dp(4)))
    }

    private fun toggle(name: Int, value: Boolean, summary: Int = 0, onChange: (Boolean) -> Unit) {
        val switch = Switch(this)
        switch.text = getString(name)
        switch.textSize = 16f
        switch.setTextColor(getColor(R.color.text))
        switch.isChecked = value
        switch.minHeight = dp(52)
        switch.setPadding(dp(20), dp(6), dp(16), dp(6))
        switch.gravity = Gravity.CENTER_VERTICAL
        switch.setOnCheckedChangeListener { _, on -> onChange(on) }
        content.addView(switch, linear(MATCH, WRAP))
        if (summary != 0) {
            val text = label(getString(summary), 13f, getColor(R.color.text_secondary))
            content.addView(text, linear(MATCH, WRAP).margins(left = dp(20), right = dp(20)))
        }
    }

    private fun seekStep() {
        val name = label(getString(R.string.seek_step), 16f)
        content.addView(name, linear(MATCH, WRAP).margins(left = dp(20), top = dp(8), right = dp(20)))
        val choices = row()
        for (seconds in Settings.SEEK_STEPS) {
            val selected = settings.seekStepSec == seconds
            val text = resources.getQuantityString(R.plurals.seconds, seconds, seconds)
            val button: TextView = pillButton("$seconds", selected) {
                settings.seekStepSec = seconds
                fill()
            }
            button.contentDescription = text
            button.isSelected = selected
            button.minimumWidth = 0
            button.setPadding(0, 0, 0, 0)
            choices.addView(button, linear(0, dp(48), 1f).margins(left = dp(4), right = dp(4)))
        }
        content.addView(choices, linear(MATCH, WRAP).margins(left = dp(16), top = dp(8), right = dp(16), bottom = dp(4)))
    }

    private fun about() {
        fun line(text: String, size: Float, color: Int): View {
            val view = label(text, size, color)
            content.addView(view, linear(MATCH, WRAP).margins(left = dp(20), right = dp(20), top = dp(4)))
            return view
        }
        line(getString(R.string.app_name_full), 18f, getColor(R.color.text))
        line(getString(R.string.about_motto), 14f, getColor(R.color.text_secondary))
        val version = runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull()
        if (version != null) line(getString(R.string.about_version, version), 13f, getColor(R.color.text_secondary))
        report()
        link(R.string.privacy) { startActivity(Intent(this, PrivacyActivity::class.java)) }
        link(R.string.licenses) { startActivity(Intent(this, LicensesActivity::class.java)) }
    }

    private fun link(name: Int, open: () -> Unit) {
        val line = column(label(getString(name), 16f))
        line.setPadding(dp(20), dp(8), dp(20), dp(8))
        line.minimumHeight = dp(52)
        line.gravity = Gravity.CENTER_VERTICAL
        line.background = ripple(null, 0)
        line.isClickable = true
        line.isFocusable = true
        line.setOnClickListener { open() }
        content.addView(line, linear(MATCH, WRAP))
    }

    /** Nothing leaves the phone unless the user picks where to in the share sheet. */
    private fun report() {
        val name = label(getString(R.string.report_problem), 16f)
        val note = label(getString(R.string.report_note), 13f, getColor(R.color.text_secondary))
        val line = column(name, note)
        line.setPadding(dp(20), dp(8), dp(20), dp(8))
        line.minimumHeight = dp(52)
        line.background = ripple(null, 0)
        line.isClickable = true
        line.isFocusable = true
        line.setOnClickListener {
            val graph = graph
            graph.io.execute {
                val report = graph.reports.onDemand()
                graph.main.post {
                    if (!isDestroyed && !shareReport(this, report)) {
                        Toast.makeText(this, R.string.share_failed, Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }
        content.addView(line, linear(MATCH, WRAP).margins(top = dp(8)))
    }

    private fun askNotifications() {
        if (Build.VERSION.SDK_INT < 33 || settings.askedNotifications) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        settings.askedNotifications = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }
}
