import AppKit
import PlayerCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: PlayerModel?
    private var controller: PlayerWindowController?
    private var nowPlaying: NowPlaying?
    private var pending: URL?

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
        let selftest = arguments.first == "--selftest"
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
        if selftest {
            defaults = SelfTest.defaults()
            remembersFrame = false
        }
#endif
        let model = PlayerModel(engine: engine, store: WatchStore(url: storeURL), defaults: defaults)
        let controller = PlayerWindowController(model: model, remembersFrame: remembersFrame)
        self.model = model
        self.controller = controller
        nowPlaying = NowPlaying(model: model)
        model.onOpen = { [weak self] in self?.chooseFile() }
        model.onOpenSubtitles = { [weak self] in self?.chooseSubtitles() }
        NSApp.mainMenu = MainMenu.build(target: self, action: #selector(menuAction(_:)), tutorial: #selector(showTutorial))
        let file = arguments.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
#if DEBUG
        if selftest {
            SelfTest(model: model, controller: controller, path: file?.path ?? "", showTutorial: arguments.contains("--tutorial")).start()
            return
        }
#endif
        controller.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if let url = pending ?? file { model.open(url) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        guard let model, let controller else { pending = url; return }
        controller.window.makeKeyAndOrderFront(nil)
        model.open(url)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = PlayerAction(rawValue: raw) else { return }
        model?.perform(action)
    }

    @objc private func showTutorial() {
        guard model?.url != nil else { return }
        model?.startTutorial()
    }

    private(set) var openPanel: NSOpenPanel?

    /// Не runModal: пока открыт диалог, видео и таймеры живут дальше.
    private func pick(_ extensions: [String], done: @escaping (URL) -> Void) {
        guard openPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        openPanel = panel
        panel.begin { [weak self] response in
            self?.openPanel = nil
            if response == .OK, let url = panel.url { done(url) }
        }
    }

    private func chooseFile() {
        pick(Array(VideoFiles.extensions)) { [weak self] in self?.model?.open($0) }
    }

    private func chooseSubtitles() {
        model?.soundShown = false
        pick(["srt", "vtt", "ass", "ssa", "sub"]) { [weak self] in self?.model?.addSubtitles($0) }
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
        guard let raw = item.representedObject as? String, let action = PlayerAction(rawValue: raw) else { return true }
        if action == .open || action == .help { return true }
        guard let window = controller?.window, window.isKeyWindow, !(window.firstResponder is NSText), let model else { return false }
        if action == .previousVideo { return model.hasPrevious }
        if action == .nextVideo { return model.hasNext }
        return true
    }
}
