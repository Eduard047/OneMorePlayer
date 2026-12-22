import Foundation

/// «Что он сказал?»: назад к началу реплики, кусок идёт медленнее, потом всё возвращается.
public struct ReplayPlan: Equatable, Sendable {
    public var cueIndex: Int?
    public var start: Double
    public var end: Double
}

public enum Replay {
    public static let speed = 0.8
    public static let fallbackSeconds = 10.0
    /// Реплика, начавшаяся только что, не считается: берётся предыдущая.
    public static let justStarted = 0.5

    /// `previous` передаётся, пока прошлый повтор ещё идёт: тогда уходим ещё на реплику назад.
    public static func plan(position: Double, timeline: SubtitleTimeline?, previous: ReplayPlan?) -> ReplayPlan {
        if let timeline, !timeline.isEmpty {
            if let previous, let index = previous.cueIndex {
                let i = max(0, index - 1)
                return ReplayPlan(cueIndex: i, start: timeline.start(of: i), end: previous.end)
            }
            if previous == nil, let i = timeline.lastIndex(startingBefore: position - justStarted) {
                return ReplayPlan(cueIndex: i, start: timeline.start(of: i), end: max(position, timeline.end(of: i)))
            }
        }
        let from = previous?.start ?? position
        return ReplayPlan(cueIndex: nil, start: max(0, from - fallbackSeconds), end: previous?.end ?? position)
    }

    public static func isFinished(_ plan: ReplayPlan, position: Double) -> Bool {
        position >= plan.end
    }

    /// Пользователь сам ушёл из куска: повтор отменяется.
    public static func wasLeft(_ plan: ReplayPlan, position: Double) -> Bool {
        position < plan.start - 2 || position > plan.end + 2
    }
}
