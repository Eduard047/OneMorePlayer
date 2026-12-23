package app.onemore.player.ui.settings

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.LinearLayout
import android.widget.ScrollView
import app.onemore.player.R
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
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.useAppLanguage

/** Address of the policy on the web. While it is empty no link is shown. */
const val PRIVACY_URL = "https://github.com/Eduard047/OneMorePlayer/blob/main/PRIVACY.md"

/** A title bar with a way back over a long text, readable without a network. */
abstract class TextPage(private val name: Int) : Activity() {
    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        useAppLanguage()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val back = iconButton(R.drawable.ic_back, R.string.back) { finish() }
        val title = label(getString(name), 22f).bold()
        if (Build.VERSION.SDK_INT >= 28) title.isAccessibilityHeading = true
        val bar = row(back, title)
        bar.setPadding(dp(8), dp(4), dp(8), dp(4))
        bar.minimumHeight = dp(56)
        title.layoutParams = linear(0, WRAP, 1f).margins(left = dp(8))

        val content = column()
        content.setPadding(dp(20), dp(8), dp(20), dp(24))
        fill(content)
        val scroll = ScrollView(this)
        scroll.addView(content)

        val root = column(bar, scroll)
        bar.layoutParams = linear(MATCH, WRAP)
        scroll.layoutParams = linear(MATCH, 0, 1f)
        root.setBackgroundColor(getColor(R.color.black))
        root.padForSystemBars()
        setContentView(root)
    }

    protected abstract fun fill(content: LinearLayout)

    protected fun paragraph(content: LinearLayout, value: CharSequence) {
        val text = label(value, 15f)
        text.setTextIsSelectable(true)
        content.addView(text, linear(MATCH, WRAP))
    }
}

/** The privacy policy. */
class PrivacyActivity : TextPage(R.string.privacy) {
    override fun fill(content: LinearLayout) {
        paragraph(content, getString(R.string.privacy_text))
        if (PRIVACY_URL.isNotEmpty()) {
            val link = label(PRIVACY_URL, 15f, accent)
            link.minHeight = dp(48)
            link.setOnClickListener { openWeb() }
            content.addView(link, linear(MATCH, WRAP).margins(top = dp(16)))
        }
    }

    /** The browser opens the page: the app itself has no network permission. */
    private fun openWeb() {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(PRIVACY_URL)))
        } catch (_: ActivityNotFoundException) {
            // No browser: the text above is the policy.
        }
    }
}

/** The libraries shipped inside the app and the licence they come under. */
class LicensesActivity : TextPage(R.string.licenses) {
    override fun fill(content: LinearLayout) {
        // Licence texts stay in English, as their authors wrote them.
        paragraph(content, resources.openRawResource(R.raw.licenses).bufferedReader().use { it.readText() })
    }
}
