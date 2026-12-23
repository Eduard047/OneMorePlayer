import XCTest
@testable import OneMoreMac

final class KeyMapTests: XCTestCase {
    func testNoDuplicates() {
        var keys = Set<String>()
        for b in KeyMap.bindings {
            let key = "\(b.keyCode):\(b.modifiers.intersection(KeyMap.mask).rawValue)"
            XCTAssertTrue(keys.insert(key).inserted, "клавиша занята дважды: \(b.label)")
        }
        XCTAssertEqual(Set(KeyMap.bindings.map(\.action)), Set(PlayerAction.allCases))
        XCTAssertEqual(KeyMap.bindings.count, PlayerAction.allCases.count)
    }

    func testReadyActionsHaveThreeNames() throws {
        for language in ["en", "ru", "uk"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for b in KeyMap.bindings where b.ready {
                let name = bundle.localizedString(forKey: b.nameKey, value: "?missing", table: nil)
                XCTAssertNotEqual(name, "?missing", "\(language): \(b.nameKey)")
            }
        }
    }

    func testMatchRespectsModifiersAndReadiness() {
        XCTAssertEqual(KeyMap.match(keyCode: 124, modifiers: [])?.action, .forward)
        XCTAssertEqual(KeyMap.match(keyCode: 124, modifiers: [.shift, .numericPad, .function])?.action, .forwardSmall)
        XCTAssertEqual(KeyMap.match(keyCode: 124, modifiers: .command)?.action, .nextVideo)
        XCTAssertNil(KeyMap.match(keyCode: 45, modifiers: []), "ночной звук ещё не готов")
        XCTAssertEqual(KeyMap.match(keyCode: 5, modifiers: [])?.action, .map)
        XCTAssertNil(KeyMap.match(keyCode: 13, modifiers: .command), "⌘W остаётся системе")
    }
}

final class SeekAccumulatorTests: XCTestCase {
    func testSeriesAddsUp() {
        var s = SeekAccumulator()
        XCTAssertEqual(s.add(5, position: 100, duration: 1000, now: 0), 105)
        // Движок ещё не доехал: счёт идёт от цели, а не от позиции.
        XCTAssertEqual(s.add(5, position: 100, duration: 1000, now: 0.3), 110)
        XCTAssertEqual(s.add(5, position: 101, duration: 1000, now: 0.6), 115)
        XCTAssertEqual(s.total, 15)
    }

    func testDirectionChangeAndTimeout() {
        var s = SeekAccumulator()
        _ = s.add(5, position: 100, duration: 1000, now: 0)
        XCTAssertEqual(s.add(-5, position: 105, duration: 1000, now: 0.2), 100)
        XCTAssertEqual(s.total, -5)
        XCTAssertEqual(s.add(-5, position: 200, duration: 1000, now: 5), 195)
        XCTAssertEqual(s.total, -5)
    }

    func testClamped() {
        var s = SeekAccumulator()
        XCTAssertEqual(s.add(-30, position: 10, duration: 100, now: 0), 0)
        XCTAssertEqual(s.total, -10)
        XCTAssertEqual(s.add(300, position: 0, duration: 100, now: 0.1), 100)
    }
}
