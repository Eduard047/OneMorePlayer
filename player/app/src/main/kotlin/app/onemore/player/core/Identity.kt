package app.onemore.player.core

import java.security.MessageDigest

/** Identity of a file by what is in it: its size and a hash of its first and last [CHUNK] bytes. */
object ContentKey {
    const val CHUNK = 64 * 1024

    fun of(size: Long, head: ByteArray, tail: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256")
        digest.update(head)
        digest.update(tail)
        val hex = digest.digest().take(16).joinToString("") { (it.toInt() and 0xFF).toString(16).padStart(2, '0') }
        return "c:$size:$hex"
    }

    /** The file size inside a content key, 0 for anything else. */
    fun sizeOf(key: String): Long = key.split(':').takeIf { it.size == 3 && it[0] == "c" }?.get(1)?.toLongOrNull() ?: 0
}

/** Which stored record a video belongs to, once its content is known. */
object IdentityRules {
    /**
     * A record that may be this video. [strong] means it was found by name and size, not merely by
     * address. [content] is the content key it was last seen with, null if never read.
     */
    data class Match(val key: String, val playedAt: Long, val content: String?, val strong: Boolean)

    /** [absorb] is a second record of the same file that is to be merged into [key]. */
    data class Identity(val key: String, val absorb: String? = null, val differentFile: Boolean = false)

    /**
     * [found] is the record matched by name or address, [byContent] the one already known to hold
     * [contentId]. Without a content key, name and size remain the identity.
     */
    fun resolve(nameKey: String, contentId: String?, found: Match?, byContent: Match?): Identity {
        if (contentId == null) return Identity(found?.key ?: nameKey)
        if (byContent != null) {
            if (found == null || found.key == byContent.key) return Identity(byContent.key)
            // Never read before and of the same name and size: two records of one file.
            if (found.strong && found.content == null) {
                return if (found.playedAt > byContent.playedAt) {
                    Identity(found.key, absorb = byContent.key)
                } else {
                    Identity(byContent.key, absorb = found.key)
                }
            }
            return Identity(byContent.key)
        }
        if (found == null) return Identity(nameKey)
        // Name and size are trusted even when the bytes changed: a download may still be filling in.
        if (found.strong || found.content == null || found.content == contentId) return Identity(found.key)
        return Identity(contentId, differentFile = true)
    }
}

/** When a position may be written, and what to do when the right record turns up late. */
object SaveRules {
    /** A reader that hangs must not stop progress from being saved for ever. */
    const val IDENTITY_PATIENCE_MS = 10_000L
    private const val LATE_MS = 30_000L
    private const val NEAR_MS = 2_000L

    fun mayWrite(identityKnown: Boolean, foundByName: Boolean, waitedMs: Long): Boolean =
        identityKnown || foundByName || waitedMs >= IDENTITY_PATIENCE_MS

    sealed interface Late {
        object Keep : Late
        data class Seek(val toMs: Long) : Late

        /** Too much has been watched to jump by itself. */
        data class Offer(val toMs: Long) : Late
    }

    /**
     * The record turned out to be another one than playback started from. [resumeMs] is where that
     * record would have started.
     */
    fun late(startedMs: Long, positionMs: Long, resumeMs: Long, userMoved: Boolean, differentFile: Boolean): Late =
        when {
            userMoved -> Late.Keep
            // Only a different file takes a resume back; otherwise a position is never thrown away.
            resumeMs <= 0 -> if (differentFile && startedMs > 0) Late.Seek(0) else Late.Keep
            kotlin.math.abs(resumeMs - startedMs) < NEAR_MS -> Late.Keep
            positionMs - startedMs > LATE_MS -> Late.Offer(resumeMs)
            else -> Late.Seek(resumeMs)
        }

    /**
     * A position held back until the identity was known, against what the record already says: a
     * few seconds watched before the resume could be applied must not replace a later place.
     */
    fun merged(storedMs: Long, storedResumeMs: Long, pendingMs: Long, userMoved: Boolean): Long =
        if (!userMoved && storedResumeMs > 0 && pendingMs < LATE_MS && pendingMs < storedMs) storedMs else pendingMs
}

/**
 * Guards the saved position while a resume is on its way: nothing is written until the player has
 * been where it was sent, or the user has sent it elsewhere.
 */
class ResumeGate(private val targetMs: Long = 0) {
    var isOpen = targetMs <= 0
        private set

    fun observe(positionMs: Long) {
        if (positionMs >= targetMs - TOLERANCE_MS) isOpen = true
    }

    fun userMoved() {
        isOpen = true
    }

    private companion object {
        const val TOLERANCE_MS = 5_000L
    }
}
