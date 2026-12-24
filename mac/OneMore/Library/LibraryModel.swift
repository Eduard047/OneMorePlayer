import AppKit
import CoreServices
import PlayerCore

struct LibraryItem: Identifiable, Equatable, Sendable {
    var url: URL
    /// Путь: под ним же плеер хранит место.
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path }
    var size: Int64
    var date: Date
}

/// Добавленные файл или папка.
struct LibraryRoot: Codable, Equatable, Sendable {
    var bookmark: Data?
    var path: String
    var isFolder: Bool

    /// Закладка находит переименованное и перенесённое.
    var url: URL {
        var stale = false
        if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, options: Sandbox.resolution, relativeTo: nil,
                                            bookmarkDataIsStale: &stale) { return url.standardizedFileURL }
        return URL(fileURLWithPath: path)
    }
}

enum LibraryNav {
    /// Стрелки по рядам карточек: вбок по порядку, вверх и вниз по рядам с той же колонкой.
    static func move(_ current: String?, dx: Int, dy: Int, rows: [[String]]) -> String? {
        let flat = rows.flatMap { $0 }
        guard let current, let at = flat.firstIndex(of: current) else { return flat.first }
        if dx != 0 { return flat[min(max(at + dx, 0), flat.count - 1)] }
        var row = 0, column = 0
        for (r, line) in rows.enumerated() {
            if let c = line.firstIndex(of: current) { row = r; column = c; break }
        }
        let next = min(max(row + dy, 0), rows.count - 1)
        if next == row || rows[next].isEmpty { return current }
        return rows[next][min(column, rows[next].count - 1)]
    }

    static func rows(_ keys: [String], columns: Int) -> [[String]] {
        stride(from: 0, to: keys.count, by: max(1, columns)).map { Array(keys[$0..<min(keys.count, $0 + max(1, columns))]) }
    }
}

struct LibraryFolder: Identifiable, Equatable {
    var id: String
    var name: String { URL(fileURLWithPath: id).lastPathComponent }
    var count: Int
}

enum LibraryTab: CaseIterable { case videos, folders }

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var loading = false
    @Published var tab = LibraryTab.videos { didSet { if tab != oldValue { folder = nil; selection = nil } } }
    @Published var folder: String?
    @Published var query = "" { didSet { if query != oldValue { selection = nil } } }
    @Published var sort: LibrarySort { didSet { defaults.set(sort.rawValue, forKey: "librarySort") } }
    @Published var selection: String?
    @Published var focusSearch = 0
    /// Меняется, когда меняются записи о просмотре: карточки перечитывают их.
    @Published private(set) var version = 0
    /// Сколько колонок сейчас в сетке: нужно стрелкам.
    var columns = 3

    private(set) var roots: [LibraryRoot] = []
    private var hidden: Set<String> = []
    private let defaults: UserDefaults
    let store: WatchStore
    let thumbnails: Thumbnails
    let access: FileAccess
    private var scan = 0
    private var stream: FSEventStreamRef?
    private var visible = true

    init(defaults: UserDefaults, store: WatchStore, cache: URL?, sandboxed: Bool = Sandbox.active) {
        self.defaults = defaults
        self.store = store
        access = FileAccess(defaults: defaults, sandboxed: sandboxed)
        thumbnails = Thumbnails(folder: cache ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.onemore.player.mac/thumbs"))
        sort = LibrarySort(rawValue: defaults.string(forKey: "librarySort") ?? "") ?? .date
        if let data = defaults.data(forKey: "libraryRoots"), let saved = try? JSONDecoder().decode([LibraryRoot].self, from: data) {
            roots = saved
        }
        hidden = Set(defaults.stringArray(forKey: "libraryHidden") ?? [])
        reload()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(roots), forKey: "libraryRoots")
        defaults.set(Array(hidden), forKey: "libraryHidden")
    }

#if DEBUG
    /// Самопроверке нужен пустой список без фильма владельца.
    func reset() {
        roots.forEach { access.release($0.path) }
        roots = []
        hidden = []
        save()
        selection = nil
        folder = nil
        query = ""
        tab = .videos
        reload()
    }
#endif

    // MARK: что добавлено

    func add(_ urls: [URL]) {
        var changed = false
        for url in urls.map(\.standardizedFileURL) {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { continue }
            if !directory.boolValue && !VideoFiles.isVideo(url) { continue }
            // Добавленное заново снова видно.
            let back = hidden.filter { $0 == url.path || $0.hasPrefix(url.path + "/") }
            if !back.isEmpty { hidden.subtract(back); changed = true }
            let covered = roots.contains { root in
                root.url.path == url.path || (root.isFolder && url.path.hasPrefix(root.url.path + "/"))
            }
            if covered {
                // Открыто снова: прежняя закладка могла перестать открываться, а сейчас доступ есть.
                if access.sandboxed, let i = roots.firstIndex(where: { $0.path == url.path }), let data = access.bookmark(url) {
                    roots[i].bookmark = data
                    changed = true
                }
                continue
            }
            let data = access.bookmark(url)
            roots.append(LibraryRoot(bookmark: data, path: url.path, isFolder: directory.boolValue))
            changed = true
        }
        if changed { save() }
        reload()
    }

    /// Открытое напрямую тоже остаётся в библиотеке.
    func opened(_ file: URL) {
        thumbnails.pause(true)
        visible = false
        add([file])
    }

    func shown() {
        visible = true
        thumbnails.pause(false)
        version += 1
        reload()
    }

    /// Только из списка: файлы на диске не трогаются.
    func remove(_ path: String) {
        let gone = roots.filter { $0.url.path == path }.map(\.path)
        roots.removeAll { $0.url.path == path }
        if !gone.isEmpty { (gone + [path]).forEach(access.release) }
        if roots.contains(where: { $0.isFolder && path.hasPrefix($0.url.path + "/") }) { hidden.insert(path) }
        if selection?.hasSuffix(path) == true { selection = nil }
        save()
        reload()
    }

    // MARK: чтение

    func reload() {
        // В песочнице читается только то, к чему открыт доступ; не открывшееся пробуется снова.
        var renewed = false
        for i in roots.indices where access.hold(&roots[i]) { renewed = true }
        if renewed { save() }
        scan += 1
        let current = scan, roots = roots, hidden = hidden
        loading = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { LibraryModel.read(roots, hidden: hidden) }.value
            guard current == scan else { return }
            if items != found { items = found }
            loading = false
            watch()
            await identify(found, current: current)
        }
    }

    /// Новости из iCloud или своя отметка: карточки перечитываются, а незнакомые файлы читаются.
    func identifyAgain() {
        version += 1
        guard !loading else { return }
        let found = items, current = scan
        Task { await identify(found, current: current) }
    }

    /// Переименованный или перенесённый файл получает своё место обратно.
    private func identify(_ found: [LibraryItem], current: Int) async {
        let wanted = Set(store.needingContent(found.map { (id: $0.id, size: $0.size) }))
        var changed = false
        for item in found where wanted.contains(item.id) {
            let url = item.url
            let content = await Task.detached { ContentKey.read(url) }.value
            guard current == scan else { return }
            if store.identify(item.id, content: content) { changed = true }
        }
        if changed { store.save(); version += 1 }
    }

    nonisolated static func read(_ roots: [LibraryRoot], hidden: Set<String>) -> [LibraryItem] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var seen = Set<String>(), out: [LibraryItem] = []
        func take(_ url: URL) {
            let url = url.standardizedFileURL
            guard VideoFiles.isVideo(url), !hidden.contains(url.path), !seen.contains(url.path),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return }
            seen.insert(url.path)
            out.append(LibraryItem(url: url, size: Int64(values.fileSize ?? 0), date: values.contentModificationDate ?? .distantPast))
        }
        for root in roots {
            if !root.isFolder { take(root.url); continue }
            guard let walk = FileManager.default.enumerator(at: root.url, includingPropertiesForKeys: Array(keys),
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            // Предел на случай, если добавили весь диск.
            for case let url as URL in walk where out.count < 5000 { take(url) }
        }
        return out
    }

    /// Система сообщает об изменениях в добавленных папках.
    private func watch() {
        unwatch()
        let paths = Array(Set(roots.map { $0.isFolder ? $0.url.path : $0.url.deletingLastPathComponent().path }))
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            MainActor.assumeIsolated { Unmanaged<LibraryModel>.fromOpaque(info).takeUnretainedValue().filesChanged() }
        }
        guard let new = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1,
                                            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(new, .main)
        FSEventStreamStart(new)
        stream = new
    }

    private func unwatch() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func filesChanged() {
        if visible { reload() }
    }

    // MARK: что показать

    private func sorted(_ list: [LibraryItem]) -> [LibraryItem] {
        let entries = Dictionary(uniqueKeysWithValues: list.map {
            ($0.id, LibrarySort.Entry(name: $0.name, date: $0.date, size: $0.size, duration: thumbnails.duration($0)))
        })
        return list.sorted { sort.less(entries[$0.id]!, entries[$1.id]!) }
    }

    var grid: [LibraryItem] {
        var list = items
        if tab == .folders { list = list.filter { $0.folder == folder } }
        if !query.isEmpty { list = list.filter { NameSearch.matches($0.name, query: query) } }
        return sorted(list)
    }

    var folders: [LibraryFolder] {
        let groups = Dictionary(grouping: items, by: \.folder)
        return groups.map { LibraryFolder(id: $0.key, count: $0.value.count) }
            .filter { query.isEmpty || NameSearch.matches($0.name, query: query) }
            .sorted { NaturalOrder.less($0.name, $1.name) }
    }

    var continuing: [LibraryItem] {
        guard tab == .videos, query.isEmpty else { return [] }
        return items.compactMap { item -> (LibraryItem, Date)? in
            let state = store.state(item.id)
            guard state.position > 0, !state.watched, let opened = state.lastOpened else { return nil }
            return (item, opened)
        }
        .sorted { $0.1 > $1.1 }.prefix(10).map(\.0)
    }

    /// Ряды для стрелок: «c:» это «Продолжить», «g:» сетка, «f:» папки.
    var rows: [[String]] {
        if tab == .folders && folder == nil { return folders.map { ["f:" + $0.id] } }
        let top = continuing.prefix(columns).map { "c:" + $0.id }
        return (top.isEmpty ? [] : [top]) + LibraryNav.rows(grid.map { "g:" + $0.id }, columns: columns)
    }

    func move(dx: Int, dy: Int) { selection = LibraryNav.move(selection, dx: dx, dy: dy, rows: rows) }

    /// Выбранное видео; выбранная папка открывается сама.
    func activate() -> URL? {
        guard let selection, rows.contains(where: { $0.contains(selection) }) else { return nil }
        let path = String(selection.dropFirst(2))
        if selection.hasPrefix("f:") { enter(path); return nil }
        return URL(fileURLWithPath: path)
    }

    func enter(_ path: String) {
        folder = path
        selection = grid.first.map { "g:" + $0.id }
    }

    func up() {
        guard let folder else { return }
        self.folder = nil
        selection = "f:" + folder
    }

    // MARK: записи о просмотре

    func markWatched(_ id: String) {
        store.update(id) { $0.watched = true; $0.position = 0 }
        store.save()
        // Отметка уходит в iCloud, только когда файл прочитан.
        identifyAgain()
    }

    func forget(_ id: String) {
        store.update(id) { $0.watched = false; $0.position = 0 }
        store.save()
        identifyAgain()
    }
}
