package app.onemore.player.ui.player

import android.content.Context
import android.os.Build
import android.os.Bundle
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.accessibility.AccessibilityNodeInfo
import app.onemore.player.R
import app.onemore.player.core.Clock
import app.onemore.player.core.GestureCommand
import app.onemore.player.core.GestureConfig
import app.onemore.player.core.GestureMachine
import app.onemore.player.core.Side
import kotlin.math.max

/**
 * Turns MotionEvents into gesture commands: converts pixels to dp, keeps the edge margins in step
 * with the system gesture areas and supplies the machine's ticks. No rules live here.
 */
class GestureLayer(context: Context, private val clock: Clock) : View(context) {
    interface Host {
        fun onCommand(command: GestureCommand)

        /** Fills in what the machine must know about playback right now. */
        fun prepare(machine: GestureMachine)

        /** TalkBack activation. */
        fun onAccessibilityTap()
        fun onAccessibilitySeek(side: Side)
    }

    lateinit var host: Host
    val machine = GestureMachine()
    private val density = resources.displayMetrics.density

    /** Where the latest finger landed, in pixels, for effects that start at the finger. */
    var lastDownX = 0f
        private set
    var lastDownY = 0f
        private set

    private val ticker = Runnable {
        host.prepare(machine)
        dispatch(machine.tick(clock.uptimeMs()))
        schedule()
    }

    init {
        isClickable = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
    }

    var step: Int
        get() = machine.config.step
        set(value) {
            machine.config = machine.config.copy(step = value)
        }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        // Coordinates from before a rotation or PiP resize mean nothing now.
        cancelGestures()
        machine.width = (w / density).toDouble()
        machine.height = (h / density).toDouble()
    }

    override fun onApplyWindowInsets(insets: WindowInsets): WindowInsets {
        var left = 0
        var top = 0
        var right = 0
        var bottom = 0
        if (Build.VERSION.SDK_INT >= 30) {
            val gestures = insets.getInsetsIgnoringVisibility(
                WindowInsets.Type.systemGestures() or WindowInsets.Type.mandatorySystemGestures(),
            )
            left = gestures.left
            top = gestures.top
            right = gestures.right
            bottom = gestures.bottom
        } else if (Build.VERSION.SDK_INT >= 29) {
            @Suppress("DEPRECATION")
            val system = insets.systemGestureInsets
            @Suppress("DEPRECATION")
            val mandatory = insets.mandatorySystemGestureInsets
            left = max(system.left, mandatory.left)
            top = max(system.top, mandatory.top)
            right = max(system.right, mandatory.right)
            bottom = max(system.bottom, mandatory.bottom)
        }
        setEdges(left, top, right, bottom)
        return insets
    }

    /** System gesture insets in pixels; the minimum margins of the rules still apply. */
    fun setEdges(left: Int, top: Int, right: Int, bottom: Int) {
        val base = GestureConfig()
        machine.config = machine.config.copy(
            edgeLeft = max(base.edgeLeft, (left / density).toDouble()),
            edgeTop = max(base.edgeTop, (top / density).toDouble()),
            edgeRight = max(base.edgeRight, (right / density).toDouble()),
            edgeBottom = max(base.edgeBottom, (bottom / density).toDouble()),
        )
    }

    @Suppress("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val time = event.eventTime
        val action = event.actionMasked
        if (action == MotionEvent.ACTION_DOWN) parent?.requestDisallowInterceptTouchEvent(true)
        host.prepare(machine)
        val index = event.actionIndex
        if (action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_POINTER_DOWN) {
            lastDownX = event.getX(index)
            lastDownY = event.getY(index)
        }
        val commands = when (action) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN ->
                machine.down(time, event.getPointerId(index), dpX(event, index), dpY(event, index))
            MotionEvent.ACTION_MOVE -> machine.moveAll(
                time,
                List(event.pointerCount) { Triple(event.getPointerId(it), dpX(event, it), dpY(event, it)) },
            )
            MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_UP ->
                // Android 13 marks a finger taken back by the system, e.g. as a palm.
                if (Build.VERSION.SDK_INT >= 33 && event.flags and MotionEvent.FLAG_CANCELED != 0) {
                    machine.cancel(time)
                } else {
                    machine.up(time, event.getPointerId(index))
                }
            MotionEvent.ACTION_CANCEL -> machine.cancel(time)
            else -> emptyList()
        }
        dispatch(commands)
        schedule()
        return true
    }

    private fun dpX(event: MotionEvent, index: Int) = (event.getX(index) / density).toDouble()
    private fun dpY(event: MotionEvent, index: Int) = (event.getY(index) / density).toDouble()

    private fun dispatch(commands: List<GestureCommand>) {
        for (command in commands) host.onCommand(command)
    }

    private fun schedule() {
        removeCallbacks(ticker)
        val deadline = machine.deadline() ?: return
        postDelayed(ticker, max(0, deadline - clock.uptimeMs()))
    }

    /** Undoes whatever is running, e.g. when the screen locks or the activity pauses. */
    fun cancelGestures() {
        removeCallbacks(ticker)
        if (!::host.isInitialized) return
        dispatch(machine.reset(clock.uptimeMs()))
    }

    override fun onDetachedFromWindow() {
        cancelGestures()
        super.onDetachedFromWindow()
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        for ((id, label) in listOf(R.id.action_seek_back to R.string.back_step, R.id.action_seek_forward to R.string.forward_step)) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction(id, context.getString(label)))
        }
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (action == R.id.action_seek_back || action == R.id.action_seek_forward) {
            host.onAccessibilitySeek(if (action == R.id.action_seek_back) Side.LEFT else Side.RIGHT)
            return true
        }
        return super.performAccessibilityAction(action, arguments)
    }

    override fun performClick(): Boolean {
        super.performClick()
        host.onAccessibilityTap()
        return true
    }
}
