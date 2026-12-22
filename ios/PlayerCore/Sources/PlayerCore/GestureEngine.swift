import Foundation

// Распознавание жестов плеера. Порт docs/gestures.js, поведение должно совпадать
// с образцом один в один (проверяется docs/gesture-cases.json).
// Чистая логика: без UIKit, без таймеров, без видео.
// Время в миллисекундах, координаты в пунктах (pt, они же dp в правилах).

public enum GestureSide: String, Sendable, Equatable {
    case left, right
}

public enum LevelKind: String, Sendable, Equatable {
    case brightness, volume
}

public struct EdgeInsetsValue: Sendable, Equatable {
    public var left: Double
    public var right: Double
    public var top: Double
    public var bottom: Double

    public init(left: Double, right: Double, top: Double, bottom: Double) {
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
    }

    /// Отступы не меньше системных.
    public func atLeast(_ other: EdgeInsetsValue) -> EdgeInsetsValue {
        EdgeInsetsValue(left: max(left, other.left), right: max(right, other.right),
                        top: max(top, other.top), bottom: max(bottom, other.bottom))
    }
}

public struct GestureConfig: Sendable, Equatable {
    public var step: Int = 10
    public var slop: Double = 12
    public var axisRatio: Double = 1.3
    public var axisGiveUp: Double = 28
    public var doubleTapMs: Double = 280
    public var tapMaxMs: Double = 300
    public var seriesMs: Double = 700
    public var holdMs: Double = 400
    public var holdSpeed: Double = 2
    public var speeds: [Double] = [0.5, 1, 1.5, 2, 2.5, 3]
    public var holdStepDp: Double = 56
    public var scrubSec: Double = 120
    public var levelSpan: Double = 0.7
    public var pinchSlop: Double = 18
    public var twoTapMs: Double = 300
    public var edge = EdgeInsetsValue(left: 24, right: 24, top: 32, bottom: 32)
    public var cancelTop: Double = 0.15

    public init() {}
}

public enum TouchPhase: Sendable, Equatable {
    case down, move, up, cancel
}

public struct TouchInput: Sendable, Equatable {
    public var phase: TouchPhase
    public var time: Double
    public var id: Int
    public var x: Double
    public var y: Double

    public init(phase: TouchPhase, time: Double, id: Int = 0, x: Double = 0, y: Double = 0) {
        self.phase = phase
        self.time = time
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum GestureCommand: Sendable, Equatable {
    case toggleControls
    case lockedTap
    case seekBy(side: GestureSide, step: Int, total: Int)
    case seekSeriesEnd(total: Int)
    case scrubStart
    case scrubMove(delta: Double, cancel: Bool)
    case scrubEnd(delta: Double)
    case scrubCancel
    case levelStart(LevelKind)
    case levelMove(LevelKind, delta: Double)
    case levelEnd(LevelKind)
    case levelCancel(LevelKind)
    case holdStart(speed: Double)
    case holdSpeed(speed: Double)
    case holdEnd
    case pinchStart
    case pinchMove(scale: Double, dx: Double, dy: Double)
    case pinchEnd
    case twoFingerTap
}

public struct GestureEngine {
    enum Mode: Equatable {
        case idle, press, scrub, level, hold, two, pinch, dead
    }

    private struct Finger {
        var id: Int
        var x: Double
        var y: Double
    }

    private struct Start {
        var id: Int
        var x: Double
        var y: Double
        var time: Double
    }

    private struct Series {
        var side: GestureSide
        var total: Int
        var count: Int
        var at: Double
    }

    private struct TwoFingers {
        var time: Double
        var distance: Double
        var x: Double
        var y: Double
    }

    public var width: Double
    public var height: Double
    public var config: GestureConfig
    /// Замок: касания только показывают кнопку замка.
    public var locked = false
    public var duration: Double = .infinity
    /// false на паузе: удержание не ускоряет.
    public var canHold = true

    private(set) var mode: Mode = .idle
    private var fingers: [Finger] = []
    private var pendingTap: (side: GestureSide, at: Double)?
    private var series: Series?
    private var start = Start(id: 0, x: 0, y: 0, time: 0)
    private var startedAtEdge = false
    private var base = (x: 0.0, y: 0.0)
    private var delta = 0.0
    private var willCancel = false
    private var which: LevelKind = .volume
    private var speed = 0.0
    private var two = TwoFingers(time: 0, distance: 0, x: 0, y: 0)

    public init(width: Double, height: Double, config: GestureConfig = GestureConfig()) {
        self.width = width
        self.height = height
        self.config = config
    }

    /// Есть ли прижатые пальцы.
    public var isTouching: Bool { !fingers.isEmpty }

    /// Идёт ускорение удержанием.
    public var isHolding: Bool { mode == .hold }

    public mutating func reset() {
        mode = .idle
        fingers = []
        pendingTap = nil
        series = nil
        willCancel = false
    }

    private func side(_ x: Double) -> GestureSide {
        x < width / 2 ? .left : .right
    }

    private func inEdge(_ x: Double, _ y: Double) -> Bool {
        let e = config.edge
        return x < e.left || x > width - e.right || y < e.top || y > height - e.bottom
    }

    private var scrubRange: Double {
        // Короткое видео: полная ширина не больше половины длительности.
        min(config.scrubSec, duration / 2)
    }

    private var holdPossible: Bool {
        mode == .press && !startedAtEdge && !locked && canHold
    }

    /// Когда вызвать tick() в следующий раз. nil, если ждать нечего.
    public var deadline: Double? {
        var list: [Double] = []
        if let p = pendingTap, fingers.isEmpty { list.append(p.at + config.doubleTapMs) }
        if let s = series, fingers.isEmpty { list.append(s.at + config.seriesMs) }
        if holdPossible { list.append(start.time + config.holdMs) }
        return list.min()
    }

    public mutating func tick(_ now: Double) -> [GestureCommand] {
        var out: [GestureCommand] = []
        if let p = pendingTap, fingers.isEmpty, now >= p.at + config.doubleTapMs {
            pendingTap = nil
            out.append(.toggleControls)
        }
        if let s = series, fingers.isEmpty, now >= s.at + config.seriesMs {
            out.append(.seekSeriesEnd(total: s.total))
            series = nil
        }
        if holdPossible && now >= start.time + config.holdMs {
            mode = .hold
            pendingTap = nil
            speed = config.holdSpeed
            out.append(.holdStart(speed: speed))
        }
        return out
    }

    public mutating func feed(_ e: TouchInput) -> [GestureCommand] {
        var out = tick(e.time)
        switch e.phase {
        case .down: down(e, &out)
        case .move: move(e, &out)
        case .up: up(e, &out)
        case .cancel: cancel(&out)
        }
        return out
    }

    private mutating func down(_ e: TouchInput, _ out: inout [GestureCommand]) {
        if let i = fingers.firstIndex(where: { $0.id == e.id }) {
            fingers[i] = Finger(id: e.id, x: e.x, y: e.y)
        } else {
            fingers.append(Finger(id: e.id, x: e.x, y: e.y))
        }
        if mode == .dead { return }
        if fingers.count == 1 {
            start = Start(id: e.id, x: e.x, y: e.y, time: e.time)
            startedAtEdge = inEdge(e.x, e.y)
            mode = .press
            return
        }
        if fingers.count == 2 && !locked {
            abortOne(&out)
            pendingTap = nil
            mode = .two
            let g = geometry()
            two = TwoFingers(time: e.time, distance: g.distance, x: g.x, y: g.y)
            return
        }
        if mode == .pinch { out.append(.pinchEnd) }
        mode = .dead
    }

    /// Второй палец или система прервали жест одним пальцем: ничего не применяем.
    private func abortOne(_ out: inout [GestureCommand]) {
        if mode == .scrub { out.append(.scrubCancel) }
        if mode == .level { out.append(.levelCancel(which)) }
        if mode == .hold { out.append(.holdEnd) }
    }

    private func geometry() -> (distance: Double, x: Double, y: Double) {
        let a = fingers[0], b = fingers[1]
        return (hypot(a.x - b.x, a.y - b.y), (a.x + b.x) / 2, (a.y + b.y) / 2)
    }

    private mutating func move(_ e: TouchInput, _ out: inout [GestureCommand]) {
        guard let index = fingers.firstIndex(where: { $0.id == e.id }) else { return }
        fingers[index].x = e.x
        fingers[index].y = e.y
        let c = config

        if mode == .two || mode == .pinch {
            if fingers.count < 2 { return }
            let g = geometry()
            if mode == .two {
                if abs(g.distance - two.distance) < c.pinchSlop && hypot(g.x - two.x, g.y - two.y) < c.pinchSlop {
                    return
                }
                mode = .pinch
                two = TwoFingers(time: two.time, distance: g.distance, x: g.x, y: g.y)
                out.append(.pinchStart)
                return
            }
            out.append(.pinchMove(scale: Self.round(g.distance / max(two.distance, 1), 3),
                                  dx: Self.round(g.x - two.x, 1),
                                  dy: Self.round(g.y - two.y, 1)))
            return
        }

        if e.id != start.id { return }
        let dx = e.x - start.x, dy = e.y - start.y, ax = abs(dx), ay = abs(dy)

        if mode == .press {
            let far = max(ax, ay)
            if far < c.slop { return }
            if startedAtEdge || locked {
                mode = .dead
                pendingTap = nil
                return
            }
            let clear = max(ax, ay) >= c.axisRatio * min(ax, ay)
            if !clear && far < c.axisGiveUp { return }
            pendingTap = nil
            // Отсчёт от точки, где жест узнан: картинка не прыгает на величину порога.
            base = (e.x, e.y)
            if ax >= ay {
                mode = .scrub
                delta = 0
                willCancel = false
                out.append(.scrubStart)
            } else {
                mode = .level
                which = side(start.x) == .left ? .brightness : .volume
                out.append(.levelStart(which))
            }
            return
        }

        if mode == .scrub {
            delta = Self.round((e.x - base.x) / width * scrubRange, 1)
            let top = height * c.cancelTop
            willCancel = start.y > top * 1.6 && e.y < top
            out.append(.scrubMove(delta: delta, cancel: willCancel))
        } else if mode == .level {
            out.append(.levelMove(which, delta: Self.round((base.y - e.y) / (height * c.levelSpan), 3)))
        } else if mode == .hold {
            let initial = c.speeds.firstIndex(of: c.holdSpeed) ?? -1
            let steps = (dx / c.holdStepDp).rounded(.towardZero)
            let i = min(c.speeds.count - 1, max(0, initial + Int(steps)))
            if c.speeds[i] != speed {
                speed = c.speeds[i]
                out.append(.holdSpeed(speed: speed))
            }
        }
    }

    private mutating func up(_ e: TouchInput, _ out: inout [GestureCommand]) {
        guard let index = fingers.firstIndex(where: { $0.id == e.id }) else { return }
        fingers.remove(at: index)
        let c = config
        let previous = mode

        if previous == .two {
            if fingers.isEmpty {
                if e.time - two.time <= c.twoTapMs { out.append(.twoFingerTap) }
                mode = .idle
            }
            return
        }
        if previous == .pinch {
            out.append(.pinchEnd)
            mode = fingers.isEmpty ? .idle : .dead
            return
        }
        if previous == .dead {
            if fingers.isEmpty { mode = .idle }
            return
        }
        mode = .idle

        if previous == .scrub {
            out.append(willCancel || delta == 0 ? .scrubCancel : .scrubEnd(delta: delta))
        } else if previous == .level {
            out.append(.levelEnd(which))
        } else if previous == .hold {
            out.append(.holdEnd)
        } else if previous == .press && e.time - start.time <= c.tapMaxMs {
            tap(side(start.x), e.time, &out)
        }
        willCancel = false
    }

    private mutating func tap(_ side: GestureSide, _ t: Double, _ out: inout [GestureCommand]) {
        if locked {
            out.append(.lockedTap)
            return
        }
        if var s = series {
            // Серия уже идёт: хватает одного касания. Другая половина сразу ведёт обратно.
            if s.side == side {
                s.count += 1
                s.total += config.step
            } else {
                s.side = side
                s.count = 1
                s.total = config.step
            }
            s.at = t
            series = s
            out.append(.seekBy(side: side, step: config.step, total: s.total))
            return
        }
        if let p = pendingTap, p.side == side {
            pendingTap = nil
            series = Series(side: side, total: config.step, count: 1, at: t)
            out.append(.seekBy(side: side, step: config.step, total: config.step))
            return
        }
        pendingTap = (side, t)
    }

    private mutating func cancel(_ out: inout [GestureCommand]) {
        abortOne(&out)
        if mode == .pinch { out.append(.pinchEnd) }
        fingers = []
        mode = .idle
        pendingTap = nil
        willCancel = false
    }

    /// Округление как Math.round в образце (половина вверх), без «минус нуля».
    static func round(_ value: Double, _ digits: Int) -> Double {
        let k = pow(10.0, Double(digits))
        let r = (value * k + 0.5).rounded(.down) / k
        return r == 0 ? 0 : r
    }
}
