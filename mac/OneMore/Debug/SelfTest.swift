#if DEBUG
import AppKit
import PlayerCore
import Libmpv

/// «--selftest файл»: гоняет настоящее окно событиями из самого приложения и снимает PNG.
@MainActor
final class SelfTest {
    static let directory: URL = {
        let dir = ProcessInfo.processInfo.environment["OM_SELFTEST_DIR"] ?? NSTemporaryDirectory() + "onemore-selftest"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return URL(fileURLWithPath: dir)
    }()

    let model: PlayerModel
    let controller: PlayerWindowController
    let file: URL
    var window: NSWindow { controller.window }
    private var failures = 0, checks = 0, fullScreenCalls = 0
    private var realFullScreen: (() -> Void)?
    private var activity: NSObjectProtocol?
    var shots: [(String, CGImage)] = []
    private var number = 0

    /// Пустая временная папка внутри папки самопроверки.
    static func fresh(_ name: String) -> URL {
        let url = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Свой набор настроек, пустой в начале каждого прогона: настоящие не трогаются.
    static func defaults() -> UserDefaults {
        let suite = "app.onemore.player.mac.selftest"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }

    private let tutorial: Bool
    private var all: [(String, CGImage)] = []

    init(model: PlayerModel, controller: PlayerWindowController, path: String, showTutorial: Bool) {
        tutorial = showTutorial
        model.showsTutorial = showTutorial
        model.notesRecent = false
        self.model = model
        self.controller = controller
        file = URL(fileURLWithPath: path)
    }

    func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

    func check(_ name: String, _ ok: Bool, _ got: Any) {
        checks += 1
        if !ok { failures += 1 }
        print("SELFTEST \(ok ? "ok  " : "FAIL") \(name): \(got)")
        fflush(stdout)
    }

    func wait(_ seconds: Double = 10, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { await sleep(0.05) }
    }

    func settle() async {
        await sleep(0.1)
        await wait(5) { !model.engine.isSeeking }
        await sleep(0.15)
    }

    /// Что на самом деле в mpv: кэш движка может отставать.
    private func trace(_ name: String) async {
        guard let core = model.engine.core else { return }
        let real = await Task.detached { "time-pos \(core.string("time-pos") ?? "-") pause \(core.string("pause") ?? "-")" }.value
        print("TRACE \(name): кэш \(model.engine.currentTime), \(real)")
    }

    func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], repeated: Bool = false) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "", charactersIgnoringModifiers: "",
                                           isARepeat: repeated, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// x и y в долях окна, y снизу.
    func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1) {
        let size = window.contentView!.bounds.size
        for n in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x * size.width, y: y * size.height),
                                                     modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                     clickCount: n, pressure: 1) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    /// Ожидаемое положение после нажатий; серия прошлой проверки уже закончилась.
    func expect(_ name: String, delta: Double, _ input: () -> Void) async {
        await sleep(SeekAccumulator.window + 0.1)
        await settle()
        let before = model.engine.currentTime
        await trace(name + " до")
        input()
        await settle()
        let after = model.engine.currentTime
        await trace(name + " после")
        let expected = min(max(before + delta, 0), model.duration)
        await land(name, expected: expected, from: before, got: after)
    }

    /// Допуск 0,15 с. Дальше цели можно встать только через дыру: кадр перед этим должен быть не позже цели.
    private func land(_ name: String, expected: Double, from before: Double, got after: Double) async {
        var note = String(format: "%.3f -> %.3f (ждали %.3f)", before, after, expected)
        var ok = abs(after - expected) <= 0.15
        if !ok, after > expected, !model.isPlaying {
            model.engine.step(frames: -1)
            await sleep(1)
            let previous = model.engine.currentTime
            ok = previous <= expected + 0.001 && after - previous > 0.15
            note += String(format: ", дыра в файле: кадр перед этим %.3f, между ними кадров нет", previous)
        }
        check(name, ok, note)
    }

    func start() {
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        // Позади чужих окон: прогон не мешает тому, кто за компьютером.
        window.orderBack(nil)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "selftest")
        realFullScreen = model.onToggleFullScreen
        model.onToggleFullScreen = { [weak self] in self?.fullScreenCalls += 1 }
        // AppKit сам пишет настройки диалога открытия: в конце возвращаем всё как было.
        let domain = Bundle.main.bundleIdentifier ?? ""
        let saved = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        if CommandLine.arguments.contains("--store") {
            // Настоящие настройки этот прогон не трогает даже при выходе.
            Task {
                await storeTour()
                NSApp.terminate(nil)
            }
            return
        }
        Task {
            await run()
            if !["pass3", "smart", "engine", "cloud", "realcloud", "access"].contains(where: CommandLine.arguments.contains) { await pass3() }
            // До iCloud: его последняя проверка выходит из приложения и глушит движок.
            if !["pass3", "smart", "engine", "cloud", "realcloud", "access"].contains(where: CommandLine.arguments.contains) { await accessSuite() }
            if !["pass3", "smart", "engine", "cloud", "realcloud", "access"].contains(where: CommandLine.arguments.contains) { await cloudSuite() }
            sheet(shots.filter { ["badge", "panel", "endcard", "error"].contains($0.0) }, columns: 2, name: "sheet.png")
            sheet(shots.filter { !["badge", "panel"].contains($0.0) && !$0.0.hasPrefix("s45-") && !$0.0.hasPrefix("s5b-") && !$0.0.hasPrefix("access-") }, columns: 3, name: "sheet2.png")
            sheet(shots.filter { $0.0.hasPrefix("s5b-") }, columns: 3, name: "sheet4.png")
            sheet(shots.filter { $0.0.hasPrefix("s5b-subtitles") || $0.0.hasPrefix("s5b-small-") }, columns: 3, name: "sheet5.png")
            sheet(shots.filter { $0.0.hasPrefix("s45-") }, columns: 3, name: "sheet3.png")
            sheet(shots.filter { $0.0.hasPrefix("p3-") }, columns: 4, name: "sheet7.png")
            sheet(shots.filter { $0.0.hasPrefix("access-") }, columns: 3, name: "sheet9.png")
            print("SELFTEST итог: проверок \(checks), провалов \(failures)")
            fflush(stdout)
            UserDefaults.standard.setPersistentDomain(saved, forName: domain)
            NSApp.terminate(nil)
        }
    }

    private func run() async {
        if CommandLine.arguments.contains("engine") { await engineSuite(); return }
        if CommandLine.arguments.contains("access") { await accessSuite(); return }
        // «--only smart»: только проверки этапа 5b.
        if CommandLine.arguments.contains("smart") { await stage5b(); return }
        if CommandLine.arguments.contains("pass3") { await pass3(); return }
        // «cloud»: только место в iCloud.
        if CommandLine.arguments.contains("cloud") { await cloudSuite(); return }
        if CommandLine.arguments.contains("realcloud") { await realCloud(); return }
        model.open(file)
        await wait { model.duration > 0 && model.isPlaying }
        check("open", model.duration > 90 && model.isPlaying, "длина \(model.duration)")
        await sleep(1)
        if tutorial { await learning() } else { check("no tutorial without --tutorial", model.tutorial == nil, model.tutorial == nil) }
        await help()
        await popover()

        key(49); await sleep(0.4)
        check("space pause", !model.isPlaying, model.isPlaying)
        key(23); await settle()
        await land("digit 5", expected: model.duration * 0.5, from: 0, got: model.engine.currentTime)
        // Та самая дыра в записи (1816–1824 с): проверяем, что оправдание настоящее.
        if model.duration > 1900 {
            model.seek(to: 1816.09, exact: true); await settle()
            await expect("gap: right +5", delta: 5) { key(124) }
            key(23); await settle()
        }

        await expect("right +5", delta: 5) { key(124) }
        await expect("right x3 +15", delta: 15) { key(124); key(124); key(124) }
        check("badge +15", model.seekBadge == 15, model.seekBadge ?? 0)
        model.showPanel()
        await snapshot("badge")
        await expect("left -5", delta: -5) { key(123) }
        await expect("hold right (repeat x6)", delta: 30) {
            key(124)
            for _ in 0..<5 { key(124, repeated: true) }
        }
        await expect("shift right +1", delta: 1) { key(124, .shift) }
        await expect("shift left -1", delta: -1) { key(123, .shift) }
        await expect("option right +30", delta: 30) { key(124, .option) }
        await expect("option left -30", delta: -30) { key(123, .option) }

        model.setVolume(1)
        key(126); key(126); await sleep(0.3)
        check("up volume", abs(model.volume - 1.1) < 0.001, model.volume)
        for _ in 0..<30 { key(126, repeated: true) }
        await sleep(0.3)
        check("volume limit 200", model.volume == 2, model.volume)
        key(125); await sleep(0.3)
        check("down volume", abs(model.volume - 1.95) < 0.001, model.volume)
        model.setVolume(1)
        key(46); await sleep(0.3); check("M", model.muted, model.muted)
        key(46); await sleep(0.3)
        key(30); await sleep(0.3); check("] faster", model.engine.speed == 1.25, model.engine.speed)
        key(33); key(33); await sleep(0.3); check("[ slower", model.engine.speed == 0.75, model.engine.speed)
        key(51); await sleep(0.3); check("backspace speed 1", model.engine.speed == 1, model.engine.speed)
        let frame = model.engine.currentTime
        key(47); await sleep(0.6)
        let stepped = model.engine.currentTime
        check("frame forward", stepped > frame && stepped - frame < 0.2, stepped - frame)
        key(43); await sleep(0.8)
        check("frame back", model.engine.currentTime < stepped, model.engine.currentTime - stepped)
        key(40); await sleep(0.4); check("K play", model.isPlaying, model.isPlaying)
        key(15); await sleep(0.5); check("R replay 0.8x", model.engine.speed == 0.8, model.engine.speed)
        key(51); await sleep(0.3)
        key(49); await sleep(0.4); check("space pause again", !model.isPlaying, model.isPlaying)

        let visible = NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) \(NSStringFromSize($0.frame.size))" }
        print("SELFTEST окна: \(visible), справка \(model.helpShown), звук \(model.soundShown), обучение \(model.tutorial != nil), приложение впереди \(NSApp.isActive)")
        await expect("double click right +5", delta: 5) { click(0.85, 0.6, count: 2) }
        await expect("triple click right +10", delta: 10) { click(0.85, 0.6, count: 3) }
        await expect("double click left -5", delta: -5) { click(0.15, 0.6, count: 2) }
        let calls = fullScreenCalls
        click(0.5, 0.75, count: 2); await sleep(0.5)
        check("double click centre -> full screen", fullScreenCalls == calls + 1, fullScreenCalls - calls)
        let shown = model.panel.isVisible
        click(0.85, 0.6); await sleep(0.8)
        check("single click toggles panel", model.panel.isVisible != shown, model.panel.isVisible)

        // Мышью нажали кнопку на панели, стрелки всё равно работают.
        model.showPanel(); await sleep(0.3)
        click(0.5, 0.5); await sleep(0.6)
        check("mouse on play button", model.isPlaying, model.isPlaying)
        key(49); await sleep(0.4)
        check("space after mouse", !model.isPlaying, model.isPlaying)
        await expect("arrow after mouse", delta: 5) { key(124) }
        model.showPanel()
        await snapshot("panel")

        key(44, .shift); await sleep(1)
        check("? opens help", model.helpShown, model.helpShown)
        model.helpShown = false
        await sleep(0.3)

        // Память места.
        await settle()
        let left = model.engine.currentTime
        let other = file.deletingLastPathComponent()
        model.open(Self.directory.appendingPathComponent("series/Серия 02.mp4"))
        await wait { model.title == "Серия 02.mp4" && model.duration > 0 }
        await sleep(0.5)
        model.open(file)
        await wait { model.title == file.lastPathComponent && model.duration > 0 }
        await sleep(1); await settle()
        check("resume", model.engine.currentTime >= left - 1 && model.engine.currentTime < left + 4,
              "\(model.engine.currentTime) (было \(left), \(other.lastPathComponent))")

        model.open(Self.directory.appendingPathComponent("series/Серия 01.mp4"))
        await wait { model.nextCard != nil }
        check("end card with countdown", model.nextCard?.secondsLeft != nil, model.nextCard?.url.lastPathComponent ?? "нет")
        await snapshot("endcard")
        await wait(8) { model.title == "Серия 02.mp4" }
        check("countdown opens next", model.title == "Серия 02.mp4", model.title)
        await sleep(0.5)
        key(123, .command); await sleep(1)
        check("cmd left previous", model.title == "Серия 01.mp4", model.title)
        key(124, .command); await sleep(1)
        check("cmd right next", model.title == "Серия 02.mp4", model.title)

        model.open(Self.directory.appendingPathComponent("broken/a garbage.mp4"))
        await wait { model.errorText != nil }
        check("error card", model.errorText != nil && model.hasNext, model.errorText ?? "нет")
        await snapshot("error")
        await extras()
        await stage45()
        await stage5b()
    }

    // MARK: обучение, справка, звук

    private func learning() async {
        await wait(3) { model.tutorial != nil }
        check("tutorial over first video", model.tutorial?.index == 0, model.tutorial?.index ?? -1)
        await sleep(4)
        check("tutorial holds panel", model.panel.isVisible, model.panel.isVisible)
        key(123); await sleep(0.4)
        check("wrong key does not count", model.tutorial?.index == 0, model.tutorial?.index ?? -1)
        model.perform(.forward); await sleep(0.4)
        check("menu or mouse does not count", model.tutorial?.index == 0, model.tutorial?.index ?? -1)
        await sleep(1.2)
        let steps: [(String, UInt16)] = [("right", 124), ("left", 123), ("space", 49), ("up", 126), ("r", 15), ("f", 3)]
        for (i, step) in steps.enumerated() {
            await snapshot("tutorial\(i + 1)-\(step.0)")
            let before = (model.engine.currentTime, model.isPlaying, model.volume, model.engine.speed, fullScreenCalls)
            key(step.1); await sleep(0.7)
            check("step \(step.0) counts", model.tutorial?.index == i + 1, model.tutorial?.index ?? -1)
            let reacted = [model.engine.currentTime > before.0, model.engine.currentTime < before.0, model.isPlaying != before.1,
                           model.volume > before.2, model.engine.speed == 0.8, fullScreenCalls == before.4 + 1][i]
            check("step \(step.0): video reacts", reacted, reacted)
            if step.0 == "space" { key(49); await sleep(0.5) }
        }
        await snapshot("tutorial-done")
        key(53); await sleep(0.5)
        check("Esc closes done card, state stored", model.tutorial == nil && model.defaults.bool(forKey: "tutorialDone"), model.tutorial == nil)
        model.startTutorial(); await sleep(0.3)
        key(53); await sleep(0.5)
        check("Esc skips", model.tutorial == nil, model.tutorial == nil)
        model.setVolume(1)
    }

    private func help() async {
        model.showPanel()
        key(44, .shift); await sleep(0.6)
        check("? opens help", model.helpShown, model.helpShown)
        let small = window.frame
        window.setContentSize(NSSize(width: 960, height: 540))
        for language in ["ru", "en", "uk"] {
            if let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
            model.helpShown = false; await sleep(0.3); model.helpShown = true
            await snapshot("help-\(language)")
        }
        Strings.bundle = .main
        window.setContentSize(NSSize(width: 480, height: 270))
        model.helpShown = false; await sleep(0.3); model.helpShown = true
        await snapshot("help-small")
        window.setFrame(small, display: true)
        await sleep(0.3)
        key(53); await sleep(0.4)
        check("Esc closes help", !model.helpShown, model.helpShown)
        key(44, .shift); await sleep(0.4); key(44, .shift); await sleep(0.4)
        check("? closes help", !model.helpShown, model.helpShown)
        key(44, .shift); await sleep(0.6)
        click(0.5, 0.93); await sleep(0.6)
        check("click on help card keeps it", model.helpShown, model.helpShown)
        click(0.02, 0.5); await sleep(0.8)
        check("click outside closes help", !model.helpShown, model.helpShown)
    }

    private func popover() async {
        model.showPanel()
        model.soundShown = true
        await sleep(1.2)
        let found = NSApp.windows.first { $0 !== window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        check("sound popover opens", found != nil, found?.frame.size ?? .zero)
        if let view = found?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
           let context = CGContext(data: nil, width: 720, height: 405, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let size = view.bounds.size
            let rect = CGRect(x: (720 - size.width) / 2, y: (405 - size.height) / 2, width: size.width, height: size.height)
            context.setFillColor(CGColor(gray: 0.16, alpha: 1))
            context.fill(rect)
            if let image = rep.cgImage { context.draw(image, in: rect) }
            if let result = context.makeImage() { shots.append(("popover", result)) }
        }
        model.soundShown = false
        await sleep(0.6)
    }

    // MARK: то, что раньше не проверялось

    /// y полосы перемотки от низа окна, края по x.
    private let barY = 55.0, barLeft = 55.0, barRight = 664.0

    func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
        guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private func extras() async {
        model.open(file)
        await wait { model.title == file.lastPathComponent && model.duration > 90 }
        await sleep(1)
        model.pause()
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        model.showPanel(); await sleep(0.5)

        let x1 = barLeft + (barRight - barLeft) * 0.2, x2 = barLeft + (barRight - barLeft) * 0.7
        mouse(.leftMouseDown, x1, barY); await sleep(0.3)
        for i in 1...5 { mouse(.leftMouseDragged, x1 + (x2 - x1) * Double(i) / 5, barY); await sleep(0.1) }
        await sleep(0.6)
        let during = model.engine.currentTime / model.duration
        check("drag seek bar: live", abs(during - 0.7) < 0.03, during)
        await snapshot("seekbar-drag")
        mouse(.leftMouseUp, x2, barY); await settle()
        check("drag seek bar: release", abs(model.engine.currentTime / model.duration - 0.7) < 0.02, model.engine.currentTime / model.duration)
        model.hover = nil
        let frameBefore = window.frame
        mouse(.mouseMoved, x1, barY); await sleep(0.6)
        check("seek bar drag did not move window", frameBefore.origin.x == 40, NSStringFromRect(frameBefore))
        print("SELFTEST наведение посланным событием: \(model.hover.map { String($0) } ?? "не доходит, нужна настоящая мышь")")
        model.hover = 0.35
        await snapshot("seekbar-hover")
        model.hover = nil

        let delegate = NSApp.delegate as? AppDelegate
        key(31, .command); await sleep(1.5)
        check("Cmd+O shows open panel", delegate?.openPanel?.isVisible == true, delegate?.openPanel != nil)
        delegate?.openPanel?.cancel(nil)
        await wait(3) { delegate?.openPanel == nil }
        check("open panel cancel", delegate?.openPanel == nil, delegate?.openPanel == nil)

        let series = Self.directory.appendingPathComponent("series")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", "-a", Bundle.main.bundlePath, series.appendingPathComponent("Серия 02.mp4").path]
        try? process.run()
        await wait(8) { model.title == "Серия 02.mp4" }
        check("open -a opens file in running app", model.title == "Серия 02.mp4", model.title)

        let taken = model.drop([NSItemProvider(object: series.appendingPathComponent("Серия 01.mp4") as NSURL)])
        await wait(5) { model.title == "Серия 01.mp4" }
        check("drop handler", taken && model.title == "Серия 01.mp4", model.title)

        model.open(Self.directory.appendingPathComponent("multi/multi.mkv"))
        await wait { model.title == "multi.mkv" && !model.tracks.audio.isEmpty }
        model.pause()
        await sleep(0.5)
        let audio = model.tracks.selectedAudio
        key(0); await sleep(0.6)
        let aid = await property("aid")
        check("A next audio track", model.tracks.selectedAudio != audio && aid == model.tracks.selectedAudio.map(String.init),
              "длина \(model.duration), ошибка \(model.errorText ?? "нет"), дорожек \(model.tracks.audio.count), было \(audio ?? 0), стало \(aid ?? "-")")
        let subtitle = model.tracks.selectedSubtitle
        key(1); await sleep(0.6)
        let first = await property("sid")
        key(1); await sleep(0.6)
        let second = await property("sid")
        check("S toggles subtitles", !model.tracks.subtitles.isEmpty && first != second && (first == "no") != (second == "no"),
              "дорожек \(model.tracks.subtitles.count), было \(subtitle ?? 0), потом \(first ?? "-") и \(second ?? "-")")

        window.level = .normal
        key(17, .command); await sleep(0.4)
        let top = window.level
        key(17, .command); await sleep(0.4)
        check("Cmd+T on top", top == .floating && window.level == .normal, "\(top.rawValue) -> \(window.level.rawValue)")
        window.level = .normal

        model.open(file)
        await wait { model.title == file.lastPathComponent && model.duration > 90 }
        var hides = 0
        controller.isFront = { true }
        controller.hideCursor = { hides += 1 }
        model.play(); await sleep(0.3)
        model.showPanel(); await sleep(0.5)
        let shown = controller.titleAlpha
        await sleep(4)
        check("panel, title bar and cursor hide", !model.panel.isVisible && controller.titleAlpha == 0 && shown == 1 && hides > 0,
              "панель \(model.panel.isVisible), идёт \(model.isPlaying), заголовок \(shown) -> \(controller.titleAlpha), курсор спрятан \(hides)")
        model.pause()

        // Настоящий полный экран занимает весь монитор: только по просьбе.
        guard CommandLine.arguments.contains("--fullscreen") else { print("SELFTEST ПРОПУСК real full screen"); return }
        model.onToggleFullScreen = realFullScreen
        let normal = window.frame
        var entered: Date?, exited: Date?
        let center = NotificationCenter.default
        let watchers = [
            center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { _ in entered = Date() },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { _ in exited = Date() },
        ]
        let start = Date()
        key(3)
        await wait(5) { entered != nil }
        // Сразу обратно: экран занят не дольше необходимого.
        key(53)
        await wait(5) { exited != nil }
        await sleep(0.5)
        watchers.forEach(center.removeObserver)
        let timing = String(format: "вход %.2f с, выход ещё %.2f с", (entered ?? start).timeIntervalSince(start),
                            (exited ?? start).timeIntervalSince(entered ?? start))
        // При заблокированном экране macOS полный экран не включает: это не ошибка плеера.
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] != nil {
            print("SELFTEST ПРОПУСК real full screen: экран заблокирован")
            return
        }
        check("real full screen and back", exited != nil && abs(window.frame.width - normal.width) < 2,
              "\(timing), рамка до \(NSStringFromRect(normal)) после \(NSStringFromRect(window.frame))")
    }

    func property(_ name: String) async -> String? {
        guard let core = model.engine.core else { return nil }
        return await Task.detached { core.string(name) }.value
    }

    /// Слой Metal видом не снимается: кадр берётся у mpv, панель у SwiftUI.
    func snapshot(_ name: String) async {
        await sleep(0.5)
        let view = controller.overlay
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let width = rep.pixelsWide, height = rep.pixelsHigh
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        number += 1
        if model.errorText == nil, model.url != nil, let core = model.engine.core,
           let image = await Task.detached(operation: { core.screenshot() }).value {
            let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        } else if model.errorText == nil && model.url != nil {
            print("SELFTEST кадр \(name): mpv не отдал картинку")
        }
        if let overlay = rep.cgImage { context.draw(overlay, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        guard let result = context.makeImage() else { return }
        write(result, "\(name).png")
        shots.append((name, result))
    }

    func write(_ image: CGImage, _ name: String) {
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: Self.directory.appendingPathComponent(name))
    }

    func sheet(_ shots: [(String, CGImage)], columns: Int, name: String) {
        guard !shots.isEmpty else { return }
        let cell = CGSize(width: 720, height: 405)
        let rows = (shots.count + columns - 1) / columns
        let size = CGSize(width: (cell.width + 8) * CGFloat(columns), height: (cell.height + 8) * CGFloat(rows))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for (i, shot) in shots.enumerated() {
            let box = CGRect(x: CGFloat(i % columns) * (cell.width + 8), y: size.height - CGFloat(i / columns + 1) * (cell.height + 8),
                             width: cell.width, height: cell.height)
            // Маленькое окно не растягивается.
            let fit = min(1, cell.width / CGFloat(shot.1.width), cell.height / CGFloat(shot.1.height))
            let w = CGFloat(shot.1.width) * fit, h = CGFloat(shot.1.height) * fit
            context.draw(shot.1, in: CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
        }
        if let image = context.makeImage() { write(image, name) }
    }
}
#endif
