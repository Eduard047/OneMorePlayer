package app.onemore.player.ui.player

import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.view.Gravity
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.view.ViewGroup
import android.widget.AbsListView
import android.widget.BaseAdapter
import android.widget.FrameLayout
import android.widget.GridView
import android.widget.ImageView
import android.widget.LinearLayout
import app.onemore.player.R
import app.onemore.player.core.FilmMap
import app.onemore.player.core.formatTime
import app.onemore.player.data.FrameLoader
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.isTablet
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded
import app.onemore.player.ui.common.row

/** A grid of frames over the whole video; a tap jumps there and a pinch changes the density. */
class FilmMapPanel(
    context: Context,
    private val frames: FrameLoader,
    private val durationMs: Long,
    private val positionMs: Long,
    private val furthestMs: Long,
    private val bookmarks: List<Long>,
    startDensity: Int,
    private val onDensity: (Int) -> Unit,
    private val onPick: (Long) -> Unit,
    onClose: () -> Unit,
) : LinearLayout(context) {
    var density = if (startDensity in FilmMap.DENSITIES) startDensity else FilmMap.DEFAULT_DENSITY
        private set
    private var times = FilmMap.times(durationMs, density)
    private val grid = GridView(context)
    private var pinch = 1f

    @Volatile private var gone = false

    private val scaler = ScaleGestureDetector(
        context,
        object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
                pinch = 1f
                return true
            }

            override fun onScale(detector: ScaleGestureDetector): Boolean {
                pinch *= detector.scaleFactor
                val next = FilmMap.densityAfterPinch(density, pinch)
                if (next != density) {
                    setDensity(next)
                    pinch = 1f
                }
                return true
            }
        },
    )

    private val adapter = object : BaseAdapter() {
        override fun getCount() = times.size
        override fun getItem(position: Int) = times[position]
        override fun getItemId(position: Int) = position.toLong()

        override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
            val cell = convertView as? Cell ?: Cell()
            cell.bind(position)
            return cell
        }
    }

    init {
        orientation = VERTICAL
        isClickable = true
        val title = context.label(context.getString(R.string.film_map), 18f).bold()
        val now = context.label(context.getString(R.string.film_map_current, formatTime(positionMs)), 13f, context.getColor(R.color.text_secondary))
        val titles = LinearLayout(context)
        titles.orientation = VERTICAL
        titles.addView(title)
        titles.addView(now)
        // Pinching is the quick way; the buttons make it reachable without it.
        val fewer = context.label("−", 24f).bold()
        val more = context.label("+", 24f).bold()
        for ((button, description, factor) in listOf(
            Triple(fewer, R.string.frames_fewer, FilmMap.PINCH_STEP),
            Triple(more, R.string.frames_more, 1 / FilmMap.PINCH_STEP),
        )) {
            button.gravity = Gravity.CENTER
            button.minWidth = dp(48)
            button.minHeight = dp(48)
            button.background = ripple(null, dp(24))
            button.contentDescription = context.getString(description)
            button.isClickable = true
            button.isFocusable = true
            button.setOnClickListener { setDensity(FilmMap.densityAfterPinch(density, factor)) }
        }
        val header = context.row(titles, fewer, more, context.iconButton(R.drawable.ic_close, R.string.close) { onClose() })
        titles.layoutParams = linear(0, WRAP, 1f).margins(left = dp(16))
        addView(header, linear(MATCH, WRAP))

        grid.adapter = adapter
        grid.horizontalSpacing = dp(6)
        grid.verticalSpacing = dp(6)
        grid.setPadding(dp(12), dp(4), dp(12), dp(12))
        grid.clipToPadding = false
        grid.selector = android.graphics.drawable.ColorDrawable(Color.TRANSPARENT)
        addView(grid, linear(MATCH, 0, 1f))
        updateColumns()
        grid.post { grid.setSelection(FilmMap.cellAt(positionMs, durationMs, density)) }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        gone = false
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        gone = true
    }

    fun setDensity(value: Int) {
        if (value == density) return
        val top = times.getOrNull(grid.firstVisiblePosition) ?: 0L
        density = value
        times = FilmMap.times(durationMs, density)
        onDensity(value)
        updateColumns()
        adapter.notifyDataSetChanged()
        grid.setSelection(FilmMap.cellAt(top, durationMs, density))
    }

    private val columns: Int
        get() {
            val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            return when (density) {
                12 -> if (landscape) 4 else 2
                24 -> if (landscape) 6 else 3
                else -> if (landscape) 8 else 4
            }
        }

    private fun updateColumns() {
        grid.numColumns = columns
    }

    /** A tablet shows all the frames at once, as large as the window takes them. */
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (context.isTablet) fit(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun fit(width: Int, height: Int) {
        val header = getChildAt(0)
        val inside = width - paddingLeft - paddingRight
        header.measure(
            MeasureSpec.makeMeasureSpec(inside, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        val gap = dp(6)
        val edge = dp(12)
        val across = inside - 2 * edge
        val down = height - paddingTop - paddingBottom - header.measuredHeight - dp(4) - edge
        val (count, cell) = FilmMap.fit(times.size, across, down, gap)
        // Too small to make anything out: keep the usual columns and scroll.
        if (cell < dp(140)) {
            grid.numColumns = columns
            grid.setPadding(edge, dp(4), edge, edge)
            return
        }
        val rows = (times.size + count - 1) / count
        val side = edge + (across - count * cell - (count - 1) * gap) / 2
        val spare = down - rows * (cell * 9 / 16) - (rows - 1) * gap
        grid.numColumns = count
        grid.setPadding(side, dp(4) + maxOf(0, spare / 2), side, edge)
    }

    override fun onConfigurationChanged(newConfig: Configuration?) {
        super.onConfigurationChanged(newConfig)
        updateColumns()
        adapter.notifyDataSetChanged()
    }

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
        scaler.onTouchEvent(event)
        // Once a second finger is down this is a pinch, not a scroll or a tap.
        return event.pointerCount > 1
    }

    @Suppress("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        scaler.onTouchEvent(event)
        return true
    }

    private inner class Cell : FrameLayout(context) {
        private val image = ImageView(context)
        private val caption = context.label("", 12f)
        private val watched = View(context)
        private val mark = ImageView(context)
        @Volatile private var time = -1L

        init {
            layoutParams = AbsListView.LayoutParams(MATCH, WRAP)
            image.scaleType = ImageView.ScaleType.CENTER_CROP
            image.setBackgroundColor(context.getColor(R.color.surface_high))
            addView(image, frame(MATCH, MATCH))
            caption.setShadowLayer(dp(3).toFloat(), 0f, 0f, Color.BLACK)
            addView(caption, frame(WRAP, WRAP, Gravity.BOTTOM or Gravity.END).margins(right = dp(5), bottom = dp(5)))
            watched.setBackgroundColor(context.accent)
            addView(watched, frame(0, dp(3), Gravity.BOTTOM or Gravity.START))
            mark.setImageResource(R.drawable.ic_bookmark)
            mark.imageTintList = android.content.res.ColorStateList.valueOf(context.accent)
            addView(mark, frame(dp(18), dp(18), Gravity.TOP or Gravity.END).margins(top = dp(3), right = dp(3)))
            isClickable = true
            isFocusable = true
            setOnClickListener { onPick(time) }
        }

        fun bind(index: Int) {
            val value = times[index]
            val current = index == FilmMap.cellAt(positionMs, durationMs, density)
            foreground = if (current) {
                rounded(Color.TRANSPARENT, dp(2)).also { it.setStroke(dp(3), context.accent) }
            } else {
                ripple(null, 0)
            }
            isSelected = current
            val end = durationMs * (index + 1) / density
            mark.visibility = if (bookmarks.any { it >= value && it < end }) VISIBLE else GONE
            caption.text = formatTime(value)
            contentDescription = context.getString(R.string.film_map_frame, formatTime(value))
            if (time != value) {
                time = value
                image.setImageBitmap(frames.cached(value))
            }
            // Frame 0 is often black; a second in says more about the video.
            // Not "is attached": a cell is bound before the grid attaches it.
            frames.load(value, wanted = { time == value && !gone }) { bitmap ->
                if (time == value) image.setImageBitmap(bitmap)
            }
            val share = FilmMap.watched(index, density, durationMs, furthestMs)
            watched.tag = share
            requestLayout()
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val width = MeasureSpec.getSize(widthMeasureSpec)
            watched.layoutParams.width = (width * (watched.tag as? Float ?: 0f)).toInt()
            super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(width * 9 / 16, MeasureSpec.EXACTLY))
        }
    }
}
