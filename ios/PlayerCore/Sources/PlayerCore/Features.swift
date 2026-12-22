import Foundation

/// Заставка сериала: отмечается один раз на папку.
public struct IntroMarker: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double

    public init?(start: Double, end: Double) {
        guard start >= 0, end - start >= 2 else { return nil }
        self.start = start
        self.end = end
    }

    public func contains(_ position: Double) -> Bool {
        position >= start && position < end - 1
    }
}

/// Сам пропуск срабатывает один раз за просмотр: перемотав назад, заставку можно посмотреть.
public struct IntroSkipper: Equatable, Sendable {
    public private(set) var skipped = false

    public init() {}

    public mutating func autoSkipTarget(marker: IntroMarker?, position: Double, enabled: Bool) -> Double? {
        guard enabled, !skipped, let marker, marker.contains(position) else { return nil }
        skipped = true
        return marker.end
    }
}

/// Таймер сна с плавным затуханием («Уснул?»).
public struct SleepTimer: Equatable, Sendable {
    public enum Mode: Hashable, Sendable {
        case off
        case minutes(Int)
        case endOfVideo
    }

    public static let choices = [15, 30, 45, 60]
    public static let fadeSeconds = 60.0
    public static let extendMinutes = 15

    public private(set) var mode: Mode = .off
    private var deadline: Double = 0

    public init() {}

    public var isOn: Bool { mode != .off }

    public mutating func set(_ newMode: Mode, now: Double) {
        mode = newMode
        if case .minutes(let m) = newMode { deadline = now + Double(m) * 60 }
    }

    /// Секунды до конца. `videoLeft` это сколько реального времени осталось видео.
    public func remaining(now: Double, videoLeft: Double) -> Double? {
        switch mode {
        case .off: return nil
        case .minutes: return max(0, deadline - now)
        case .endOfVideo: return videoLeft.isFinite ? max(0, videoLeft) : nil
        }
    }

    /// Доля громкости и яркости: 1 до последней минуты, затем плавно к 0.
    public static func fade(remaining: Double) -> Double {
        min(1, max(0, remaining / fadeSeconds))
    }

    /// Касание или встряхивание во время затухания: ещё 15 минут.
    public mutating func extend(now: Double) {
        set(.minutes(Self.extendMinutes), now: now)
    }
}

public enum SleepMemory {
    /// Место, после которого пользователь, похоже, уснул.
    public static func sleptAfter(lastAction: Double, stoppedAt: Double) -> Double? {
        stoppedAt - lastAction > 60 ? lastAction : nil
    }
}

/// Встряхивание: два резких толчка за короткое время.
public struct ShakeDetector: Equatable, Sendable {
    public static let threshold = 2.0
    private var lastPeak: Double?

    public init() {}

    /// Ускорение в g, включая силу тяжести.
    public mutating func feed(x: Double, y: Double, z: Double, time: Double) -> Bool {
        guard (x * x + y * y + z * z).squareRoot() > Self.threshold else { return false }
        guard let last = lastPeak, time - last <= 0.7 else {
            lastPeak = time
            return false
        }
        if time - last < 0.1 { return false }
        lastPeak = nil
        return true
    }
}

/// «Напомнить, что было».
public enum Recap {
    public static let awaySeconds = 24.0 * 60 * 60
    public static let windowSeconds = 300.0
    public static let frames = 6

    public static func shouldOffer(lastOpened: Date?, now: Date, resumePosition: Double?) -> Bool {
        guard let lastOpened, let position = resumePosition else { return false }
        return position > 30 && now.timeIntervalSince(lastOpened) > awaySeconds
    }

    public static func times(before position: Double) -> [Double] {
        let from = max(0, position - windowSeconds)
        let span = position - from
        guard span > 0 else { return [] }
        return (0..<frames).map { from + span * Double($0) / Double(frames) }
    }
}

/// «Карта фильма».
public enum FrameMap {
    public static let densities = [12, 24, 48]

    public static func times(duration: Double, count: Int) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        return (0..<count).map { (Double($0) + 0.5) * duration / Double(count) }
    }

    /// Разведение пальцев: кадры крупнее и их меньше.
    public static func density(after current: Int, pinchScale: Double) -> Int {
        let i = densities.firstIndex(of: current) ?? 1
        if pinchScale > 1.25 { return densities[max(0, i - 1)] }
        if pinchScale < 0.8 { return densities[min(densities.count - 1, i + 1)] }
        return current
    }

    /// Клетка с текущим местом.
    public static func index(of position: Double, duration: Double, count: Int) -> Int {
        guard duration.isFinite, duration > 0, count > 0 else { return 0 }
        return min(count - 1, max(0, Int(position / duration * Double(count))))
    }
}
