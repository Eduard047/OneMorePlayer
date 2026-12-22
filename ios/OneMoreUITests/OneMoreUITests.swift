import UIKit
import XCTest

/// Приложение запускается со встроенным образцом (90 с) и на паузе, по-русски при любом языке симулятора:
/// ожидаемые тексты в тестах русские.
@MainActor
final class OneMoreUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        launch(language: "ru", locale: "ru_RU")
    }

    /// Единственное место, где задаётся язык приложения в тестах.
    private func launch(language: String, locale: String) {
        app.launchArguments = ["-uiTestSample", "-uiTestPaused",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(_ message: String, timeout: TimeInterval = 8, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end {
                XCTFail(message)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var isLandscape: Bool {
        let frame = app.windows.element(boundBy: 0).frame
        return frame.width > frame.height
    }

    private func openSample() {
        let card = element("video-sample.mp4")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "образец не показан в библиотеке")
        card.tap()
        XCTAssertTrue(element("player.playPause").waitForExistence(timeout: 15), "плеер не открылся")
        let total = element("player.timeTotal")
        wait("длительность не прочиталась", timeout: 20) { total.label == "1:30" }
        // Видео горизонтальное: телефон сам поворачивается. Ждём конца поворота.
        if isPhone { wait("плеер не повернулся по видео") { isLandscape } }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    /// Свободное место справа: ниже верхней полосы и в стороне от кнопок.
    private var rightSide: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.32))
    }

    func testLaunchShowsLibrary() {
        XCTAssertTrue(element("video-sample.mp4").waitForExistence(timeout: 15))
        attach("library")
    }

    func testOpensSample() {
        openSample()
        attach("player")
    }

    func testEnglishAndUkrainian() {
        for (language, locale, more) in [("en", "en_US", "More"), ("uk", "uk_UA", "Ще")] {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
            launch(language: language, locale: locale)
            openSample()
            XCTAssertEqual(element("player.more").label, more)
            element("player.more").tap()
            XCTAssertTrue(app.navigationBars[more].waitForExistence(timeout: 5), "не открылся лист «\(more)»")
            attach("more-\(language)")
        }
    }

    func testDoubleTapRightSeeksTenSeconds() {
        openSample()
        XCTAssertEqual(element("player.timeCurrent").label, "0:00")
        rightSide.doubleTap()
        let badge = element("player.seekBadge")
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "нет значка перемотки")
        XCTAssertEqual(badge.label, "+10 с")
        attach("double-tap")
        let time = element("player.timeCurrent")
        wait("позиция не сдвинулась на 10 с") { time.label == "0:10" }
    }

    func testTapTogglesControls() {
        openSample()
        let button = element("player.playPause")
        rightSide.tap()
        wait("касание не спрятало кнопки") { !button.exists }
        attach("controls-hidden")
        rightSide.tap()
        wait("касание не показало кнопки") { button.exists }
        attach("controls-shown")
    }

    func testRotate() {
        openSample()
        if !isPhone {
            // iPad поворачивается вместе с устройством, кнопки поворота там нет.
            XCUIDevice.shared.orientation = .landscapeLeft
            wait("нет альбомного вида") { isLandscape }
            attach("landscape")
            XCUIDevice.shared.orientation = .portrait
            wait("нет книжного вида") { !isLandscape }
            attach("portrait")
            return
        }
        attach("landscape")
        element("player.more").tap()
        tapInList("more.extra")
        tapInList("more.rotate")
        wait("кнопка не повернула экран") { !isLandscape }
        XCTAssertTrue(element("player.surface").exists)
        attach("portrait")
    }

    /// Строки списка ниже края экрана появляются после прокрутки.
    private func tapInList(_ id: String) {
        let row = element(id)
        for _ in 0..<8 where !(row.exists && row.isHittable) {
            // Не app.swipeUp(): когда приложение само повернуло экран, а устройство стоит
            // книжно, XCUITest ставит начало смахивания мимо списка, и тот не прокручивается.
            // Точки по координатам он пересчитывает верно.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(row.exists && row.isHittable, "нет строки \(id)")
        row.tap()
    }
}
