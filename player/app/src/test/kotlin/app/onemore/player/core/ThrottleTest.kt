package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ThrottleTest {
    @Test
    fun firstEventActsAtOnce() {
        assertEquals(0L, Throttle(1_000).request(0))
        assertEquals(0L, Throttle(1_000).request(50_000))
    }

    @Test
    fun burstBooksOneLaterAction() {
        val throttle = Throttle(1_000)
        assertEquals(0L, throttle.request(5_000))
        assertEquals(900L, throttle.request(5_100))
        assertNull(throttle.request(5_200))
        assertNull(throttle.request(5_999))
    }

    @Test
    fun frequentEventsActOncePerGap() {
        val throttle = Throttle(1_000)
        val actions = (0L..3_000L step 100).mapNotNull { now -> throttle.request(now)?.let { now + it } }
        assertEquals(listOf(0L, 1_000L, 2_000L, 3_000L, 4_000L), actions)
    }

    @Test
    fun actsAtOnceAgainAfterAQuietGap() {
        val throttle = Throttle(1_000)
        throttle.request(0)
        assertEquals(0L, throttle.request(2_500))
    }
}
