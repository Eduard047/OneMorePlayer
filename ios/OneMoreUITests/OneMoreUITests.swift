import UIKit
import XCTest

/// Приложение запускается со встроенным образцом (90 с) и на паузе, по-русски при любом языке симулятора:
/// ожидаемые тексты в тестах русские.
@MainActor
final class OneMoreUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        skipCrashReportWait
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

    /// Не первое окно: на iPad первым идёт пустое окно размером 0×0.
    private var isLandscape: Bool {
        let frame = app.frame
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

    func testSettingsShowCloudSwitch() {
        let button = app.buttons["Настройки"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "нет кнопки настроек")
        button.tap()
        let toggle = app.switches["Место просмотра в iCloud"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "нет переключателя iCloud")
        XCTAssertEqual(toggle.value as? String, "1")
        attach("settings-cloud")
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

/// Снимки для App Store. Обычный прогон тестов их не видит: набор пуст, пока не задана STORE_MEDIA.
/// Запуск и оформление: store/tools/shoot-ios.sh.
@MainActor
final class StoreScreenshots: XCTestCase {
    override class func setUp() { skipCrashReportWait }

    private var app = XCUIApplication()
    private nonisolated static var environment: [String: String] { ProcessInfo.processInfo.environment }

    override nonisolated class var defaultTestSuite: XCTestSuite {
        environment["STORE_MEDIA"] == nil ? XCTestSuite(name: "StoreScreenshots") : super.defaultTestSuite
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func pause(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private var isLandscape: Bool {
        let frame = app.frame
        return frame.width > frame.height
    }

    /// iPad или раскрытый iPhone Duo: приложение само экран не поворачивает.
    private var isBig: Bool { !isPhone || min(app.frame.width, app.frame.height) > 500 }

    /// Пустое место справа от середины: ниже верхней полосы и в стороне от кнопок.
    private var rightSide: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.32))
    }

    private func launch(_ language: String, position: Int, video: String = "Big Buck Bunny.mp4", paused: Bool = true,
                        orientation: UIDeviceOrientation = .portrait) {
        app.terminate()
        app = XCUIApplication()
        let locale = ["en": "en_US", "ru": "ru_RU", "uk": "uk_UA"][language]!
        app.launchArguments = ["-storeShoot", "-storePosition", "\(position)", "-storeVideo", video,
                               "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        if paused { app.launchArguments.append("-uiTestPaused") }
        XCUIDevice.shared.orientation = orientation
        app.launchEnvironment["STORE_MEDIA"] = Self.environment["STORE_MEDIA"]! + "/" + language
        app.launch()
    }

    private func open(_ name: String) {
        let card = element("video-" + name)
        XCTAssertTrue(card.waitForExistence(timeout: 20), "нет видео \(name)")
        pause(1)
        card.tap()
        XCTAssertTrue(element("player.playPause").waitForExistence(timeout: 15), "плеер не открылся")
    }

    /// Большой экран: кадры с самим видео широкие, библиотека и шторки высокие. У раскрытого Duo
    /// экран сам по себе широкий, поэтому поворот нужен наоборот, чем на iPad.
    private func orient(wide: Bool) {
        guard isBig else { return }
        XCUIDevice.shared.orientation = wide != isPhone ? .landscapeLeft : .portrait
        pause(2)
    }

    /// STORE_ORIENTATION=tall: кадр с видео снимается высоким («стойка» полусложенного Duo).
    private func layDown() {
        orient(wide: Self.environment["STORE_ORIENTATION"] != "tall")
    }

    private func save(_ language: String, _ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = language + "-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let out = Self.environment["STORE_OUT"] else { return }
        var image = screenshot.image
        // Приложение само повернуло экран, а устройство стоит книжно: пиксели снимка лежат на боку.
        if image.imageOrientation == .up, isLandscape, let pixels = image.cgImage, pixels.width < pixels.height {
            image = UIImage(cgImage: pixels, scale: 1, orientation: .left)
        }
        // PNG не хранит поворот: его надо нарисовать.
        if image.imageOrientation != .up {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            format.opaque = true
            let turned = image
            image = UIGraphicsImageRenderer(size: turned.size, format: format).image { _ in turned.draw(at: .zero) }
        }
        let folder = URL(fileURLWithPath: out).appendingPathComponent(language)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNoThrow(try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(name + ".png")))
    }

    private func tapInList(_ id: String) {
        let row = element(id)
        for _ in 0..<8 where !(row.exists && row.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        row.tap()
    }

    /// На телефоне карта и шторка «Ещё» снимаются книжно.
    private func turnUpright() {
        guard isPhone, isLandscape else { return }
        element("player.more").tap()
        tapInList("more.extra")
        tapInList("more.rotate")
        pause(1.5)
        if element("more.done").exists { element("more.done").tap() }
        pause(1)
    }

    private func showControls() {
        if !element("player.playPause").exists { rightSide.tap() }
        XCTAssertTrue(element("player.playPause").waitForExistence(timeout: 5))
    }

    func testStoreScreenshots() {
        guard Self.environment["STORE_VIDEO"] == nil else { return }
        let languages = (Self.environment["STORE_LANGS"] ?? "en,ru,uk").split(separator: ",").map(String.init)
        let frames = Set((Self.environment["STORE_FRAMES"] ?? "1,2,3,4,5,6").split(separator: ",").map(String.init))
        for language in languages {
            if frames.contains("1") {
                launch(language, position: 0)
                XCTAssertTrue(element("video-Big Buck Bunny.mp4").waitForExistence(timeout: 20))
                orient(wide: false)
                pause(6)
                save(language, "01-library")
            }
            if frames.contains("2") {
                launch(language, position: 145)
                open("Big Buck Bunny.mp4")
                layDown()
                // Плашка «Продолжено с …» живёт 5 секунд.
                pause(7)
                if element("player.playPause").exists { rightSide.tap() }
                pause(1)
                rightSide.doubleTap()
                rightSide.tap()
                save(language, "02-skip")
            }
            if frames.contains("3") {
                launch(language, position: 147)
                open("Big Buck Bunny.mp4")
                layDown()
                pause(7)
                if Self.environment["STORE_ORIENTATION"] == "tall" {
                    // В «стойке» кнопки лежат под сгибом и не прячутся: нажимаем «Что он сказал?».
                    showControls()
                    element("player.replay").tap()
                } else {
                    if element("player.playPause").exists { rightSide.tap() }
                    pause(1)
                    element("player.surface").twoFingerTap()
                }
                pause(1.2)
                save(language, "03-replay")
            }
            if frames.contains("4") {
                launch(language, position: 105)
                open("Big Buck Bunny.mp4")
                orient(wide: false)
                pause(3)
                showControls()
                turnUpright()
                showControls()
                element("player.map").tap()
                pause(9)
                save(language, "04-map")
            }
            if frames.contains("5") {
                let episode = ["en": "Episode", "ru": "Серия", "uk": "Серія"][language]!
                // Начатая вторая серия стоит первой в «Продолжить»: до конца остаётся 20 секунд.
                launch(language, position: 70, video: episode + " 02.mp4", paused: false)
                // Кнопки идущего видео прячутся сами, поэтому плеер не ждём, а ждём карточку.
                let card = element("video-" + episode + " 02.mp4")
                XCTAssertTrue(card.waitForExistence(timeout: 20))
                pause(1)
                card.tap()
                layDown()
                let title = ["en": "One more?", "ru": "Ещё одну?", "uk": "Ще одну?"][language]!
                XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 45), "нет карточки следующей серии")
                pause(1)
                save(language, "05-next")
            }
            if frames.contains("6") {
                launch(language, position: 305)
                open("Big Buck Bunny.mp4")
                orient(wide: false)
                pause(3)
                showControls()
                turnUpright()
                showControls()
                element("player.more").tap()
                XCTAssertTrue(element("more.done").waitForExistence(timeout: 5))
                // На телефоне шторка на весь экран: видны таймер и ночной звук.
                if !isBig {
                    let grab = element("more.done").coordinate(withNormalizedOffset: CGVector(dx: -2.5, dy: 0.5))
                    grab.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
                    pause(1)
                }
                let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
                                                              "Off", "Не выключать", "Вимкнено")).firstMatch
                if picker.waitForExistence(timeout: 3) {
                    picker.tap()
                    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "30")).firstMatch.tap()
                }
                // На маленьком экране строка ночного звука ниже края: докручиваем до неё.
                let night = app.switches.firstMatch
                for _ in 0..<5 where !(night.exists && night.isHittable) {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
                }
                XCTAssertTrue(night.waitForExistence(timeout: 5))
                night.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                pause(5)
                save(language, "06-sleep")
            }
        }
        app.terminate()
    }

    /// Действия для ролика в магазин (STORE_VIDEO=1): экран в это время пишет `simctl io recordVideo`.
    /// Время каждого действия по часам Mac дописывается в STORE_OUT/marks.txt: «язык имя до после».
    func testStoreVideo() throws {
        guard Self.environment["STORE_VIDEO"] != nil else { return }
        let marks = URL(fileURLWithPath: Self.environment["STORE_OUT"]!).appendingPathComponent("marks.txt")
        var lines = ""
        func act(_ name: String, _ body: () -> Void) {
            let start = Date().timeIntervalSince1970
            body()
            lines += String(format: "%@ %.2f %.2f\n", name, start, Date().timeIntervalSince1970)
            try? lines.write(to: marks, atomically: true, encoding: .utf8)
        }
        let scenes = (Self.environment["STORE_SCENES"] ?? "library,skip,speed,replay,map,next").split(separator: ",").map(String.init)
        for language in (Self.environment["STORE_LANGS"] ?? "en,ru,uk").split(separator: ",").map(String.init) {
            for scene in scenes {
                let episode = ["en": "Episode", "ru": "Серия", "uk": "Серія"][language]!
                let place = ["library": 92, "skip": 158, "speed": 180, "replay": 134, "map": 104, "next": 70][scene]!
                let file = scene == "next" ? episode + " 02.mp4" : "Big Buck Bunny.mp4"
                // Место кнопки карты узнаём на паузе: у идущего видео кнопки прячутся, пока их ищут.
                var mapButton = CGVector(dx: 0.55, dy: 0.88)
                if scene == "map" {
                    launch(language, position: place, orientation: .landscapeLeft)
                    open(file)
                    pause(2)
                    showControls()
                    let button = element("player.map").frame, screen = app.frame
                    mapButton = CGVector(dx: button.midX / screen.width, dy: button.midY / screen.height)
                    lines += "map-button \(mapButton.dx) \(mapButton.dy)\n"
                }
                launch(language, position: place, video: file, paused: false,
                       orientation: scene == "next" ? .portrait : .landscapeLeft)
                let card = element("video-" + file)
                XCTAssertTrue(card.waitForExistence(timeout: 20))
                pause(4)
                act("\(language)-\(scene)-open") { card.tap() }
                switch scene {
                case "library":
                    pause(4)
                case "skip":
                    pause(8)
                    act("\(language)-skip-tap") {
                        rightSide.doubleTap()
                        rightSide.tap()
                    }
                    pause(3)
                case "speed":
                    pause(8)
                    act("\(language)-speed-hold") {
                        rightSide.press(forDuration: 1.8, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.32)),
                                        withVelocity: .slow, thenHoldForDuration: 1.5)
                    }
                    pause(2)
                case "replay":
                    pause(9)
                    act("\(language)-replay-tap") { element("player.surface").twoFingerTap() }
                    pause(6)
                case "map":
                    pause(8)
                    // По месту, а не по имени: пока ищется элемент, кнопки идущего видео успевают спрятаться.
                    rightSide.tap()
                    pause(0.7)
                    act("\(language)-map-tap") { app.coordinate(withNormalizedOffset: mapButton).tap() }
                    pause(6)
                    act("\(language)-map-pick") { app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.62)).tap() }
                    pause(3)
                default:
                    XCUIDevice.shared.orientation = .landscapeLeft
                    let watch = app.buttons[["en": "Watch", "ru": "Включить", "uk": "Дивитися"][language]!]
                    XCTAssertTrue(watch.waitForExistence(timeout: 45))
                    pause(1.5)
                    act("\(language)-next-tap") { watch.tap() }
                    pause(4)
                }
            }
        }
        app.terminate()
    }
}
