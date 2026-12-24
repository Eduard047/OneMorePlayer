import Combine
import Foundation
import PlayerCore

@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let store: WatchStore
    let library: LibraryModel
    /// Не больше одной подсказки за запуск.
    var hints = HintBudget()
    @Published var playing: PlayRequest?
    /// Растёт, когда меняется прогресс просмотра: библиотека перерисовывается.
    @Published private(set) var revision = 0

    private(set) var cloud: CloudPositions!

    /// Параметры подменяются только тестами.
    init(defaults: UserDefaults = UITestSupport.defaults(), storeURL: URL? = nil, cloud: CloudKeyValues? = nil) {
        settings = AppSettings(defaults: defaults)
        store = WatchStore(url: storeURL ?? UITestSupport.storeURL())
        library = LibraryModel(defaults: defaults)
        library.extraItems = UITestSupport.sampleItems()
        library.store = store
        library.onIdentified = { [weak self] in self?.storeChanged() }
        // UI-тесты настоящий iCloud не трогают.
        let values = cloud ?? (UITestSupport.useSample ? MemoryKeyValues() : UbiquitousKeyValues())
        self.cloud = CloudPositions(store: store, cloud: values, settings: settings) { [weak self] in
            self?.storeChanged()
            self?.library.identifyAgain()
        }
    }

    func storeChanged() {
        store.save()
        revision += 1
    }

    /// `list` это то, из чего открыли: по нему строится очередь.
    func play(_ item: VideoItem, from list: [VideoItem], albumKey: String? = nil) {
        let queue: [VideoItem]
        let folderKey: String?
        if let albumKey {
            queue = list
            folderKey = albumKey
        } else if item.folderKey == VideoItem.photosFolderKey {
            queue = list.filter { $0.folderKey == item.folderKey }
            folderKey = nil
        } else {
            // Очередь это папка в текущей сортировке.
            queue = library.items.filter { $0.folderKey == item.folderKey }.sorted(by: sortOrder)
            folderKey = item.folderKey
        }
        playing = PlayRequest(item: item, queue: queue.contains { $0.id == item.id } ? queue : [item], folderKey: folderKey)
    }

    func sortOrder(_ a: VideoItem, _ b: VideoItem) -> Bool {
        settings.sort.less(a.sortEntry, b.sortEntry)
    }

    /// «Открыть в» из «Файлов» и «Поделиться».
    func openExternal(_ url: URL) {
        guard url.isFileURL, let item = library.add(url, isFolder: false) else { return }
        let wasPlaying = playing != nil
        playing = nil
        Task {
            // Прежний плеер должен успеть закрыться.
            if wasPlaying { try? await Task.sleep(nanoseconds: 700_000_000) }
            playing = PlayRequest(item: item, queue: [item], folderKey: item.folderKey)
        }
    }
}
