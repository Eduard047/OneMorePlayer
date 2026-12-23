import PlayerCore
import XCTest
@testable import OneMoreMac

final class SmartTests: XCTestCase {
    /// Тихая речь, взрыв, снова тихо: пики по 10 мс.
    private var peaks: [Float] {
        .init(repeating: 0.03, count: 500) + .init(repeating: 0.98, count: 100) + .init(repeating: 0.03, count: 500)
    }

    func testGainNeverExceedsCeilingWithinLookAhead() {
        var noisy = peaks
        for i in stride(from: 7, to: noisy.count, by: 37) { noisy[i] = 1 }
        let curve = GainCurve(peaks: noisy)
        for i in noisy.indices {
            // Пик i слышен, пока стоит усиление окон от i-ahead до i+behind.
            for j in max(0, i - GainCurve.ahead)...min(noisy.count - 1, i + GainCurve.behind) {
                let out = noisy[i] * pow(10, curve.gains[j] / 20)
                XCTAssertLessThanOrEqual(out, NightCompressor.ceiling + 0.001, "окна \(i) \(j)")
            }
        }
    }

    func testGainLiftsQuietAndIsSmooth() {
        let curve = GainCurve(peaks: peaks)
        XCTAssertEqual(curve.db(at: 1), 10, accuracy: 0.1)
        XCTAssertLessThan(curve.db(at: 5.5), -1)
        for i in 1..<curve.gains.count { XCTAssertLessThanOrEqual(abs(curve.gains[i] - curve.gains[i - 1]), GainCurve.step + 0.001) }
        // Громкость выше 100 % не даёт ночному звуку разогнать дальше потолка.
        XCTAssertLessThan(curve.db(at: 5.5, userDb: 18), curve.db(at: 5.5) - 1)
    }

    func testSilentSpans() {
        var builder = AudioAnalysis.Builder()
        let loud = [Int16](repeating: 8000, count: 96000), quiet = [Int16](repeating: 3, count: 96000)
        let short = [Int16](repeating: 3, count: 48000)
        for block in [loud, quiet, quiet, loud, short, loud] { block.withUnsafeBufferPointer { builder.append($0) } }
        let result = builder.finish()
        XCTAssertEqual(result.peaks.count, 550)
        XCTAssertEqual(result.peaks[0], 8000.0 / 32768, accuracy: 0.001)
        // Две секунды тишины пропускаются (с запасом по краям), полсекунды нет.
        XCTAssertEqual(result.silences.count, 1)
        XCTAssertEqual(result.spans[0].start, 1.2, accuracy: 0.06)
        XCTAssertEqual(result.spans[0].end, 2.8, accuracy: 0.06)
    }

    func testNoticePriority() {
        var board = BannerBoard()
        board.post(.hint, duration: nil, now: 0)
        board.post(.recap, duration: 15, now: 0)
        XCTAssertEqual(board.current, .recap)
        board.post(.sleptAfter, duration: 15, now: 0)
        board.post(.returnPoint, duration: 8, now: 0)
        board.post(.skipIntro, duration: nil, now: 0)
        for kind in [BannerKind.skipIntro, .returnPoint, .sleptAfter, .recap, .hint] {
            XCTAssertEqual(board.current, kind)
            board.remove(kind, now: 1)
        }
        XCTAssertNil(board.current)
    }
}
