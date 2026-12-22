package app.onemore.player.ui.safe

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import app.onemore.player.R
import app.onemore.player.core.ReportFiles
import app.onemore.player.data.shareReport
import app.onemore.player.ui.library.LibraryActivity

/**
 * Shown instead of the library after it crashed twice right at launch. It must come up whatever is
 * broken: no database, settings, shared views or theme of the app.
 */
class SafeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val unit = resources.displayMetrics.density
        fun dp(value: Int) = (value * unit).toInt()

        val text = TextView(this)
        text.setText(R.string.crash_notice)
        text.textSize = 18f
        text.setTextColor(Color.WHITE)
        text.gravity = Gravity.CENTER

        fun button(label: Int, onClick: () -> Unit): Button {
            val button = Button(this)
            button.setText(label)
            button.isAllCaps = false
            button.minHeight = dp(48)
            button.setOnClickListener { onClick() }
            return button
        }
        val share = button(R.string.report_share) {
            val report = ReportFiles(noBackupFilesDir).lastCrash() ?: getString(R.string.app_name)
            if (!shareReport(this, report)) Toast.makeText(this, R.string.share_failed, Toast.LENGTH_SHORT).show()
        }
        val open = button(R.string.open_app) {
            startActivity(Intent(this, LibraryActivity::class.java).putExtra(LibraryActivity.EXTRA_ANYWAY, true))
            finish()
        }

        val column = LinearLayout(this)
        column.orientation = LinearLayout.VERTICAL
        column.gravity = Gravity.CENTER
        column.setPadding(dp(24), dp(24), dp(24), dp(24))
        column.addView(text, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        for ((index, view) in listOf(share, open).withIndex()) {
            val params = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)
            params.topMargin = dp(if (index == 0) 24 else 12)
            column.addView(view, params)
        }
        val scroll = ScrollView(this)
        scroll.isFillViewport = true
        scroll.addView(column)
        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)
        root.fitsSystemWindows = true
        root.addView(scroll)
        setContentView(root)
    }
}
