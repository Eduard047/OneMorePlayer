#if DEBUG
import AppKit

/// «--seektest файл»: куда на самом деле встаёт точная перемотка. Опции mpv берутся из OM_OPTS.
@MainActor
enum SeekTest {
    private static var keep: (MPVEngine, NSWindow)?

    static func runIfAsked(_ arguments: [String], extra: [(String, String)]) -> Bool {
        guard arguments.first == "--seektest", arguments.count > 1,
              let engine = MPVEngine(extra: [("mute", "yes")] + extra, log: "warn", onLog: { print("MPVLOG \($0.trimmingCharacters(in: .newlines))") })
        else { return false }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 80, width: 480, height: 270), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = engine.view
        window.level = .floating
        window.orderFrontRegardless()
        keep = (engine, window)
        Task {
            await run(engine, URL(fileURLWithPath: arguments[1]), playing: arguments.contains("--playing"))
            fflush(stdout)
            NSApp.terminate(nil)
        }
        return true
    }

    private static func run(_ engine: MPVEngine, _ url: URL, playing: Bool) async {
        engine.load(url)
        for _ in 0..<100 where engine.duration == 0 || engine.isSeeking { try? await Task.sleep(nanoseconds: 100_000_000) }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if playing { engine.play() } else { engine.pause() }
        var targets = [1821.09, 1817.05, 1823.05, 1810.94, 1815.05]
        for i in 0..<35 { targets.append((65.3 + Double(i) * 98.77).rounded(.down) + Double(i % 8) * 0.25 + 0.09) }
        var bad = 0, worst = 0.0
        for target in targets where target < engine.duration - 5 {
            engine.seek(to: target, exact: true)
            let start = Date()
            while engine.isSeeking, Date().timeIntervalSince(start) < 8 { try? await Task.sleep(nanoseconds: 5_000_000) }
            // На паузе свойство доезжает чуть позже события; на ходу читаем сразу.
            if !playing { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard let core = engine.core else { return }
            let read = await Task.detached { (core.string("time-pos") ?? "-", core.string("video-pts") ?? "-", core.string("hwdec-current") ?? "-") }.value
            let got = Double(read.0) ?? -1
            let error = got - target
            if abs(error) > 0.1 { bad += 1 }
            worst = max(worst, abs(error))
            print(String(format: "SEEK target %.3f time-pos %@ video-pts %@ err %+.3f %@", target, read.0, read.1, error, read.2))
        }
        print("SEEKSUM bad \(bad) worst \(worst)")
    }
}
#endif
