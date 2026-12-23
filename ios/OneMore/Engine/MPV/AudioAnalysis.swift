import Accelerate
import Foundation
import PlayerCore

/// Что даёт один фоновый разбор звука: огибающая пиков (окна по 10 мс) и тихие места.
struct AudioAnalysis: Codable, Equatable, Sendable {
    static let rate = 48000
    static let window = 0.01
    /// Пиков в окне: 10 мс стерео.
    static let samples = 960

    var peaks: [Float]
    var silences: [[Double]]

    var spans: [TimeSpan] { silences.map { TimeSpan(start: $0[0], end: $0[1]) } }

    /// Отсчёты приходят кусками, сам звук не хранится.
    struct Builder {
        private var rest: [Int16] = []
        private var peaks: [Float] = []
        private var silence = SilenceDetector()
        private var energy: Float = 0
        private var count = 0
        private var buffer = [Float](repeating: 0, count: AudioAnalysis.samples)

        init() {
            silence.minimumSeconds = 1
            silence.paddingSeconds = 0.2
        }

        mutating func append(_ data: UnsafeBufferPointer<Int16>) {
            rest.append(contentsOf: data)
            var at = 0
            let n = vDSP_Length(AudioAnalysis.samples)
            while rest.count - at >= AudioAnalysis.samples {
                rest.withUnsafeBufferPointer { vDSP_vflt16($0.baseAddress! + at, 1, &buffer, 1, n) }
                var peak: Float = 0, squares: Float = 0
                vDSP_maxmgv(buffer, 1, &peak, n)
                vDSP_svesq(buffer, 1, &squares, n)
                peaks.append(min(1, peak / 32768))
                energy += squares / (32768 * 32768)
                count += 1
                // Тишину меряют окнами по 50 мс.
                if count == 5 {
                    silence.append(rms: (energy / Float(5 * AudioAnalysis.samples)).squareRoot())
                    energy = 0
                    count = 0
                }
                at += AudioAnalysis.samples
            }
            rest.removeFirst(at)
        }

        mutating func finish() -> AudioAnalysis {
            AudioAnalysis(peaks: peaks, silences: silence.finish().map { [$0.start, $0.end] })
        }
    }

    static func load(_ file: URL) -> AudioAnalysis? {
        (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode(AudioAnalysis.self, from: $0) }
    }

    func save(_ file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? encoder.encode(self).write(to: file, options: .atomic)
    }
}

/// «Ночной звук» заранее: та же кривая, что у NightCompressor (PlayerCore), но посчитана по огибающей.
/// Усиление никогда не больше потолок/пик с запасом вперёд и назад и меняется плавно.
struct GainCurve: Sendable {
    /// Запас в окнах: громкость меняется раз в 20 мс и доходит до уха с задержкой вывода.
    static let ahead = 15, behind = 5
    /// Наибольшее изменение за окно, дБ: без щелчков.
    static let step: Float = 0.3

    private(set) var gains: [Float] = []
    private(set) var limits: [Float] = []

    init(peaks: [Float]) {
        let n = peaks.count
        guard n > 0 else { return }
        gains = .init(repeating: 0, count: n)
        limits = .init(repeating: 0, count: n)
        let attack = Float(exp(-AudioAnalysis.window / 0.005)), release = Float(exp(-AudioAnalysis.window / 0.25))
        var envelope: Float = 0
        for i in 0..<n {
            let level = peaks[i]
            let k = level > envelope ? attack : release
            envelope = k * envelope + (1 - k) * level
            var db = NightCompressor.makeupDb
            let loud = 20 * log10(max(envelope, 1e-6))
            if loud > NightCompressor.thresholdDb { db -= (loud - NightCompressor.thresholdDb) * (1 - 1 / NightCompressor.ratio) }
            var top: Float = 1e-4
            for j in max(0, i - Self.behind)...min(n - 1, i + Self.ahead) where peaks[j] > top { top = peaks[j] }
            limits[i] = 20 * log10(NightCompressor.ceiling / top)
            gains[i] = min(db, limits[i])
        }
        // Оба прохода только убавляют, поэтому потолок сохраняется.
        for i in stride(from: n - 2, through: 0, by: -1) { gains[i] = min(gains[i], gains[i + 1] + Self.step) }
        for i in stride(from: 1, to: n, by: 1) { gains[i] = min(gains[i], gains[i - 1] + Self.step) }
    }

    /// Усиление в дБ для места в видео; громкость выше 100 % съедает часть запаса.
    func db(at time: Double, userDb: Double = 0) -> Double {
        guard !gains.isEmpty else { return 0 }
        let i = min(gains.count - 1, max(0, Int(time / AudioAnalysis.window)))
        return min(Double(gains[i]), Double(limits[i]) - max(0, userDb))
    }
}
