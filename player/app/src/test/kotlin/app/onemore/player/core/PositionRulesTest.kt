package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PositionRulesTest {
    private val a = byteArrayOf(1, 2, 3)
    private val b = byteArrayOf(4, 5, 6)

    @Test
    fun theContentKeyDependsOnSizeAndBothEnds() {
        val key = ContentKey.of(100, a, b)
        assertEquals(key, ContentKey.of(100, a.copyOf(), b.copyOf()))
        assertNotEquals(key, ContentKey.of(101, a, b))
        assertNotEquals(key, ContentKey.of(100, b, b))
        assertNotEquals(key, ContentKey.of(100, a, a))
        assertEquals(100L, ContentKey.sizeOf(key))
        assertEquals(0L, ContentKey.sizeOf("f:100:x.mp4"))
    }

    private fun match(key: String, played: Long = 0, content: String? = null, strong: Boolean = true) =
        IdentityRules.Match(key, played, content, strong)

    private fun resolve(content: String?, found: IdentityRules.Match?, byContent: IdentityRules.Match?) =
        IdentityRules.resolve("f:9:new.mp4", content, found, byContent)

    @Test
    fun withoutContentNameAndSizeRemainTheIdentity() {
        assertEquals("f:9:new.mp4", resolve(null, null, null).key)
        assertEquals("f:9:old.mp4", resolve(null, match("f:9:old.mp4"), null).key)
    }

    @Test
    fun aRenamedFileIsRecognisedByItsContent() {
        val known = match("f:9:old.mp4", content = "c:9:x", strong = false)
        assertEquals("f:9:old.mp4", resolve("c:9:x", null, known).key)
        // Found by address only, and the content says it is something else: the content wins.
        assertEquals("f:9:old.mp4", resolve("c:9:x", match("u:content://m/1", strong = false), known).key)
    }

    @Test
    fun twoRecordsOfOneFileAreMergedTheLatestSurviving() {
        val byContent = match("A", played = 10, content = "c:9:x")
        assertEquals(IdentityRules.Identity("B", absorb = "A"), resolve("c:9:x", match("B", played = 20), byContent))
        assertEquals(IdentityRules.Identity("A", absorb = "B"), resolve("c:9:x", match("B", played = 5), byContent))
    }

    @Test
    fun aFileStillBeingWrittenKeepsItsPlace() {
        // Same name and size, other bytes, as with a download that fills in.
        assertEquals("f:9:new.mp4", resolve("c:9:y", match("f:9:new.mp4", content = "c:9:x"), null).key)
    }

    @Test
    fun anAddressReusedForAnotherFileStartsAnew() {
        val result = resolve("c:9:y", match("u:content://m/1", content = "c:9:x", strong = false), null)
        assertEquals("c:9:y", result.key)
        assertTrue(result.differentFile)
    }

    @Test
    fun nothingIsWrittenBeforeTheResumeHasHappened() {
        val gate = ResumeGate(600_000)
        gate.observe(0)
        gate.observe(30_000)
        assertFalse(gate.isOpen)
        gate.observe(598_000)
        assertTrue(gate.isOpen)
        assertTrue("nothing to resume", ResumeGate(0).isOpen)
        assertTrue(ResumeGate(600_000).also { it.userMoved() }.isOpen)
    }

    @Test
    fun savingWaitsForTheIdentityButNotForEver() {
        assertTrue(SaveRules.mayWrite(identityKnown = true, foundByName = false, waitedMs = 0))
        assertTrue(SaveRules.mayWrite(identityKnown = false, foundByName = true, waitedMs = 0))
        assertFalse(SaveRules.mayWrite(identityKnown = false, foundByName = false, waitedMs = 500))
        assertTrue(SaveRules.mayWrite(identityKnown = false, foundByName = false, waitedMs = 10_000))
    }

    @Test
    fun aRecordFoundLateIsFollowedUnlessTheUserChose() {
        fun late(started: Long, position: Long, resume: Long, moved: Boolean = false, different: Boolean = false) =
            SaveRules.late(started, position, resume, moved, different)
        assertEquals(SaveRules.Late.Seek(600_000), late(0, 200, 600_000))
        assertEquals(SaveRules.Late.Keep, late(0, 200, 600_000, moved = true))
        assertEquals(SaveRules.Late.Offer(600_000), late(0, 45_000, 600_000))
        assertEquals(SaveRules.Late.Keep, late(600_500, 601_000, 600_000))
        assertEquals(SaveRules.Late.Keep, late(300_000, 300_000, 0))
        assertEquals(SaveRules.Late.Seek(0), late(300_000, 300_000, 0, different = true))
    }

    @Test
    fun aHeldBackPositionNeverReplacesALaterPlaceByAFewSeconds() {
        assertEquals(600_000, SaveRules.merged(600_000, 600_000, 3_000, userMoved = false))
        assertEquals(3_000, SaveRules.merged(600_000, 600_000, 3_000, userMoved = true))
        assertEquals(700_000, SaveRules.merged(600_000, 600_000, 700_000, userMoved = false))
        assertEquals(3_000, SaveRules.merged(0, 0, 3_000, userMoved = false))
    }

    private fun rewindAfter(pauseMs: Long, outside: Boolean = false, resumeAt: Long = 100_000): Long? {
        val rule = PauseRewind()
        rule.paused(100_000, 0, outside)
        return rule.resumed(resumeAt, pauseMs)
    }

    @Test
    fun aLongPauseStepsBackALittle() {
        assertNull(rewindAfter(59_000))
        assertEquals(97_000L, rewindAfter(60_000))
        assertEquals(95_000L, rewindAfter(600_000))
        assertEquals("a call cuts a sentence off", 95_000L, rewindAfter(5_000, outside = true))
        assertNull("frame steps during the pause", rewindAfter(700_000, resumeAt = 104_000))
    }

    @Test
    fun rewindsDoNotAddUp() {
        val rule = PauseRewind()
        rule.paused(100_000, 0, false)
        assertEquals(97_000L, rule.resumed(100_000, 70_000))
        rule.paused(98_000, 71_000, false)
        assertEquals("never further back than the first time", 97_000L, rule.resumed(98_000, 140_000))
        rule.paused(120_000, 200_000, false)
        assertEquals(117_000L, rule.resumed(120_000, 270_000))
    }

    @Test
    fun aChosenPlaceIsNotSteppedBackFrom() {
        val rule = PauseRewind()
        rule.paused(100_000, 0, false)
        rule.reset()
        assertNull(rule.resumed(100_000, 700_000))
    }
}
