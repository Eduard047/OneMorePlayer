import Foundation

/// Можно ли начинать воспроизведение самому или по кнопке гарнитуры и экрана блокировки.
public enum HiddenRules {
    /// `hidden`: приложение ушло с экрана. С выключенным фоном играет только «картинка в картинке».
    public static func mayPlay(hidden: Bool, backgroundAllowed: Bool, pictureInPicture: Bool) -> Bool {
        !hidden || backgroundAllowed || pictureInPicture
    }

    /// Что делать с идущим отсчётом «Ещё одну?», когда пользователь уходит.
    public enum Countdown: Equatable, Sendable {
        case keep, stop, playNext
    }

    public static func countdownOnLeaving(backgroundAllowed: Bool) -> Countdown {
        backgroundAllowed ? .playNext : .stop
    }
}

/// Последнее действие пользователя для «Уснул?»: место ПОСЛЕ действия.
public struct LastAction: Equatable, Sendable {
    public private(set) var id: String?
    public private(set) var position = 0.0
    private var unsettled = false

    public init() {}

    /// Пользователь что-то делает. Где он окажется, станет известно после действия.
    public mutating func note(id: String, position: Double) {
        self.id = id
        self.position = position
        unsettled = true
    }

    /// Действие выполнено: видео открыто, перемотка не идёт.
    public mutating func settle(id: String, position: Double) {
        guard unsettled else { return }
        self.id = id
        self.position = position
        unsettled = false
    }
}

/// Ведение по полосе принадлежит тому видео, на котором началось.
public struct DragOwner: Equatable, Sendable {
    private var video: Int?

    public init() {}

    public mutating func accepts(video current: Int) -> Bool {
        if let video { return video == current }
        video = current
        return true
    }

    /// Палец поднят.
    public mutating func release() {
        video = nil
    }
}

/// «Вырезать момент».
public enum ClipRules {
    /// Какую звуковую дорожку оставить в клипе. nil: копировать файл как есть.
    public static func audioTrack(all: [Int32], enabled: [Int32]) -> Int32? {
        all.count > 1 && enabled.count == 1 ? enabled[0] : nil
    }

    /// Имя, которое не затирает уже лежащий файл.
    public static func freeName(_ base: String, ext: String, exists: (String) -> Bool) -> String {
        var name = base + "." + ext
        var number = 2
        while exists(name) {
            name = "\(base) \(number).\(ext)"
            number += 1
        }
        return name
    }
}
