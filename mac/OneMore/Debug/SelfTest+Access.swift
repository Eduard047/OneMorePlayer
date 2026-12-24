#if DEBUG
import AppKit
import PlayerCore

/// Песочница Mac App Store. «--selftest файл access»: только эти проверки.
/// Вне песочницы закрытую папку изображают права 0300: список не читается, файлы по пути открываются.
extension SelfTest {
    private func closed(_ folder: URL, _ closed: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: closed ? 0o300 : 0o700], ofItemAtPath: folder.path)
    }

    private func series(_ name: String) -> URL {
        let folder = Self.directory.appendingPathComponent("access-\(name)")
        closed(folder, false)
        _ = Self.fresh("access-\(name)")
        // Минутный клип: короткий кончился бы посреди проверки.
        for number in ["01", "02"] {
            try? FileManager.default.copyItem(at: media.appendingPathComponent("h264_aac.mp4"), to: folder.appendingPathComponent("Серия \(number).mp4"))
        }
        try? "1\n00:00:00,000 --> 00:00:30,000\nРядом с видео\n".write(to: folder.appendingPathComponent("Серия 01.srt"),
                                                                     atomically: true, encoding: .utf8)
        closed(folder, true)
        // Как у открытого видео: без /private впереди.
        return folder.standardizedFileURL
    }

    private func shown(_ url: URL) async {
        model.open(url)
        await wait { model.url == url.standardizedFileURL && model.ready && !model.tracks.audio.isEmpty }
        model.endTutorial()
        model.pause()
        await sleep(0.5)
    }

    private var offer: ActionNotice? { model.actionNotice.flatMap { $0.button == L("notice.allow") ? $0 : nil } }

    func accessSuite() async {
        let access = model.library.access
        let was = access.sandboxed
        access.sandboxed = true
        model.showsTutorial = false
        model.endTutorial()
        model.closeOverlay()
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        let a = series("a"), b = series("b"), c = series("c"), d = series("d")
        defer {
            access.sandboxed = was
            [a, b, c, d].forEach { closed($0, false) }
        }
        let first = { (folder: URL) in folder.appendingPathComponent("Серия 01.mp4") }

        await shown(first(a))
        check("closed folder: the film alone, no subtitles, access offered",
              model.queue.count == 1 && !model.hasNext && model.cues.isEmpty && model.tracks.subtitles.isEmpty && offer != nil,
              "очередь \(model.queue.count), реплик \(model.cues.count), плашка \(model.actionNotice?.text ?? "нет")")
        await wait(5) { model.flashText == nil }
        for (width, height) in [(720.0, 405.0), (480.0, 270.0)] {
            window.setFrame(NSRect(x: 40, y: 80, width: width, height: height), display: true)
            for language in ["ru", "en", "uk"] {
                if let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
                if let notice = model.actionNotice {
                    model.actionNotice = ActionNotice(text: L("notice.folder"), button: L("notice.allow"), end: nil,
                                                      close: notice.close, action: notice.action)
                }
                model.showPanel()
                await snapshot("access-\(Int(width))-\(language)")
            }
        }
        Strings.bundle = .main
        window.setFrame(NSRect(x: 40, y: 80, width: 720, height: 405), display: true)
        // Крестик плашки.
        model.actionNotice?.close?()
        model.actionNotice = nil
        await shown(a.appendingPathComponent("Серия 02.mp4"))
        check("closed with the cross: not offered again in that folder", offer == nil, model.actionNotice?.text ?? "нет")

        await shown(first(b))
        offer?.action()
        let delegate = NSApp.delegate as? AppDelegate
        await wait(5) { delegate?.openPanel?.isVisible == true }
        let pointed = delegate?.openPanel?.directoryURL?.lastPathComponent
        check("«Allow» opens the panel on that folder", pointed == b.lastPathComponent && model.actionNotice == nil, pointed ?? "нет панели")
        delegate?.openPanel?.cancel(nil)
        await wait(5) { delegate?.openPanel == nil }
        await sleep(0.3)
        check("cancelled panel: not offered again, also after restart",
              !FileAccess(defaults: model.defaults, sandboxed: true).shouldOffer(for: first(b)), "")

        await shown(first(c))
        check("another folder is offered", offer != nil, model.actionNotice?.text ?? "нет")
        model.actionNotice = nil
        model.play()
        await sleep(0.5)
        let generation = model.generation, position = model.position
        // То, что делает система после выбора папки в диалоге.
        closed(c, false)
        model.folderAllowed(c)
        await wait(10) { !model.cues.isEmpty && model.tracks.selectedSubtitle != nil }
        await sleep(0.5)
        var path = await property("current-tracks/sub/external-filename") ?? "-"
        check("after access: next episode and subtitles without reopening",
              model.generation == generation && abs(model.position - position) < 1 && model.hasNext && model.queue.count == 2
                  && model.cues.count == 1 && path.hasSuffix("Серия 01.srt"),
              "очередь \(model.queue.count), субтитры \(path), \(position) -> \(model.position)")

        let chosen = Self.fresh("access-chosen").appendingPathComponent("выбранные.srt")
        try? "1\n00:00:00,000 --> 00:00:30,000\nРаз\n\n2\n00:00:31,000 --> 00:00:40,000\nДва\n".write(to: chosen, atomically: true, encoding: .utf8)
        model.pause()
        model.addSubtitles(chosen)
        await wait(5) { model.cues.count == 2 }
        await shown(c.appendingPathComponent("Серия 02.mp4"))
        await shown(first(c))
        await wait(5) { model.cues.count == 2 }
        await sleep(0.5)
        path = await property("current-tracks/sub/external-filename") ?? "-"
        check("subtitles picked by hand return with the film", model.cues.count == 2 && path.hasSuffix("выбранные.srt"), path)

        let again = FileAccess(defaults: model.defaults, sandboxed: true)
        check("after restart the folder and the picked file are open",
              again.heldPaths.contains(c.standardizedFileURL.path) && again.subtitle(for: first(c))?.lastPathComponent == chosen.lastPathComponent,
              again.heldPaths.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted())

        model.open(a.appendingPathComponent("нет такого.mp4"))
        await wait { model.errorText != nil }
        check("a file that is gone ends in the error card", model.errorText != nil, model.errorText ?? "нет")

        access.sandboxed = false
        await shown(first(d))
        check("outside the sandbox nothing is offered", offer == nil, model.actionNotice?.text ?? "нет")
        await realFolders()
        model.closeVideo()
    }

    /// Настоящие «Фильмы» и «Картинки». Запись туда проверяется только в песочнице; своё за собой убирается.
    private func realFolders() async {
        let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
        let movies = Sandbox.folder(.moviesDirectory), pictures = Sandbox.folder(.picturesDirectory)
        check("Movies and Pictures are the real folders", movies.path == home + "/Movies" && pictures.path == home + "/Pictures",
              "\(movies.path), \(pictures.path)")
        guard Sandbox.active else { return }
        let saved = (model.moviesFolder, model.picturesFolder)
        defer { (model.moviesFolder, model.picturesFolder) = saved }
        for (name, root, action) in [("frame", pictures, { self.model.snapshotFrame() }), ("clip", movies, {
            self.model.seek(to: 0, exact: true); self.model.pointA = 0; self.model.pointB = 2; self.model.cut()
        })] as [(String, URL, () -> Void)] {
            let folder = root.appendingPathComponent("One More"), existed = FileManager.default.fileExists(atPath: folder.path)
            model.moviesFolder = folder
            model.picturesFolder = folder
            model.savedFile = nil
            action()
            await wait(20) { model.savedFile != nil }
            let file = model.savedFile
            check("sandbox: \(name) saved to the real folder",
                  file.map { $0.path.hasPrefix(folder.path + "/") && FileManager.default.fileExists(atPath: $0.path) } == true,
                  file?.path ?? model.flashText ?? "нет")
            if let file { try? FileManager.default.removeItem(at: file) }
            // Только пустую и только созданную этой проверкой.
            if !existed { rmdir(folder.path) }
            model.savedFile = nil
        }
        model.clearPoints()
    }
}

/// «--access»: что доступно после запуска. Для ручной проверки сборки в песочнице:
/// open -n -a <app> <файл или папка> --stdout лог --args --access [--reset] [--allow] [--open=путь] [--subtitle=путь] [--forget=путь]
@MainActor
enum AccessReport {
    static func run(_ model: PlayerModel, arguments: [String]) async {
        func say(_ line: String) { print("ACCESS \(line)"); fflush(stdout) }
        func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        await sleep(3)
        func value(_ name: String) -> String? {
            arguments.first { $0.hasPrefix(name) }.map { String($0.dropFirst(name.count)) }
        }
        if let path = value("--open=") {
            model.open(URL(fileURLWithPath: path))
            await sleep(3)
        }
        say("sandbox \(Sandbox.active)")
        if let path = value("--subtitle=") {
            model.addSubtitles(URL(fileURLWithPath: path))
            await sleep(2)
        }
        if let path = value("--forget=") {
            model.library.remove(path)
            say("removed from the list: \(URL(fileURLWithPath: path).lastPathComponent)")
        }
        if arguments.contains("--allow") {
            for root in model.library.roots where root.isFolder {
                model.folderAllowed(root.url)
                model.library.remove(root.url.path)
                say("allowed and removed from the list: \(root.url.lastPathComponent)")
            }
            await sleep(1)
        }
        for root in model.library.roots {
            let url = root.url
            say("root \(url.lastPathComponent) folder \(root.isFolder) readable \(FileManager.default.isReadableFile(atPath: url.path)) listable \((try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil)")
        }
        say("held \(model.library.access.heldPaths.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted())")
        say("library \(model.library.items.map(\.name).sorted())")
        if model.url != nil {
            say("open \(model.title) ready \(model.ready) position \(String(format: "%.1f", model.position)) error \(model.errorText ?? "-")")
            say("queue \(model.queue.map(\.lastPathComponent)) cues \(model.cues.count) subtitle \(model.tracks.selectedSubtitle.map(String.init) ?? "-")")
            say("notice \(model.actionNotice?.text.replacingOccurrences(of: "\n", with: " ") ?? "-")")
        }
        say("done")
        NSApp.terminate(nil)
    }
}
#endif
