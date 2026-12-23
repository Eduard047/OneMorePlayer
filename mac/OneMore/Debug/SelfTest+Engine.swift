#if DEBUG
import AppKit
import PlayerCore

/// «--selftest папка-с-фильмом engine [stress|memory]»: замок mpv, субтитры, битые файлы, память.
extension SelfTest {
    private var work: URL { Self.directory.appendingPathComponent("engine") }

    private func mpvValue(_ name: String) async -> String {
        guard let core = model.engine.core else { return "-" }
        return await Task.detached { core.string(name) ?? "-" }.value
    }

    private func opened(_ url: URL, seconds: Double = 15) async {
        model.open(url)
        await wait(seconds) { (model.ready && !model.tracks.audio.isEmpty) || model.errorText != nil }
        model.endTutorial()
        await sleep(0.8)
    }

    @discardableResult
    private func ffmpeg(_ args: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        process.arguments = ["-v", "error", "-nostdin", "-y"] + args
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Ждёт ли главный поток команду, пока другие потоки читают свойства и снимают кадры.
    func stress() async {
        await opened(file)
        guard let core = model.engine.core else { return }
        for (name, work) in [("reads", { _ = core.string("track-list") }), ("screenshot", { _ = core.screenshot() })] as [(String, @Sendable () -> Void)] {
            let stop = Offline.Flag()
            for _ in 0..<2 { Thread.detachNewThread { while !stop.value { work() } } }
            await sleep(0.2)
            var waits: [Double] = []
            for _ in 0..<300 {
                let start = DispatchTime.now().uptimeNanoseconds
                core.command(["set", "sub-delay", "0"])
                waits.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                await sleep(0.005)
            }
            stop.set()
            await sleep(0.3)
            waits.sort()
            check("main-thread command() under \(name)", waits[297] < 2, String(format: "median %.3f ms, p99 %.3f ms, max %.3f ms",
                  waits[150], waits[297], waits[299]))
        }
    }

    func engineSuite() async {
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        model.engine.core?.set("mute", "yes")
        if CommandLine.arguments.contains("memory") { await memory(); return }
        if CommandLine.arguments.contains("replay") { await replay(); return }
        if CommandLine.arguments.contains("robust") { await robustness(); return }
        await stress()
        if CommandLine.arguments.contains("stress") { return }
        await replay()
        await subtitleChoice()
        await subtitleLook()
        await robustness()
        await cancellation()
    }

    /// «Что он сказал?»: фильм без файлов субтитров рядом и нарезка без перекодирования.
    private func replay() async {
        let folder = Self.fresh("replay")
        let alone = folder.appendingPathComponent("alone.mkv"), cut = folder.appendingPathComponent("cut.mkv")
        try? FileManager.default.copyItem(at: file, to: alone)
        ffmpeg(["-ss", "60", "-t", "40", "-i", file.path, "-map", "0", "-c", "copy", cut.path])
        for (name, url, at) in [("film alone", alone, 100.0), ("cut near the start", cut, 5.0), ("cut in the middle", cut, 25.0)] {
            await opened(url)
            model.seek(to: at, exact: true, jump: false)
            await settle()
            var sid = await mpvValue("sid")
            let before = model.position
            check("\(name): no subtitles before", sid == "no", sid)
            model.sayAgain()
            var trail: [String] = []
            for _ in 0..<6 {
                await sleep(0.1)
                trail.append(String(format: "%.2f/%.1f", model.position, model.engine.speed))
            }
            let lang = await mpvValue("current-tracks/sub/lang")
            check("\(name): say again replays with subtitles in the system language",
                  model.engine.speed < 1 && lang.hasPrefix(systemLanguage.prefix(2)) && model.position - max(0, before - 10) < 1.5, "from \(before), lang \(lang), \(trail.joined(separator: " "))")
            await wait(30) { model.engine.speed == 1 }
            await sleep(0.5)
            sid = await mpvValue("sid")
            check("\(name): then speed and subtitles return", sid == "no" && model.engine.speed == 1, "sid \(sid), position \(model.position)")
        }
    }

    private func series(_ name: String, sidecar: Bool = false) -> [URL] {
        let folder = work.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (1...2).map { i in
            let url = folder.appendingPathComponent("\(name) 0\(i).mkv")
            ffmpeg(["-ss", "\(i * 60)", "-t", "40", "-i", file.path, "-map", "0", "-c", "copy", url.path])
            if sidecar {
                try? "1\n00:00:00,000 --> 00:00:30,000\nBeside the film\n".write(to: url.deletingPathExtension().appendingPathExtension("srt"), atomically: true, encoding: .utf8)
            }
            return url
        }
    }

    private func subtitleChoice() async {
        try? FileManager.default.removeItem(at: work)
        let show = series("Show"), other = series("Other"), beside = series("Beside", sidecar: true)
        await opened(show[0])
        var sid = await mpvValue("sid")
        check("embedded subtitles are off at load", sid == "no" && model.tracks.selectedSubtitle == nil && model.tracks.subtitles.count >= 3, "sid \(sid)")
        guard let ukrainian = model.tracks.subtitles.first(where: { $0.language == "ukr" }) else { check("ukr track", false, model.tracks.subtitles); return }
        model.selectSubtitle(ukrainian.id)
        await sleep(0.3)
        await opened(show[1])
        var chosen = await mpvValue("current-tracks/sub/lang")
        check("the choice carries over to the next episode", chosen == "ukr", chosen)
        await opened(other[0])
        sid = await mpvValue("sid")
        check("another folder starts without subtitles", sid == "no", "sid \(sid)")
        await opened(show[0])
        model.selectSubtitle(nil)
        await opened(show[1])
        sid = await mpvValue("sid")
        check("switched off stays off", sid == "no", "sid \(sid)")
        await opened(beside[0])
        var path = await mpvValue("current-tracks/sub/external-filename")
        check("a subtitle file beside the video is shown", path.hasSuffix("Beside 01.srt"), path)
        model.selectSubtitle(nil)
        await opened(beside[1])
        path = await mpvValue("sid")
        check("and stays off in the folder once switched off", path == "no", path)
        chosen = await mpvValue("aid")
        check("audio choice starts from auto", chosen != "no", chosen)
    }

    private func subtitleLook() async {
        let folder = work.appendingPathComponent("look")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "Where were you last night?\nI waited by the door."
        let srt = folder.appendingPathComponent("cue.srt"), ass = folder.appendingPathComponent("cue.ass")
        try? "1\n00:00:00,000 --> 00:00:50,000\n\(text)\n".write(to: srt, atomically: true, encoding: .utf8)
        try? """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 384
        PlayResY: 288

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, OutlineColour, BackColour, Bold, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV
        Style: Default,Times New Roman,11,&H0000FFFF,&H000000FF,&H00000000,0,1,1,0,2,10,10,4

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:00.00,0:00:50.00,Default,,0,0,0,,\(text.replacingOccurrences(of: "\n", with: "\\N"))

        """.write(to: ass, atomically: true, encoding: .utf8)
        var shots: [(String, CGImage)] = []
        for (shape, source, frame) in [("wide", "testsrc2=size=1280x720", NSSize(width: 480, height: 270)),
                                       ("big", "testsrc2=size=1280x720", NSSize(width: 1280, height: 720)),
                                       ("vertical", "testsrc2=size=540x960", NSSize(width: 720, height: 405))] {
            let film = folder.appendingPathComponent("\(shape).mkv")
            ffmpeg(["-f", "lavfi", "-i", "\(source):rate=24:duration=60", "-f", "lavfi", "-i", "sine=duration=60",
                    "-i", srt.path, "-i", ass.path, "-map", "0", "-map", "1", "-map", "2", "-map", "3",
                    "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-c:s", "copy", film.path])
            await opened(film)
            window.contentAspectRatio = .zero
            window.resizeIncrements = NSSize(width: 1, height: 1)
            window.setFrame(NSRect(origin: NSPoint(x: 0, y: 40), size: frame), display: true)
            model.seek(to: 10, exact: true, jump: false)
            model.pause()
            for box in [false, true] {
                model.subtitleBox = box
                for (kind, id) in [("srt", model.tracks.subtitles.first?.id), ("ass", model.tracks.subtitles.dropFirst().first?.id), ("file", nil)] {
                    if kind == "file" { model.addSubtitles(srt) } else { model.selectSubtitle(id) }
                    model.showPanel()
                    model.holdPanel()
                    await sleep(1.6)
                    let core = model.engine.core!
                    if let image = await Task.detached(operation: { core.screenshot("window") }).value {
                        shots.append(("\(shape) \(kind)\(box ? " box" : "")", image))
                    }
                    model.releasePanel()
                }
            }
        }
        model.subtitleBox = false
        check("subtitle shots", shots.count == 18, shots.count)
        sheet(shots, columns: 3, name: "sheet8.png")
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
    }

    private func robustness() async {
        let folder = work.appendingPathComponent("broken")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = (try? Data(contentsOf: file, options: .mappedIfSafe)) ?? Data()
        func make(_ name: String, _ bytes: Data) -> URL {
            let url = folder.appendingPathComponent(name)
            try? bytes.write(to: url)
            return url
        }
        let mute = folder.appendingPathComponent("silent.mkv")
        ffmpeg(["-t", "20", "-i", file.path, "-map", "0:v", "-c", "copy", mute.path])
        let cases = [("truncated mkv", make("cut.mkv", data.prefix(data.count / 20))),
                     ("header only", make("head.mkv", data.prefix(2000))),
                     ("garbage mkv", make("garbage.mkv", Data((0..<300_000).map { _ in UInt8.random(in: 0...255) }))),
                     ("text as mkv", make("text.mkv", Data(String(repeating: "not a film\n", count: 500).utf8))),
                     ("zero bytes", make("zero.mkv", Data())),
                     ("mkv without audio", mute)]
        for (name, url) in cases + Array(repeating: cases[1], count: 4) {
            let start = Date()
            model.open(url)
            await wait(15) { (model.ready && model.title == url.lastPathComponent) || model.errorText != nil }
            await sleep(1)
            model.endTutorial()
            let good = model.ready && model.duration > 0
            var seen: [String] = []
            for name in ["video-params/w", "video-frame-info/interlaced", "audio-params/format", "decoder-frame-drop-count", "estimated-frame-number", "audio-pts", "eof-reached", "demuxer-cache-duration", "file-size"] {
                seen.append("\(name)=\(await mpvValue(name))")
            }
            print("SELFTEST state \(url.lastPathComponent): \(seen.joined(separator: " "))")
            check("robust: \(name) ends in a picture or an error card", name == "header only" ? model.errorText != nil : good || model.errorText != nil,
                  String(format: "%.1f s, ", Date().timeIntervalSince(start)) + (model.errorText?.replacingOccurrences(of: "\n", with: " | ") ?? "plays, \(model.duration) s, position \(model.position)"))
        }
        let gone = folder.appendingPathComponent("gone.mkv")
        ffmpeg(["-t", "60", "-i", file.path, "-map", "0", "-c", "copy", gone.path])
        await opened(gone)
        try? FileManager.default.removeItem(at: gone)
        model.seek(to: 40, exact: true)
        await sleep(2)
        check("robust: file removed while playing keeps going or says so", model.errorText != nil || model.position > 40,
              model.errorText ?? "position \(model.position)")
        model.closeVideo()
        await opened(gone, seconds: 5)
        await wait(10) { model.errorText != nil }
        check("robust: opening a removed file shows the error card", model.errorText != nil, model.errorText ?? "no error, ready \(model.ready)")
    }

    private func cancellation() async {
        model.closeVideo()
        await wait(10) { MPVCore.alive.value == 1 }
        await opened(file)
        model.pause()
        model.openMap()
        model.setMapCount(48)
        await sleep(0.3)
        model.closeOverlay()
        await wait(5) { MPVCore.alive.value == 1 }
        check("closing the frame map stops its decoders", MPVCore.alive.value == 1, "mpv alive \(MPVCore.alive.value)")
        model.openMap()
        await wait(30) { model.mapImages.count == model.mapTimes.count }
        check("the reopened map fills", model.mapImages.count == model.mapTimes.count, model.mapImages.count)
        model.closeOverlay()
        model.analysisFolder = Self.fresh("engine-analysis")
        model.toggleNightSound()
        model.toggleSkipSilence()
        await sleep(0.3)
        let running = MPVCore.alive.value
        model.closeVideo()
        await wait(5) { MPVCore.alive.value == 1 }
        check("closing the video cancels the audio analysis", running > 1 && MPVCore.alive.value == 1, "mpv alive \(running) -> \(MPVCore.alive.value)")
        model.toggleNightSound()
    }

    private func sample() -> (mb: Double, cpu: Double) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "rss=,%cpu=", "-p", "\(ProcessInfo.processInfo.processIdentifier)"]
        process.standardOutput = pipe
        try? process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).compactMap { Double($0) }
        return parts.count == 2 ? (parts[0] / 1024, parts[1]) : (0, 0)
    }

    private func memory() async {
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let footage = file.deletingLastPathComponent()
        let films = [file, footage.appendingPathComponent("Big Buck Bunny.mp4")]
            + (1...4).map { footage.appendingPathComponent("Series/Episode 0\($0).mp4") }
        model.engine.core?.set("mute", "yes")
        print("SELFTEST memory: start \(sample())")
        for i in 0..<15 {
            await opened(films[i % films.count])
            await sleep(1)
            let during = sample()
            model.closeVideo()
            await sleep(1)
            print(String(format: "SELFTEST memory: film %2d open %.0f MB, closed %.0f MB, mpv alive %d", i + 1, during.mb, sample().mb, MPVCore.alive.value))
            fflush(stdout)
        }
        await opened(file)
        model.engine.core?.set("loop-file", "inf")
        model.engine.speed = 4
        let start = Date()
        while Date().timeIntervalSince(start) < 600 {
            await sleep(60)
            let now = sample()
            let dropped = await mpvValue("frame-drop-count"), decoder = await mpvValue("decoder-frame-drop-count")
            print(String(format: "SELFTEST memory: 4x %3.0f s, %.0f MB, CPU %.0f %%, dropped vo %@ decoder %@, time %.0f, playing %d",
                         Date().timeIntervalSince(start), now.mb, now.cpu, dropped, decoder, model.position, model.isPlaying ? 1 : 0))
            fflush(stdout)
        }
    }
}
#endif
