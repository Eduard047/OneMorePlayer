import Foundation

/// Серия перемоток клавишами или двойными щелчками: значок сразу показывает сумму.
struct SeekAccumulator: Equatable {
    static let window = 0.9

    private(set) var target = 0.0
    /// Сумма в сторону серии, в секундах со знаком.
    private(set) var total = 0.0
    private var base = 0.0
    private var until = -Double.infinity

    func isActive(now: Double) -> Bool { now < until }

    /// Новая цель. При смене стороны или после паузы счёт начинается заново.
    mutating func add(_ delta: Double, position: Double, duration: Double, now: Double) -> Double {
        if !isActive(now: now) {
            target = position; base = position; total = 0
        } else if total * delta < 0 {
            base = target; total = 0
        }
        until = now + Self.window
        let upper = duration > 0 ? duration : .greatestFiniteMagnitude
        target = min(max(target + delta, 0), upper)
        total = target - base
        return target
    }

    mutating func reset() { until = -.infinity }
}
