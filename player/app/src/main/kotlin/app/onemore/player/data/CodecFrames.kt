package app.onemore.player.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import java.nio.ByteBuffer

/**
 * Still pictures decoded by hand, for the files the platform's retriever gets wrong. The decoder
 * stays open from one frame to the next until [idle], because a grid asks for dozens.
 */
class CodecGrabber(context: Context, uri: String) : FrameGrabber {
    private var extractor: MediaExtractor? = null
    private var format: MediaFormat? = null
    private var codec: MediaCodec? = null

    val durationMs: Long
        get() = format?.takeIf { it.containsKey(MediaFormat.KEY_DURATION) }
            ?.getLong(MediaFormat.KEY_DURATION)?.div(1000) ?: 0

    init {
        try {
            val source = MediaExtractor().also { extractor = it }
            source.setDataSource(context, Uri.parse(uri), null)
            for (index in 0 until source.trackCount) {
                val track = source.getTrackFormat(index)
                if (track.getString(MediaFormat.KEY_MIME)?.startsWith("video/") != true) continue
                source.selectTrack(index)
                format = track
                break
            }
        } catch (e: Exception) {
            close()
        }
    }

    override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap? {
        val source = extractor ?: return null
        val track = format ?: return null
        return try {
            decode(source, track, timeMs * 1000, maxWidth, maxHeight, exact).also { if (it == null) idle() }
        } catch (e: Exception) {
            // A decoder that threw is in no state to be asked again.
            idle()
            null
        } catch (e: OutOfMemoryError) {
            idle()
            null
        }
    }

    private fun decode(
        source: MediaExtractor,
        track: MediaFormat,
        targetUs: Long,
        maxWidth: Int,
        maxHeight: Int,
        exact: Boolean,
    ): Bitmap? {
        val deadline = SystemClock.elapsedRealtime() + LIMIT_MS
        val decoder = codec?.also { it.flush() } ?: start(track)
        source.seekTo(targetUs, if (exact) MediaExtractor.SEEK_TO_PREVIOUS_SYNC else MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        val info = MediaCodec.BufferInfo()
        var queued = 0
        var ended = false
        while (SystemClock.elapsedRealtime() < deadline) {
            if (!ended) {
                val index = decoder.dequeueInputBuffer(WAIT_US)
                if (index >= 0) {
                    // One keyframe and the end right behind it brings the picture out at once.
                    val size = if (!exact && queued > 0) -1 else source.readSampleData(decoder.getInputBuffer(index)!!, 0)
                    if (size < 0) {
                        decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        ended = true
                    } else {
                        decoder.queueInputBuffer(index, 0, size, source.sampleTime, 0)
                        queued++
                        source.advance()
                    }
                }
            }
            val output = decoder.dequeueOutputBuffer(info, WAIT_US)
            if (output < 0) continue
            val wanted = info.size > 0 && (!exact || info.presentationTimeUs >= targetUs - HALF_FRAME_US)
            if (wanted) {
                val picture = decoder.getOutputImage(output)?.use {
                    picture(it, track, decoder.getOutputFormat(output), maxWidth, maxHeight)
                }
                decoder.releaseOutputBuffer(output, false)
                return picture
            }
            decoder.releaseOutputBuffer(output, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return null
        }
        return null
    }

    private fun start(track: MediaFormat): MediaCodec {
        track.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
        val decoder = MediaCodec.createDecoderByType(track.getString(MediaFormat.KEY_MIME)!!)
        codec = decoder
        decoder.configure(track, null, null, 0)
        decoder.start()
        return decoder
    }

    private fun picture(image: Image, track: MediaFormat, output: MediaFormat, maxWidth: Int, maxHeight: Int): Bitmap? {
        fun value(key: String) = listOf(output, track).firstOrNull { it.containsKey(key) }?.getInteger(key)

        val transfer = value(MediaFormat.KEY_COLOR_TRANSFER)
        val high = when (image.format) {
            ImageFormat.YUV_420_888 -> false
            // Ten bits: the upper byte is the picture. HDR would need tone mapping, so no picture.
            ImageFormat.YCBCR_P010 ->
                if (transfer == MediaFormat.COLOR_TRANSFER_ST2084 || transfer == MediaFormat.COLOR_TRANSFER_HLG) {
                    return null
                } else {
                    true
                }
            else -> return null
        }
        val planes = image.planes.map {
            val data = it.buffer.duplicate()
            if (high) data.position(data.position() + 1)
            YuvPlane(data.slice(), it.rowStride, it.pixelStride)
        }
        val crop = image.cropRect
        val rotation = if (track.containsKey(MediaFormat.KEY_ROTATION)) track.getInteger(MediaFormat.KEY_ROTATION) else 0
        val turned = rotation == 90 || rotation == 270
        // Anamorphic files store narrower or wider pixels than they show.
        val sarWidth = value("sar-width") ?: 1
        val sarHeight = value("sar-height") ?: 1
        val shownWidth = crop.width() * if (sarWidth > 0 && sarHeight > 0) sarWidth.toFloat() / sarHeight else 1f
        val width = if (turned) crop.height().toFloat() else shownWidth
        val height = if (turned) shownWidth else crop.height().toFloat()
        val factor = if (maxWidth <= 0) 1f else minOf(1f, maxWidth / width, maxHeight / height)
        val outWidth = (width * factor).toInt().coerceAtLeast(1)
        val outHeight = (height * factor).toInt().coerceAtLeast(1)
        val standard = value(MediaFormat.KEY_COLOR_STANDARD)?.takeIf { it > 0 }
            ?: if (crop.height() >= 720) MediaFormat.COLOR_STANDARD_BT709 else MediaFormat.COLOR_STANDARD_BT601_NTSC
        val pixels = yuvToArgb(
            planes[0], planes[1], planes[2],
            crop.left, crop.top, crop.width(), crop.height(),
            outWidth, outHeight, rotation,
            fullRange = value(MediaFormat.KEY_COLOR_RANGE) == MediaFormat.COLOR_RANGE_FULL,
            standard = standard,
        )
        return Bitmap.createBitmap(pixels, outWidth, outHeight, Bitmap.Config.ARGB_8888)
    }

    /** Gives the decoder back; phones have few, and the player needs one. */
    override fun idle() {
        codec?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        codec = null
    }

    override fun close() {
        idle()
        runCatching { extractor?.release() }
        extractor = null
        format = null
    }

    private companion object {
        const val LIMIT_MS = 3_000L
        const val WAIT_US = 5_000L
        const val HALF_FRAME_US = 8_000L
    }
}

internal class YuvPlane(private val data: ByteBuffer, private val rowStride: Int, private val pixelStride: Int) {
    fun at(x: Int, y: Int) = data.get(y * rowStride + x * pixelStride).toInt() and 255
}

/**
 * A 4:2:0 picture straight into RGB at the wanted size, so that no full-size copy is ever made.
 * [rotation] turns it clockwise; the output size is that of the turned picture.
 */
internal fun yuvToArgb(
    luma: YuvPlane,
    blue: YuvPlane,
    red: YuvPlane,
    left: Int,
    top: Int,
    width: Int,
    height: Int,
    outWidth: Int,
    outHeight: Int,
    rotation: Int,
    fullRange: Boolean,
    standard: Int,
): IntArray {
    val (kr, kb) = when (standard) {
        MediaFormat.COLOR_STANDARD_BT709 -> 0.2126f to 0.0722f
        MediaFormat.COLOR_STANDARD_BT2020 -> 0.2627f to 0.0593f
        else -> 0.299f to 0.114f
    }
    val kg = 1 - kr - kb
    val black = if (fullRange) 0 else 16
    val lumaScale = if (fullRange) 1f else 255f / 219
    val chromaScale = if (fullRange) 1f else 255f / 224
    val redFromV = 2 * (1 - kr) * chromaScale
    val blueFromU = 2 * (1 - kb) * chromaScale
    val greenFromU = 2 * kb * (1 - kb) / kg * chromaScale
    val greenFromV = 2 * kr * (1 - kr) / kg * chromaScale

    val turned = rotation == 90 || rotation == 270
    val shownWidth = if (turned) height else width
    val shownHeight = if (turned) width else height

    fun sourceX(x: Int, y: Int) = left + when (rotation) {
        90 -> y
        180 -> width - 1 - x
        270 -> width - 1 - y
        else -> x
    }

    fun sourceY(x: Int, y: Int) = top + when (rotation) {
        90 -> height - 1 - x
        180 -> height - 1 - y
        270 -> x
        else -> y
    }

    fun light(x: Int, y: Int) = luma.at(sourceX(x, y), sourceY(x, y))

    fun channel(value: Float) = (value + 0.5f).toInt().coerceIn(0, 255)

    val pixels = IntArray(outWidth * outHeight)
    for (row in 0 until outHeight) {
        // Two taps each way, so that shrinking does not turn fine detail into noise.
        val y1 = ((4L * row + 1) * shownHeight / (4L * outHeight)).toInt()
        val y2 = ((4L * row + 3) * shownHeight / (4L * outHeight)).toInt()
        val middleY = ((2L * row + 1) * shownHeight / (2L * outHeight)).toInt()
        for (column in 0 until outWidth) {
            val x1 = ((4L * column + 1) * shownWidth / (4L * outWidth)).toInt()
            val x2 = ((4L * column + 3) * shownWidth / (4L * outWidth)).toInt()
            val middleX = ((2L * column + 1) * shownWidth / (2L * outWidth)).toInt()
            val average = (light(x1, y1) + light(x2, y1) + light(x1, y2) + light(x2, y2)) / 4f
            val y = (average - black) * lumaScale
            val chromaX = sourceX(middleX, middleY) / 2
            val chromaY = sourceY(middleX, middleY) / 2
            val u = blue.at(chromaX, chromaY) - 128
            val v = red.at(chromaX, chromaY) - 128
            val r = channel(y + redFromV * v)
            val g = channel(y - greenFromU * u - greenFromV * v)
            val b = channel(y + blueFromU * u)
            pixels[row * outWidth + column] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }
    }
    return pixels
}
