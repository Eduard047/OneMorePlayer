import Foundation

/// Хранилище «ключ — значение», общее для устройств одного человека. Настоящее делает приложение.
public protocol CloudKeyValues: AnyObject {
    var keys: [String] { get }
    func data(for key: String) -> Data?
    func set(_ data: Data, for key: String)
    func remove(_ key: String)
}

/// В памяти: для тестов.
public final class MemoryKeyValues: CloudKeyValues {
    public private(set) var values: [String: Data] = [:]
    /// Сколько раз писали: для тестов.
    public private(set) var writes = 0
    public init() {}
    public var keys: [String] { Array(values.keys) }
    public func data(for key: String) -> Data? { values[key] }
    public func set(_ data: Data, for key: String) {
        values[key] = data
        writes += 1
    }
    public func remove(_ key: String) { values[key] = nil }
}

/// То, что уходит в облако про один файл. Ни имён, ни папок, ни устройств.
public struct CloudPosition: Codable, Equatable, Sendable {
    public var position: Double
    public var duration: Double
    public var watched: Bool
    /// Секунды с 1970 года.
    public var movedAt: Double

    public init(position: Double, duration: Double, watched: Bool, movedAt: Double) {
        self.position = position
        self.duration = duration
        self.watched = watched
        self.movedAt = movedAt
    }
}

public enum CloudSync {
    static let prefix = "v1."
    /// Настоящее хранилище вмещает 1024 ключа и 1 МБ.
    public static let limit = 500
    public static let pushEvery = 60.0
    public static let minimumChange = 5.0
    public static let futureTolerance = 86_400.0

    /// Ключ не длиннее 40 знаков: у настоящего хранилища есть предел длины ключа.
    public static func key(for content: String) -> String { prefix + content }

    /// Разбор чужих данных. nil: мусор, отрицательные числа, место за концом или время из будущего.
    static func entry(_ data: Data?, now: Date) -> CloudPosition? {
        guard let data, let e = try? JSONDecoder().decode(CloudPosition.self, from: data),
              e.position.isFinite, e.duration.isFinite, e.movedAt.isFinite,
              e.position >= 0, e.duration >= 0, e.movedAt > 0,
              e.duration > 0 ? e.position <= e.duration + 1 : e.position == 0,
              e.movedAt <= now.timeIntervalSince1970 + futureTolerance else { return nil }
        return e
    }

    /// Стирает все сохранённые места из облака.
    public static func removeAll(from cloud: CloudKeyValues) {
        for key in cloud.keys where key.hasPrefix(prefix) { cloud.remove(key) }
    }
}

extension WatchStore {
    /// Видео открыто и готово (`id`), или плеер его оставил (nil). Пока оно открыто, чужое место
    /// к нему не применяется; после закрытия берётся более новое. true: запись изменилась.
    @discardableResult
    public func hold(_ id: String?) -> Bool {
        let released = held
        held = id
        guard let released, released != id else { return false }
        return pull(key(released))
    }

    /// Взять из облака всё более новое и (`push`) отправить то, что новее у нас.
    /// true: что-то в записях изменилось.
    @discardableResult
    public func syncCloud(push: Bool = true) -> Bool {
        guard cloud != nil else { return false }
        var changed = false
        for (key, record) in data.videos where record.content != nil {
            if pull(key) {
                changed = true
            } else if push && record.movedAt != nil {
                pending.insert(key)
            }
        }
        if push { save() } else if changed { save(pushNow: false) }
        return changed
    }

    /// Запись только что узнала свой файл.
    func reconcile(_ key: String) {
        if !pull(key) && data.videos[key]?.movedAt != nil { pending.insert(key) }
    }

    func cloudSizes() -> [Int64] {
        (cloud?.keys ?? []).compactMap {
            $0.hasPrefix(CloudSync.prefix) ? ContentKey.size(of: String($0.dropFirst(CloudSync.prefix.count))) : nil
        }
    }

    private func pull(_ key: String) -> Bool {
        guard let cloud, held.map({ self.key($0) }) != key,
              var record = data.videos[key], let content = record.content,
              let remote = CloudSync.entry(cloud.data(for: CloudSync.key(for: content)), now: now()) else { return false }
        let date = Date(timeIntervalSince1970: remote.movedAt)
        if let moved = record.movedAt {
            // Запас на округление при переводе даты туда и обратно.
            if remote.movedAt <= moved.timeIntervalSince1970 + 0.001 { return false }
        } else if record.position > 0 || record.watched, let opened = record.lastOpened, opened > date {
            return false
        }
        if record.duration > 0 && remote.position > record.duration + 1 { return false }
        record.position = remote.position
        record.watched = remote.watched
        if record.duration <= 0 { record.duration = remote.duration }
        record.movedAt = date
        // Чтобы библиотека показала «продолжить», а не «новое».
        if remote.position > 0 || remote.watched {
            record.lastOpened = max(record.lastOpened ?? date, date)
        }
        data.videos[key] = record
        pending.remove(key)
        markDirty()
        return true
    }

    func flushCloud(pushNow: Bool) {
        guard let cloud, !pending.isEmpty else { return }
        let time = now()
        var dated: [(key: String, date: Date)] = []
        for key in pending {
            let date: Date = data.videos[key]?.movedAt ?? Date.distantPast
            dated.append((key: key, date: date))
        }
        dated.sort { $0.date > $1.date }
        let newestFirst: [String] = dated.map { $0.key }
        var wrote = false
        // В полном облаке новой записи старее самой старой там не место: иначе она гонялась бы по кругу.
        let present = cloud.keys.filter { $0.hasPrefix(CloudSync.prefix) }
        var floor = 0.0
        if present.count >= CloudSync.limit {
            floor = present.compactMap { CloudSync.entry(cloud.data(for: $0), now: time)?.movedAt }.min() ?? 0
        }
        for key in newestFirst {
            guard let record = data.videos[key], let content = record.content, let moved = record.movedAt else {
                // Без ключа содержимого отправить нечего: identify поставит запись в очередь снова.
                pending.remove(key)
                continue
            }
            let name = CloudSync.key(for: content)
            let entry = CloudPosition(
                position: record.duration > 0 ? min(record.position, record.duration) : 0,
                duration: record.duration, watched: record.watched, movedAt: moved.timeIntervalSince1970)
            if cloud.data(for: name) == nil && entry.movedAt <= floor {
                pending.remove(key)
                continue
            }
            if let old = CloudSync.entry(cloud.data(for: name), now: time),
               old.movedAt >= entry.movedAt - 0.001
                || (abs(old.position - entry.position) < CloudSync.minimumChange && old.watched == entry.watched) {
                pending.remove(key)
                continue
            }
            if !pushNow, let last = lastPush[content], time.timeIntervalSince(last) < CloudSync.pushEvery { continue }
            pending.remove(key)
            guard let raw = try? JSONEncoder().encode(entry) else { continue }
            cloud.set(raw, for: name)
            lastPush[content] = time
            wrote = true
        }
        if wrote { trim(cloud, now: time) }
    }

    /// Самые давние уходят первыми; мусор считается самым давним.
    private func trim(_ cloud: CloudKeyValues, now: Date) {
        let keys = cloud.keys.filter { $0.hasPrefix(CloudSync.prefix) }
        guard keys.count > CloudSync.limit else { return }
        var oldestFirst: [(key: String, moved: Double)] = []
        for key in keys {
            let moved: Double = CloudSync.entry(cloud.data(for: key), now: now)?.movedAt ?? 0
            oldestFirst.append((key: key, moved: moved))
        }
        oldestFirst.sort { a, b in a.moved == b.moved ? a.key < b.key : a.moved < b.moved }
        for item in oldestFirst.prefix(keys.count - CloudSync.limit) { cloud.remove(item.key) }
    }
}
