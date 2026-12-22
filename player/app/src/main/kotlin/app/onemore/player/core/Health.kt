package app.onemore.player.core

/** Keeps sound from disappearing without a word. */
object SoundRules {
    data class Track(
        val id: String,
        val supported: Boolean,
        val selected: Boolean,
        val isDefault: Boolean,
        val language: String?,
        val codec: String,
    )

    sealed interface Decision {
        object Fine : Decision

        /** Select [id] instead; [codec] is what could not be played. */
        data class Switch(val id: String, val codec: String) : Decision

        /** The player already took another track because the main one cannot be played. */
        data class Substituted(val codec: String) : Decision

        /** Nothing can be played: only the picture is left. */
        data class Silent(val codec: String) : Decision
    }

    /** [failed] are tracks the phone claimed to play and then could not. */
    fun decide(tracks: List<Track>, failed: Set<String>): Decision {
        if (tracks.isEmpty()) return Decision.Fine
        val playable = tracks.filter { it.supported && it.id !in failed }
        val main = tracks.firstOrNull { it.isDefault } ?: tracks.first()
        val selected = tracks.firstOrNull { it.selected }
        if (playable.isEmpty()) return Decision.Silent((selected ?: main).codec)
        if (selected == null || playable.none { it.id == selected.id }) {
            val wanted = selected ?: main
            val next = playable.firstOrNull { it.language != null && it.language == wanted.language } ?: playable.first()
            return Decision.Switch(next.id, wanted.codec)
        }
        if (selected.id != main.id && (!main.supported || main.id in failed)) return Decision.Substituted(main.codec)
        return Decision.Fine
    }
}

/** Notices, once per video, that the phone keeps dropping frames. */
class LagDetector {
    private val drops = ArrayDeque<Pair<Long, Int>>()
    private var quietUntil = 0L
    private var told = false

    /** After a jump or an opening, late frames are expected. */
    fun settle(nowMs: Long) {
        drops.clear()
        quietUntil = nowMs + SETTLE_MS
    }

    /** True exactly once, when [dropped] frames make it clear. Faster playback does not count. */
    fun add(nowMs: Long, dropped: Int, speed: Float): Boolean {
        if (told || nowMs < quietUntil) return false
        if (speed > MAX_SPEED) {
            drops.clear()
            return false
        }
        drops.addLast(nowMs to dropped)
        while (drops.isNotEmpty() && nowMs - drops.first().first > WINDOW_MS) drops.removeFirst()
        if (drops.size < 2 || drops.sumOf { it.second } < LIMIT) return false
        told = true
        return true
    }

    fun reset() {
        drops.clear()
        told = false
        quietUntil = 0
    }

    private companion object {
        const val SETTLE_MS = 3_000L
        const val WINDOW_MS = 20_000L
        const val LIMIT = 100
        const val MAX_SPEED = 1.3f
    }
}
