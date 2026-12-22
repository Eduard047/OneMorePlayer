import Foundation

/// Шесть шагов обучения. Засчитывается только настоящее нажатие клавиши.
struct Tutorial: Equatable {
    static let steps: [PlayerAction] = [.forward, .back, .playPause, .volumeUp, .replay, .fullScreen]
    private(set) var index = 0

    var step: PlayerAction? { index < Self.steps.count ? Self.steps[index] : nil }
    var isDone: Bool { step == nil }

    mutating func pressed(_ action: PlayerAction) {
        let action = action == .playPauseK ? .playPause : action
        if action == step { index += 1 }
    }
}
