import Foundation

/// Чуть назад после долгой паузы, чтобы услышать последние слова ещё раз. Звонок и выдернутые
/// наушники обрывают фразу, какими бы короткими ни были. Правила те же, что на Android.
public struct PauseRewind: Equatable, Sendable {
    public static let longPause = 60.0
    public static let veryLongPause = 600.0
    public static let shortStep = 3.0
    public static let longStep = 5.0
    private static let moved = 1.0

    private var pausedAt: Double?
    private var pausedPosition = 0.0
    private var interrupted = false
    /// Самое дальнее уже услышанное место: повторные паузы не складываются.
    private var heardTo = 0.0

    public init() {}

    /// `now`: часы, которые идут и пока устройство спит.
    public mutating func paused(position: Double, now: Double, byOutside: Bool) {
        if pausedAt == nil {
            pausedAt = now
            pausedPosition = position
            interrupted = false
        }
        if byOutside { interrupted = true }
    }

    /// Откуда продолжать, или nil: с того же места.
    public mutating func resumed(position: Double, now: Double) -> Double? {
        guard let since = pausedAt else { return nil }
        pausedAt = nil
        // Шаг кадра и другие движения на паузе сделаны нарочно.
        guard abs(position - pausedPosition) <= Self.moved else { return nil }
        let pause = now - since
        let back: Double
        if interrupted || pause >= Self.veryLongPause {
            back = Self.longStep
        } else if pause >= Self.longPause {
            back = Self.shortStep
        } else {
            return nil
        }
        heardTo = max(heardTo, position)
        let target = max(0, heardTo - back)
        return target < position ? target : nil
    }

    /// Пользователь сам выбрал место: то, что было раньше, больше не считается.
    public mutating func reset() {
        pausedAt = nil
        heardTo = 0
    }
}
