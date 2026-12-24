import Foundation

/// Песочница Mac App Store: читается только выбранное человеком. Вне неё здесь всё ведёт себя как раньше.
enum Sandbox {
    static let active = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    static var resolution: URL.BookmarkResolutionOptions { active ? [.withoutUI, .withSecurityScope] : [.withoutUI] }

    /// «Фильмы» и «Картинки». В песочнице система отдаёт ссылку внутри контейнера, а сохранять и показывать нужно настоящую папку.
    static func folder(_ directory: FileManager.SearchPathDirectory) -> URL {
        real(FileManager.default.urls(for: directory, in: .userDomainMask)[0])
    }

    static func real(_ url: URL) -> URL { url.resolvingSymlinksInPath() }
}

/// Доступ к выбранному в песочнице: закладки с правом и открытое по ним до выхода.
@MainActor
final class FileAccess {
    /// Самопроверка и тесты включают то же поведение без песочницы.
    var sandboxed: Bool
    private let defaults: UserDefaults
    private var held: [String: URL] = [:]
    /// Папки, открытые ради соседних файлов: в библиотеку они не добавляются.
    private var folders: [LibraryRoot]
    private var declined: Set<String>
    /// Чтобы не предлагать дважды за запуск.
    private var offered: Set<String> = []
    /// Субтитры, выбранные руками: путь видео и закладка файла.
    private var subtitles: [String: Data]

    init(defaults: UserDefaults, sandboxed: Bool = Sandbox.active) {
        self.defaults = defaults
        self.sandboxed = sandboxed
        folders = defaults.data(forKey: "accessFolders").flatMap { try? JSONDecoder().decode([LibraryRoot].self, from: $0) } ?? []
        declined = Set(defaults.stringArray(forKey: "accessDeclined") ?? [])
        subtitles = defaults.dictionary(forKey: "accessSubtitles") as? [String: Data] ?? [:]
        restore()
    }

    private var creation: URL.BookmarkCreationOptions { sandboxed ? .withSecurityScope : [] }

    func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: creation, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    var heldPaths: Set<String> { Set(held.keys) }

    private func open(_ data: Data) -> (url: URL, stale: Bool)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withSecurityScope], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        let path = url.standardizedFileURL.path
        if held[path] == nil && url.startAccessingSecurityScopedResource() { held[path] = url }
        return (url.standardizedFileURL, stale)
    }

    /// Открывает доступ к добавленному. true: закладка обновлена, список пора сохранить.
    @discardableResult
    func hold(_ root: inout LibraryRoot) -> Bool {
        guard sandboxed, let data = root.bookmark, let (url, stale) = open(data), stale, let fresh = bookmark(url) else { return false }
        root.bookmark = fresh
        root.path = url.path
        return true
    }

    /// Убранное из списка больше не держится, если это не разрешённая папка.
    func release(_ path: String) {
        guard !folders.contains(where: { $0.path == path }) else { return }
        held.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
    }

    private func restore() {
        guard sandboxed else { return }
        var changed = false
        for i in folders.indices where hold(&folders[i]) { changed = true }
        if changed { saveFolders() }
    }

    private func saveFolders() { defaults.set(try? JSONEncoder().encode(folders), forKey: "accessFolders") }

    // MARK: папка рядом с видео

    /// Один раз на папку: её список не читается, и человек от предложения ещё не отказывался.
    func shouldOffer(for video: URL) -> Bool {
        let folder = video.deletingLastPathComponent().path
        guard sandboxed, !declined.contains(folder), !offered.contains(folder),
              (try? FileManager.default.contentsOfDirectory(atPath: folder)) == nil else { return false }
        offered.insert(folder)
        return true
    }

    func decline(_ folder: String) {
        declined.insert(folder)
        defaults.set(Array(declined), forKey: "accessDeclined")
    }

    func allow(_ folder: URL) {
        let folder = folder.standardizedFileURL
        folders.removeAll { $0.path == folder.path }
        var root = LibraryRoot(bookmark: bookmark(folder), path: folder.path, isFolder: true)
        hold(&root)
        folders.append(root)
        saveFolders()
    }

    // MARK: субтитры, выбранные руками

    func remember(subtitle: URL, for video: URL) {
        guard sandboxed, let data = bookmark(subtitle) else { return }
        subtitles[video.path] = data
        defaults.set(subtitles, forKey: "accessSubtitles")
    }

    /// Выбранный раньше файл, если до него ещё можно дотянуться.
    func subtitle(for video: URL) -> URL? {
        guard sandboxed, let data = subtitles[video.path], let (url, stale) = open(data),
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        if stale { remember(subtitle: url, for: video) }
        return url
    }
}
