package app.onemore.player.core

import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test

/**
 * The acceptance cases from the gesture rules, read unmodified from gesture-cases.json and replayed
 * against [GestureMachine].
 */
class GestureCasesTest {
    @Suppress("UNCHECKED_CAST")
    private fun file(): Map<String, Any?> {
        val stream = javaClass.classLoader!!.getResourceAsStream("gesture-cases.json")!!
        return Json.parse(stream.readBytes().toString(Charsets.UTF_8)) as Map<String, Any?>
    }

    @Suppress("UNCHECKED_CAST")
    private fun cases() = file()["cases"] as List<Map<String, Any?>>

    @Test
    fun allFortyTwoCasesPass() {
        val failures = mutableListOf<String>()
        var ran = 0
        for (case in cases()) {
            val name = case["name"] as String
            val actual = replay(case)
            @Suppress("UNCHECKED_CAST")
            val expected = case["expect"] as List<Map<String, Any?>>
            if (!same(expected, actual)) failures += "$name\n  expected $expected\n  actual   $actual"
            ran++
        }
        assertEquals("number of cases run", 42, ran)
        if (failures.isNotEmpty()) fail("${failures.size} of $ran cases failed:\n" + failures.joinToString("\n"))
    }

    @Test
    fun defaultNumbersAreTheOnesInTheFile() {
        @Suppress("UNCHECKED_CAST")
        val defaults = file()["defaults"] as Map<String, Any?>
        var config = GestureConfig()
        for ((key, value) in defaults) config = override(config, key, value)
        assertEquals(GestureConfig(), config)
    }

    @Suppress("UNCHECKED_CAST")
    private fun replay(case: Map<String, Any?>): List<Map<String, Any?>> {
        var config = GestureConfig()
        for ((key, value) in (case["config"] as Map<String, Any?>?).orEmpty()) config = override(config, key, value)
        val size = case["size"] as Map<String, Any?>
        val machine = GestureMachine(config)
        machine.width = size.number("w")
        machine.height = size.number("h")
        (case["duration"] as Double?)?.let { machine.duration = it }
        (case["canHold"] as Boolean?)?.let { machine.canHold = it }
        (case["locked"] as Boolean?)?.let { machine.locked = it }
        val commands = mutableListOf<GestureCommand>()
        for (event in case["events"] as List<List<Any?>>) {
            val type = event[0] as String
            val time = (event[1] as Double).toLong()
            commands += when (type) {
                "tick" -> machine.tick(time)
                "cancel" -> machine.cancel(time)
                else -> {
                    val x = event[2] as Double
                    val y = event[3] as Double
                    val id = (event[4] as Double).toInt()
                    when (type) {
                        "down" -> machine.down(time, id, x, y)
                        "move" -> machine.move(time, id, x, y)
                        "up" -> machine.up(time, id)
                        else -> error("unknown event $type")
                    }
                }
            }
        }
        return commands.map(::describe)
    }

    private fun Map<String, Any?>.number(key: String) = this[key] as Double

    @Suppress("UNCHECKED_CAST")
    private fun override(config: GestureConfig, key: String, value: Any?): GestureConfig {
        if (key == "speeds") return config.copy(speeds = (value as List<Double>))
        if (key == "edge") {
            val edge = value as Map<String, Any?>
            return config.copy(
                edgeLeft = edge.number("left"),
                edgeRight = edge.number("right"),
                edgeTop = edge.number("top"),
                edgeBottom = edge.number("bottom"),
            )
        }
        val n = value as Double
        return when (key) {
            "step" -> config.copy(step = n.toInt())
            "slop" -> config.copy(slop = n)
            "axisRatio" -> config.copy(axisRatio = n)
            "axisGiveUp" -> config.copy(axisGiveUp = n)
            "doubleTapMs" -> config.copy(doubleTapMs = n.toLong())
            "tapMaxMs" -> config.copy(tapMaxMs = n.toLong())
            "seriesMs" -> config.copy(seriesMs = n.toLong())
            "holdMs" -> config.copy(holdMs = n.toLong())
            "holdSpeed" -> config.copy(holdSpeed = n)
            "holdStepDp" -> config.copy(holdStepDp = n)
            "scrubSec" -> config.copy(scrubSec = n)
            "levelSpan" -> config.copy(levelSpan = n)
            "pinchSlop" -> config.copy(pinchSlop = n)
            "twoTapMs" -> config.copy(twoTapMs = n.toLong())
            "cancelTop" -> config.copy(cancelTop = n)
            else -> error("unknown config key $key")
        }
    }

    /** The command in the shape the cases use. */
    private fun describe(command: GestureCommand): Map<String, Any?> {
        fun of(type: String, vararg fields: Pair<String, Any?>) = mapOf("type" to type, *fields)
        fun Level.json() = name.lowercase()
        return when (command) {
            GestureCommand.ToggleControls -> of("toggleControls")
            is GestureCommand.SeekBy -> of(
                "seekBy",
                "side" to command.side.name.lowercase(),
                "step" to command.step.toDouble(),
                "total" to command.total.toDouble(),
            )
            is GestureCommand.SeekSeriesEnd -> of("seekSeriesEnd", "total" to command.total.toDouble())
            is GestureCommand.HoldStart -> of("holdStart", "speed" to command.speed)
            is GestureCommand.HoldSpeed -> of("holdSpeed", "speed" to command.speed)
            GestureCommand.HoldEnd -> of("holdEnd")
            GestureCommand.ScrubStart -> of("scrubStart")
            is GestureCommand.ScrubMove -> of("scrubMove", "delta" to command.delta, "cancel" to command.cancel)
            is GestureCommand.ScrubEnd -> of("scrubEnd", "delta" to command.delta)
            GestureCommand.ScrubCancel -> of("scrubCancel")
            is GestureCommand.LevelStart -> of("levelStart", "which" to command.which.json())
            is GestureCommand.LevelMove -> of("levelMove", "which" to command.which.json(), "delta" to command.delta)
            is GestureCommand.LevelEnd -> of("levelEnd", "which" to command.which.json())
            is GestureCommand.LevelCancel -> of("levelCancel", "which" to command.which.json())
            GestureCommand.PinchStart -> of("pinchStart")
            is GestureCommand.PinchMove -> of("pinchMove", "scale" to command.scale, "dx" to command.dx, "dy" to command.dy)
            GestureCommand.PinchEnd -> of("pinchEnd")
            GestureCommand.TwoFingerTap -> of("twoFingerTap")
            GestureCommand.LockedTap -> of("lockedTap")
        }
    }

    /** Exact, except that rounded decimals may differ in the last binary digits. */
    private fun same(expected: List<Map<String, Any?>>, actual: List<Map<String, Any?>>): Boolean =
        expected.size == actual.size && expected.zip(actual).all { (e, a) ->
            e.keys == a.keys && e.all { (key, value) ->
                val other = a[key]
                if (value is Double && other is Double) Math.abs(value - other) < 1e-9 else value == other
            }
        }
}
