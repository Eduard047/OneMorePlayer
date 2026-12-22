import Foundation

public enum ResumeRules {
    public static let minimumPosition = 10.0
    public static let minimumRemaining = 15.0
    public static let watchedShare = 0.95
    public static let saveEvery = 5.0

    /// С какого места продолжать, или nil: начинать сначала.
    public static func resumePosition(saved: Double, duration: Double) -> Double? {
        guard saved.isFinite, duration.isFinite, duration > 0 else { return nil }
        guard saved > minimumPosition, duration - saved > minimumRemaining, saved / duration < watchedShare else {
            return nil
        }
        return saved
    }

    public static func isWatched(position: Double, duration: Double) -> Bool {
        guard duration.isFinite, duration > 0 else { return false }
        if position / duration >= watchedShare { return true }
        return position > minimumPosition && duration - position <= minimumRemaining
    }
}

public enum SpeedRules {
    public static let minimum = 0.25
    public static let maximum = 4.0
    public static let step = 0.05
    public static let presets: [Double] = [0.5, 1, 1.25, 1.5, 2, 3]

    public static func snap(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        let stepped = (value / step).rounded() * step
        return min(maximum, max(minimum, (stepped * 100).rounded() / 100))
    }

    public static func isNormal(_ value: Double) -> Bool {
        abs(value - 1) < 0.001
    }
}

/// Повтор отрезка A–B.
public struct ABLoop: Equatable, Sendable {
    public private(set) var a: Double?
    public private(set) var b: Double?

    public init() {}

    public var isComplete: Bool { a != nil && b != nil }

    public mutating func setA(_ position: Double) {
        a = position
        if let end = b, end - position < 1 { b = nil }
    }

    /// false, если B не позже A хотя бы на секунду.
    @discardableResult
    public mutating func setB(_ position: Double) -> Bool {
        guard let start = a, position - start >= 1 else { return false }
        b = position
        return true
    }

    public mutating func clear() {
        a = nil
        b = nil
    }

    /// Куда прыгнуть, когда дошли до конца отрезка.
    /// `stopAtEnd`: таймер сна «До конца видео». B в самом конце тогда не повторяется, иначе конца не будет.
    public func jumpTarget(position: Double, duration: Double = .infinity, stopAtEnd: Bool = false) -> Double? {
        guard let start = a, let end = b, position >= end else { return nil }
        if stopAtEnd && end >= duration - 0.5 { return nil }
        return start
    }
}

public enum EndAction: String, Codable, CaseIterable, Sendable {
    case next, repeatOne, stop
}
