import XCTest
@testable import OneMoreMac

final class TutorialTests: XCTestCase {
    func testStepsCountOnlyInOrder() {
        var t = Tutorial()
        t.pressed(.back)
        XCTAssertEqual(t.index, 0)
        for action in [PlayerAction.forward, .back, .playPauseK, .volumeUp, .replay, .fullScreen] { t.pressed(action) }
        XCTAssertTrue(t.isDone)
    }

    func testHelpListsEveryReadyAction() {
        let shown = KeyGroup.allCases.flatMap { HelpView.rows($0) }.flatMap(\.keys).count
        // Десять цифр свёрнуты в одну строку.
        XCTAssertEqual(shown, KeyMap.bindings.filter(\.ready).count - 9)
    }
}
