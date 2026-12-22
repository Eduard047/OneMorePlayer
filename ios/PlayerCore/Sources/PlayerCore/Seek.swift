import Foundation

public func clampTime(_ time: Double, duration: Double) -> Double {
    guard time.isFinite else { return 0 }
    let upper = duration.isFinite && duration > 0 ? duration : .greatestFiniteMagnitude
    return min(max(0, time), upper)
}

/// Куда встать, когда палец убран, а видео шло и пойдёт дальше. Из самого конца «пуск» начал бы
/// видео сначала, а оно должно доиграть и предложить следующее. `playing` false: место не меняется.
public func releaseTarget(_ time: Double, duration: Double, playing: Bool) -> Double {
    guard playing, duration.isFinite, duration > 0 else { return time }
    return min(time, max(0, duration - 0.5))
}

/// Накопление серии двойных касаний в позицию видео.
public struct SeekSeries: Equatable, Sendable {
    /// Позиция до начала серии: к ней ведёт «Вернуться на».
    public let origin: Double
    public private(set) var target: Double
    private var segmentBase: Double
    private var side: GestureSide?

    public init(origin: Double) {
        self.origin = origin
        self.target = origin
        self.segmentBase = origin
    }

    /// `total` берётся из команды жеста: при смене стороны он начинается заново с одного шага.
    public mutating func apply(side newSide: GestureSide, total: Int, duration: Double) -> Double {
        if let current = side, current != newSide { segmentBase = target }
        side = newSide
        let signed = newSide == .right ? Double(total) : -Double(total)
        target = clampTime(segmentBase + signed, duration: duration)
        return target
    }
}

public enum ReturnPoint {
    public static let threshold = 30.0
    public static let visibleSeconds = 6.0

    public static func shouldOffer(from: Double, to: Double) -> Bool {
        abs(to - from) >= threshold
    }
}

/// Живой кадр при ведении: одновременно выполняется одна перемотка,
/// из ожидающих остаётся только самая новая.
public struct SeekScheduler: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public var time: Double
        /// false: можно встать на соседний кадр (быстро), true: точно.
        public var exact: Bool

        public init(time: Double, exact: Bool) {
            self.time = time
            self.exact = exact
        }
    }

    public private(set) var isBusy = false
    public private(set) var pending: Request?

    public init() {}

    /// Возвращает перемотку, которую надо начать сейчас, или nil, если одна уже идёт.
    public mutating func request(_ r: Request) -> Request? {
        if isBusy {
            pending = r
            return nil
        }
        isBusy = true
        return r
    }

    /// Вызывается по окончании перемотки. Возвращает следующую.
    public mutating func finished() -> Request? {
        if let next = pending {
            pending = nil
            return next
        }
        isBusy = false
        return nil
    }

    public mutating func reset() {
        isBusy = false
        pending = nil
    }
}

/// Перемотка по полосе: чем выше увёл палец, тем точнее.
public struct BarScrubber: Equatable, Sendable {
    public private(set) var position: Double
    private var lastX: Double

    public init(position: Double, x: Double) {
        self.position = position
        self.lastX = x
    }

    public static func precision(heightAboveBar: Double) -> Double {
        if heightAboveBar < 60 { return 1 }
        if heightAboveBar < 120 { return 0.5 }
        return 0.25
    }

    public mutating func move(x: Double, heightAboveBar: Double, width: Double, duration: Double) -> Double {
        guard width > 0, duration.isFinite, duration > 0 else { return position }
        let delta = (x - lastX) / width * duration * Self.precision(heightAboveBar: heightAboveBar)
        lastX = x
        position = clampTime(position + delta, duration: duration)
        return position
    }
}
