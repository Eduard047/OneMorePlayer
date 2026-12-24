import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import PlayerCore

/// Файл или папка, выбранные пользователем в «Файлах».
struct SavedRoot: Codable, Identifiable, Hashable {
    var id: String
    var bookmark: Data
    var isFolder: Bool
    var name: String
}

@MainActor
final class LibraryModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var items: [VideoItem] = []
    @Published private(set) var albums: [VideoFolder] = []
    @Published private(set) var photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var isLoading = false
    @Published private(set) var roots: [SavedRoot] = []
    @Published var message: String?
    var messageTitle = String(localized: "Не получилось")

    private let defaults: UserDefaults
    /// Адреса с открытым доступом (security scope), пока приложение работает.
    private var accessed: [String: URL] = [:]
    private var durations: [String: Double] = [:]
    private var reloadTask: Task<Void, Never>?
    private var observing = false
    /// Только для проверок: добавляется к списку.
    var extraItems: [VideoItem] = []
    /// Прогресс просмотра: переименованный или перенесённый файл получает своё место обратно.
    var store: WatchStore?
    var onIdentified: (@MainActor () -> Void)?
    private var contentKeys: [String: String] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init()
        if let data = defaults.data(forKey: "roots"),
           let saved = try? JSONDecoder().decode([SavedRoot].self, from: data) {
            roots = saved
        }
    }

    func notify(title: String, _ text: String) {
        messageTitle = title
        message = text
    }

    var canReadPhotos: Bool { photoStatus == .authorized || photoStatus == .limited }

    // MARK: чтение

    func reload() {
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if canReadPhotos && !observing {
            observing = true
            PHPhotoLibrary.shared().register(self)
        }
        reloadTask?.cancel()
        isLoading = true
        let photos = canReadPhotos
        let sources = resolveRoots()
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let extra = extraItems

        reloadTask = Task {
            let scanned = await Task.detached(priority: .userInitiated) { () -> ([VideoItem], [VideoFolder]) in
                var items = extra
                var albums: [VideoFolder] = []
                if let documents {
                    items += LibraryScanner.folder(documents, name: "One More")
                }
                for source in sources {
                    if source.isFolder {
                        items += LibraryScanner.folder(source.url, name: source.name)
                    } else if let item = LibraryScanner.fileItem(source.url, folderKey: "files", folderName: String(localized: "Добавленные файлы")) {
                        items.append(item)
                    }
                }
                if photos {
                    let result = LibraryScanner.photos()
                    items += result.items
                    albums = result.albums
                }
                var seen = Set<String>()
                return (items.filter { seen.insert($0.id).inserted }, albums)
            }.value
            if Task.isCancelled { return }
            items = scanned.0.map { item in
                var item = item
                if item.duration == 0 { item.duration = durations[item.id] ?? 0 }
                return item
            }
            albums = scanned.1
            isLoading = false
            await identifyFiles()
            await loadDurations()
        }
    }

    /// Из iCloud пришли новости: вдруг какой-то файл из списка теперь есть смысл прочитать.
    func identifyAgain() {
        guard !isLoading else { return }
        Task { await identifyFiles() }
    }

    /// Читаются только те файлы, для которых это что-то решает (и записи версии 1.1, один раз).
    private func identifyFiles() async {
        guard let store else { return }
        let files = items.filter { if case .file = $0.source { return true } else { return false } }
        let wanted = Set(store.needingContent(files.map { (id: $0.id, size: $0.size) }))
        var changed = false
        for item in files where wanted.contains(item.id) {
            if Task.isCancelled { break }
            var content = contentKeys[item.id]
            if content == nil { content = await Self.contentKey(for: item) }
            guard let content else { continue }
            contentKeys[item.id] = content
            if store.identify(item.id, content: content) { changed = true }
        }
        if changed { onIdentified?() }
    }

    /// Размер и хеш краёв файла. nil для «Фото»: там постоянный идентификатор даёт PhotoKit.
    nonisolated static func contentKey(for item: VideoItem) async -> String? {
        guard case .file(let url) = item.source else { return nil }
        return await Task.detached(priority: .userInitiated) { ContentKey.read(url) }.value
    }

    /// Длительности файлов читаются после показа списка.
    private func loadDurations() async {
        var found: [String: Double] = [:]
        for item in items where item.duration == 0 {
            if Task.isCancelled { return }
            guard case .file(let url) = item.source else { continue }
            let seconds: Double?
            if SwitchingEngine.needsMPV(fileName: item.name) {
                seconds = await Task.detached(priority: .utility) { ClipRemux.duration(url) }.value
            } else {
                seconds = try? await AVURLAsset(url: url).load(.duration).seconds
            }
            guard let seconds, seconds.isFinite else { continue }
            found[item.id] = seconds
            if found.count >= 20 { apply(&found) }
        }
        apply(&found)
    }

    private func apply(_ found: inout [String: Double]) {
        if found.isEmpty || Task.isCancelled { return }
        durations.merge(found) { _, new in new }
        items = items.map { item in
            var item = item
            if let d = found[item.id] { item.duration = d }
            return item
        }
        found = [:]
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in self.reload() }
    }

    // MARK: доступ к «Фото»

    func requestPhotoAccess() async {
        photoStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        reload()
    }

    func chooseMorePhotos() {
        guard let controller = Orientation.topController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }

    // MARK: файлы и папки

    private struct Resolved: Sendable {
        var url: URL
        var isFolder: Bool
        var name: String
    }

    private func resolveRoots() -> [Resolved] {
        var out: [Resolved] = []
        var changed = false
        for (index, root) in roots.enumerated() {
            if let url = accessed[root.id] {
                out.append(Resolved(url: url, isFolder: root.isFolder, name: root.name))
                continue
            }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: root.bookmark, options: [], relativeTo: nil,
                                     bookmarkDataIsStale: &stale) else { continue }
            if url.startAccessingSecurityScopedResource() { accessed[root.id] = url }
            if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                roots[index].bookmark = fresh
                changed = true
            }
            out.append(Resolved(url: url, isFolder: root.isFolder, name: root.name))
        }
        if changed { saveRoots() }
        return out
    }

    private func saveRoots() {
        defaults.set(try? JSONEncoder().encode(roots), forKey: "roots")
    }

    /// Запоминает выбранное. Возвращает id видео для одиночного файла.
    @discardableResult
    func add(_ url: URL, isFolder: Bool) -> VideoItem? {
        let scoped = url.startAccessingSecurityScopedResource()
        let path = url.standardizedFileURL.path
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           path.hasPrefix(documents.standardizedFileURL.path) {
            // Уже внутри приложения: закладка не нужна.
            if scoped { url.stopAccessingSecurityScopedResource() }
        } else if accessed.values.contains(where: { $0.standardizedFileURL.path == path }) {
            if scoped { url.stopAccessingSecurityScopedResource() }
        } else {
            guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                message = String(localized: "Не получилось запомнить доступ. Выберите файл ещё раз.")
                return nil
            }
            let root = SavedRoot(id: UUID().uuidString, bookmark: data, isFolder: isFolder, name: url.lastPathComponent)
            roots.append(root)
            if scoped { accessed[root.id] = url }
            saveRoots()
        }
        reload()
        if isFolder { return nil }
        return LibraryScanner.fileItem(url, folderKey: "files", folderName: String(localized: "Добавленные файлы"))
    }

    /// Убирает из списка. Сами файлы не удаляются.
    func removeRoot(_ id: String) {
        roots.removeAll { $0.id == id }
        accessed.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
        saveRoots()
        reload()
    }

    /// Закладка одиночного файла, если это он.
    func rootID(for item: VideoItem) -> String? {
        guard case .file(let url) = item.source else { return nil }
        return roots.first { !$0.isFolder && accessed[$0.id]?.standardizedFileURL == url.standardizedFileURL }?.id
    }

    // MARK: открытие

    nonisolated static func mediaSource(for item: VideoItem) async throws -> MediaSource {
        switch item.source {
        case .file(let url):
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw ExportFailure(message: String(localized: "Файл недоступен: его переместили или удалили."))
            }
            return .url(url)
        case .photo(let identifier):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                throw ExportFailure(message: String(localized: "Этого видео больше нет в «Фото» или к нему закрыт доступ."))
            }
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            return try await withCheckedThrowingContinuation { continuation in
                PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, info in
                    if let video {
                        continuation.resume(returning: .asset(video))
                    } else {
                        let cloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                        continuation.resume(throwing: ExportFailure(message: cloud
                            ? String(localized: "Видео хранится в iCloud. Откройте его в «Фото», чтобы оно скачалось на устройство.")
                            : String(localized: "«Фото» не отдаёт это видео.")))
                    }
                }
            }
        }
    }

    /// Файл, которым можно поделиться. Видео из «Фото» копируется во временную папку.
    nonisolated static func shareableFile(for item: VideoItem) async throws -> URL {
        switch item.source {
        case .file(let url):
            return url
        case .photo(let identifier):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
                  let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video }) else {
                throw ExportFailure(message: String(localized: "Не получилось прочитать видео из «Фото»."))
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(resource.originalFilename)
            try? FileManager.default.removeItem(at: url)
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: nil)
            return url
        }
    }
}
