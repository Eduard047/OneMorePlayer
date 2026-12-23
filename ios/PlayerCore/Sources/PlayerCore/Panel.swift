import Foundation

/// Видна ли панель плеера.
public struct PanelVisibility: Equatable, Sendable {
    public static let autoHideSeconds = 3.0

    public private(set) var isVisible = false
    public private(set) var hideAt: Double?
    private var playing = false
    /// VoiceOver и другие помощники: панель сама не прячется.
    private var assistive = false
    private var holders = 0

    public init() {}

    public mutating func show(now: Double) {
        isVisible = true
        arm(now)
    }

    public mutating func hide() {
        isVisible = false
        hideAt = nil
    }

    /// Ручное касание прячет панель и на паузе.
    public mutating func toggle(now: Double) {
        if isVisible { hide() } else { show(now: now) }
    }

    /// Нажатие на панели откладывает автоскрытие.
    public mutating func interaction(now: Double) {
        if isVisible { arm(now) }
    }

    public mutating func setPlaying(_ value: Bool, now: Double) {
        guard value != playing else { return }
        playing = value
        arm(now)
    }

    public mutating func setAssistive(_ value: Bool, now: Double) {
        assistive = value
        arm(now)
    }

    /// Пока палец ведёт по полосе или открыта шторка, панель не прячется.
    public mutating func hold() {
        holders += 1
        hideAt = nil
    }

    public mutating func release(now: Double) {
        holders = max(0, holders - 1)
        arm(now)
    }

    /// true, если панель только что спряталась сама.
    public mutating func tick(now: Double) -> Bool {
        guard isVisible, let time = hideAt, now >= time else { return false }
        hide()
        return true
    }

    private mutating func arm(_ now: Double) {
        hideAt = isVisible && playing && !assistive && holders == 0 ? now + Self.autoHideSeconds : nil
    }
}

/// Плашки и подсказки. Порядок случаев это приоритет: первый важнее.
public enum BannerKind: Int, CaseIterable, Comparable, Sendable {
    case error, introEnd, skipIntro, returnPoint, sleptAfter, recap, resumed, hint

    public static func < (a: BannerKind, b: BannerKind) -> Bool { a.rawValue < b.rawValue }
}

/// Одно место на экране: показывается одна плашка, самая важная.
public struct BannerBoard: Equatable, Sendable {
    /// Плашка со сроком, так и не дождавшаяся очереди, выбрасывается.
    public static let maximumWait = 30.0

    private struct Entry: Equatable {
        var duration: Double?
        var postedAt: Double
        var shownAt: Double?
    }

    private var entries: [BannerKind: Entry] = [:]
    public private(set) var current: BannerKind?

    public init() {}

    /// Срок отсчитывается с момента, когда плашка стала видна. nil: до отмены.
    public mutating func post(_ kind: BannerKind, duration: Double?, now: Double) {
        entries[kind] = Entry(duration: duration, postedAt: now, shownAt: nil)
        update(now: now)
    }

    public mutating func remove(_ kind: BannerKind, now: Double) {
        entries[kind] = nil
        update(now: now)
    }

    public mutating func removeAll() {
        entries = [:]
        current = nil
    }

    public func contains(_ kind: BannerKind) -> Bool { entries[kind] != nil }

    public mutating func update(now: Double) {
        for (kind, entry) in entries {
            guard let duration = entry.duration else { continue }
            if let shown = entry.shownAt {
                if now >= shown + duration { entries[kind] = nil }
            } else if now >= entry.postedAt + Self.maximumWait {
                entries[kind] = nil
            }
        }
        current = entries.keys.min()
        if let kind = current, entries[kind]?.shownAt == nil {
            entries[kind]?.shownAt = now
        }
    }
}

/// Подсказка о каждой фишке один раз, и не больше одной подсказки за запуск.
public struct HintBudget: Equatable, Sendable {
    public private(set) var usedThisLaunch = false

    public init() {}

    public mutating func claim(_ key: String, alreadyShown: Set<String>) -> Bool {
        guard !usedThisLaunch, !alreadyShown.contains(key) else { return false }
        usedThisLaunch = true
        return true
    }
}
