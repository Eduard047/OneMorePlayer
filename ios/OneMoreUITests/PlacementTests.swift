import UIKit
import XCTest

/// Где на экране оказалась картинка: цвета углов и метки в центре берутся из снимка экрана.
/// Клипы в Media: серый фон, углы красный, зелёный, синий, жёлтый, в центре белый.
/// Только симулятор: приложение читает клипы по пути на Mac.
@MainActor
final class PlacementTests: XCTestCase {
    private var app: XCUIApplication!
    private let wide = 16.0 / 9, tall = 9.0 / 16

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-storeShoot", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["STORE_MEDIA": URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Media").path]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func open(_ name: String) {
        let card = element("video-\(name)")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "нет карточки \(name)")
        card.tap()
    }

    /// Панель прячется сама; ждём этого, чтобы она не затемняла картинку.
    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(6)) }

    private func showPanel() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private func pixels() -> (data: [UInt8], width: Int, height: Int, scale: Double) {
        let shot = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = shot.scale
        format.preferredRange = .standard
        // Перерисовка убирает поворот из метаданных снимка.
        let image = UIGraphicsImageRenderer(size: shot.size, format: format).image { _ in shot.draw(at: .zero) }.cgImage!
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (data, image.width, image.height, Double(shot.scale))
    }

    private func name(_ r: Int, _ g: Int, _ b: Int) -> String {
        let high = max(r, g, b)
        if high < 30 { return "black" }
        let bits = [r, g, b].map { $0 * 100 > high * 60 }
        switch (bits[0], bits[1], bits[2]) {
        case (true, false, false): return "red"
        case (false, true, false): return "green"
        case (false, false, true): return "blue"
        case (true, true, false): return "yellow"
        case (true, true, true): return high > 190 ? "white" : "gray"
        default: return "other"
        }
    }

    /// Картинка вписана в экран (или увеличена до заполнения) и стоит по центру.
    private func check(_ label: String, aspect: Double, fill: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = label
        attachment.lifetime = .keepAlways
        add(attachment)
        let p = pixels()
        let screenW = Double(p.width), screenH = Double(p.height)
        var w = min(screenW, screenH * aspect)
        var h = w / aspect
        if fill {
            let k = max(screenW / w, screenH / h)
            w *= k
            h *= k
        }
        let x = (screenW - w) / 2, y = (screenH - h) / 2
        func color(_ px: Double, _ py: Double) -> String {
            let i = (Int(py) * p.width + Int(px)) * 4
            return name(Int(p.data[i]), Int(p.data[i + 1]), Int(p.data[i + 2]))
        }
        var seen: [String] = [], wanted: [String] = []
        // Точки в 10 % от краёв картинки и центр; то, что ушло за экран, не проверяется.
        for (u, v, expected) in [(0.1, 0.1, "red"), (0.9, 0.1, "green"), (0.1, 0.9, "blue"), (0.9, 0.9, "yellow"),
                                 (0.5, 0.5, "white"), (0.02, 0.5, "gray"), (0.98, 0.5, "gray")] {
            let px = x + u * w, py = y + v * h
            guard px >= 0, py >= 0, px < screenW, py < screenH else { continue }
            wanted.append(expected)
            seen.append(color(px, py))
        }
        // Полосы по бокам или сверху и снизу остаются чёрными.
        if x > 12 { wanted.append("black"); seen.append(color(x / 2, screenH / 2)) }
        if y > 12 { wanted.append("black"); seen.append(color(screenW / 2, y / 2)) }
        XCTAssertEqual(seen, wanted, "\(label) экран \(p.width)x\(p.height)", file: file, line: line)
    }

    /// iPhone поворачивает сам плеер (кнопкой), iPad и раскрытый Duo вместе с устройством.
    private func rotate() {
        let wide = app.frame.width > app.frame.height
        showPanel()
        element("player.more").tap()
        tapInList("more.extra")
        if element("more.rotate").waitForExistence(timeout: 2) {
            tapInList("more.rotate")
        } else {
            app.buttons["more.done"].tap()
            XCUIDevice.shared.orientation = wide ? .portrait : .landscapeLeft
        }
        settle()
    }

    private func tapInList(_ id: String) {
        let row = element(id)
        for _ in 0..<8 where !(row.exists && row.isHittable) {
            // Не app.swipeUp(): после самоповорота XCUITest ставит начало смахивания мимо списка.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        row.tap()
    }

    private func leave() {
        showPanel()
        element("player.close").tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    func testWideMKVAfterRotationAndZoom() {
        open("wide 1.mkv")
        settle()
        check("wide-landscape", aspect: wide)
        rotate()
        check("wide-portrait", aspect: wide)
        rotate()
        check("wide-landscape-again", aspect: wide)
        element("player.surface").pinch(withScale: 2.5, velocity: 3)
        settle()
        check("wide-fill", aspect: wide, fill: true)
        element("player.surface").pinch(withScale: 0.4, velocity: -3)
        settle()
        check("wide-fit-again", aspect: wide)
    }

    func testTallMKV() {
        open("tall.mkv")
        settle()
        check("tall-portrait", aspect: tall)
        rotate()
        check("tall-landscape", aspect: tall)
        rotate()
        check("tall-portrait-again", aspect: tall)
    }

    private var controls: Bool { element("player.playPause").exists }

    private func showControls() {
        if !controls { showPanel() }
    }

    private func seconds() -> Int {
        showControls()
        if !element("player.timeCurrent").waitForExistence(timeout: 2) { showPanel() }
        let parts = element("player.timeCurrent").label.split(separator: ":").compactMap { Int($0) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Место в файле помнится, а следующая серия другого формата встаёт на место.
    func testResumeAndNextEpisode() {
        open("wide 1.mkv")
        pause(8)
        let left = seconds()
        element("player.close").tap()
        pause(1)
        open("wide 1.mkv")
        pause(3)
        XCTAssertGreaterThanOrEqual(seconds(), left - 3, "продолжение с места")
        showControls()
        element("player.next").tap()
        settle()
        check("next-mp4", aspect: wide)
    }

    func testAVIAndWebM() {
        for name in ["xvid.avi", "vp9.webm"] {
            open(name)
            settle()
            check("\(name)-landscape", aspect: wide)
            rotate()
            check("\(name)-portrait", aspect: wide)
            leave()
        }
    }

    func testSwitchingBetweenEngines() {
        open("wide 2.mp4")
        settle()
        check("mp4", aspect: wide)
        element("player.surface").pinch(withScale: 2.5, velocity: 3)
        settle()
        check("mp4-fill", aspect: wide, fill: true)
        // Масштаб запоминается для папки: дальше снова «вписать».
        element("player.surface").pinch(withScale: 0.4, velocity: -3)
        settle()
        leave()
        open("wide 1.mkv")
        settle()
        check("mkv-after-mp4", aspect: wide)
        leave()
        open("wide 2.mp4")
        settle()
        check("mp4-after-mkv", aspect: wide)
    }
}

/// MKV в самом приложении: субтитры, ночной звук, тишина, конец серии, битые файлы.
@MainActor
final class MPVUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-storeShoot", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["STORE_MEDIA": URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MediaExtra").path]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func open(_ name: String) {
        let card = element("video-\(name)")
        for _ in 0..<4 where !card.waitForExistence(timeout: 5) { app.swipeUp() }
        card.tap()
        pause(3)
    }

    private func showPanel() {
        if element("player.more").exists { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        pause(1)
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func sheet(_ id: String) {
        showPanel()
        element(id).tap()
        pause(1)
        // Панель могла спрятаться между проверкой и касанием: тогда шторка не открылась.
        if !app.buttons["Done"].exists, !app.buttons["more.done"].exists {
            showPanel()
            element(id).tap()
            pause(1)
        }
    }

    private func scroll(to row: XCUIElement) {
        for _ in 0..<8 where !(row.exists && row.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
    }

    /// Нажимать надо сам переключатель: касание середины строки его не меняет.
    private func flip(_ label: String, to value: String = "1") -> XCUIElement {
        let row = app.switches[label].firstMatch
        scroll(to: row)
        if row.value as? String != value {
            let knob = row.switches.firstMatch
            if knob.exists { knob.tap() } else { row.tap() }
        }
        pause(3)
        return row
    }

    private func openExtra() {
        let extra = element("more.extra")
        scroll(to: extra)
        extra.tap()
    }

    private func panel() {
        if element("player.playPause").exists { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        pause(1)
    }

    /// iPhone поворачивает сам плеер (кнопкой), iPad и раскрытый Duo вместе с устройством.
    private func turn() {
        let wide = app.frame.width > app.frame.height
        panel()
        element("player.more").tap()
        pause(1)
        openExtra()
        let button = element("more.rotate")
        if button.waitForExistence(timeout: 2) {
            scroll(to: button)
            button.tap()
        } else {
            app.buttons["more.done"].tap()
            XCUIDevice.shared.orientation = wide ? .portrait : .landscapeLeft
        }
        pause(3)
    }

    func testEmbeddedSubtitlesAreTheAppLine() {
        open("subs.mkv")
        XCTAssertFalse(element("player.subtitle").exists, "субтитры включились сами")
        sheet("player.sound")
        app.buttons["English"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        pause(2)
        let line = element("player.subtitle")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.label, "Hello there\nSecond line")
        var heights: [CGFloat] = []
        for round in ["first", "turned"] {
            panel()
            keep("subs-\(round)-panel")
            heights.append(line.frame.height)
            // Реплика стоит между кнопкой паузы и полосой перемотки и ничего не задевает.
            XCTAssertFalse(line.frame.intersects(element("player.playPause").frame))
            XCTAssertLessThanOrEqual(line.frame.maxY, element("player.timeCurrent").frame.minY + 1)
            if round == "first" { turn() }
        }
        XCTAssertEqual(heights[0], heights[1], accuracy: 3)
        turn()
    }

    /// «Что он сказал?» в MKV: назад к реплике, субтитры на время повтора, потом снова без них.
    func testSayAgain() {
        open("subs.mkv")
        pause(12)
        XCTAssertFalse(element("player.subtitle").exists)
        panel()
        let before = seconds(element("player.timeCurrent").label)
        app.buttons["What did he say?"].firstMatch.tap()
        XCTAssertTrue(element("player.subtitle").waitForExistence(timeout: 4), "нет субтитров на повторе")
        panel()
        let during = seconds(element("player.timeCurrent").label)
        keep("say-again")
        XCTAssertLessThan(during, before, "не вернулось назад")
        XCTAssertGreaterThan(during, before - 14)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("player.subtitle"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 25), .completed, "субтитры не выключились")
    }

    private func seconds(_ label: String) -> Int {
        label.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
    }

    func testDragShowsLivePicture() {
        open("subs.mkv")
        panel()
        let time = element("player.timeCurrent")
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: time.frame.maxX + 30, dy: time.frame.midY))
        print("DRAG bar", Date().timeIntervalSince1970)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.45, dy: 0)),
                    withVelocity: 40, thenHoldForDuration: 4)
        print("DRAG swipe", Date().timeIntervalSince1970)
        pause(6)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35)),
                   withVelocity: 40, thenHoldForDuration: 4)
        print("DRAG end", Date().timeIntervalSince1970)
    }

    func testLicences() {
        app.buttons["Settings"].firstMatch.tap()
        let link = app.buttons["Licences"].firstMatch
        scroll(to: link)
        link.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'open source components'")).firstMatch.waitForExistence(timeout: 5))
        keep("licences")
    }

    func testNightSoundAndSkipSilence() {
        open("gaps.mkv")
        sheet("player.more")
        XCTAssertEqual(flip("Night sound").value as? String, "1")
        keep("night-on")
        openExtra()
        XCTAssertEqual(flip("Skip silence").value as? String, "1")
        keep("silence-on")
        app.buttons["more.done"].tap()
        pause(14)
        sheet("player.more")
        openExtra()
        let status = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Silence skipped'")).firstMatch
        scroll(to: status)
        XCTAssertTrue(status.exists)
        XCTAssertNotEqual(status.label, "Silence skipped: 0:00")
        keep("silence-status")
        // Настройки общие: выключить за собой.
        _ = flip("Skip silence", to: "0")
        app.buttons["more.done"].tap()
        sheet("player.more")
        _ = flip("Night sound", to: "0")
    }

    func testEndCardChainAcrossEngines() {
        open("chain 1.mkv")
        pause(9)
        keep("end-card")
        pause(26)
        panel()
        keep("chain-3")
        XCTAssertTrue(app.staticTexts["chain 3"].exists || app.staticTexts["chain 3.mkv"].exists)
    }

    func testBrokenFilesShowError() {
        for name in ["garbage.mkv", "truncated.mkv"] {
            open(name)
            let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'damaged' OR label CONTAINS[c] 'open the video'")).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 30), name)
            keep("error-\(name)")
            app.terminate()
            app.launch()
        }
    }
}
