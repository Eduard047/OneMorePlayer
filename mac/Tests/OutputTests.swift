import XCTest
@testable import OneMoreMac

final class OutputTests: XCTestCase {
    func testPausesOnlyWhenThePreviousDeviceDisappears() {
        // Наушники выдернули: их нет в списке.
        XCTAssertTrue(OutputWatch.lost(previous: 2, current: 1, available: [1]))
        // Выбрали другое устройство или подключили наушники: прежнее на месте.
        XCTAssertFalse(OutputWatch.lost(previous: 1, current: 2, available: [1, 2]))
        XCTAssertFalse(OutputWatch.lost(previous: 1, current: 1, available: [1]))
        XCTAssertFalse(OutputWatch.lost(previous: 0, current: 1, available: [1]))
    }
}
