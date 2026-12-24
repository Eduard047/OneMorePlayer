package app.onemore.player.ui.library

import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import app.onemore.player.R
import app.onemore.player.data.ThumbnailLoader
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.isTablet
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.row

/** A tile together with what tapping and holding it do. */
data class Entry(val model: CardModel, val onClick: () -> Unit, val onLongClick: (() -> Unit)? = null)

/**
 * The "continue watching" strip followed by a grid. A ListView of rows, so that the strip scrolls
 * away with the grid and the column count can follow the window width.
 */
class LibraryAdapter(
    private val context: Context,
    private val thumbnails: ThumbnailLoader,
    private val entry: (Tile, Boolean) -> Entry,
) : BaseAdapter() {
    private var strip: List<VideoTile> = emptyList()
    private var grid: List<Tile> = emptyList()
    private var columns = 2
    private var cellWidth = 0

    /** Does nothing when there is nothing new. */
    fun submit(strip: List<VideoTile>, grid: List<Tile>, columns: Int, widthPx: Int) {
        val width = widthPx / columns
        if (strip === this.strip && grid === this.grid && columns == this.columns && width == cellWidth) return
        this.strip = strip
        this.grid = grid
        this.columns = columns
        cellWidth = width
        notifyDataSetChanged()
    }

    private val hasStrip get() = strip.isNotEmpty()
    private val rows get() = (grid.size + columns - 1) / columns

    /** The first tile of the list row at [position], null for the strip. */
    fun keyAt(position: Int): String? = grid.getOrNull((position - if (hasStrip) 1 else 0) * columns)?.key
        .takeUnless { hasStrip && position == 0 }

    /** The list row that holds [key], -1 when it has gone. */
    fun rowOf(key: String): Int {
        val index = grid.indexOfFirst { it.key == key }
        return if (index < 0) -1 else index / columns + if (hasStrip) 1 else 0
    }

    override fun getCount() = rows + if (hasStrip) 1 else 0
    override fun getItem(position: Int): Any = position
    override fun getItemId(position: Int) = position.toLong()
    override fun getViewTypeCount() = 2
    override fun getItemViewType(position: Int) = if (hasStrip && position == 0) 1 else 0
    override fun areAllItemsEnabled() = false
    override fun isEnabled(position: Int) = false

    override fun getView(position: Int, convertView: View?, parent: ViewGroup): View =
        if (hasStrip && position == 0) {
            stripView(convertView)
        } else {
            rowView((position - if (hasStrip) 1 else 0) * columns, convertView)
        }

    private fun rowView(first: Int, convertView: View?): View {
        val line = (convertView as? LinearLayout)?.takeIf { it.childCount == columns }
            ?: context.row(gravity = android.view.Gravity.TOP).also { row ->
                repeat(columns) { row.addView(Card(context, thumbnails), linear(0, WRAP, 1f)) }
            }
        for (i in 0 until columns) {
            val card = line.getChildAt(i) as Card
            val tile = grid.getOrNull(first + i)
            if (tile == null) {
                card.blank()
                card.visibility = View.INVISIBLE
            } else {
                card.visibility = View.VISIBLE
                bind(card, entry(tile, false), cellWidth)
            }
        }
        return line
    }

    private fun stripView(convertView: View?): View {
        val box = convertView as? LinearLayout ?: createStrip()
        val scroller = box.getChildAt(1) as HorizontalScrollView
        val cards = scroller.getChildAt(0) as LinearLayout
        while (cards.childCount > strip.size) cards.removeViewAt(cards.childCount - 1)
        // On a tablet the strip lines up with the grid under it.
        val width = if (context.isTablet) cellWidth else context.dp(STRIP_CARD_DP)
        while (cards.childCount < strip.size) cards.addView(Card(context, thumbnails), linear(width, WRAP))
        strip.forEachIndexed { index, tile ->
            val card = cards.getChildAt(index) as Card
            if (card.layoutParams.width != width) card.layoutParams = linear(width, WRAP)
            bind(card, entry(tile, true), width)
        }
        return box
    }

    private fun createStrip(): LinearLayout {
        val title = context.label(context.getString(R.string.continue_watching), 16f).bold()
        if (android.os.Build.VERSION.SDK_INT >= 28) title.isAccessibilityHeading = true
        val scroller = HorizontalScrollView(context)
        scroller.isHorizontalScrollBarEnabled = false
        scroller.addView(context.row(gravity = android.view.Gravity.TOP))
        val box = context.column(title, scroller)
        title.layoutParams = linear(MATCH, WRAP).margins(left = context.dp(7), top = context.dp(8))
        scroller.layoutParams = linear(MATCH, WRAP)
        return box
    }

    private fun bind(card: Card, entry: Entry, width: Int) {
        card.bind(entry.model, width.coerceAtMost(context.dp(360)))
        card.setOnClickListener { entry.onClick() }
        val long = entry.onLongClick
        card.setOnLongClickListener {
            long?.invoke()
            long != null
        }
        card.isLongClickable = long != null
    }

    private companion object {
        const val STRIP_CARD_DP = 190
    }
}
