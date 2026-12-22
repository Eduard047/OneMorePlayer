import Foundation

public struct TimeSpan: Equatable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var length: Double { end - start }
}

/// «Без тишины»: ищет тихие места по громкости коротких окон звуковой дорожки.
public struct SilenceDetector: Sendable {
    public static let windowSeconds = 0.05
    public var thresholdDb = -42.0
    public var minimumSeconds = 0.8
    /// Запас вокруг речи, чтобы не срезать начала и концы слов.
    public var paddingSeconds = 0.15

    private var time = 0.0
    private var quietSince: Double?
    private var spans: [TimeSpan] = []

    public init() {}

    /// RMS одного окна, 0...1.
    public mutating func append(rms: Float) {
        let db = rms > 0 ? 20 * log10(Double(rms)) : -200
        if db < thresholdDb {
            if quietSince == nil { quietSince = time }
        } else {
            close(at: time)
        }
        time += Self.windowSeconds
    }

    public mutating func finish() -> [TimeSpan] {
        close(at: time)
        return spans
    }

    private mutating func close(at end: Double) {
        guard let start = quietSince else { return }
        quietSince = nil
        if end - start >= minimumSeconds {
            spans.append(TimeSpan(start: start + paddingSeconds, end: end - paddingSeconds))
        }
    }
}

public enum SilenceSkip {
    /// Куда перепрыгнуть, если позиция внутри тихого места.
    public static func span(at position: Double, in spans: [TimeSpan]) -> TimeSpan? {
        var low = 0, high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].end <= position { low = mid + 1 } else { high = mid }
        }
        guard low < spans.count else { return nil }
        let span = spans[low]
        // Не прыгаем ради долей секунды: перемотка сама занимает время.
        return position >= span.start && span.end - position > 0.3 ? span : nil
    }
}

/// «Ночной звук»: компрессор с подъёмом тихого и ограничителем.
/// Вызывается из звукового потока, поэтому без выделения памяти.
public struct NightCompressor: Sendable {
    public static let thresholdDb: Float = -28
    public static let ratio: Float = 4
    public static let makeupDb: Float = 10
    public static let ceiling: Float = 0.89

    private var envelope: Float = 0
    private var attack: Float = 0
    private var release: Float = 0

    public init(sampleRate: Double) {
        setSampleRate(sampleRate)
    }

    public mutating func setSampleRate(_ sampleRate: Double) {
        let rate = Float(max(8000, sampleRate))
        attack = exp(-1 / (0.005 * rate))
        release = exp(-1 / (0.25 * rate))
        envelope = 0
    }

    /// Усиление для очередного отсчёта по наибольшему модулю среди всех каналов.
    public mutating func gain(peak: Float) -> Float {
        let level = peak.isFinite ? abs(peak) : 0
        let k = level > envelope ? attack : release
        envelope = k * envelope + (1 - k) * level
        let db = 20 * log10(max(envelope, 1e-6))
        var gainDb = Self.makeupDb
        if db > Self.thresholdDb { gainDb -= (db - Self.thresholdDb) * (1 - 1 / Self.ratio) }
        var gain = pow(10, gainDb / 20)
        // Ограничитель: пик этого отсчёта не выходит за потолок.
        if level * gain > Self.ceiling { gain = Self.ceiling / level }
        return gain
    }
}
