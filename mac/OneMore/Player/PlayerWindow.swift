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

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handle(event) ? nil : event
        }
    }

    /// Стрелки и пробел работают, что бы ни нажали мышью; кроме поля ввода, листа и чужого окна.
    private func handle(_ event: NSEvent) -> Bool {
        guard let binding = KeyMap.match(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
        guard event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
        if !event.isARepeat || binding.repeats { model.keyPressed(binding.action, isRepeat: event.isARepeat) }
        return true
    }

    /// Окно по пропорциям видео: та же площадь, тот же центр, в пределах экрана.
    private func fit(_ size: CGSize) {
        // Движок при смене размера окна чуть меняет пропорции (обход для MoltenVK):
        // подгонять окно под это нельзя, иначе оно ползёт.
        let new = size.width / size.height
        guard abs(new - ratio) > ratio * 0.005 else { return }
        ratio = new
        window.contentAspectRatio = size
        guard !window.styleMask.contains(.fullScreen), let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let old = window.frame
        var width = (old.width * old.height * ratio).squareRoot()
        width = min(width, screen.width, screen.height * ratio)
        width = max(width, window.contentMinSize.width, window.contentMinSize.height * ratio)
        let height = width / ratio
        var frame = NSRect(x: old.midX - width / 2, y: old.midY - height / 2, width: width, height: height)
        frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - width)
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - height)
        window.setFrame(frame, display: true)
    }

    private func showChrome(_ visible: Bool) {
        window.standardWindowButton(.closeButton)?.superview?.animator().alphaValue = visible ? 1 : 0
        if !visible && model.isPlaying && isFront() { hideCursor() }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        // С заданными пропорциями полный экран не занимает весь дисплей.
        window.resizeIncrements = NSSize(width: 1, height: 1)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if model.videoSize.height > 0 { window.contentAspectRatio = model.videoSize }
    }

    func windowWillClose(_ notification: Notification) { model.save() }
}
