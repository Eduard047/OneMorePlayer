package app.onemore.player.data

import android.content.Context
import android.content.res.AssetFileDescriptor
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import app.onemore.player.R
import app.onemore.player.core.AudioChoice
import app.onemore.player.core.ClipRules
import app.onemore.player.core.codecName
import app.onemore.player.core.formatTime
import java.nio.ByteBuffer

/** Saves a still picture to Pictures/<app name>. Blocking. */
object Snapshots {
    fun save(context: Context, bitmap: Bitmap, fileName: String): Boolean {
        var output: MediaOutput? = null
        return try {
            val target = MediaOutput.picture(context, fileName).also { output = it }
            ParcelFileDescriptor.AutoCloseOutputStream(target.open()).use {
                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
            target.commit()
            true
        } catch (e: Exception) {
            output?.discard()
            false
        }
    }
}

enum class ClipError { NO_VIDEO, UNSUPPORTED_VIDEO, UNSUPPORTED_AUDIO, FAILED }

sealed interface ClipResult {
    /** [uri] is null when the file was saved but the system has not listed it, so it cannot be shared. */
    data class Done(val uri: Uri?, val name: String, val startMs: Long, val startMoved: Boolean) : ClipResult
    data class Failed(val error: ClipError, val codec: String = "") : ClipResult
    data object Cancelled : ClipResult
}

/** What the user is told about a finished clip, on screen or after the player is gone. */
fun clipMessage(context: Context, result: ClipResult): String = when (result) {
    is ClipResult.Done -> {
        val saved = context.getString(R.string.clip_saved, context.getString(R.string.app_name))
        if (result.startMoved) {
            "$saved. " + context.getString(R.string.clip_moved, formatTime(result.startMs))
        } else {
            saved
        }
    }
    is ClipResult.Failed -> when (result.error) {
        ClipError.NO_VIDEO -> context.getString(R.string.clip_no_video)
        ClipError.UNSUPPORTED_VIDEO -> context.getString(R.string.clip_video_codec, result.codec)
        ClipError.UNSUPPORTED_AUDIO -> context.getString(R.string.clip_audio_codec, result.codec)
        ClipError.FAILED -> context.getString(R.string.clip_failed)
    }
    ClipResult.Cancelled -> context.getString(R.string.cancel)
}

/**
 * One clip to write. [audio] null takes whatever sound can be copied. [opened], when there is one,
 * is read instead of [source], whose access may be gone by now; the caller closes it.
 */
class ClipRequest(
    val source: String,
    val title: String,
    val startMs: Long,
    val endMs: Long,
    val audio: AudioChoice?,
    val opened: AssetFileDescriptor?,
)

fun interface ClipCutter {
    /** Blocking. [progress] runs from 0 to 1 on the calling thread. */
    fun cut(request: ClipRequest, cancelled: () -> Boolean, progress: (Float) -> Unit): ClipResult
}

/** Copies the encoded samples of a range into a new MP4 in Movies/<app name>. */
class MuxerClipCutter(private val context: Context) : ClipCutter {
    private class Rejected(val result: ClipResult) : Exception()

    override fun cut(request: ClipRequest, cancelled: () -> Boolean, progress: (Float) -> Unit): ClipResult {
        val startMs = request.startMs
        val endMs = request.endMs
        val extractor = MediaExtractor()
        var target: MediaOutput? = null
        var finished = false
        return try {
            val uri = Uri.parse(request.source)
            val opened = request.opened
            when {
                opened == null -> extractor.setDataSource(context, uri, null)
                opened.declaredLength < 0 -> extractor.setDataSource(opened.fileDescriptor)
                else -> extractor.setDataSource(opened.fileDescriptor, opened.startOffset, opened.declaredLength)
            }
            val (video, audio) = chooseTracks(extractor, request.audio)
            val videoFormat = extractor.getTrackFormat(video)

            // The cut can only start on a keyframe, so find the one before the requested point.
            extractor.selectTrack(video)
            extractor.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val baseUs = extractor.sampleTime
            if (baseUs < 0) throw Rejected(ClipResult.Failed(ClipError.FAILED))
            if (audio >= 0) extractor.selectTrack(audio)
            extractor.seekTo(baseUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            val name = ClipRules.fileName(request.title, baseUs / 1000, endMs)
            val output = MediaOutput.video(context, name).also { target = it }
            output.open().use { descriptor ->
                val muxer = createMuxer(output, descriptor)
                try {
                    muxer.setOrientationHint(rotation(uri, opened, videoFormat))
                    val tracks = HashMap<Int, Int>()
                    tracks[video] = addTrack(muxer, videoFormat, ClipError.UNSUPPORTED_VIDEO)
                    if (audio >= 0) {
                        tracks[audio] = addTrack(muxer, extractor.getTrackFormat(audio), ClipError.UNSUPPORTED_AUDIO)
                    }
                    muxer.start()
                    val largest = tracks.keys.maxOf { maxSampleSize(extractor.getTrackFormat(it)) }
                    val copied = copy(extractor, muxer, tracks, video, baseUs, endMs * 1000, largest, cancelled, progress)
                    muxer.stop()
                    muxer.release()
                    if (!ClipRules.isWhole(descriptor.statSize, copied)) {
                        throw Rejected(ClipResult.Failed(ClipError.FAILED))
                    }
                } finally {
                    runCatching { muxer.release() }
                }
            }
            val shared = output.commit()
            finished = true
            val saved = output.file?.name ?: name
            ClipResult.Done(shared, saved, baseUs / 1000, ClipRules.startMoved(startMs, baseUs / 1000))
        } catch (e: Rejected) {
            e.result
        } catch (e: Exception) {
            // MediaExtractor and MediaMuxer report bad input with assorted runtime exceptions.
            ClipResult.Failed(ClipError.FAILED)
        } finally {
            extractor.release()
            if (!finished) target?.discard()
        }
    }

    private fun createMuxer(output: MediaOutput, descriptor: ParcelFileDescriptor): MediaMuxer {
        val format = MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
        val file = output.file
        return if (file != null) MediaMuxer(file.path, format) else MediaMuxer(descriptor.fileDescriptor, format)
    }

    private fun maxSampleSize(format: MediaFormat): Int =
        if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0

    private fun chooseTracks(extractor: MediaExtractor, wanted: AudioChoice?): Pair<Int, Int> {
        var video = -1
        var audio = -1
        var badVideo: String? = null
        var badAudio: String? = null
        val sounds = ArrayList<Pair<Int, Pair<String, String?>>>()
        for (i in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(i)
            val mime = format.getString(MediaFormat.KEY_MIME).orEmpty()
            if (mime.startsWith("video/")) {
                if (video < 0 && ClipRules.canCopyVideo(mime, Build.VERSION.SDK_INT)) video = i else badVideo = mime
            } else if (mime.startsWith("audio/")) {
                val language = if (format.containsKey(MediaFormat.KEY_LANGUAGE)) {
                    format.getString(MediaFormat.KEY_LANGUAGE)
                } else {
                    null
                }
                sounds += i to (mime to language)
                if (audio < 0 && ClipRules.canCopyAudio(mime)) audio = i else badAudio = mime
            }
        }
        if (video < 0) {
            val error = if (badVideo == null) ClipError.NO_VIDEO else ClipError.UNSUPPORTED_VIDEO
            throw Rejected(ClipResult.Failed(error, codecName(badVideo)))
        }
        if (wanted != null) {
            // Only the track that was being listened to will do.
            val at = ClipRules.chooseAudio(sounds.map { it.second }, wanted)
            if (at == null || !ClipRules.canCopyAudio(wanted.mime)) {
                throw Rejected(ClipResult.Failed(ClipError.UNSUPPORTED_AUDIO, codecName(wanted.mime)))
            }
            return video to sounds[at].first
        }
        // A silent clip from a video that has sound would be a nasty surprise.
        if (audio < 0 && badAudio != null) {
            throw Rejected(ClipResult.Failed(ClipError.UNSUPPORTED_AUDIO, codecName(badAudio)))
        }
        return video to audio
    }

    private fun addTrack(muxer: MediaMuxer, format: MediaFormat, error: ClipError): Int = try {
        muxer.addTrack(format)
    } catch (e: RuntimeException) {
        throw Rejected(ClipResult.Failed(error, codecName(format.getString(MediaFormat.KEY_MIME))))
    }

    private fun rotation(uri: Uri, opened: AssetFileDescriptor?, format: MediaFormat): Int {
        if (format.containsKey(MediaFormat.KEY_ROTATION)) return format.getInteger(MediaFormat.KEY_ROTATION)
        val retriever = MediaMetadataRetriever()
        return try {
            when {
                opened == null -> retriever.setDataSource(context, uri)
                opened.declaredLength < 0 -> retriever.setDataSource(opened.fileDescriptor)
                else -> retriever.setDataSource(opened.fileDescriptor, opened.startOffset, opened.declaredLength)
            }
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        } catch (e: RuntimeException) {
            0
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun copy(
        extractor: MediaExtractor,
        muxer: MediaMuxer,
        tracks: Map<Int, Int>,
        video: Int,
        baseUs: Long,
        endUs: Long,
        largestSample: Int,
        cancelled: () -> Boolean,
        progress: (Float) -> Unit,
    ): Long {
        // Before Android 9 the next sample's size cannot be asked, so the buffer must be generous.
        val initial = if (Build.VERSION.SDK_INT >= 28) 1 shl 20 else 8 shl 20
        var buffer = ByteBuffer.allocateDirect(maxOf(initial, largestSample))
        val info = MediaCodec.BufferInfo()
        val open = tracks.keys.toMutableSet()
        var reported = 0f
        var copied = 0L
        while (open.isNotEmpty()) {
            if (cancelled()) throw Rejected(ClipResult.Cancelled)
            val track = extractor.sampleTrackIndex
            if (track < 0) break
            val timeUs = extractor.sampleTime
            if (timeUs >= endUs) {
                open.remove(track)
            } else if (track in open && timeUs >= baseUs) {
                if (Build.VERSION.SDK_INT >= 28) {
                    val size = extractor.sampleSize.toInt()
                    if (size > buffer.capacity()) buffer = ByteBuffer.allocateDirect(size + size / 4)
                }
                val read = extractor.readSampleData(buffer, 0)
                if (read < 0) break
                val key = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                info.set(0, read, timeUs - baseUs, if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                muxer.writeSampleData(tracks.getValue(track), buffer, info)
                copied += read
                if (track == video) {
                    val done = ((timeUs - baseUs).toFloat() / (endUs - baseUs)).coerceIn(0f, 1f)
                    if (done - reported >= 0.02f) {
                        reported = done
                        progress(done)
                    }
                }
            }
            if (!extractor.advance()) break
        }
        progress(1f)
        return copied
    }
}
