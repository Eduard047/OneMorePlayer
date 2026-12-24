#if DEBUG
import AppKit
import PlayerCore

/// Библиотека и фишки плеера настоящими событиями.
extension SelfTest {
    /// В песочнице репозиторий не читается: OM_MEDIA указывает на копию в контейнере.
    var media: URL {
        if let path = ProcessInfo.processInfo.environment["OM_MEDIA"] { return URL(fileURLWithPath: path) }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../qa/media").standardizedFileURL
    }

    private func type(_ text: String) {
        for character in text {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: String(character),
                                               charactersIgnoringModifiers: String(character), isARepeat: false,
                                               keyCode: 0) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private func keyUp(_ code: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                           keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private func press(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        key(code, modifiers)
        await sleep(0.4)
    }

    private func size(_ width: CGFloat, _ height: CGFloat) async {
        window.setFrame(NSRect(x: 40, y: 80, width: width, height: height), display: true)
        await sleep(0.4)
    }

    private func languages(_ name: String) async {
        for language in ["ru", "en", "uk"] {
            if let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
            model.objectWillChange.send()
            model.library.tab = .folders
            await sleep(0.2)
            model.library.tab = .videos
            await thumbnails()
            await snapshot("s45-\(name)-\(language)")
        }
        Strings.bundle = .main
        model.objectWillChange.send()
    }

    private func thumbnails() async {
        await wait(15) { model.library.items.allSatisfy { model.library.thumbnails.info($0) != nil } }
        await sleep(0.3)
    }

    private func probe(_ url: URL) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
        process.arguments = ["-v", "error", "-show_entries", "format=duration,format_name:stream=codec_name,codec_type",
                             "-of", "compact=p=0:nk=1", url.path]
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return "нет ffprobe" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
    }

    /// Последнее число в выводе ffprobe это длительность.
    private func length(_ report: String) -> Double {
        report.split(whereSeparator: { " |".contains($0) }).compactMap { Double($0) }.last ?? 0
    }

    func stage45() async {
        await features()
        await library()
    }

    private func features() async {
        model.open(file)
        await wait { model.title == file.lastPathComponent && model.duration > 90 }
        await size(720, 405)
        await settle()
        model.seek(to: 300.5, exact: true)
        model.play()
        await sleep(0.5)

        await press(5)
        check("G opens map", model.overlay == .map, "\(String(describing: model.overlay))")
        let start = model.engine.currentTime, began = Date()
        await wait(30) { model.mapImages.count == 24 }
        check("map: 24 frames", model.mapImages.count == 24,
              "\(model.mapImages.count) за \(String(format: "%.1f", Date().timeIntervalSince(began))) с")
        await sleep(1)
        check("map: playback goes on", model.isPlaying && model.engine.currentTime > start + 0.5, model.engine.currentTime - start)
        await snapshot("s45-map")
        let at = model.overlayIndex
        await press(124)
        await press(125)
        check("map arrows", model.overlayIndex == at + 1 + 6, "\(at) -> \(model.overlayIndex)")
        let target = model.mapTimes[model.overlayIndex]
        await press(36)
        await settle()
        check("map Return jumps", model.overlay == nil && abs(model.engine.currentTime - target) < 2,
              "\(model.engine.currentTime), клетка \(target)")
        await press(5)
        await press(24)
        check("map = 48 frames", model.mapCount == 48, model.mapCount)
        await size(480, 270)
        await wait(40) { model.mapImages.count == 48 }
        await snapshot("s45-map48-small")
        await size(720, 405)
        await press(53)
        check("Esc closes map", model.overlay == nil && model.url != nil, model.overlay == nil)
        model.mapCount = 24

        model.pause()
        model.seek(to: 100, exact: true); await settle()
        await press(11)
        model.seek(to: 900, exact: true); await settle()
        await press(11)
        check("B adds bookmarks", model.bookmarks.count == 2 && model.store.state(file.path).bookmarks.count == 2, model.bookmarks)
        model.seek(to: 1200, exact: true); await settle()
        await press(34)
        model.seek(to: 1500, exact: true); await settle()
        await press(31)
        await settle()
        let loop = await property("ab-loop-b")
        check("I and O mark A and B", model.pointA != nil && model.pointB != nil && loop != "no",
              "\(model.pointA ?? -1) - \(model.pointB ?? -1), mpv \(loop ?? "-")")
        model.showPanel()
        await snapshot("s45-bar-marks")

        click(648.0 / 720, 24.0 / 405); await sleep(0.6)
        check("«Ещё» button opens menu", model.overlay == .more, "\(String(describing: model.overlay))")
        await snapshot("s45-more")
        // По названию, а не по счёту: новые строки меню не должны уводить проверку на соседнюю.
        for _ in 0..<(model.moreItems.firstIndex(of: .marks) ?? 0) { await press(125) }
        await press(36)
        check("«Ещё» -> marks by keyboard", model.overlay == .marks, "\(String(describing: model.overlay))")
        await snapshot("s45-marks")
        for _ in 0..<4 { await press(125) }
        await press(36)
        await settle()
        check("bookmark jump", model.overlay == nil && abs(model.engine.currentTime - model.bookmarks[0]) < 0.3, model.engine.currentTime)
        model.openMarks(); await sleep(0.3)
        for _ in 0..<5 { await press(125) }
        await press(51)
        check("⌫ removes bookmark", model.bookmarks.count == 1, model.bookmarks)
        let undo = model.actionNotice
        undo?.action()
        check("deleted bookmark offers «Вернуть» and comes back", undo != nil && model.bookmarks.count == 2 && model.store.state(file.path).bookmarks.count == 2 && model.actionNotice == nil, model.bookmarks)
        model.removeBookmark(1)
        model.actionNotice = nil
        model.markIntroStart()
        check("intro start offers its end", model.actionNotice?.button == L("key.introEnd") && model.actionNotice?.end == nil, model.actionNotice?.text ?? "nil")
        model.actionNotice = nil
        model.introStart = nil
        await press(53)

        // Повтор отрезка: две секунды по кругу.
        model.clearPoints()
        model.seek(to: 600, exact: true); await settle()
        await press(34)
        model.seek(to: 602, exact: true); await settle()
        await press(31); await settle()
        let a = model.pointA ?? 0, b = model.pointB ?? 0
        model.play(); await sleep(4.5)
        check("A-B repeats", model.engine.currentTime >= a - 0.5 && model.engine.currentTime <= b + 0.5,
              "\(model.engine.currentTime) в \(a)-\(b)")
        model.pause()

        await press(7)
        await wait(20) { !model.cutting && model.savedFile != nil }
        let clip = model.savedFile
        let report = clip.map { probe($0) } ?? "нет"
        check("X cuts into temp folder", clip?.path.hasPrefix(Self.directory.path) == true && length(report) >= 1.9 && length(report) < 20,
              "\(clip?.lastPathComponent ?? "нет"): \(report)")
        await snapshot("s45-saved")
        model.savedFile = nil

        await press(8)
        await wait(10) { model.savedFile?.pathExtension == "png" }
        let frame = model.savedFile.flatMap { NSImage(contentsOf: $0)?.representations.first }
        check("C saves frame", (frame?.pixelsWide ?? 0) > 100 && model.savedFile?.path.hasPrefix(Self.directory.path) == true,
              "\(frame?.pixelsWide ?? 0)x\(frame?.pixelsHigh ?? 0)")
        model.savedFile = nil
        model.clearPoints()

        // Поиск по репликам по своему файлу субтитров.
        let words = ["Привет, это начало", "Где мои ключи?", "Мы опоздали на поезд", "Ключи лежат на столе", "Спокойной ночи"]
        let srt = words.enumerated().map { "\($0.offset + 1)\n00:0\($0.offset + 2):00,000 --> 00:0\($0.offset + 2):03,000\n\($0.element)\n" }
            .joined(separator: "\n")
        let subtitles = Self.directory.appendingPathComponent("lines.srt")
        try? srt.write(to: subtitles, atomically: true, encoding: .utf8)
        model.addSubtitles(subtitles)
        await wait(5) { model.timeline != nil }
        await press(3, .command)
        check("Cmd+F searches lines", model.overlay == .search && window.firstResponder is NSText, "\(String(describing: model.overlay))")
        type("ключи"); await sleep(0.6)
        check("typing filters lines", model.query == "ключи" && model.searchResults.count == 2, "\(model.query): \(model.searchResults)")
        await snapshot("s45-lines")
        await press(125); await press(36); await settle()
        check("Return jumps to line", model.overlay == nil && abs(model.engine.currentTime - 300) < 0.5, model.engine.currentTime)

        model.showPanel(); await sleep(0.3)
        await press(37)
        check("L locks", model.locked, model.locked)
        keyUp(37)
        let before = (model.engine.currentTime, model.isPlaying, model.volume)
        await press(49); await press(124); await press(126)
        click(0.5, 0.5); click(0.85, 0.6, count: 2); await sleep(0.8)
        await settle()
        check("locked: keys and mouse ignored",
              model.engine.currentTime == before.0 && model.isPlaying == before.1 && model.volume == before.2,
              "\(model.engine.currentTime), идёт \(model.isPlaying), звук \(model.volume)")
        await snapshot("s45-lock")
        await press(37); keyUp(37); await sleep(1.2)
        check("short L keeps lock", model.locked, model.locked)
        key(37); await sleep(1.4); keyUp(37)
        check("holding L unlocks", !model.locked, model.locked)

        // MKV: вырезание другим контейнером.
        model.open(Self.directory.appendingPathComponent("multi/multi.mkv"))
        await wait { model.title == "multi.mkv" && model.duration > 0 && model.ready }
        await sleep(0.5); model.pause()
        model.seek(to: 0, exact: true); await settle()
        await press(34)
        model.seek(to: min(4, model.duration - 0.5), exact: true); await settle()
        await press(31); await settle()
        await press(7)
        await wait(20) { !model.cutting && model.savedFile != nil }
        let mkv = model.savedFile.map { probe($0) } ?? "нет"
        check("cut from MKV", model.savedFile?.pathExtension == "mkv" && length(mkv) > 1, "\(model.duration): \(mkv)")
        model.savedFile = nil
    }

    private func library() async {
        model.open(file)
        await wait { model.title == file.lastPathComponent && model.duration > 90 }
        await size(720, 405)
        await press(33, .command)
        check("Cmd+[ goes to library", model.url == nil, model.title)
        await sleep(4)
        check("library keeps window buttons", controller.titleAlpha == 1, controller.titleAlpha)
        model.library.reset()
        await wait(5) { model.library.items.isEmpty && !model.library.loading }
        await languages("empty")
        await size(480, 300)
        await snapshot("s45-empty-small")
        await size(720, 405)

        let folder = Self.fresh("library").appendingPathComponent("Фильмы")
        let series = folder.appendingPathComponent("Сериал")
        try? FileManager.default.createDirectory(at: series, withIntermediateDirectories: true)
        let clips = ["h264_aac.mp4", "h264_ac3.mkv", "multi.mkv", "short4s.mp4", "vertical_noaudio.mp4"]
        for name in clips { try? FileManager.default.copyItem(at: media.appendingPathComponent(name), to: folder.appendingPathComponent(name)) }
        for name in ["Серия 01.mp4", "Серия 02.mp4"] {
            try? FileManager.default.copyItem(at: media.appendingPathComponent("h264_aac.mp4"), to: series.appendingPathComponent(name))
        }
        let taken = model.drop([NSItemProvider(object: folder as NSURL)])
        await wait(8) { model.library.items.count == 7 }
        check("drop folder adds videos", taken && model.library.items.count == 7 && model.url == nil, model.library.items.count)
        // Карточки вне экрана миниатюр не просят: для проверки просим все.
        model.library.items.forEach(model.library.thumbnails.request)
        await thumbnails()
        check("thumbnails and lengths", model.library.items.allSatisfy { model.library.thumbnails.info($0)?.image != nil },
              model.library.items.map { "\($0.name)=\(model.library.thumbnails.duration($0))" })

        await press(124)
        let first = model.library.selection
        await press(124)
        let second = model.library.selection
        await press(125)
        check("arrows move selection", first != nil && second != first && model.library.selection != second,
              "\(model.library.columns) колонки, \(model.library.selection ?? "нет")")
        await press(36)
        await wait(5) { model.url != nil && model.ready }
        check("Return opens", model.url != nil, model.title)
        // Чтобы было что продолжить.
        let long = folder.appendingPathComponent("multi.mkv")
        model.open(long)
        await wait { model.title == "multi.mkv" && model.ready }
        await sleep(0.5); model.pause()
        model.store.update(long.path) { $0.position = $0.duration * 0.6; $0.lastOpened = Date() }
        model.store.update(folder.appendingPathComponent("h264_aac.mp4").path) { $0.position = 3; $0.duration = 10; $0.lastOpened = Date() }
        model.store.update(folder.appendingPathComponent("short4s.mp4").path) { $0.watched = true; $0.lastOpened = Date() }
        // Панель могла спрятаться: кнопка «Библиотека» сверху слева.
        model.showPanel(); await sleep(0.4)
        click(92.0 / 720, 1 - 17.0 / window.contentView!.bounds.height); await sleep(0.8)
        check("Library button", model.url == nil, model.title)
        // Позиция этого клипа записана самим плеером при уходе, поэтому задаём ещё раз.
        model.store.update(long.path) { $0.position = $0.duration * 0.6 }
        model.library.shown()
        await size(720, 405)
        await wait(5) { !model.library.loading }
        check("continue row", model.library.continuing.count >= 2, model.library.continuing.map(\.name))
        model.library.selection = nil
        await press(124)
        await languages("library")
        await size(480, 300)
        await snapshot("s45-library-small")
        await size(1200, 750)
        await snapshot("s45-library-wide")
        await size(720, 405)

        await press(3, .command)
        check("Cmd+F focuses search", window.firstResponder is NSText, "\(String(describing: window.firstResponder))")
        type("сери"); await sleep(0.6)
        check("search by name", model.library.grid.count == 2, model.library.grid.map(\.name))
        await press(125)
        check("Down leaves search", !(window.firstResponder is NSText) && model.library.selection != nil, model.library.selection ?? "нет")
        await press(36)
        await wait(5) { model.url != nil && model.ready }
        check("Return opens found", model.title.hasPrefix("Серия"), model.title)
        await press(53)
        check("Esc goes back to library", model.url == nil, model.title)
        model.library.query = ""

        model.library.tab = .folders
        await sleep(0.5)
        await snapshot("s45-folders")
        await press(125)
        await press(36)
        check("Return enters folder", model.library.folder != nil, model.library.folder ?? "нет")
        await thumbnails()
        await snapshot("s45-folder-open")
        await press(53)
        check("Esc leaves folder", model.library.folder == nil, model.library.folder ?? "нет")
        model.library.tab = .videos

        let added = folder.appendingPathComponent("новый.mp4")
        try? FileManager.default.copyItem(at: media.appendingPathComponent("h264_aac.mp4"), to: added)
        await wait(10) { model.library.items.count == 8 }
        check("list refreshes on new file", model.library.items.count == 8, model.library.items.count)
        try? FileManager.default.removeItem(at: added)
        await wait(10) { model.library.items.count == 7 }
        check("list refreshes on removed file", model.library.items.count == 7, model.library.items.count)
        let gone = folder.appendingPathComponent("short4s.mp4")
        if let item = model.library.items.first(where: { $0.name == gone.lastPathComponent }) {
            model.library.remove(item.id)
            await wait(5) { model.library.items.count == 6 }
            check("remove from list keeps file", model.library.items.count == 6 && FileManager.default.fileExists(atPath: gone.path),
                  model.library.items.count)
        }
    }
}
#endif
