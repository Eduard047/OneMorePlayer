#if DEBUG
import AppKit
import PlayerCore

/// Проверки этапа 5b: `--selftest файл --only smart` гоняет только их.
extension SelfTest {
    private func press5b(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        key(code, modifiers)
        await sleep(0.4)
    }

    private func shot5b(_ name: String) async {
        await snapshot("s5b-" + name)
    }

    func stage5b() async {
        model.compact = false
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        if model.url == nil { model.open(file) }
        await wait(20) { model.ready && !model.tracks.audio.isEmpty }
        await wait(2) { model.tutorial != nil }
        model.endTutorial()
        model.closeOverlay()
        model.unpost(.sleptAfter)
        model.unpost(.recap)
        model.seek(to: model.duration * 0.3, exact: true, jump: false)
        model.play()
        await settle()

        // Разбор и ночной звук.
        model.gain.clearTrace()
        let started = Date()
        await press5b(45)
        check("N включает, идёт разбор с подсказкой", model.nightSound && model.analysis == nil && model.banners.current == .hint, "\(model.nightSound) \(String(describing: model.banners.current))")
        await sleep(1.6)
        await shot5b("preparing")
        await wait(120) { model.analysis != nil }
        let seconds = Date().timeIntervalSince(started)
        guard let analysis = model.analysis, let curve = model.gainCurve else { check("разбор звука", false, "нет"); return }
        check("разбор звука всего видео", Double(analysis.peaks.count) * AudioAnalysis.window > model.duration - 2,
              String(format: "%.0f с звука за %.1f с, тихих мест %d", Double(analysis.peaks.count) * 0.01, seconds, analysis.silences.count))
        let cached = (try? FileManager.default.contentsOfDirectory(atPath: model.analysisFolder.path)) ?? []
        check("разбор лежит в кэше по содержимому", cached.count == 1, cached)
        await sleep(3)
        let trace = model.gain.samples
        var gaps: [Double] = [], lag: [Double] = []
        for (a, b) in zip(trace, trace.dropFirst()) where b.position > a.position && b.position - a.position < 1 {
            gaps.append(b.clock - a.clock)
            lag.append(b.position - a.position)
        }
        let worst = lag.max() ?? 9, sorted = lag.sorted()
        check("громкость ставится ~50 раз в секунду", gaps.count > 100 && worst <= Double(GainCurve.ahead) * AudioAnalysis.window,
              String(format: "%d шагов, интервал средний %.1f мс, худший %.1f мс; отставание по звуку 99%% %.1f мс, худшее %.1f мс (запас 150)",
                     gaps.count, gaps.reduce(0, +) / Double(max(1, gaps.count)) * 1000, (gaps.max() ?? 0) * 1000,
                     sorted.isEmpty ? 0 : sorted[sorted.count * 99 / 100] * 1000, worst * 1000))
        let applied = await read("volume-gain")
        check("mpv принял volume-gain", applied != nil && abs((applied ?? 0) - curve.db(at: model.engine.currentTime)) < 6, "\(String(describing: applied)) дБ")
        model.pause()
        model.seek(to: model.duration * 0.6, exact: true, jump: false)
        await settle()
        await sleep(0.2)
        let after = await read("volume-gain") ?? -99
        check("после перемотки сразу нужное усиление", abs(after - curve.db(at: model.engine.currentTime)) < 0.7,
              String(format: "%.2f, по кривой %.2f", after, curve.db(at: model.engine.currentTime)))
        await measureLoudness(curve)
        await press5b(45)
        await sleep(0.2)
        let off = await read("volume-gain")
        check("N выключает: усиление 0", !model.nightSound && abs(off ?? 9) < 0.01, "\(String(describing: off))")

        // Тишина.
        await press5b(17)
        if let span = analysis.spans.first(where: { $0.length > 1.5 && $0.start > 5 }) {
            model.seek(to: span.start - 1, exact: true, jump: false)
            await settle()
            model.play()
            await wait(8) { model.engine.currentTime >= span.end - 0.2 }
            check("T перепрыгивает тишину", model.skipSilence && model.skippedSeconds > 0.5,
                  String(format: "тихо %.1f–%.1f, пропущено %.1f с, стоим %.1f", span.start, span.end, model.skippedSeconds, model.engine.currentTime))
            await shot5b("silence")
        } else { check("в фильме есть тишина", false, analysis.silences.count) }
        await press5b(17)
        model.pause()

        // Таймер сна.
        model.showPanel()
        await press5b(6)
        check("Z открывает таймер", model.overlay == .sleep, String(describing: model.overlay))
        await shot5b("sleep")
        key(125); await press5b(36)
        check("таймер 15 минут", model.sleep.mode == .minutes(15), "\(model.sleep.mode)")
        model.sleep.set(.minutes(1), now: model.now - 30)
        model.play()
        await sleep(1.5)
        let faded = await read("volume-gain") ?? 0
        check("последняя минута затухает", model.fade < 0.6 && model.fade > 0.3 && faded < -4, String(format: "доля %.2f, %.1f дБ", model.fade, faded))
        await shot5b("fade")
        await press5b(46); await press5b(46)
        check("клавиша добавляет 15 минут", model.fade == 1 && (model.sleepRemaining ?? 0) > 890, model.sleepRemaining ?? 0)
        model.noteActivity()
        await sleep(0.5)
        let touched = model.position
        model.seek(to: touched + 100, exact: true, jump: false)
        model.lastAction.note(id: model.url!.path, position: touched)
        model.lastAction.settle(id: model.url!.path, position: touched)
        await settle()
        model.sleep.set(.minutes(1), now: model.now - 59.5)
        await wait(5) { !model.isPlaying }
        let slept = model.store.state(model.url!.path).sleptAfter
        check("таймер ставит паузу и помнит место", !model.isPlaying && !model.sleep.isOn && abs((slept ?? -999) - touched) < 1.5,
              "\(model.isPlaying) \(String(describing: slept)) ждали \(touched)")

        // Следующее открытие предлагает вернуться.
        let url = model.url!
        model.closeVideo()
        model.open(url)
        await wait(20) { model.ready }
        await sleep(3.5)
        check("«Похоже, вы уснули»", model.banners.current == .sleptAfter, String(describing: model.banners.current))
        await shot5b("slept")
        model.acceptNotice(.sleptAfter)
        await settle()
        check("«Вернуться туда»", abs(model.engine.currentTime - (slept ?? -99)) < 0.5, model.engine.currentTime)

        // Вернуться после прыжка.
        let here = model.engine.currentTime
        model.pause()
        await press5b(26)
        check("прыжок дальше 30 с предлагает вернуться", model.banners.current == .returnPoint, String(describing: model.banners.current))
        await sleep(1.5)
        await shot5b("return")
        await press5b(6, .command)
        await settle()
        check("⌘Z возвращает", abs(model.engine.currentTime - here) < 0.5, String(format: "%.1f ждали %.1f", model.engine.currentTime, here))

        // Заставка.
        model.seek(to: 60, exact: true, jump: false); await settle()
        await press5b(34, .shift)
        model.seek(to: 80, exact: true, jump: false); await settle()
        await press5b(31, .shift)
        check("⇧I и ⇧O отмечают заставку", abs((model.intro?.start ?? 0) - 60) < 0.1 && abs((model.intro?.end ?? 0) - 80) < 0.1, String(describing: model.intro))
        model.seek(to: 65, exact: true, jump: false); await settle()
        await sleep(3.5)
        check("плашка «Пропустить заставку»", model.banners.current == .skipIntro, String(describing: model.banners.current))
        await shot5b("intro")
        await press5b(36)
        await settle()
        check("Return пропускает заставку", abs(model.engine.currentTime - 80) < 0.5, model.engine.currentTime)

        // Напоминание.
        let half = model.duration * 0.5
        model.pause()
        model.closeVideo()
        model.store.update(url.path) { $0.position = half; $0.lastOpened = Date(timeIntervalSinceNow: -100_000) }
        model.open(url)
        await wait(20) { model.ready }
        await sleep(3.5)
        check("через день предлагает напомнить", model.banners.current == .recap, String(describing: model.banners.current))
        await shot5b("recapNotice")
        await press5b(9)
        await wait(30) { model.recapImages.count == 6 }
        check("V показывает 6 кадров", model.overlay == .recap && model.recapImages.count == 6, model.recapImages.count)
        await shot5b("recap")
        await press5b(53)
        model.pause()

        // «Ещё», мини-окно, настройки, лицензии.
        model.showPanel()
        model.openMore()
        await shot5b("more")
        check("в «Ещё» есть новые строки", model.moreItems.contains(.night) && model.moreItems.contains(.removeIntro), model.moreItems.count)
        model.closeOverlay()
        model.showPanel()
        let frame = window.frame
        await press5b(35)
        check("P делает мини-окно поверх всех", model.compact && window.frame.width < 400 && window.level == .floating, window.frame)
        await shot5b("pip")
        await press5b(35)
        check("P возвращает окно", !model.compact && window.frame == frame, window.frame)
        await press5b(43, .command)
        let app = NSApp.delegate as? AppDelegate
        await sleep(0.8)
        check("⌘, открывает настройки", app?.settingsWindow?.isVisible == true, String(describing: app?.settingsWindow?.frame))
        if let view = app?.settingsWindow?.contentView { snapshotView(view, "s5b-settings") }
        app?.showLicences()
        await sleep(0.8)
        if let view = app?.licencesWindow?.contentView { snapshotView(view, "s5b-licences") }
        check("тексты лицензий в приложении", LicencesView.text.joined().count > 40_000, LicencesView.text.count)
        app?.licencesWindow?.close()
        model.seekStep = 30
        check("шаг стрелок из настроек", KeyMap.binding(.forward).name.contains("30"), KeyMap.binding(.forward).name)
        model.seekStep = 5
        app?.settingsWindow?.close()

        window.setFrame(NSRect(x: 40, y: 80, width: 960, height: 540), display: true)
        let shape = model.videoSize
        model.onVideoSize?(CGSize(width: 1080, height: 1920))
        model.onVideoSize?(CGSize(width: 1920, height: 1080))
        check("после вертикального видео окно прежнего размера", abs(window.frame.width - 960) < 2, window.frame)
        model.onVideoSize?(shape)

        let line = SelfTest.directory.appendingPathComponent("lift.srt")
        try? "1\n00:00:00,000 --> 09:00:00,000\nСубтитры стоят над панелью\n".write(to: line, atomically: true, encoding: .utf8)
        model.engine.addSubtitle(line, select: true)
        model.showPanel()
        await sleep(0.8)
        let lifted = await read("sub-pos")
        await shot5b("subtitles-over-panel")
        window.setFrame(NSRect(x: 40, y: 80, width: 480, height: 270), display: true)
        model.showPanel()
        await sleep(0.8)
        await shot5b("subtitles-over-panel-small")
        window.setFrame(NSRect(x: 40, y: 80, width: 960, height: 540), display: true)
        model.togglePanel()
        await sleep(0.5)
        let lowered = await read("sub-pos")
        check("субтитры поднимаются над панелью и опускаются", (lifted ?? 100) < 95 && lowered == 100,
              "\(lifted ?? -1) \(lowered ?? -1)")
        await shot5b("subtitles-no-panel")
        model.engine.core?.command(["sub-remove"])

        window.setFrame(NSRect(x: 40, y: 80, width: 480, height: 270), display: true)
        model.showPanel()
        model.post(.sleptAfter, duration: 15)
        await shot5b("small-notice")
        model.unpost(.sleptAfter)
        model.openSleep()
        await shot5b("small-sleep")
        model.closeOverlay()
        for language in ["en", "uk"] {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { continue }
            Strings.bundle = bundle
            model.post(.sleptAfter, duration: 15)
            model.showPanel()
            await shot5b("small-notice-" + language)
            model.unpost(.sleptAfter)
        }
        Strings.bundle = .main
    }

    private func read(_ name: String) async -> Double? {
        guard let core = model.engine.core else { return nil }
        return await Task.detached { core.double(name) }.value
    }

    private func snapshotView(_ view: NSView, _ name: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let image = rep.cgImage { shots.append((name, image)) }
    }

    /// Кривая применяется к звуку так же, как плеер (раз в 20 мс), и меряется ffmpeg ebur128.
    private func measureLoudness(_ curve: GainCurve) async {
        let url = file, track = model.tracks.selectedAudio, folder = SelfTest.fresh("loudness")
        let report = await Task.detached { () -> String in
            let plain = folder.appendingPathComponent("plain.pcm"), night = folder.appendingPathComponent("night.pcm")
            FileManager.default.createFile(atPath: plain.path, contents: nil)
            FileManager.default.createFile(atPath: night.path, contents: nil)
            guard let a = try? FileHandle(forWritingTo: plain), let b = try? FileHandle(forWritingTo: night) else { return "нет файлов" }
            // Полчаса из середины хватает и бережёт диск.
            let from = 48000 * 2 * 600, to = from + 48000 * 2 * 1800
            var at = 0
            _ = Offline.audio(url: url, track: track, cancel: Offline.Flag()) { chunk in
                let lower = max(from - at, 0), upper = min(to - at, chunk.count)
                if lower < upper {
                    let part = Array(chunk[lower..<upper])
                    var out = part
                    for i in out.indices {
                        let frame = (at + lower + i) / 2
                        let time = Double(frame / 960 * 960) / 48000
                        let value = Float(part[i]) * Float(pow(10, curve.db(at: time) / 20))
                        out[i] = Int16(max(-32768, min(32767, value)))
                    }
                    a.write(part.withUnsafeBytes { Data($0) })
                    b.write(out.withUnsafeBytes { Data($0) })
                }
                at += chunk.count
            }
            try? a.close()
            try? b.close()
            var lines: [String] = []
            for (name, pcm) in [("как есть", plain), ("ночной", night)] {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
                process.arguments = ["-hide_banner", "-nostats", "-f", "s16le", "-ar", "48000", "-ac", "2", "-i", pcm.path,
                                     "-af", "ebur128=peak=sample:framelog=verbose", "-f", "null", "-"]
                process.standardError = pipe
                guard (try? process.run()) != nil else { return "нет ffmpeg" }
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                let summary = text.components(separatedBy: "Summary:").last ?? ""
                let values = summary.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.hasPrefix("I:") || $0.hasPrefix("LRA:") || $0.hasPrefix("Peak:") }
                lines.append("\(name): " + values.joined(separator: ", "))
                try? FileManager.default.removeItem(at: pcm)
            }
            return lines.joined(separator: " | ")
        }.value
        let ranges = report.components(separatedBy: "LRA:").dropFirst().compactMap { Double($0.split(separator: " ").first ?? "") }
        let peak = report.components(separatedBy: "Peak:").last.flatMap { Double($0.split(separator: " ").first ?? "") } ?? 9
        check("ebur128: разброс громкости меньше, пик под потолком", ranges.count == 2 && ranges[1] < ranges[0] - 2 && peak <= -0.9, report)
    }
}
#endif
