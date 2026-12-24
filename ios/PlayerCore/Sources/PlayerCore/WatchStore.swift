import Foundation

/// Что приложение помнит об одном видео.
public struct VideoState: Codable, Equatable, Sendable {
    public var position: Double = 0
    public var duration: Double = 0
    public var watched = false
    public var lastOpened: Date?
    public var bookmarks: [Double] = []
    /// Имя копии внешнего файла субтитров в папке приложения.
    public var subtitleFile: String?
    public var subtitleOffset: Double = 0
    public var sleptAfter: Double?
    /// Ключ содержимого файла (ContentKey). nil: ещё не читали (записи 1.1) или это «Фото».
    public var content: String?
    /// Когда зритель в последний раз сменил место или отметку «просмотрено». nil: записи прежних версий.
    public var movedAt: Date?

    public init() {}

    public var progress: Double {
        if watched { return 1 }
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    private enum CodingKeys: String, CodingKey {
        case position, duration, watched, lastOpened, bookmarks, subtitleFile, subtitleOffset, sleptAfter, content, movedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        lastOpened = try c.decodeIfPresent(Date.self, forKey: .lastOpened)
        bookmarks = try c.decodeIfPresent([Double].self, forKey: .bookmarks) ?? []
        subtitleFile = try c.decodeIfPresent(String.self, forKey: .subtitleFile)
        subtitleOffset = try c.decodeIfPresent(Double.self, forKey: .subtitleOffset) ?? 0
        sleptAfter = try c.decodeIfPresent(Double.self, forKey: .sleptAfter)
        content = try c.decodeIfPresent(String.self, forKey: .content)
        movedAt = try c.decodeIfPresent(Date.self, forKey: .movedAt)
    }
}

public struct WatchData: Codable, Equatable, Sendable {
    public var videos: [String: VideoState] = [:]
    public var intros: [String: IntroMarker] = [:]
    public var hintsShown: Set<String> = []
    /// Имя и размер файла -> запись с тем же содержимым под другим именем.
    public var aliases: [String: String] = [:]
    public var folders: [String: FolderMemory] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey { case videos, intros, hintsShown, aliases, folders }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videos = try c.decodeIfPresent([String: VideoState].self, forKey: .videos) ?? [:]
        intros = try c.decodeIfPresent([String: IntroMarker].self, forKey: .intros) ?? [:]
        hintsShown = try c.decodeIfPresent(Set<String>.self, forKey: .hintsShown) ?? []
        aliases = try c.decodeIfPresent([String: String].self, forKey: .aliases) ?? [:]
        folders = try c.decodeIfPresent([String: FolderMemory].self, forKey: .folders) ?? [:]
    }
}

/// Хранилище в одном JSON-файле. Использовать из одного потока.
public final class WatchStore {
    private let url: URL
    public internal(set) var data: WatchData
    private var dirty = false

    let now: () -> Date
    /// iCloud или его подмена. nil: обмен местами выключен, ничего не читается и не пишется.
    public var cloud: CloudKeyValues? {
        didSet { if cloud == nil { pending = []; lastPush = [:] } }
    }
    /// Записи, чьё место ещё не отправлено.
    var pending: Set<String> = []
    var lastPush: [String: Date] = [:]
    /// Открытое в плеере видео: чужие новости его не трогают.
    var held: String?

    public init(url: URL, now: @escaping () -> Date = { Date() }) {
        self.url = url
        self.now = now
        if let raw = try? Data(contentsOf: url) {
            if let decoded = try? JSONDecoder().decode(WatchData.self, from: raw) {
                data = decoded
            } else {
                // Испорченный файл откладываем в сторону, а не затираем.
                try? raw.write(to: url.appendingPathExtension("bad"))
                data = WatchData()
            }
        } else {
            data = WatchData()
        }
    }

    /// Под каким ключом лежит запись этого видео.
    func key(_ id: String) -> String {
        data.aliases[id] ?? id
    }

    public func state(_ id: String) -> VideoState {
        data.videos[key(id)] ?? VideoState()
    }

    public func isNew(_ id: String) -> Bool {
        let record = data.videos[key(id)]
        return record?.lastOpened == nil && record?.watched != true
    }

    public func update(_ id: String, _ change: (inout VideoState) -> Void) {
        var value = state(id)
        let before = value
        change(&value)
        // Доли секунды это не новое место: иначе просто открытое видео перебило бы чужой прогресс.
        let moved = abs(value.position - before.position) >= 1 || value.watched != before.watched
        if moved { value.movedAt = now() }
        if data.videos[key(id)] != value {
            data.videos[key(id)] = value
            dirty = true
            if moved && cloud != nil { pending.insert(key(id)) }
        }
    }

    // MARK: содержимое файла

    /// Какие файлы списка надо прочитать: у записи нет ключа содержимого, или записи нет,
    /// а файл такого размера уже знаком (переименовали или перенесли).
    public func needingContent(_ files: [(id: String, size: Int64)]) -> [String] {
        var sizes = Set(data.videos.values.compactMap { $0.content.flatMap(ContentKey.size(of:)) })
        sizes.formUnion(cloudSizes())
        return files.filter { file in
            if let record = data.videos[key(file.id)] { return record.content == nil }
            return sizes.contains(file.size)
        }.map(\.id)
    }

    /// `id` (имя и размер) оказался файлом с таким содержимым: место переходит вместе с ним.
    /// Совпадение имени и размера принимается, даже если байты изменились: файл мог докачиваться.
    /// true, если что-то поменялось.
    @discardableResult
    public func identify(_ id: String, content: String?) -> Bool {
        guard let content else { return false }
        let current = key(id)
        let found = data.videos[current]
        if found?.content == content { return false }
        let other = data.videos
            .filter { $0.value.content == content && $0.key != current }
            .max {
                let a = $0.value.lastOpened ?? .distantPast, b = $1.value.lastOpened ?? .distantPast
                return a == b ? $0.key > $1.key : a < b
            }
        if let other {
            if let found, found.content == nil {
                // Две записи одного файла (копии из 1.1): остаётся та, что открывали позже.
                let keepFound = (found.lastOpened ?? .distantPast) > (other.value.lastOpened ?? .distantPast)
                let kept = keepFound ? current : other.key, dropped = keepFound ? other.key : current
                var merged = merge(keepFound ? found : other.value, keepFound ? other.value : found)
                merged.content = content
                data.videos[kept] = merged
                data.videos[dropped] = nil
                for (name, target) in data.aliases where target == dropped { data.aliases[name] = kept }
                alias(dropped, to: kept)
                alias(id, to: kept)
            } else {
                alias(id, to: other.key)
            }
        } else {
            var record = found ?? VideoState()
            record.content = content
            data.videos[current] = record
        }
        dirty = true
        reconcile(self.key(id))
        return true
    }

    private func alias(_ id: String, to target: String) {
        data.aliases[id] = id == target ? nil : target
    }

    private func merge(_ newer: VideoState, _ older: VideoState) -> VideoState {
        var out = newer
        if out.duration <= 0 { out.duration = older.duration }
        for mark in older.bookmarks where !out.bookmarks.contains(where: { abs($0 - mark) < 1 }) {
            out.bookmarks.append(mark)
        }
        out.bookmarks.sort()
        if out.subtitleFile == nil {
            out.subtitleFile = older.subtitleFile
            out.subtitleOffset = older.subtitleOffset
        }
        return out
    }

    // MARK: память папки

    public func folderMemory(_ folder: String) -> FolderMemory {
        data.folders[folder] ?? FolderMemory()
    }

    public func setFolderMemory(_ memory: FolderMemory, folder: String) {
        if data.folders[folder] != memory {
            data.folders[folder] = memory
            dirty = true
        }
    }

    public func intro(folder: String) -> IntroMarker? {
        data.intros[folder]
    }

    public func setIntro(_ marker: IntroMarker?, folder: String) {
        data.intros[folder] = marker
        dirty = true
    }

    public func markHint(_ key: String) {
        if data.hintsShown.insert(key).inserted { dirty = true }
    }

    func markDirty() { dirty = true }

    /// Пишет на диск, только если что-то изменилось, и отправляет места в облако.
    /// `pushNow: false` у периодического сохранения во время игры: чаще раза в минуту не отправляется.
    public func save(pushNow: Bool = true) {
        flushCloud(pushNow: pushNow)
        guard dirty else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(data).write(to: url, options: .atomic)
            dirty = false
        } catch {
            // Оставляем dirty: попробуем ещё раз при следующем сохранении.
        }
    }
}
