package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import kotlin.random.Random

/** Random but reproducible input: nothing throws and nothing stays switched on. */
class GestureFuzzTest {
    private class Balance {
        var hold = 0
        var scrub = 0
        var level = 0
        var pinch = 0

        fun take(commands: List<GestureCommand>) {
            for (command in commands) {
                when (command) {
                    is GestureCommand.HoldStart -> hold++
                    GestureCommand.HoldEnd -> hold--
                    GestureCommand.ScrubStart -> scrub++
                    is GestureCommand.ScrubEnd, GestureCommand.ScrubCancel -> scrub--
                    is GestureCommand.LevelStart -> level++
                    is GestureCommand.LevelEnd, is GestureCommand.LevelCancel -> level--
                    GestureCommand.PinchStart -> pinch++
                    GestureCommand.PinchEnd -> pinch--
                    else -> Unit
                }
                check(hold in 0..1 && scrub in 0..1 && level in 0..1 && pinch in 0..1) { "unbalanced after $command" }
                check(hold + scrub + level + pinch <= 1) { "two gestures at once after $command" }
            }
        }

        fun assertIdle(step: Int) {
            assertEquals("hold left on at event $step", 0, hold)
            assertEquals("scrub left on at event $step", 0, scrub)
            assertEquals("level left on at event $step", 0, level)
            assertEquals("pinch left on at event $step", 0, pinch)
        }
    }

    @Test
    fun hundredThousandRandomEvents() {
        val random = Random(20261222)
        val machine = GestureMachine()
        machine.width = 915.0
        machine.height = 412.0
        val balance = Balance()
        val down = mutableSetOf<Int>()
        var time = 0L

        fun x() = random.nextDouble(-20.0, machine.width + 20)
        fun y() = random.nextDouble(-20.0, machine.height + 20)
        val last = HashMap<Int, Pair<Double, Double>>()

        repeat(100_000) { step ->
            time += when (random.nextInt(10)) {
                0 -> random.nextLong(400, 1500)
                in 1..3 -> random.nextLong(60, 400)
                else -> random.nextLong(0, 30)
            }
            when (random.nextInt(100)) {
                in 0..17 -> {
                    val id = random.nextInt(4)
                    if (down.add(id)) {
                        last[id] = x() to y()
                        balance.take(machine.down(time, id, last.getValue(id).first, last.getValue(id).second))
                    }
                }
                in 18..55 -> if (down.isNotEmpty()) {
                    val id = down.random(random)
                    val (px, py) = last.getValue(id)
                    val jump = if (random.nextInt(5) == 0) 300.0 else 25.0
                    val next = (px + random.nextDouble(-jump, jump)) to (py + random.nextDouble(-jump, jump))
                    last[id] = next
                    balance.take(machine.move(time, id, next.first, next.second))
                }
                in 56..58 -> if (down.isNotEmpty()) {
                    balance.take(
                        machine.moveAll(time, down.map { Triple(it, x(), y()) }),
                    )
                }
                in 59..76 -> if (down.isNotEmpty()) {
                    val id = down.random(random)
                    down.remove(id)
                    balance.take(machine.up(time, id))
                }
                in 77..79 -> {
                    down.clear()
                    balance.take(machine.cancel(time))
                }
                80 -> {
                    down.clear()
                    balance.take(machine.reset(time))
                }
                81 -> machine.canHold = random.nextBoolean()
                82 -> machine.locked = random.nextInt(4) == 0
                83 -> machine.duration = if (random.nextBoolean()) Double.POSITIVE_INFINITY else random.nextDouble(0.0, 7200.0)
                // Events for fingers that are not down must be ignored.
                84 -> balance.take(machine.move(time, 9, x(), y()) + machine.up(time, 9))
                else -> balance.take(machine.tick(machine.deadline()?.takeIf { random.nextBoolean() }?.coerceAtLeast(time) ?: time))
            }
            if (down.isEmpty()) {
                balance.assertIdle(step)
                assertFalse("still manipulating at event $step", machine.isManipulating)
            }
        }
        for (id in down.toList()) balance.take(machine.up(time + 1, id))
        balance.take(machine.reset(time + 2))
        balance.assertIdle(100_000)
    }
}
