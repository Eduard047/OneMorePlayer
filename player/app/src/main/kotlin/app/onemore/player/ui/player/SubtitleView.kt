package app.onemore.player.ui.player

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.view.View
import app.onemore.player.engine.EngineCue
import app.onemore.player.ui.common.dp
import kotlin.math.min

/** Draws external and embedded subtitles, including image based ones such as PGS. */
class SubtitleView(context: Context) : View(context) {
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val box = Paint().apply { color = 0xB0000000.toInt() }
    private val images = Paint(Paint.FILTER_BITMAP_FLAG)
    private var text: CharSequence = ""
    private var bitmaps: List<EngineCue> = emptyList()
    private var layout: StaticLayout? = null

    var scale = 1f
        set(value) {
            if (field == value) return
            field = value
            layout = null
            invalidate()
        }

    var boxed = false
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    /** Space to leave at the bottom, e.g. for the controls. */
    var lift = 0
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    /** The unzoomed picture, for placing image subtitles. */
    var picture = Rect()

    fun show(external: String, embedded: List<EngineCue>) {
        val newText: CharSequence = external.ifEmpty {
            embedded.mapNotNull { it.text }.joinToString("\n")
        }
        val newBitmaps = if (external.isEmpty()) embedded.filter { it.bitmap != null } else emptyList()
        if (newText.toString() == text.toString() && newBitmaps == bitmaps) return
        text = newText
        bitmaps = newBitmaps
        layout = null
        contentDescription = text
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        layout = null
    }

    override fun onDraw(canvas: Canvas) {
        for (cue in bitmaps) drawImage(canvas, cue)
        if (text.isEmpty()) return
        val block = layout ?: build().also { layout = it }
        val bottomMargin = maxOf(lift, (height * 0.06f).toInt())
        val x = (width - block.width) / 2f
        val y = (height - bottomMargin - block.height).toFloat().coerceAtLeast(0f)
        canvas.save()
        canvas.translate(x, y)
        if (boxed) {
            val pad = dp(6).toFloat()
            for (line in 0 until block.lineCount) {
                canvas.drawRect(
                    block.getLineLeft(line) - pad,
                    block.getLineTop(line).toFloat(),
                    block.getLineRight(line) + pad,
                    block.getLineBottom(line).toFloat(),
                    box,
                )
            }
        } else {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = paint.textSize * 0.16f
            paint.strokeJoin = Paint.Join.ROUND
            paint.color = Color.BLACK
            block.draw(canvas)
        }
        paint.style = Paint.Style.FILL
        paint.color = Color.WHITE
        block.draw(canvas)
        canvas.restore()
    }

    private fun build(): StaticLayout {
        paint.textSize = min(width, height) * 0.052f * scale
        val maxWidth = (width * 0.9f).toInt().coerceAtLeast(1)
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, maxWidth)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .build()
    }

    private fun drawImage(canvas: Canvas, cue: EngineCue) {
        val bitmap = cue.bitmap ?: return
        val area = if (picture.isEmpty) Rect(0, 0, width, height) else picture
        val w = if (cue.width > 0) cue.width * area.width() else area.width() * 0.8f
        val h = if (cue.height > 0) cue.height * area.height() else w * bitmap.height / bitmap.width
        val left = if (cue.x >= 0) area.left + cue.x * area.width() else area.centerX() - w / 2
        val top = if (cue.y >= 0) area.top + cue.y * area.height() else area.bottom - h - area.height() * 0.06f
        canvas.drawBitmap(bitmap, null, RectF(left, top, left + w, top + h), images)
    }
}
