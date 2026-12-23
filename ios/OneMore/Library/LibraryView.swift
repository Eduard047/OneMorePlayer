import SwiftUI
import UniformTypeIdentifiers
import PlayerCore

enum LibraryTab: Hashable {
    case videos, folders
}

/// Что выбирают в «Файлах». Один fileImporter на экран: два на одном виде не работают.
private enum ImportKind {
    case files, folder

    var types: [UTType] {
        switch self {
        case .folder: return [.folder]
        case .files:
            let extra = ["mkv", "avi", "webm"].compactMap { UTType(filenameExtension: $0) }
            return [.movie, .video, .mpeg4Movie, .quickTimeMovie] + extra
        }
    }
}

@MainActor
struct LibraryView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var settings: AppSettings
    @State private var tab = LibraryTab.videos
    @State private var query = ""
    @State private var importKind = ImportKind.files
    @State private var importing = false
    @State private var showSettings = false

    private var sorted: [VideoItem] {
        library.items
            .filter { NameSearch.matches($0.name, query: query) }
            .sorted(by: app.sortOrder)
    }

    /// «Продолжить просмотр»: начатое и не досмотренное, свежее впереди.
    private var continuing: [VideoItem] {
        library.items
            .compactMap { item -> (VideoItem, Date)? in
                let state = app.store.state(item.id)
                guard !state.watched,
                      ResumeRules.resumePosition(saved: state.position, duration: state.duration) != nil else { return nil }
                return (item, state.lastOpened ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(10)
            .map { $0.0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Picker("Раздел", selection: $tab) {
                        Text("Видео").tag(LibraryTab.videos)
                        Text("Папки").tag(LibraryTab.folders)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                    access
                        .frame(maxWidth: 600)
                        .frame(maxWidth: .infinity)
                    switch tab {
                    case .videos: videos
                    case .folders: folders
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .background(Color.black)
            .navigationTitle("One More")
            .searchable(text: $query, prompt: "Поиск по имени")
            .toolbar { toolbarItems }
            .fileImporter(isPresented: $importing, allowedContentTypes: importKind.types,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls { library.add(url, isFolder: importKind == .folder) }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsSheet(settings: settings) }
            .alert(library.messageTitle, isPresented: Binding(get: { library.message != nil }, set: {
                if !$0 {
                    library.message = nil
                    library.messageTitle = String(localized: "Не получилось")
                }
            })) {
                Button("Понятно", role: .cancel) {}
            } message: {
                Text(library.message ?? "")
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Menu {
                Picker("Сортировка", selection: $settings.sort) {
                    Text("По дате").tag(LibrarySort.date)
                    Text("По имени").tag(LibrarySort.name)
                    Text("По размеру").tag(LibrarySort.size)
                    Text("По длительности").tag(LibrarySort.duration)
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityLabel("Сортировка")
            Menu {
                Button("Добавить файлы") {
                    importKind = .files
                    importing = true
                }
                Button("Добавить папку") {
                    importKind = .folder
                    importing = true
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Добавить видео")
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Настройки")
        }
    }

    @ViewBuilder
    private var access: some View {
        switch library.photoStatus {
        case .notDetermined:
            AccessCard(text: "Можно показать здесь видео из «Фото». Они никуда не отправляются.",
                       button: "Разрешить доступ к «Фото»") {
                Task { await library.requestPhotoAccess() }
            }
        case .denied, .restricted:
            AccessCard(text: "Нет доступа к «Фото». Видео из «Файлов» работают и без него.",
                       button: "Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        case .limited:
            AccessCard(text: "Открыт доступ только к выбранным видео из «Фото».", button: "Выбрать ещё") {
                library.chooseMorePhotos()
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var videos: some View {
        let items = sorted
        let recent = query.isEmpty ? continuing : []
        if !recent.isEmpty {
            Text("Продолжить просмотр").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(recent) { item in
                        VideoCard(app: app, item: item, list: items, albumKey: nil)
                            .frame(width: 200)
                    }
                }
            }
        }
        if items.isEmpty {
            if library.isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Text(query.isEmpty
                     ? String(localized: "Пока нет видео. Добавьте файлы или папку кнопкой «+», или положите видео в папку One More в «Файлах».")
                     : String(localized: "Ничего не нашлось"))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 40)
            }
        } else {
            VideoGrid(app: app, items: items, albumKey: nil)
        }
    }

    @ViewBuilder
    private var folders: some View {
        let fileFolders = Dictionary(grouping: library.items.filter { $0.folderKey != VideoItem.photosFolderKey },
                                     by: \.folderKey)
            .map { key, items in VideoFolder(id: key, name: items[0].folderName, itemIDs: items.map(\.id)) }
            .sorted { NaturalOrder.less($0.name, $1.name) }
        let all = (fileFolders + library.albums).filter { NameSearch.matches($0.name, query: query) }
        if all.isEmpty {
            if query.isEmpty {
                Text("Папок пока нет. Добавьте папку кнопкой «+».").foregroundColor(.secondary)
            } else {
                Text("Ничего не нашлось")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            }
        }
        ForEach(all) { folder in
            NavigationLink {
                FolderView(app: app, library: library, settings: settings, folder: folder)
            } label: {
                HStack {
                    Image(systemName: folder.id.hasPrefix("album:") ? "photo.on.rectangle" : "folder")
                        .foregroundColor(Theme.accent)
                    Text(folder.name).foregroundColor(.primary)
                    Spacer()
                    Text("\(folder.itemIDs.count)").foregroundColor(.secondary)
                }
                .frame(minHeight: 48)
            }
        }
        if query.isEmpty && !library.roots.isEmpty {
            Text("Добавлено из «Файлов»").font(.headline).padding(.top)
            ForEach(library.roots) { root in
                HStack {
                    Text(root.name).lineLimit(1)
                    Spacer()
                    Button {
                        library.removeRoot(root.id)
                    } label: {
                        Text("Убрать")
                            .frame(minWidth: 48, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                }
            }
            Text("«Убрать» только убирает из списка, файлы остаются на месте.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}

@MainActor
private struct AccessCard: View {
    let text: LocalizedStringKey
    let button: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
            Button(button, action: action).buttonStyle(.borderedProminent)
                // С самым крупным шрифтом кнопка в три строки: капсула стала бы кляксой.
                .buttonBorderShape(.roundedRectangle(radius: 18))
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
    }
}

@MainActor
struct VideoGrid: View {
    @ObservedObject var app: AppModel
    let items: [VideoItem]
    let albumKey: String?
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width == .regular ? 190 : 150), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(items) { item in
                VideoCard(app: app, item: item, list: items, albumKey: albumKey)
            }
        }
    }
}

@MainActor
struct FolderView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var settings: AppSettings
    let folder: VideoFolder

    var body: some View {
        let ids = Set(folder.itemIDs)
        let items = library.items.filter { ids.contains($0.id) }.sorted(by: app.sortOrder)
        ScrollView {
            VideoGrid(app: app, items: items, albumKey: folder.id.hasPrefix("album:") ? folder.id : nil)
                .padding()
        }
        .background(Color.black)
        .navigationTitle(folder.name)
    }
}
