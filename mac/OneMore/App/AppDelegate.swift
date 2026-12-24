import AppKit
import SwiftUI
import PlayerCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: PlayerModel?
    private var controller: PlayerWindowController?
    private var nowPlaying: NowPlaying?
    private var pending: URL?
    private(set) var settingsWindow: NSWindow?
    private(set) var licencesWindow: NSWindow?
    private var privacyWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Под тестами приложение только носитель: ни окна, ни mpv.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        var arguments = Array(CommandLine.arguments.dropFirst())
        var extra: [(String, String)] = []
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.onemore.player.mac/watch.json")
        var storeURL = support
#if DEBUG
        if Probe.runIfAsked(arguments) { return }
        // Для опытов: OM_OPTS="video-sync=display-resample;profile=fast".
        extra = (ProcessInfo.processInfo.environment["OM_OPTS"] ?? "").split(separator: ";").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        if SeekTest.runIfAsked(arguments, extra: extra) { return }
        if arguments.contains("--mute") { extra.append(("mute", "yes")) }
        let report = arguments.contains("--access")
        if report { extra.append(("mute", "yes")) }
        let probe = ProcessInfo.processInfo.environment["OM_LAUNCH_PROBE"] != nil
        if probe { extra.append(("mute", "yes")); storeURL = SelfTest.directory.appendingPathComponent("probe.json") }
        let selftest = arguments.first == "--selftest" || arguments.first == "--store"
        if selftest {
            arguments.removeFirst()
            extra.append(("mute", "yes"))
            storeURL = SelfTest.directory.appendingPathComponent("watch.json")
            try? FileManager.default.removeItem(at: storeURL)
        }
#endif
        guard let engine = MPVEngine(extra: extra) else { NSApp.terminate(nil); return }
        var defaults = UserDefaults.standard
        var remembersFrame = true
#if DEBUG
        if probe { defaults = SelfTest.defaults(); remembersFrame = false }
        if selftest {
            defaults = SelfTest.defaults()
            remembersFrame = false
        }
#endif
        // Настоящее хранилище только у сборки с правом; прогоны самопроверки его не трогают.
        var testRun = false
#if DEBUG
        testRun = selftest || probe
#endif
        let cloudValues: CloudKeyValues? = !testRun && CloudPositions.entitled ? UbiquitousKeyValues() : nil
        var thumbnails: URL?
#if DEBUG
        if selftest { thumbnails = SelfTest.fresh("thumbs") }
#endif
        let model = PlayerModel(engine: engine, store: WatchStore(url: storeURL), defaults: defaults, thumbnails: thumbnails)
#if DEBUG
        if selftest {
            model.moviesFolder = SelfTest.fresh("movies")
            model.picturesFolder = SelfTest.fresh("pictures")
            model.analysisFolder = SelfTest.fresh("analysis")
        }
#endif
        if let cloudValues { model.attachCloud(cloudValues) }
        let controller = PlayerWindowController(model: model, remembersFrame: remembersFrame)
        self.model = model
        self.controller = controller
        nowPlaying = NowPlaying(model: model)
        model.onOpen = { [weak self] in self?.chooseFile() }
        model.onAdd = { [weak self] in self?.chooseSources() }
        model.onOpenSubtitles = { [weak self] in self?.chooseSubtitles() }
        model.onAllowFolder = { [weak self] folder, done in self?.chooseFolder(folder, done: done) }
        model.onOpenSettings = { [weak self] in self?.showSettings() }
        model.onSettings = { [weak self] in self?.buildMenu() }
        buildMenu()
        let file = arguments.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
#if DEBUG
        if selftest {
            SelfTest(model: model, controller: controller, path: file?.path ?? "", showTutorial: arguments.contains("--tutorial")).start()
            return
        }
#endif
#if DEBUG
        if probe {
            func stamp(_ name: String) { print("PROBE \(name) \(Date().timeIntervalSince1970)"); fflush(stdout) }
            stamp("launched")
            controller.window.orderBack(nil)
            stamp("window")
            if let file { model.open(file) }
            Task {
                while model.engine.currentTime < 0.05 { try? await Task.sleep(nanoseconds: 20_000_000) }
                stamp("playing")
                NSApp.terminate(nil)
            }
            return
        }
#endif
#if DEBUG
        if report {
            model.showsTutorial = false
            if arguments.contains("--reset") { model.library.reset() }
            controller.window.orderBack(nil)
            // Открытое из Finder приходит раньше или позже этой строки: оба пути те же, что у человека.
            if let url = pending { if url.hasDirectoryPath { model.receive([url]) } else { model.open(url) } }
            Task { await AccessReport.run(model, arguments: arguments) }
            return
        }
#endif
        controller.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if let url = pending ?? file { model.open(url) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model?.cloud?.refresh()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let urls = urls.filter(\.isFileURL)
        guard let first = urls.first else { return }
        guard let model, let controller else { pending = first; return }
        controller.window.makeKeyAndOrderFront(nil)
        model.receive(urls)
    }

    private func buildMenu() {
        NSApp.mainMenu = MainMenu.build(target: self, action: #selector(menuAction(_:)), tutorial: #selector(showTutorial),
                                       atEnd: #selector(chooseEnd(_:)), privacy: #selector(menuPrivacy))
    }

    private func window(_ title: String, _ view: some View, resizable: Bool = false) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = resizable ? [.titled, .closable, .resizable] : [.titled, .closable]
        window.title = title
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    func showSettings() {
        guard let model else { return }
        if settingsWindow == nil {
            settingsWindow = window(L("key.settings"), SettingsView(model: model, openLicences: { [weak self] in self?.showLicences() },
                                                                   openPrivacy: { [weak self] in self?.showPrivacy() }))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func showPrivacy() {
        if privacyWindow == nil { privacyWindow = window(L("settings.privacy"), PrivacyView(), resizable: true) }
        privacyWindow?.makeKeyAndOrderFront(nil)
    }

    func showLicences() {
        if licencesWindow == nil { licencesWindow = window(L("settings.licences"), LicencesView(), resizable: true) }
        licencesWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = PlayerAction(rawValue: raw) else { return }
        model?.perform(action)
    }

    @objc fileprivate func chooseEnd(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let choice = EndAction(rawValue: raw) { model?.endAction = choice }
    }

    @objc private func menuPrivacy() { showPrivacy() }

    @objc private func showTutorial() {
        guard model?.url != nil else { return }
        model?.startTutorial()
    }

    private(set) var openPanel: NSOpenPanel?

    /// Не runModal: пока открыт диалог, видео и таймеры живут дальше.
    private func pick(_ extensions: [String], folders: Bool = false, many: Bool = false, done: @escaping ([URL]) -> Void) {
        guard openPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = many
        panel.canChooseDirectories = folders
        openPanel = panel
        panel.begin { [weak self] response in
            self?.openPanel = nil
            if response == .OK, !panel.urls.isEmpty { done(panel.urls) }
        }
    }

    private func chooseFile() {
        pick(Array(VideoFiles.extensions), folders: true, many: true) { [weak self] in self?.model?.receive($0) }
    }

    /// «+»: только добавить в список.
    private func chooseSources() {
        pick(Array(VideoFiles.extensions), folders: true, many: true) { [weak self] in self?.model?.library.add($0) }
    }

    private func chooseSubtitles() {
        model?.soundShown = false
        pick(["srt", "vtt", "ass", "ssa", "sub"]) { [weak self] in
            if let url = $0.first { self?.model?.addSubtitles(url) }
        }
    }

    /// Песочница: папку человек разрешает сам, диалог уже стоит на ней.
    private func chooseFolder(_ folder: URL, done: @escaping (URL?) -> Void) {
        guard openPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder
        panel.prompt = L("notice.allow")
        openPanel = panel
        panel.begin { [weak self] response in
            self?.openPanel = nil
            done(response == .OK ? panel.url : nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.engine.core != nil else { return .terminateNow }
        model.shutdown { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// Клавиши меню без ⌘ не должны перехватывать набор в диалоге открытия и в листе.
extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(chooseEnd(_:)) {
            item.state = item.representedObject as? String == model?.endAction.rawValue ? .on : .off
            return model?.locked != true
        }
        guard let raw = item.representedObject as? String, let action = PlayerAction(rawValue: raw) else { return true }
        if let model, model.locked { return false }
        if action == .open || action == .help || action == .settings { return true }
        guard let window = controller?.window, window.isKeyWindow, !(window.firstResponder is NSText), let model else { return false }
        if model.url == nil { return [.search, .library, .fullScreen, .exitFullScreen, .onTop].contains(action) }
        if action == .previousVideo { return model.hasPrevious }
        if action == .nextVideo { return model.hasNext }
        return true
    }
}
