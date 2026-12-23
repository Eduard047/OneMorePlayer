import SwiftUI
import UIKit
import PlayerCore

/// Картинка видео с масштабом и сдвигом от щипка.
struct VideoSurface: UIViewRepresentable {
    let videoView: UIView
    let zoom: Zoom

    func makeUIView(context: Context) -> VideoContainerView {
        VideoContainerView(content: videoView)
    }

    func updateUIView(_ view: VideoContainerView, context: Context) {
        view.apply(zoom)
    }
}

final class VideoContainerView: UIView {
    private let content: UIView

    init(content: UIView) {
        self.content = content
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
        content.transform = .identity
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Не frame: у вида может быть transform.
        content.bounds = CGRect(origin: .zero, size: bounds.size)
        content.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func apply(_ zoom: Zoom) {
        content.transform = CGAffineTransform(translationX: zoom.offsetX, y: zoom.offsetY)
            .scaledBy(x: zoom.scale, y: zoom.scale)
    }
}

/// Слой жестов: сырые касания идут в PlayerCore.GestureEngine.
struct GestureSurface: UIViewRepresentable {
    let model: PlayerModel
    /// Нет шторки: стрелки и пробел снова наши.
    let takesKeys: Bool

    func makeUIView(context: Context) -> GestureSurfaceView {
        GestureSurfaceView(model: model)
    }

    func updateUIView(_ view: GestureSurfaceView, context: Context) {
        if takesKeys && view.window != nil && !view.isFirstResponder { view.becomeFirstResponder() }
    }
}

final class GestureSurfaceView: UIView {
    private weak var model: PlayerModel?
    private var ids: [ObjectIdentifier: Int] = [:]
    private var nextID = 0

    init(model: PlayerModel) {
        self.model = model
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "player.surface"
        accessibilityLabel = String(localized: "Видео")
        accessibilityHint = String(localized: "Дважды коснитесь, чтобы показать или скрыть кнопки")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func accessibilityActivate() -> Bool {
        guard let model, !model.locked else {
            model?.showUnlock()
            return true
        }
        model.mutatePanel { $0.toggle(now: model.now) }
        return true
    }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    /// Клавиатура iPad: названия видны в списке сочетаний (удерживать ⌘).
    override var keyCommands: [UIKeyCommand]? {
        guard let model else { return nil }
        let step = model.settings.step
        return [
            command(UIKeyCommand.inputLeftArrow, String(localized: "Назад на \(step) с"), #selector(keyBack)),
            command(UIKeyCommand.inputRightArrow, String(localized: "Вперёд на \(step) с"), #selector(keyForward)),
            command(" ", String(localized: "Пуск или пауза"), #selector(keyPlayPause))
        ]
    }

    private func command(_ input: String, _ title: String, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(title: title, action: action, input: input, modifierFlags: [])
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func keyBack() { model?.keySeek(.left) }
    @objc private func keyForward() { model?.keySeek(.right) }
    @objc private func keyPlayPause() { model?.keyPlayPause() }

    override func layoutSubviews() {
        super.layoutSubviews()
        report()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        report()
    }

    private func report() {
        let i = window?.safeAreaInsets ?? safeAreaInsets
        model?.setSurface(width: Double(bounds.width), height: Double(bounds.height),
                          insets: EdgeInsetsValue(left: Double(i.left), right: Double(i.right),
                                                  top: Double(i.top), bottom: Double(i.bottom)))
    }

    private func send(_ phase: TouchPhase, _ touch: UITouch, _ id: Int) {
        let p = touch.location(in: self)
        model?.touch(TouchInput(phase: phase, time: touch.timestamp * 1000, id: id,
                                x: Double(p.x), y: Double(p.y)))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            nextID += 1
            ids[ObjectIdentifier(touch)] = nextID
            send(.down, touch, nextID)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let id = ids[ObjectIdentifier(touch)] { send(.move, touch, id) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let id = ids.removeValue(forKey: ObjectIdentifier(touch)) { send(.up, touch, id) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        ids = [:]
        model?.cancelGestures()
    }
}
