#if DEBUG
import AppKit
import Libavfilter

/// Замеры этапа 1. Запуск: One More --probe файл; результат строками в stdout.
@MainActor
final class Probe {
    private let engine: MPVEngine
    private let window: NSWindow
    private let url: URL
    private var restarts = 0
    private var readyAt: Date?
    private var failure: String?
    private let env = ProcessInfo.processInfo.environment

    private static var current: Probe?

    /// «--probe файл»: пробное окно замеров этапа 1.
    static func runIfAsked(_ arguments: [String]) -> Bool {
        guard arguments.first == "--probe",
              let path = arguments.dropFirst().first(where: { FileManager.default.fileExists(atPath: $0) }),
              let engine = MPVEngine(extra: [("mute", "yes")]) else { return false }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        engine.view.autoresizingMask = [.width, .height]
        window.contentView = engine.view
        window.center()
        // Замеры идут поверх других окон (иначе macOS тормозит перекрытое окно), фокус не забираем.
        window.level = .floating
        window.orderFrontRegardless()
        current = Probe(engine: engine, window: window, path: path)
        current?.start()
        return true
    }

    init(engine: MPVEngine, window: NSWindow, path: String) {
        self.engine = engine; self.window = window
        url = URL(fileURLWithPath: path)
    }

    private func out(_ key: String, _ value: Any) { print("RESULT \(key)=\(value)"); fflush(stdout) }
    private func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private func read(_ name: String) async -> String {
        guard let core = engine.core else { return "-" }
        return await Task.detached { core.string(name) ?? "-" }.value
    }
    private func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Ждёт следующий показанный после перемотки кадр.
    private func waitSeek() async {
        let start = Date()
        while engine.isSeeking, Date().timeIntervalSince(start) < 5 { await sleep(0.002) }
    }

    func start() {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "probe")
        Task {
            await run()
            ProcessInfo.processInfo.endActivity(activity)
            RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
    }

    private func run() async {
        out("displayAsleep", CGDisplayIsAsleep(CGMainDisplayID()) != 0)
        engine.onEvent = { [weak self] event in
            if case .ready = event { self?.readyAt = Date() }
            if case .failed(let m) = event { self?.failure = m }
            if case .warning(let m) = event { self?.out("warning", m) }
        }
        engine.core?.set("loop-file", "inf")
        let t0 = Date()
        engine.load(url)
        while readyAt == nil, failure == nil, Date().timeIntervalSince(t0) < 15 { await sleep(0.005) }
        guard let readyAt else { out("opened", "NO: \(failure ?? "timeout")"); return }
        out("opened", "yes")
        out("firstFrameMs", Int(readyAt.timeIntervalSince(t0) * 1000))
        await sleep(1)
        for p in ["video-format", "video-params/pixelformat", "width", "height", "container-fps", "hwdec-current",
                  "audio-codec-name", "audio-params/channel-count", "current-ao", "duration", "video-params/gamma"] {
            out(p, await read(p))
        }
        let tracks = await engine.tracks()
        out("tracks", "audio \(tracks.audio.count), subs \(tracks.subtitles.count)")

        // 20 секунд обычного воспроизведения.
        let counters = ["frame-drop-count", "decoder-frame-drop-count", "mistimed-frame-count", "vo-delayed-frame-count"]
        var before: [Int] = []
        for c in counters { before.append(Int(await read(c)) ?? 0) }
        let cpu0 = cpuSeconds(), wall0 = Date(), drawn0 = engine.view.videoLayer.drawn.value
        let audio0 = Double(await read("audio-pts")) ?? 0
        await sleep(20)
        let wall = Date().timeIntervalSince(wall0)
        out("cpuPercent", String(format: "%.1f", (cpuSeconds() - cpu0) / wall * 100))
        out("presentedFps", String(format: "%.1f", Double(engine.view.videoLayer.drawn.value - drawn0) / wall))
        for (i, c) in counters.enumerated() { out(c, (Int(await read(c)) ?? 0) - before[i]) }
        out("audioAdvancedS", String(format: "%.1f", (Double(await read("audio-pts")) ?? 0) - audio0))
        out("decoderService", ps())

        if env["OM_RESIZE"] != nil { await resizeExperiment() }
        guard env["OM_FULL"] != nil else { return }
        engine.pause()

        // 20 перемоток подряд по ±5 с: 10 вперёд, 10 назад.
        for exact in [false, true] {
            engine.seek(to: engine.duration / 3, exact: true); await waitSeek()
            let start = Date()
            var target = engine.duration / 3, error = 0.0, worst = 0.0
            for i in 0..<20 {
                target += i < 10 ? 5 : -5
                let one = Date()
                engine.seek(to: target, exact: exact); await waitSeek()
                worst = max(worst, Date().timeIntervalSince(one))
                error += abs((Double(await read("time-pos")) ?? 0) - target)
            }
            out(exact ? "seek20exact" : "seek20fast", String(format: "%.0f ms total, worst %.0f ms, mean miss %.2f s",
                Date().timeIntervalSince(start) * 1000, worst * 1000, error / 20))
        }

        // Ведение по полосе: 30 запросов в секунду три секунды.
        for exact in [false, true] {
            var positions = Set<Int>()
            let drawn = engine.view.videoLayer.drawn.value
            let start = Date()
            engine.onEvent = { [weak self] event in
                if case .time = event, let self, !self.engine.isSeeking { self.restarts += 1 }
            }
            restarts = 0
            for i in 0..<90 {
                engine.seek(to: engine.duration * (0.1 + 0.8 * Double(i) / 90), exact: exact)
                await sleep(1.0 / 30)
                positions.insert(Int((Double(await read("time-pos")) ?? 0) * 10))
            }
            let wall = Date().timeIntervalSince(start)
            await waitSeek()
            out(exact ? "scrubExact" : "scrubFast", String(format: "%.1f s, distinct positions %d, redraws/s %.1f",
                wall, positions.count, Double(engine.view.videoLayer.drawn.value - drawn) / wall))
        }

        // Изменение размера и полный экран на ходу.
        engine.play()
        let drops = Int(await read("frame-drop-count")) ?? 0
        let original = window.frame
        for i in 0..<60 {
            let k = CGFloat(abs(30 - i)) / 30
            window.setFrame(NSRect(x: original.minX, y: original.minY, width: 640 + 600 * k, height: 400 + 340 * k), display: true)
            await sleep(1.0 / 30)
        }
        window.setFrame(original, display: true)
        await sleep(1)
        out("resizeDrops", (Int(await read("frame-drop-count")) ?? 0) - drops)
        out("resizeDrawable", "\(engine.view.videoLayer.drawableSize) view \(engine.view.bounds.size) osd \(await read("osd-width"))x\(await read("osd-height"))")
        window.level = .normal
        NSApp.activate()
        window.toggleFullScreen(nil)
        await sleep(2.5)
        out("fullScreen", "\(window.styleMask.contains(.fullScreen)) drawable \(engine.view.videoLayer.drawableSize) osd \(await read("osd-width"))x\(await read("osd-height"))")
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        await sleep(2)
        window.level = .floating
        out("afterFullScreen", "osd \(await read("osd-width"))x\(await read("osd-height"))")
        if let shot = env["OM_SHOT"] { engine.core?.command(["screenshot-to-file", shot, "window"]); await sleep(1) }

        // Скорость, громкость, покадрово, ночной звук.
        engine.speed = 2; engine.volume = 2
        let p0 = Double(await read("time-pos")) ?? 0
        await sleep(3)
        out("speed2x", String(format: "advanced %.1f s in 3 s, volume %@, af %@", (Double(await read("time-pos")) ?? 0) - p0, await read("volume"), await read("af")))
        engine.speed = 1; engine.volume = 1
        engine.pause(); await sleep(0.3)
        let s0 = Double(await read("time-pos")) ?? 0
        engine.step(frames: 1); await sleep(0.5)
        let s1 = Double(await read("time-pos")) ?? 0
        engine.step(frames: -1); await sleep(0.8)
        out("frameStep", String(format: "+%.4f then %.4f", s1 - s0, (Double(await read("time-pos")) ?? 0) - s1))
        engine.play()
        out("nightOn", await engine.setNightSound(true))
        let a0 = Double(await read("audio-pts")) ?? 0
        await sleep(2)
        out("nightAudioAdvancedS", String(format: "%.1f", (Double(await read("audio-pts")) ?? 0) - a0))
        out("nightOff", await engine.setNightSound(false))
        for name in ["acompressor", "alimiter", "silencedetect", "silenceremove", "loudnorm", "dynaudnorm", "ebur128", "scaletempo2"] {
            out("filter_\(name)", avfilter_get_by_name(name) != nil)
        }
        if let core = engine.core {
            let added = await Task.detached { core.commandSync(["af", "add", "@sil:lavfi=[silencedetect=noise=-30dB:d=0.3]"]) }.value
            await sleep(4)
            out("silencedetect", "added \(added >= 0), metadata \(await read("af-metadata/sil"))")
            await Task.detached { _ = core.commandSync(["af", "remove", "@sil"]) }.value
        }
        engine.pause()

        // Отдельные экземпляры: 24 кадра и весь звук, пока основной жив.
        let url = self.url
        var start = Date()
        let frames = await Task.detached { Offline.frames(url: url, count: 24) }.value
        out("frames24", String(format: "%d frames in %.2f s", frames.count, Date().timeIntervalSince(start)))
        if let sheet = env["OM_SHEET"] { writeSheet(frames, to: sheet) }
        let pcm = FileManager.default.temporaryDirectory.appendingPathComponent("om-audio.pcm")
        start = Date()
        let ok = await Task.detached { Offline.dumpAudio(url: url, to: pcm) }.value
        let bytes = (try? FileManager.default.attributesOfItem(atPath: pcm.path)[.size] as? Int) ?? 0
        out("audioDump", String(format: "%@, %.0f s of audio in %.1f s", ok ? "ok" : "failed", Double(bytes) / 16000, Date().timeIntervalSince(start)))
        try? FileManager.default.removeItem(at: pcm)

        // Открытие и закрытие движка по кругу.
        for _ in 0..<5 {
            guard let extra = MPVEngine(extra: [("mute", "yes")]) else { break }
            extra.load(url); await sleep(0.5)
            await withCheckedContinuation { c in extra.shutdown { c.resume() } }
        }
        out("aliveHandlesAfterCycles", MPVCore.alive.value)
    }

    private func sizes() async -> String {
        "osd \(await read("osd-width"))x\(await read("osd-height")), swapchain \(engine.view.videoLayer.textureSize), drawable \(engine.view.videoLayer.drawableSize)"
    }

    private func resizeExperiment() async {
        out("beforeResize", await sizes())
        var f = window.frame
        f.size = NSSize(width: 1300, height: 800)
        window.setFrame(f, display: true)
        await sleep(1.5)
        out("afterResize", await sizes())
        let aspect = (Double(await read("width")) ?? 16) / (Double(await read("height")) ?? 9)
        engine.core?.set("video-aspect-override", String(format: "%.6f", aspect * 1.001))
        await sleep(1.5)
        out("afterNudge", await sizes())
        engine.pause()
        f.size = NSSize(width: 800, height: 500)
        window.setFrame(f, display: true)
        engine.core?.set("video-aspect-override", "-1")
        await sleep(1.5)
        out("pausedNudge", await sizes())
        if let shot = env["OM_SHOT"] {
            let ok = await Task.detached { [core = engine.core] in core?.commandSync(["screenshot-to-file", shot, "window"]) ?? -99 }.value
            out("screenshot", ok)
        }
        let url = self.url
        let start = Date()
        let parts = await withTaskGroup(of: Int.self) { group in
            for k in 0..<4 { group.addTask { Offline.frames(url: url, count: 24, first: k, step: 4).count } }
            return await group.reduce(0, +)
        }
        out("frames24parallel4", String(format: "%d frames in %.2f s", parts, Date().timeIntervalSince(start)))
    }

    private func ps() -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-A", "-o", "%cpu=,comm="]
        p.standardOutput = pipe
        try? p.run()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(separator: "\n").filter { $0.contains("VTDecoder") }
            .map { "\($0.split(separator: " ").first ?? "?")%" }.joined(separator: ",")
    }

    private func writeSheet(_ frames: [CGImage], to path: String) {
        let w = 320, h = 180
        guard let context = CGContext(data: nil, width: w * 6, height: h * 4, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        for (i, f) in frames.enumerated() {
            context.draw(f, in: CGRect(x: i % 6 * w, y: (3 - i / 6) * h, width: w, height: h))
        }
        if let image = context.makeImage() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
