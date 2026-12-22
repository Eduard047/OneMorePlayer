package app.onemore.player.ui.player

import android.content.Context
import android.graphics.Color
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.BaseAdapter
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import app.onemore.player.R
import app.onemore.player.core.Cue
import app.onemore.player.core.LineSearch
import app.onemore.player.core.formatTime
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.row

/** All subtitle lines with a search box; the line being said is highlighted. */
class LinesPanel(
    context: Context,
    private val cues: List<Cue>,
    private val shiftMs: Long,
    positionMs: Long,
    private val onPick: (Long) -> Unit,
    onClose: () -> Unit,
) : LinearLayout(context) {
    private val input = EditText(context)
    private val list = ListView(context)
    private val empty = context.label(context.getString(R.string.nothing_found), 15f, context.getColor(R.color.text_secondary))
    private var shown = LineSearch.search(cues, "")
    private var current = LineSearch.currentIndex(cues, positionMs, shiftMs)

    private val adapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = cues[shown[position]]
        override fun getItemId(position: Int) = shown[position].toLong()

        override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
            val line = convertView as? LinearLayout ?: createLine()
            val index = shown[position]
            val cue = cues[index]
            val time = line.getChildAt(0) as TextView
            val text = line.getChildAt(1) as TextView
            time.text = formatTime(cue.startMs + shiftMs)
            text.text = cue.text
            val active = index == current
            time.setTextColor(if (active) context.accent else context.getColor(R.color.text_secondary))
            text.setTextColor(if (active) context.accent else context.getColor(R.color.text))
            line.background = ripple(if (active) app.onemore.player.ui.common.rounded(0x22FF8A3D, 0) else null, 0)
            line.isSelected = active
            return line
        }
    }

    private fun createLine(): LinearLayout {
        val line = context.row(context.label("", 13f), context.label("", 16f))
        line.gravity = Gravity.CENTER_VERTICAL
        line.minimumHeight = dp(48)
        line.setPadding(dp(16), dp(8), dp(16), dp(8))
        line.getChildAt(0).layoutParams = linear(dp(64), WRAP)
        line.getChildAt(1).layoutParams = linear(0, WRAP, 1f)
        return line
    }

    init {
        orientation = VERTICAL
        isClickable = true
        input.hint = context.getString(R.string.line_search_hint)
        input.inputType = InputType.TYPE_CLASS_TEXT
        input.imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        input.setTextColor(Color.WHITE)
        input.setHintTextColor(context.getColor(R.color.text_secondary))
        input.maxLines = 1
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = filter(s.toString())
            override fun afterTextChanged(s: Editable?) = Unit
        })
        val header = context.row(input, context.iconButton(R.drawable.ic_close, R.string.close) { onClose() })
        input.layoutParams = linear(0, dp(52), 1f).margins(left = dp(12))
        addView(header, linear(MATCH, WRAP))
        empty.gravity = Gravity.CENTER
        empty.visibility = GONE
        addView(empty, linear(MATCH, WRAP).margins(top = dp(32)))
        list.adapter = adapter
        list.divider = null
        list.setOnItemClickListener { _, _, position, _ -> onPick(cues[shown[position]].startMs + shiftMs) }
        addView(list, linear(MATCH, 0, 1f))
        list.post { list.setSelectionFromTop(current.coerceAtLeast(0), list.height / 3) }
    }

    fun filter(query: String) {
        shown = LineSearch.search(cues, query)
        empty.visibility = if (shown.isEmpty()) VISIBLE else GONE
        adapter.notifyDataSetChanged()
    }

    fun update(positionMs: Long) {
        val index = LineSearch.currentIndex(cues, positionMs, shiftMs)
        if (index == current) return
        current = index
        adapter.notifyDataSetChanged()
    }

    override fun onDetachedFromWindow() {
        context.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(windowToken, 0)
        super.onDetachedFromWindow()
    }
}
