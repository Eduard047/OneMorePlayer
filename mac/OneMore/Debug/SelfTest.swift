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

    private let model: PlayerModel
    private let controller: PlayerWindowController
    private let file: URL
    private var window: NSWindow { controller.window }
    private var failures = 0, checks = 0, fullScreenCalls = 0
    private var shots: [(String, CGImage)] = []
    private var number = 0

    init(model: PlayerModel, controller: PlayerWindowController, path: String) {
        self.model = model
        self.controller = controller
        file = URL(fileURLWithPath: path)
    }

    private func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

    private func check(_ name: String, _ ok: Bool, _ got: Any) {
        checks += 1
        if !ok { failures += 1 }
        print("SELFTEST \(ok ? "ok  " : "FAIL") \(name): \(got)")
        fflush(stdout)
    }

    private func wait(_ seconds: Double = 10, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { await sleep(0.05) }
    }

    private func settle() async {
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

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], repeated: Bool = false) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "", charactersIgnoringModifiers: "",
                                           isARepeat: repeated, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// x и y в долях окна, y снизу.
    private func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1) {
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
    private func expect(_ name: String, delta: Double, _ input: () -> Void) async {
        await sleep(SeekAccumulator.window + 0.1)
        await settle()
        let before = model.engine.currentTime
        await trace(name + " до")
        input()
        await settle()
        let after = model.engine.currentTime
        await trace(name + " после")
        let expected = min(max(before + delta, 0), model.duration)
        // Точная перемотка встаёт на следующий кадр, а в записи стрима кадры бывают раз в секунду.
        check(name, after - expected > -0.25 && after - expected < 1.25, String(format: "%.2f -> %.2f (ждали %.2f)", before, after, expected))
    }

    func start() {
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        window.level = .floating
        window.orderFrontRegardless()
        model.onToggleFullScreen = { [weak self] in self?.fullScreenCalls += 1 }
        Task {
            await run()
            sheet()
            print("SELFTEST итог: проверок \(checks), провалов \(failures)")
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    private func run() async {
        model.open(file)
        await wait { model.duration > 0 && model.isPlaying }
        check("open", model.duration > 90 && model.isPlaying, "длина \(model.duration)")
        await sleep(1)

        key(49); await sleep(0.4)
        check("space pause", !model.isPlaying, model.isPlaying)
        key(23); await settle()
        check("digit 5", abs(model.engine.currentTime - model.duration * 0.5) < 0.5, model.engine.currentTime)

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

        await expect("double click right +5", delta: 5) { click(0.85, 0.6, count: 2) }
        await expect("triple click right +10", delta: 10) { click(0.85, 0.6, count: 3) }
        await expect("double click left -5", delta: -5) { click(0.15, 0.6, count: 2) }
        click(0.5, 0.75, count: 2); await sleep(0.5)
        check("double click centre -> full screen", fullScreenCalls == 1, fullScreenCalls)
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
        check("? opens sheet", model.helpShown && window.attachedSheet != nil, model.helpShown)
        model.helpShown = false
        await wait(3) { window.attachedSheet == nil }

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
    }

    /// Слой Metal видом не снимается: кадр берётся у mpv, панель у SwiftUI.
    private func snapshot(_ name: String) async {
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
        if model.errorText == nil, let core = model.engine.core,
           let image = await Task.detached(operation: { Self.frame(core) }).value {
            let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        } else if model.errorText == nil {
            print("SELFTEST кадр \(name): mpv не отдал картинку")
        }
        if let overlay = rep.cgImage { context.draw(overlay, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        guard let result = context.makeImage() else { return }
        write(result, "\(name).png")
        shots.append((name, result))
    }

    /// screenshot-raw: сборка MPVKit не умеет сохранять PNG сама.
    private nonisolated static func frame(_ core: MPVCore) -> CGImage? {
        core.withHandle { handle -> CGImage? in
            let words = [strdup("screenshot-raw"), strdup("video")]
            defer { words.forEach { free($0) } }
            var args: [UnsafePointer<CChar>?] = words.map { $0.map { UnsafePointer($0) } } + [nil]
            var result = mpv_node()
            guard args.withUnsafeMutableBufferPointer({ mpv_command_ret(handle, $0.baseAddress, &result) }) >= 0 else { return nil }
            defer { mpv_free_node_contents(&result) }
            guard result.format == MPV_FORMAT_NODE_MAP, let map = result.u.list?.pointee else { return nil }
            var width = 0, height = 0, stride = 0, data = Data()
            for i in 0..<Int(map.num) {
                let value = map.values[i]
                switch String(cString: map.keys[i]!) {
                case "w": width = Int(value.u.int64)
                case "h": height = Int(value.u.int64)
                case "stride": stride = Int(value.u.int64)
                case "data":
                    if let bytes = value.u.ba?.pointee { data = Data(bytes: bytes.data, count: bytes.size) }
                default: break
                }
            }
            guard width > 0, height > 0, data.count >= stride * height,
                  let provider = CGDataProvider(data: data as CFData) else { return nil }
            // bgr0: синий в младшем байте, четвёртый не используется.
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } ?? nil
    }

    private func write(_ image: CGImage, _ name: String) {
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: Self.directory.appendingPathComponent(name))
    }

    private func sheet() {
        guard !shots.isEmpty else { return }
        let cell = CGSize(width: 720, height: 405)
        let rows = (shots.count + 1) / 2
        let size = CGSize(width: cell.width * 2 + 8, height: (cell.height + 8) * CGFloat(rows))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for (i, shot) in shots.enumerated() {
            let rect = CGRect(x: CGFloat(i % 2) * (cell.width + 8), y: size.height - CGFloat(i / 2 + 1) * (cell.height + 8),
                              width: cell.width, height: cell.height)
            context.draw(shot.1, in: rect)
        }
        if let image = context.makeImage() { write(image, "sheet.png") }
    }
}
#endif
