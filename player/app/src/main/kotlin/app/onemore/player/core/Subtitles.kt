package app.onemore.player.core

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction

data class Cue(val startMs: Long, val endMs: Long, val text: String)

/** UTF-8, UTF-16 with a byte order mark, otherwise windows-1251. */
object SubtitleDecoder {
    fun decode(bytes: ByteArray): String {
        fun at(i: Int) = bytes.getOrNull(i)?.toInt()?.and(0xFF) ?: -1
        return when {
            at(0) == 0xEF && at(1) == 0xBB && at(2) == 0xBF -> String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
            at(0) == 0xFF && at(1) == 0xFE -> String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
            at(0) == 0xFE && at(1) == 0xFF -> String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
            else -> strictUtf8(bytes) ?: String(bytes, Charset.forName("windows-1251"))
        }
    }

    private fun strictUtf8(bytes: ByteArray): String? = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (e: CharacterCodingException) {
        null
    }
}

/** Reads SubRip and WebVTT; the two differ only in details, so one tolerant parser covers both. */
object SubtitleParser {
    private val timing = Regex(
        """^\s*((?:\d+:)?\d{1,2}:\d{1,2}[,.]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{1,2}[,.]\d{1,3}).*$""",
    )
    private val markup = Regex("""</?[a-zA-Z0-9][^<>]*>|<\d[\d:.]*>|\{\\[^}]*\}""")

    fun parse(content: String): List<Cue> {
        val lines = content.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        val cues = mutableListOf<Cue>()
        var i = 0
        while (i < lines.size) {
            val match = timing.matchEntire(lines[i])
            i++
            if (match == null) continue
            val start = parseTime(match.groupValues[1])
            val end = parseTime(match.groupValues[2])
            val text = StringBuilder()
            while (i < lines.size && lines[i].isNotBlank() && timing.matchEntire(lines[i]) == null) {
                // A missing blank line leaves the next cue's number glued to this cue.
                val isNextNumber = lines[i].trim().all { it.isDigit() } &&
                    i + 1 < lines.size && timing.matchEntire(lines[i + 1]) != null
                if (isNextNumber) break
                if (text.isNotEmpty()) text.append('\n')
                text.append(lines[i].trim())
                i++
            }
            val clean = unescape(markup.replace(text.toString(), "")).trim()
            if (clean.isNotEmpty() && end > start) cues += Cue(start, end, clean)
        }
        return cues.sortedBy { it.startMs }
    }

    private fun unescape(text: String): String = text
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&nbsp;", " ")
        .replace("&lrm;", "")
        .replace("&rlm;", "")
        .replace("&amp;", "&")

    private fun parseTime(value: String): Long {
        val parts = value.replace(',', '.').split(':')
        val seconds = parts.last().split('.')
        var ms = seconds[0].toLong() * 1000 + seconds[1].padEnd(3, '0').toLong()
        ms += parts[parts.size - 2].toLong() * 60_000
        if (parts.size == 3) ms += parts[0].toLong() * 3_600_000
        return ms
    }
}

/** External subtitle track with a user shift: positive values show the text later. */
class SubtitleTrack(val cues: List<Cue>) {
    private val longest = cues.maxOfOrNull { it.endMs - it.startMs } ?: 0L

    var shiftMs = 0L

    val isEmpty: Boolean get() = cues.isEmpty()

    fun textAt(positionMs: Long): String {
        val t = positionMs - shiftMs
        var low = 0
        var high = cues.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (cues[mid].startMs <= t) low = mid + 1 else high = mid
        }
        val active = ArrayList<String>(2)
        var i = low - 1
        while (i >= 0 && t - cues[i].startMs <= longest) {
            if (t < cues[i].endMs) active.add(cues[i].text)
            i--
        }
        active.reverse()
        return active.joinToString("\n")
    }
}
