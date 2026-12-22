package app.onemore.player.ui.library

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.data.ThumbnailLoader
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded

/** Everything one card shows. */
data class CardModel(
    val thumbnailUri: String,
    val title: String,
    val subtitle: String,
    val duration: String = "",
    /** 0 hides the bar. */
    val progress: Float = 0f,
    val isNew: Boolean = false,
    val isFolder: Boolean = false,
)

private class Thumbnail(context: Context) : FrameLayout(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(width * 9 / 16, MeasureSpec.EXACTLY))
    }
}

/** A video or folder tile. Views are reused, so [bind] resets everything. */
class Card(context: Context, private val thumbnails: ThumbnailLoader) : LinearLayout(context) {
    private val image = ImageView(context)
    private val duration = context.label("", 12f)
    private val progress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)
    private val badge = context.label(context.getString(R.string.badge_new), 11f, context.getColor(R.color.on_accent)).bold()
    private val folder = ImageView(context)
    private val title: TextView = context.label("", 14f)
    private val subtitle = context.label("", 12f, context.getColor(R.color.text_secondary))

    init {
        orientation = VERTICAL
        val picture = Thumbnail(context)
        picture.background = rounded(context.getColor(R.color.surface_high), dp(10))
        picture.clipToOutline = true
        image.scaleType = ImageView.ScaleType.CENTER_CROP
        image.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        picture.addView(image, frame(MATCH, MATCH))
        folder.setImageResource(R.drawable.ic_folder)
        folder.imageTintList = ColorStateList.valueOf(Color.WHITE)
        folder.background = rounded(0xB3000000.toInt(), dp(16))
        folder.setPadding(dp(5), dp(5), dp(5), dp(5))
        picture.addView(folder, frame(dp(32), dp(32), Gravity.TOP or Gravity.START).margins(left = dp(6), top = dp(6)))
        badge.background = rounded(context.accent, dp(8))
        badge.setPadding(dp(8), dp(2), dp(8), dp(2))
        picture.addView(badge, frame(WRAP, WRAP, Gravity.TOP or Gravity.START).margins(left = dp(6), top = dp(6)))
        duration.background = rounded(0xCC000000.toInt(), dp(6))
        duration.setPadding(dp(5), dp(1), dp(5), dp(1))
        picture.addView(duration, frame(WRAP, WRAP, Gravity.BOTTOM or Gravity.END).margins(right = dp(6), bottom = dp(7)))
        progress.max = 1000
        progress.progressTintList = ColorStateList.valueOf(context.accent)
        progress.progressBackgroundTintList = ColorStateList.valueOf(Color.WHITE)
        picture.addView(progress, frame(MATCH, dp(4), Gravity.BOTTOM))
        addView(picture, linear(MATCH, WRAP))
        title.maxLines = 2
        title.ellipsize = android.text.TextUtils.TruncateAt.END
        addView(title, linear(MATCH, WRAP).margins(top = dp(6), left = dp(2), right = dp(2)))
        // Size and date take a second line on a narrow tile with large text.
        subtitle.maxLines = 2
        subtitle.ellipsize = android.text.TextUtils.TruncateAt.END
        addView(subtitle, linear(MATCH, WRAP).margins(top = dp(1), left = dp(2), right = dp(2)))
        setPadding(dp(5), dp(6), dp(5), dp(8))
        foreground = ripple(null, dp(10))
        isClickable = true
        isFocusable = true
    }

    private var bound: CardModel? = null
    private var boundWidth = 0

    fun bind(model: CardModel, width: Int) {
        thumbnails.bind(image, model.thumbnailUri, width, width * 9 / 16)
        // Only what changed is drawn again.
        if (model == bound && width == boundWidth) return
        bound = model
        boundWidth = width
        title.text = model.title
        subtitle.text = model.subtitle
        duration.text = model.duration
        duration.visibility = if (model.duration.isEmpty()) GONE else VISIBLE
        progress.visibility = if (model.progress > 0) VISIBLE else GONE
        progress.progress = (model.progress * 1000).toInt()
        badge.visibility = if (model.isNew) VISIBLE else GONE
        folder.visibility = if (model.isFolder) VISIBLE else GONE
        contentDescription = listOf(
            model.title,
            if (model.isNew) context.getString(R.string.badge_new) else "",
            model.duration,
            model.subtitle,
        ).filter { it.isNotEmpty() }.joinToString(", ")
    }

    /** An empty cell that keeps the last row aligned. */
    fun blank() {
        bound = null
        thumbnails.cancel(image)
        image.setImageDrawable(null)
    }
}

