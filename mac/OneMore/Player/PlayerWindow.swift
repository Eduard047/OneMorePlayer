import AppKit
import SwiftUI

/// Окно плеера: видео, поверх него SwiftUI, клавиши и поведение заголовка.
@MainActor
final class PlayerWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let overlay: NSHostingView<PlayerView>
    private let model: PlayerModel
    private var monitor: Any?
    private var ratio: CGFloat = 0
    /// Площадь, выбранная человеком: узкое видео, упёршись в экран, не должно уменьшать окно навсегда.
    private var area: CGFloat = 0
    private var fitted = NSSize.zero
    private var restore: (frame: NSRect, level: NSWindow.Level)?

    /// Подменяются самопроверкой: её окно не получает фокус.
    var isFront: () -> Bool = { false }
    var hideCursor: () -> Void = { NSCursor.setHiddenUntilMouseMoves(true) }
    var titleAlpha: CGFloat { window.standardWindowButton(.closeButton)?.superview?.alphaValue ?? -1 }

    init(model: PlayerModel, remembersFrame: Bool = true) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        overlay = NSHostingView(rootView: PlayerView(model: model))
        super.init()
        window.title = "One More"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .fullScreenPrimary
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.contentMinSize = NSSize(width: 480, height: 270)
        window.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        for view in [model.engine.view, overlay] as [NSView] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        // SwiftUI не должен диктовать окну размеры.
        overlay.sizingOptions = []
        window.contentView = content
        window.center()
        if remembersFrame { window.setFrameAutosaveName("player") }
        isFront = { [weak window] in window?.isKeyWindow ?? false }

        model.onVideoSize = { [weak self] size in self?.fit(size) }
        model.onPanel = { [weak self] visible in self?.showChrome(visible) }
        model.onToggleFullScreen = { [weak self] in self?.window.toggleFullScreen(nil) }
        model.onExitFullScreen = { [weak self] in
            guard let self, window.styleMask.contains(.fullScreen) else { return false }
            window.toggleFullScreen(nil)
            return true
        }
        model.onToggleOnTop = { [weak self] in
            guard let self else { return }
            window.level = window.level == .floating ? .normal : .floating
        }

        model.onToggleCompact = { [weak self] in self?.compact(self?.restore == nil) }
        model.onScreen = { [weak self] library in
            if library { self?.compact(false) }
            self?.screen(library)
        }
        screen(model.url == nil)

        // Крышку закрыли посреди фильма: после пробуждения он не должен идти дальше сам.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                                                          queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.pause() }
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return handle(event) ? nil : event
        }
    }

    /// Библиотеке пропорции видео не нужны, зато нужна высота.
    private func screen(_ library: Bool) {
        window.contentMinSize = NSSize(width: 480, height: library ? 300 : 270)
        guard library else { return }
        ratio = 0
        window.resizeIncrements = NSSize(width: 1, height: 1)
        if !window.styleMask.contains(.fullScreen), window.frame.height < 300 {
            var frame = window.frame
            frame.origin.y -= 300 - frame.height
            frame.size.height = 300
            window.setFrame(frame, display: true)
        }
        showChrome(true)
        // Иначе AppKit сам ставит курсор в поле поиска и забирает стрелки.
        DispatchQueue.main.async { [weak self] in self?.window.makeFirstResponder(nil) }
    }

    private func libraryKey(_ code: UInt16) -> Bool {
        let library = model.library
        switch code {
        case 123: library.move(dx: -1, dy: 0)
        case 124: library.move(dx: 1, dy: 0)
        case 126: library.move(dx: 0, dy: -1)
        case 125: library.move(dx: 0, dy: 1)
        case 36, 76, 49: if let url = library.activate() { model.open(url) }
        default: return false
        }
        return true
    }

    /// Стрелки и пробел работают, что бы ни нажали мышью; кроме поля ввода, листа и чужого окна.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === window || (model.locked && event.window == nil) else { return false }
        let code = event.keyCode
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if model.locked {
            // Меню и выход из приложения остаются системе.
            if code == 37 { model.unlockKey(down: event.type == .keyDown) }
            return !event.modifierFlags.contains(.command)
        }
        guard event.type == .keyDown, window.attachedSheet == nil else { return false }
        if window.firstResponder is NSText {
            if model.overlay == .search {
                return [53, 125, 126, 36, 76].contains(code) && model.overlayKey(code, modifiers: [])
            }
            // Из поиска библиотеки стрелка вниз и Return уходят в список.
            guard model.url == nil, plain, [53, 125, 36, 76].contains(code) else { return false }
            if code == 53 { model.library.query = "" }
            window.makeFirstResponder(nil)
            if code != 53 { model.library.selection = model.library.rows.first?.first }
            return true
        }
        if !model.helpShown {
            if model.overlay != nil && model.overlayKey(code, modifiers: event.modifierFlags) { return true }
            if model.url == nil && plain && libraryKey(code) { return true }
        }
        guard let binding = KeyMap.match(keyCode: code, modifiers: event.modifierFlags) else { return false }
        if !event.isARepeat || binding.repeats { model.keyPressed(binding.action, isRepeat: event.isARepeat) }
        return true
    }

    /// Окно по пропорциям видео: та же площадь, тот же центр, в пределах экрана.
    private func fit(_ size: CGSize) {
        // Движок при смене размера окна чуть меняет пропорции (обход для MoltenVK):
        // подгонять окно под это нельзя, иначе оно ползёт.
        guard model.url != nil else { return }
        let new = size.width / size.height
        guard abs(new - ratio) > ratio * 0.005 else { return }
        ratio = new
        window.contentAspectRatio = size
        guard !window.styleMask.contains(.fullScreen), let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let old = window.frame
        if old.size != fitted { area = old.width * old.height }
        var width = (area * ratio).squareRoot()
        width = min(width, screen.width, screen.height * ratio)
        width = max(width, window.contentMinSize.width, window.contentMinSize.height * ratio)
        let height = width / ratio
        var frame = NSRect(x: old.midX - width / 2, y: old.midY - height / 2, width: width, height: height)
        frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - width)
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - height)
        window.setFrame(frame, display: true)
        fitted = window.frame.size
    }

    /// «Картинка в картинке»: то же окно маленьким, в углу и поверх всех.
    private func compact(_ on: Bool) {
        guard on != (restore != nil), !window.styleMask.contains(.fullScreen),
              let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        if on {
            restore = (window.frame, window.level)
            let ratio = ratio > 0 ? ratio : 16.0 / 9
            let width: CGFloat = 384, height = (width / ratio).rounded()
            model.compact = true
            window.contentMinSize = NSSize(width: 240, height: 100)
            window.level = .floating
            window.collectionBehavior.insert(.canJoinAllSpaces)
            window.setFrame(NSRect(x: screen.maxX - width - 16, y: screen.minY + 16, width: width, height: height), display: true)
        } else if let old = restore {
            restore = nil
            model.compact = false
            window.contentMinSize = NSSize(width: 480, height: 270)
            window.level = old.level
            window.collectionBehavior.remove(.canJoinAllSpaces)
            window.setFrame(old.frame, display: true)
        }
    }

    private func showChrome(_ visible: Bool) {
        window.standardWindowButton(.closeButton)?.superview?.animator().alphaValue = visible ? 1 : 0
        if !visible && model.isPlaying && isFront() { hideCursor() }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        compact(false)
        // С заданными пропорциями полный экран не занимает весь дисплей.
        window.resizeIncrements = NSSize(width: 1, height: 1)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if model.url != nil && model.videoSize.height > 0 { window.contentAspectRatio = model.videoSize }
    }

    /// Закрытый плеер это выход: иначе при открытых настройках видео звучало дальше без окна.
    func windowWillClose(_ notification: Notification) {
        model.save()
        model.pause()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}
