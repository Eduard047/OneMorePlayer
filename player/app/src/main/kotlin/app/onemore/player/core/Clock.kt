package app.onemore.player.core

/** Time source, injected so that tests decide what "now" is. */
interface Clock {
    /** Monotonic, for timers. */
    fun uptimeMs(): Long

    /** Wall clock, for "a day ago". */
    fun wallMs(): Long
}
