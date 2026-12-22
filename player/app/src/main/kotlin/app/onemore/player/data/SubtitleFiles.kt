package app.onemore.player.data

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import app.onemore.player.core.Cue
import app.onemore.player.core.SubtitleDecoder
import app.onemore.player.core.SubtitleParser
import java.io.ByteArrayOutputStream

data class SubtitleFile(val uri: String, val name: String, val cues: List<Cue>)

object SubtitleFiles {
    private const val MAX_BYTES = 8 * 1024 * 1024

    /** Null when the file is gone, unreadable, too large or contains no cues. Blocking. */
    fun load(context: Context, uri: String): SubtitleFile? {
        val parsed = Uri.parse(uri)
        return try {
            val bytes = context.contentResolver.openInputStream(parsed)?.use { input ->
                val out = ByteArrayOutputStream()
                val chunk = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(chunk)
                    if (n < 0) break
                    out.write(chunk, 0, n)
                    if (out.size() > MAX_BYTES) return null
                }
                out.toByteArray()
            } ?: return null
            val cues = SubtitleParser.parse(SubtitleDecoder.decode(bytes))
            if (cues.isEmpty()) null else SubtitleFile(uri, name(context, parsed), cues)
        } catch (e: Exception) {
            // Providers of other apps fail in every imaginable way.
            null
        }
    }

    private fun name(context: Context, uri: Uri): String {
        if (uri.scheme == ContentResolver.SCHEME_CONTENT) {
            runCatching {
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) c.getString(0)?.let { return it }
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/').orEmpty()
    }
}
