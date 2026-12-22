package app.onemore.player.core

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Black bars burned into the picture: the share of the frame's height taken by each of the top and
 * bottom bars, and of its width by each of the side ones.
 */
data class Bars(val top: Float, val side: Float)

/**
 * Finds bars that are certainly there, from frames spread over a video. It is meant to miss rather
 * than to cut picture: bars must be black in every frame, equal on both sides, and seen with a
 * sharp edge in several different frames. A dark scene proves nothing either way.
 */
object BlackBars {
    /** Pixels in row order, as ARGB. */
    class Frame(val width: Int, val height: Int, pixels: IntArray) {
        val luma = IntArray(width * height) {
            val c = pixels[it]
            (((c shr 16) and 255) * 77 + ((c shr 8) and 255) * 150 + (c and 255) * 29) shr 8
        }
    }

    const val MIN_FRAMES = 6

    /** Frames that must show the edge, and how many of them must differ from each other. */
    private const val MIN_PROOF = 4
    private const val MIN_DIFFERENT = 3

    private const val BLACK = 26
    private const val LIT = 40

    private const val MIN_BAR = 0.04f
    private const val MAX_TOP = 0.30f
    /** A vertical video inside a wide frame leaves a third on each side. */
    private const val MAX_SIDE = 0.36f

    /** Black lines at each of the four edges. */
    private class Edges(val top: Int, val bottom: Int, val left: Int, val right: Int)

    /** Still possible after what has been seen; lets a scan stop at the first full picture. */
    fun possible(frame: Frame): Boolean {
        val edges = measure(frame)
        return min(edges.top, edges.bottom) >= frame.height * MIN_BAR ||
            min(edges.left, edges.right) >= frame.width * MIN_BAR
    }

    fun detect(frames: List<Frame>): Bars? {
        if (frames.size < MIN_FRAMES) return null
        val width = frames[0].width
        val height = frames[0].height
        if (width < 32 || height < 32 || frames.any { it.width != width || it.height != height }) return null
        val edges = frames.map(::measure)
        // The most careful frame decides: one with picture in the bar area ends it.
        val top = edges.minOf { it.top }
        val bottom = edges.minOf { it.bottom }
        val left = edges.minOf { it.left }
        val right = edges.minOf { it.right }

        val vertical = confirmed(frames, top, bottom, height, MAX_TOP) { frame, index, row ->
            val edge = edges[index]
            val at = if (row) edge.top else edge.bottom
            at <= (if (row) top else bottom) + slack(height) &&
                lit(frame, if (row) top + 1 else height - 2 - bottom, left, width - right, rows = true)
        }
        val side = confirmed(frames, left, right, width, MAX_SIDE) { frame, index, first ->
            val edge = edges[index]
            val at = if (first) edge.left else edge.right
            at <= (if (first) left else right) + slack(width) &&
                lit(frame, if (first) left + 1 else width - 2 - right, top, height - bottom, rows = false)
        }
        if (vertical == 0f && side == 0f) return null
        return Bars(vertical, side)
    }

    /** The bar share for one direction, 0 when it is not beyond doubt. */
    private fun confirmed(
        frames: List<Frame>,
        first: Int,
        last: Int,
        size: Int,
        largest: Float,
        shows: (Frame, Int, Boolean) -> Boolean,
    ): Float {
        val bar = min(first, last)
        val share = bar.toFloat() / size
        if (share < MIN_BAR || max(first, last) > size * largest || abs(first - last) > slack(size)) return 0f
        val proof = frames.filterIndexed { index, frame -> shows(frame, index, true) && shows(frame, index, false) }
        if (proof.size < MIN_PROOF) return 0f
        // One picture handed out again and again is not several frames.
        val different = ArrayList<Frame>()
        for (frame in proof) if (different.none { alike(it, frame) }) different += frame
        return if (different.size >= MIN_DIFFERENT) share else 0f
    }

    private fun slack(size: Int) = max(1, size / 50)

    private fun measure(frame: Frame): Edges {
        val w = frame.width
        val h = frame.height
        fun run(count: Int, black: (Int) -> Boolean): Int {
            var n = 0
            while (n < count && black(n)) n++
            return n
        }
        fun row(y: Int): Boolean {
            var bright = 0
            for (x in 0 until w) if (frame.luma[y * w + x] > BLACK) bright++
            return bright <= w / 100
        }
        fun column(x: Int): Boolean {
            var bright = 0
            for (y in 0 until h) if (frame.luma[y * w + x] > BLACK) bright++
            return bright <= h / 100
        }
        return Edges(
            run(h, ::row),
            run(h) { row(h - 1 - it) },
            run(w, ::column),
            run(w) { column(w - 1 - it) },
        )
    }

    /** At least half of the line just inside a bar is clearly picture. */
    private fun lit(frame: Frame, line: Int, from: Int, to: Int, rows: Boolean): Boolean {
        if (to <= from || line < 0 || line >= (if (rows) frame.height else frame.width)) return false
        var bright = 0
        for (i in from until to) {
            val index = if (rows) line * frame.width + i else i * frame.width + line
            if (frame.luma[index] > LIT) bright++
        }
        return bright * 2 >= to - from
    }

    private fun alike(a: Frame, b: Frame): Boolean {
        var sum = 0L
        for (i in a.luma.indices) sum += abs(a.luma[i] - b.luma[i])
        return sum < a.luma.size * 3L
    }
}
