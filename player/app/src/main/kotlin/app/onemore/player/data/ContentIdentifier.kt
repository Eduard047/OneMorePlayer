package app.onemore.player.data

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.ParcelFileDescriptor
import app.onemore.player.core.ContentKey
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel

/** Reads the identity of a file from its content. Blocking. */
fun interface ContentIdentifier {
    /** Null when the file cannot be read this way; name and size then identify it. */
    fun identify(uri: String): String?
}

class FileContentIdentifier(private val context: Context) : ContentIdentifier {
    override fun identify(uri: String): String? = try {
        val parsed = Uri.parse(uri)
        val descriptor = if (parsed.scheme == null || parsed.scheme == ContentResolver.SCHEME_FILE) {
            ParcelFileDescriptor.open(File(parsed.path.orEmpty()), ParcelFileDescriptor.MODE_READ_ONLY)
        } else {
            context.contentResolver.openFileDescriptor(parsed, "r")
        }
        descriptor?.use {
            // Pipes have no size and cannot be read at the end without reading everything.
            val size = it.statSize
            if (size <= 0) return null
            // Not closed by itself: the descriptor owns the file.
            val channel = FileInputStream(it.fileDescriptor).channel
            val length = minOf(size, ContentKey.CHUNK.toLong()).toInt()
            ContentKey.of(size, read(channel, 0, length), read(channel, size - length, length))
        }
    } catch (e: Exception) {
        // Providers of other apps fail in every imaginable way.
        null
    }

    private fun read(channel: FileChannel, from: Long, length: Int): ByteArray {
        val buffer = ByteBuffer.allocate(length)
        while (buffer.hasRemaining()) {
            val n = channel.read(buffer, from + buffer.position())
            check(n > 0) { "file ended early" }
        }
        return buffer.array()
    }
}
