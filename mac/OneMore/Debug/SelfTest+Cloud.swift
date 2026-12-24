#if DEBUG
import AppKit
import PlayerCore

/// «cloud»: место в iCloud на хранилище в памяти. Настоящий iCloud не трогается.
/// Идёт последним: заканчивается настоящим выходом плеера.
extension SelfTest {
    func cloudSuite() async {
        check("cloud: ad-hoc build has no entitlement", !CloudPositions.entitled && model.cloud == nil, CloudPositions.entitled)

        // Строка в настройках.
        guard let app = NSApp.delegate as? AppDelegate else { check("cloud: app delegate", false, "нет"); return }
        func switches(_ view: NSView) -> Int {
            view.subviews.reduce(view is NSSwitch ? 1 : 0) { $0 + switches($1) }
        }
        app.showSettings()
        await sleep(0.8)
        guard let settings = app.settingsWindow, let content = settings.contentView else { check("cloud: settings window", false, "нет окна"); return }
        let without = switches(content)
        let memory = MemoryKeyValues()
        model.cloudSync = true
        model.attachCloud(memory)
        await sleep(1)
        check("cloud: row hidden without entitlement, shown with test store", without > 0 && switches(content) == without + 1,
              "\(without) -> \(switches(content))")
        for code in ["ru", "en"] {
            if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
            model.objectWillChange.send()
            await sleep(0.8)
            if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: rep)
                if let image = rep.cgImage { write(image, "cloud-settings-\(code).png") }
            }
        }
        Strings.bundle = .main
        model.objectWillChange.send()
        await sleep(0.5)

        // Выключение спрашивает про удаление; кнопка удаления стирает.
        func button(_ view: NSView?, _ title: String) -> NSButton? {
            guard let view else { return nil }
            if let found = view as? NSButton, found.title == title { return found }
            return view.subviews.lazy.compactMap { button($0, title) }.first
        }
        memory.set(Data(), for: CloudSync.key(for: "1-test"))
        model.cloudSync = false
        await wait(5) { settings.attachedSheet != nil }
        let delete = button(settings.attachedSheet?.contentView, L("cloud.delete.yes"))
        check("cloud: switching off asks about deleting", delete != nil && !memory.keys.isEmpty, settings.attachedSheet != nil)
        delete?.performClick(nil)
        await wait(5) { settings.attachedSheet == nil }
        check("cloud: the dialog button deletes", memory.keys.isEmpty && settings.attachedSheet == nil, memory.keys.count)
        // Лист не даёт приложению выйти.
        if let sheet = settings.attachedSheet { settings.endSheet(sheet) }
        settings.close()
        // Без вида настроек дальнейшие переключения не открывают диалог на скрытом окне.
        settings.contentViewController = nil
        model.cloudSync = true

        // Свои файлы с неповторимым содержимым: копия фильма с хвостом из случайных байт.
        let folder = Self.fresh("cloud").standardizedFileURL
        func make(_ name: String, from source: URL? = nil) -> URL {
            let url = folder.appendingPathComponent(name)
            try? FileManager.default.copyItem(at: source ?? file, to: url)
            if source == nil, let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(UUID().uuidString.utf8))
                try? handle.close()
            }
            return url
        }
        let suffix = file.pathExtension
        let first = make("cloud one.\(suffix)")
        guard let content = ContentKey.read(first) else { check("cloud: content key", false, first.path); return }
        func entry(_ url: URL) -> CloudPosition? {
            ContentKey.read(url).flatMap { memory.data(for: CloudSync.key(for: $0)) }
                .flatMap { try? JSONDecoder().decode(CloudPosition.self, from: $0) }
        }
        /// Как будто это записало другое устройство.
        func remote(_ position: Double) {
            let value = CloudPosition(position: position, duration: 600, watched: false, movedAt: Date().timeIntervalSince1970)
            if let data = try? JSONEncoder().encode(value) { memory.set(data, for: CloudSync.key(for: content)) }
        }
        func play(_ url: URL) async {
            model.open(url)
            await wait(20) { model.ready && model.title == url.lastPathComponent && model.isPlaying }
            await sleep(0.5)
            await settle()
        }
        func go(_ time: Double) async {
            model.seek(to: time, exact: true)
            await settle()
        }
        func halt() async {
            model.pause()
            await wait { !model.isPlaying }
            await sleep(0.3)
        }

        remote(50)
        await play(first)
        check("cloud: remote place used on opening", abs(model.engine.currentTime - 50) < 4, model.engine.currentTime)
        remote(70)
        model.cloud?.remoteChanged()
        await sleep(1.5)
        check("cloud: open video does not jump", model.engine.currentTime < 60 && model.store.state(first.path).position < 60,
              "\(model.engine.currentTime), запись \(model.store.state(first.path).position)")
        await go(30)
        await halt()
        check("cloud: pause pushes", abs((entry(first)?.position ?? -1) - 30) < 3, entry(first)?.position ?? -1)
        await go(80)
        model.closeVideo()
        check("cloud: close pushes", abs((entry(first)?.position ?? -1) - 80) < 3, entry(first)?.position ?? -1)

        // Пока открыто, новость ждёт; после закрытия берётся.
        await play(first)
        await halt()
        await sleep(0.2)
        remote(90)
        model.cloud?.remoteChanged()
        let held = model.store.state(first.path).position
        model.closeVideo()
        check("cloud: news taken after close", held < 88 && model.store.state(first.path).position == 90,
              "\(held) -> \(model.store.state(first.path).position)")

        let renamed = make("renamed.\(suffix)", from: first)
        remote(45)
        await play(renamed)
        check("cloud: same file under another name", abs(model.engine.currentTime - 45) < 4, model.engine.currentTime)
        await go(model.duration - 2)
        await halt()
        let done = entry(renamed)
        check("cloud: watched sends position 0 and watched", done?.watched == true && done?.position == 0,
              "\(done?.position ?? -1), \(done?.watched ?? false)")
        model.closeVideo()

        // Отметки в библиотеке у ни разу не открытого файла.
        let unseen = make("unseen.\(suffix)")
        model.library.add([unseen])
        await wait { model.library.items.contains { $0.id == unseen.path } && !model.library.loading }
        model.library.markWatched(unseen.path)
        await wait { entry(unseen)?.watched == true }
        check("cloud: mark watched in library syncs", entry(unseen)?.watched == true && entry(unseen)?.position == 0, entry(unseen)?.watched ?? false)
        model.library.forget(unseen.path)
        await wait { entry(unseen)?.watched == false }
        check("cloud: mark new in library syncs", entry(unseen)?.watched == false && entry(unseen)?.position == 0, entry(unseen)?.watched ?? true)

        model.cloudSync = false
        remote(55)
        let writes = memory.writes
        await play(first)
        let started = model.engine.currentTime
        await go(33)
        await halt()
        model.closeVideo()
        model.library.markWatched(unseen.path)
        model.cloud?.remoteChanged()
        await sleep(1)
        check("cloud: switch off reads and writes nothing",
              abs(started - 55) > 4 && memory.writes == writes && entry(first)?.position == 55 && entry(unseen)?.watched == false,
              "старт \(started), записей \(memory.writes - writes)")
        model.cloud?.deletePlaces()
        check("cloud: delete empties the cloud", memory.keys.isEmpty, memory.keys.count)

        model.cloudSync = true
        await play(first)
        await go(60)
        var closed = false
        model.shutdown { closed = true }
        await wait { closed }
        check("cloud: quit pushes", closed && abs((entry(first)?.position ?? -1) - 60) < 3, entry(first)?.position ?? -1)
    }

    /// «realcloud put <секунда>|watched|read|off|clean»: настоящий iCloud, только в подписанной сборке.
    /// Память о просмотре при этом своя, временная: библиотеку владельца прогон не видит.
    func realCloud() async {
        guard CloudPositions.entitled else { print("REALCLOUD нет права"); return }
        let arguments = CommandLine.arguments, values = UbiquitousKeyValues()
        let word = arguments.firstIndex(of: "realcloud").map { arguments.dropFirst($0 + 1) } ?? []
        func show(_ note: String) {
            values.store.synchronize()
            let entry = ContentKey.read(file).flatMap { values.data(for: CloudSync.key(for: $0)) }.flatMap { String(data: $0, encoding: .utf8) }
            print("REALCLOUD \(note): записей \(values.keys.count), наша \(entry ?? "нет")")
            fflush(stdout)
        }
        values.store.synchronize()
        await sleep(6)
        show("до")
        if word.first == "clean" { CloudSync.removeAll(from: values); show("после удаления"); await sleep(8); return }
        if word.first == "off" { model.cloudSync = false }
        model.attachCloud(values)
        await sleep(2)
        model.open(file)
        await wait(20) { model.ready }
        await settle()
        print("REALCLOUD открылось на \(model.engine.currentTime), просмотрено \(model.store.state(file.path).watched)")
        if word.first == "put" || word.first == "off", let time = word.dropFirst().first.flatMap(Double.init) {
            model.play()
            model.seek(to: time, exact: true)
            await settle()
            await sleep(2)
            model.pause()
            await sleep(1)
        }
        if word.first == "watched" {
            model.seek(to: model.duration - 5, exact: true)
            await settle()
            await sleep(2)
        }
        model.closeVideo()
        await sleep(1)
        show("после")
        await sleep(8)
    }
}
#endif
