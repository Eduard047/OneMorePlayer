import SwiftUI
import PlayerCore
import UniformTypeIdentifiers

/// То, что видно без открытого файла.
struct LibraryView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var library: LibraryModel
    @FocusState private var searching: Bool

    var body: some View {
        ZStack {
            Color(white: 0.055).contentShape(Rectangle())
            VStack(spacing: 0) {
                if library.items.isEmpty {
                    empty
                } else {
                    toolbar
                    Contents(model: model, library: library, thumbnails: library.thumbnails)
                }
            }
            // Сверху кнопки окна.
            .padding(.top, 30)
        }
        .onChange(of: library.focusSearch) { searching = true }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(LibraryTab.allCases, id: \.self) { tab in
                    Button { library.tab = tab } label: {
                        Text(L(tab == .videos ? "library.videos" : "library.folders"))
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(library.tab == tab ? Color.white.opacity(0.18) : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(L("library.search"), text: $library.query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                if !library.query.isEmpty {
                    Button { library.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
            .help("\(L("library.search")) (\(KeyMap.binding(.search).label))")
            Menu {
                Picker(L("library.sort"), selection: $library.sort) {
                    ForEach(LibrarySort.allCases, id: \.self) { Text(L("library.sort.\($0.rawValue)")).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help(L("library.sort"))
            Button { model.onAdd?() } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.black)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("library.add"))
            .accessibilityLabel(L("library.add"))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            if library.loading && !library.roots.isEmpty {
                ProgressView()
                Text(L("library.loading")).foregroundColor(.secondary)
            } else {
                Image(systemName: "film").font(.system(size: 40)).foregroundColor(Theme.accent)
                Text(L("library.emptyTitle")).font(.title2.bold()).multilineTextAlignment(.center)
                Text(L("library.emptyText")).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360)
                HStack(spacing: 12) {
                    Button(L("library.addButton")) { model.onAdd?() }.buttonStyle(AccentButton())
                        .help(L("library.add"))
                    Button(L("key.open")) { model.onOpen?() }.help(KeyMap.tooltip(.open))
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
        .padding([.horizontal, .bottom], 16)
    }
}

private struct Contents: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var thumbnails: Thumbnails
    private let gap: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let inner = max(1, geometry.size.width - 32)
            let columns = max(2, Int((inner + gap) / (200 + gap)))
            let width = floor((inner - gap * CGFloat(columns - 1)) / CGFloat(columns))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if library.tab == .folders && library.folder == nil {
                            folders
                        } else {
                            if library.tab == .folders { back }
                            // Один ряд той же ширины, что и сетка: ничего не обрезается.
                            let continuing = Array(library.continuing.prefix(columns))
                            if !continuing.isEmpty { row(continuing, width: width) }
                            let grid = library.grid
                            if grid.isEmpty {
                                Text(L("library.nothing")).foregroundColor(.secondary).frame(maxWidth: .infinity, minHeight: 80)
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: gap), count: columns),
                                      alignment: .leading, spacing: gap) {
                                ForEach(grid) { item in card(item, prefix: "g:", width: width) }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: library.selection) { _, key in
                    if let key { proxy.scrollTo(key) }
                }
            }
            .onAppear { library.columns = columns; measureAll() }
            .onChange(of: library.sort) { measureAll() }
            .onChange(of: library.items) { measureAll() }
            .onChange(of: columns) { _, new in library.columns = new }
        }
    }

    /// Чтобы сортировать по длительности, нужна длина всех, а не только видимых.
    private func measureAll() {
        if library.sort == .duration { library.items.forEach(thumbnails.request) }
    }

    private func row(_ items: [LibraryItem], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("library.continue")).font(.headline)
            HStack(alignment: .top, spacing: gap) {
                ForEach(items) { item in card(item, prefix: "c:", width: width) }
            }
            Text(L("library.videos")).font(.headline).padding(.top, 4)
        }
    }

    private var back: some View {
        HStack(spacing: 8) {
            Button { library.up() } label: {
                Label(L("library.back"), systemImage: "chevron.left").contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundColor(Theme.accent)
            .help(KeyMap.tooltip(.library))
            Text(URL(fileURLWithPath: library.folder ?? "").lastPathComponent).font(.headline).lineLimit(1)
        }
    }

    private var folders: some View {
        VStack(spacing: 4) {
            ForEach(library.folders) { folder in
                let key = "f:" + folder.id
                Button { library.enter(folder.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill").foregroundColor(Theme.accent)
                        Text(folder.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(folder.count)").foregroundColor(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(library.selection == key ? Theme.accent.opacity(0.35) : Color.white.opacity(0.06)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(L("panel.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.id)]) }
                    if library.roots.contains(where: { $0.url.path == folder.id }) {
                        Button(L("library.remove")) { library.remove(folder.id) }
                    }
                }
                .id(key)
            }
        }
    }

    private func card(_ item: LibraryItem, prefix: String, width: CGFloat) -> some View {
        VideoCard(item: item, info: thumbnails.info(item), state: library.store.state(item.id),
                  isNew: library.store.isNew(item.id), selected: library.selection == prefix + item.id, width: width) {
            model.open(item.url)
        }
        .contextMenu {
            Button(L("library.play")) { model.open(item.url) }
            Button(L("library.watched")) { library.markWatched(item.id) }
            Button(L("library.forget")) { library.forget(item.id) }
            Button(L("panel.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button(L("library.remove")) { library.remove(item.id) }
        }
        .id(prefix + item.id)
        .onAppear { thumbnails.request(item) }
        .onChange(of: item) { thumbnails.request(item) }
    }
}

private struct VideoCard: View {
    let item: LibraryItem
    let info: Thumbnails.Info?
    let state: VideoState
    let isNew: Bool
    let selected: Bool
    let width: CGFloat
    let open: () -> Void

    var body: some View {
        let height = (width * 9 / 16).rounded()
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .bottomLeading) {
                    Color.white.opacity(0.08)
                    if let image = info?.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: width, height: height).clipped()
                    } else {
                        Image(systemName: "film").font(.title).foregroundColor(.white.opacity(0.3))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if state.progress > 0 {
                        ZStack(alignment: .leading) {
                            Color.white.opacity(0.35)
                            Theme.accent.frame(width: width * state.progress)
                        }
                        .frame(height: 4)
                    }
                }
                .frame(width: width, height: height)
                .overlay(alignment: .bottomTrailing) {
                    let duration = info.map(\.duration).flatMap { $0 > 0 ? $0 : nil } ?? state.duration
                    if duration > 0 {
                        Text(TimeFormat.clock(duration)).font(.caption.monospacedDigit())
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.75)))
                            .padding(.trailing, 5).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isNew {
                        Text(L("library.new")).font(.caption2.bold()).foregroundColor(.black)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                            .padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 3) } }
                Text(item.name)
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                    .foregroundColor(selected ? Theme.accent : .white)
                Text("\(TimeFormat.fileSize(item.size, locale: appLocale)) · \(item.date.formatted(.dateTime.day().month().year().locale(appLocale)))")
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}
