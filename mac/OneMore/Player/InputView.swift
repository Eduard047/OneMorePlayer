import AppKit
import SwiftUI

/// Мышь и трекпад на свободном месте поверх видео (кнопки панели лежат выше и получают своё сами).
final class InputView: NSView {
    weak var model: PlayerModel?
    private var click: DispatchWorkItem?
    private var axis: Bool?
    private var scrollTime = 0.0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDragged(with event: NSEvent) {
        click?.cancel()
        // Заголовка нет: окно таскают за само видео.
        if window?.styleMask.contains(.fullScreen) == false { window?.performDrag(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let model, !model.helpShown else { return }
        click?.cancel()
        if event.clickCount == 1 {
            // Ждём, не двойной ли это щелчок: иначе панель мигает.
            let work = DispatchWorkItem { [weak model] in model?.togglePanel() }
            click = work
            DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.3), execute: work)
            return
        }
        let x = convert(event.locationInWindow, from: nil).x / max(bounds.width, 1)
        // Центральная пятая часть это полный экран, по бокам перемотка с накоплением.
        if abs(x - 0.5) <= 0.1 {
            if event.clickCount == 2 { model.onToggleFullScreen?() }
        } else {
            model.seek(by: x < 0.5 ? -5 : 5)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let model else { return }
        // Инерция после отпускания не должна мотать дальше.
        guard event.momentumPhase == [] else { return }
        let precise = event.hasPreciseScrollingDeltas
        if event.phase == .began || event.timestamp - scrollTime > 0.3 { axis = nil }
        scrollTime = event.timestamp
        let inverted = event.isDirectionInvertedFromDevice
        let right = inverted ? event.scrollingDeltaX : -event.scrollingDeltaX
        let up = inverted ? -event.scrollingDeltaY : event.scrollingDeltaY
        if axis == nil {
            guard abs(right) + abs(up) > 0.5 else { return }
            axis = abs(right) > abs(up)
        }
        if axis == true {
            guard model.duration > 0 else { return }
            model.seek(to: model.position + Double(right) * (precise ? 0.2 : 5), exact: !precise)
            model.showPanel()
        } else {
            model.setVolume(model.volume + Double(up) * (precise ? 0.004 : 0.05))
        }
        if event.phase == .ended && axis == true { model.seek(to: model.position, exact: true) }
    }

    override func magnify(with event: NSEvent) { model?.magnify(by: Double(event.magnification)) }
}

struct InputArea: NSViewRepresentable {
    let model: PlayerModel
    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.model = model
        return view
    }
    func updateNSView(_ view: InputView, context: Context) { view.model = model }
}
