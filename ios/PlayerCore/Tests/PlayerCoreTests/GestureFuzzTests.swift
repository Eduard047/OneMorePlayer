import XCTest
@testable import PlayerCore

final class GestureFuzzTests: XCTestCase {
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// Открытые жесты: каждый начатый обязан закончиться ровно один раз.
    struct Ledger {
        var scrub = false, level = false, hold = false, pinch = false
        var errors: [String] = []
        var counts: [String: Int] = [:]

        mutating func take(_ c: GestureCommand, config: GestureConfig, step: Int) {
            func open(_ flag: inout Bool, _ name: String) {
                if flag { errors.append("\(name) начат дважды") }
                flag = true
                counts[name, default: 0] += 1
            }
            func need(_ flag: Bool, _ name: String) {
                if !flag { errors.append("\(name) без начала") }
            }
            switch c {
            case .scrubStart: open(&scrub, "scrub")
            case .scrubMove(let d, _): need(scrub, "scrubMove"); if !d.isFinite { errors.append("delta") }
            case .scrubEnd(let d): need(scrub, "scrubEnd"); scrub = false; if d == 0 || !d.isFinite { errors.append("пустой scrubEnd") }
            case .scrubCancel: need(scrub, "scrubCancel"); scrub = false
            case .levelStart: open(&level, "level")
            case .levelMove(_, let d): need(level, "levelMove"); if !d.isFinite { errors.append("level delta") }
            case .levelEnd, .levelCancel: need(level, "levelEnd"); level = false
            case .holdStart(let s): open(&hold, "hold"); if s != config.holdSpeed { errors.append("holdStart speed") }
            case .holdSpeed(let s): need(hold, "holdSpeed"); if !config.speeds.contains(s) { errors.append("speed") }
            case .holdEnd: need(hold, "holdEnd"); hold = false
            case .pinchStart: open(&pinch, "pinch")
            case .pinchMove(let s, _, _): need(pinch, "pinchMove"); if !(s >= 0 && s.isFinite) { errors.append("scale") }
            case .pinchEnd: need(pinch, "pinchEnd"); pinch = false
            case .seekBy(_, let s, let total):
                counts["seek", default: 0] += 1
                if s != step || total < step || total % step != 0 { errors.append("seekBy \(total)") }
            case .seekSeriesEnd: counts["series", default: 0] += 1
            case .toggleControls: counts["toggle", default: 0] += 1
            case .twoFingerTap: counts["two", default: 0] += 1
            case .lockedTap: counts["locked", default: 0] += 1
            }
        }

        var allClosed: Bool { !scrub && !level && !hold && !pinch }
    }

    func testRandomEventsNeverStick() {
        var rng = SplitMix(state: 20261222)
        var engine = GestureEngine(width: 915, height: 412)
        var ledger = Ledger()
        var down = Set<Int>()
        var positions: [Int: (x: Double, y: Double)] = [:]
        var time = 0.0
        var events = 0

        func take(_ commands: [GestureCommand]) {
            for c in commands { ledger.take(c, config: engine.config, step: engine.config.step) }
        }

        while events < 100_000 {
            events += 1
            // Паузы разной длины: быстрые касания, удержания, долгие перерывы.
            let gap = Int.random(in: 0..<100, using: &rng)
            time += gap < 70 ? Double.random(in: 1...40, using: &rng)
                : gap < 95 ? Double.random(in: 100...500, using: &rng) : Double.random(in: 700...1500, using: &rng)

            if down.isEmpty && Int.random(in: 0..<50, using: &rng) == 0 {
                engine.locked = Int.random(in: 0..<4, using: &rng) == 0
                engine.canHold = Bool.random(using: &rng)
                engine.duration = [Double.infinity, 4, 60, 5400].randomElement(using: &rng)!
            }

            let id = Int.random(in: 0..<3, using: &rng)
            let roll = Int.random(in: 0..<100, using: &rng)
            if roll < 2 {
                take(engine.feed(TouchInput(phase: .cancel, time: time)))
                down = []
                XCTAssertTrue(ledger.allClosed, "после cancel что-то осталось открытым, событие \(events)")
            } else if roll < 6 {
                take(engine.tick(time))
            } else if !down.contains(id) {
                // Чаще один палец, иногда второй и третий.
                if !down.isEmpty && Int.random(in: 0..<4, using: &rng) != 0 {
                    take(engine.tick(time))
                } else {
                    let p = (x: Double.random(in: 0...915, using: &rng), y: Double.random(in: 0...412, using: &rng))
                    positions[id] = p
                    down.insert(id)
                    take(engine.feed(TouchInput(phase: .down, time: time, id: id, x: p.x, y: p.y)))
                }
            } else if roll < 55 {
                down.remove(id)
                let p = positions[id]!
                take(engine.feed(TouchInput(phase: .up, time: time, id: id, x: p.x, y: p.y)))
            } else {
                var p = positions[id]!
                let reach: Double = Int.random(in: 0..<3, using: &rng) == 0 ? 150 : 8
                p.x = min(915, max(0, p.x + Double.random(in: -reach...reach, using: &rng)))
                p.y = min(412, max(0, p.y + Double.random(in: -reach...reach, using: &rng)))
                positions[id] = p
                take(engine.feed(TouchInput(phase: .move, time: time, id: id, x: p.x, y: p.y)))
            }

            if down.isEmpty {
                XCTAssertTrue(ledger.allClosed, "пальцев нет, а жест открыт, событие \(events)")
            }
            if !ledger.errors.isEmpty {
                XCTFail("событие \(events): \(ledger.errors)")
                return
            }
        }

        for id in down.sorted() {
            time += 10
            take(engine.feed(TouchInput(phase: .up, time: time, id: id)))
        }
        take(engine.tick(time + 5000))
        XCTAssertTrue(ledger.allClosed)
        XCTAssertTrue(ledger.errors.isEmpty, "\(ledger.errors)")
        XCTAssertNil(engine.deadline)
        XCTAssertEqual(events, 100_000)
        // Проверка, что случайность действительно доходит до всех жестов.
        for name in ["scrub", "level", "hold", "pinch", "seek", "series", "toggle", "two", "locked"] {
            XCTAssertGreaterThan(ledger.counts[name] ?? 0, 0, name)
        }
    }
}
