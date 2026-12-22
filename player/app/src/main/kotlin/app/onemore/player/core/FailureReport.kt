package app.onemore.player.core

import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The last things the player did, kept in memory. Only words the app itself chose go in here:
 * never a file name, a path or an exception message.
 */
class Journal(private val capacity: Int = 40) {
    private class Line(val atMs: Long, val text: String)

    private val lines = ArrayDeque<Line>()

    @Volatile var videoDecoder: String? = null

    @Volatile var audioDecoder: String? = null

    @Synchronized
    fun add(atMs: Long, text: String) {
        lines.addLast(Line(atMs, text))
        while (lines.size > capacity) lines.removeFirst()
    }

    /** Oldest first, each with how long before [nowMs] it happened. */
    @Synchronized
    fun lines(nowMs: Long): List<String> = lines.map { "-${(nowMs - it.atMs) / 1000} с  ${it.text}" }
}

/**
 * A short text about what went wrong. It is built so that nothing personal can get in: exception
 * messages, which may carry paths and names, are left out altogether.
 */
object FailureReport {
    private const val MAX_FRAMES = 30
    private const val MAX_CAUSES = 4
    private const val MAX_LENGTH = 12_000

    /** A codec, decoder or error code name, cut down to what such a name may contain. */
    fun word(value: String): String = value.filter { it.isLetterOrDigit() || it in " ._-+()" }.take(60)

    /** Class names and code places of an exception and its causes. */
    fun trace(error: Throwable): String = buildString {
        val seen = ArrayList<Throwable>()
        var current: Throwable? = error
        while (current != null && seen.size < MAX_CAUSES && seen.none { it === current }) {
            if (seen.isNotEmpty()) append("Причина: ")
            append(current.javaClass.name).append('\n')
            val frames = current.stackTrace
            for (frame in frames.take(MAX_FRAMES)) {
                append("  ").append(frame.className).append('.').append(frame.methodName)
                append('(').append(frame.fileName ?: "?").append(':').append(frame.lineNumber).append(")\n")
            }
            if (frames.size > MAX_FRAMES) append("  … ещё ").append(frames.size - MAX_FRAMES).append('\n')
            seen += current
            current = current.cause
        }
    }

    /** [device] names the app, the system and the phone; empty parts are left out. */
    fun build(device: String, journal: Journal, nowMs: Long, errors: List<String>, crash: Throwable?): String =
        buildString {
            append(device).append('\n')
            append("Декодер видео: ").append(journal.videoDecoder?.let(::word) ?: "—").append('\n')
            append("Декодер звука: ").append(journal.audioDecoder?.let(::word) ?: "—").append('\n')
            if (crash != null) append("\nСбой:\n").append(trace(crash))
            val recent = journal.lines(nowMs)
            if (recent.isNotEmpty()) {
                append("\nПоследние события:\n")
                recent.takeLast(20).forEach { append(it).append('\n') }
            }
            if (errors.isNotEmpty()) {
                append("\nОшибки воспроизведения:\n")
                errors.forEach { append(it).append('\n') }
            }
        }.take(MAX_LENGTH)
}

/** The few small files behind the report, in the app's private storage. Blocking. */
class ReportFiles(private val directory: File) {
    private val fresh get() = File(directory, "crash-new.txt")
    private val seen get() = File(directory, "crash.txt")
    private val errorFile get() = File(directory, "errors.txt")

    fun writeCrash(text: String) {
        directory.mkdirs()
        fresh.writeText(text)
    }

    /** True once after a crash: from then on it counts as an old one. */
    fun takeNewCrash(): Boolean {
        if (!fresh.isFile) return false
        seen.delete()
        return fresh.renameTo(seen)
    }

    fun lastCrash(): String? = runCatching {
        listOf(fresh, seen).firstOrNull { it.isFile }?.readText()
    }.getOrNull()

    fun errors(): List<String> = runCatching { errorFile.readLines() }.getOrDefault(emptyList())

    fun addError(line: String) {
        runCatching {
            directory.mkdirs()
            errorFile.writeText((errors() + line).takeLast(MAX_ERRORS).joinToString("\n"))
        }
    }

    private companion object {
        const val MAX_ERRORS = 10
    }
}

/**
 * Saves a report and then lets the system handle the crash as it always does. It does nothing
 * else, and a failure inside it, or a second crash meanwhile, goes straight to the system.
 */
class CrashHandler(
    val previous: Thread.UncaughtExceptionHandler?,
    private val save: (Throwable) -> Unit,
) : Thread.UncaughtExceptionHandler {
    private val entered = AtomicBoolean()

    override fun uncaughtException(thread: Thread, error: Throwable) {
        try {
            if (entered.compareAndSet(false, true)) save(error)
        } catch (ignored: Throwable) {
            // Out of memory or a full disk: there is no report then.
        } finally {
            previous?.uncaughtException(thread, error)
        }
    }
}
