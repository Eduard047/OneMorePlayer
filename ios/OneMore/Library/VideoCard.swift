import SwiftUI
import UIKit
import PlayerCore

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
struct VideoCard: View {
    @ObservedObject var app: AppModel
    let item: VideoItem
    let list: [VideoItem]
    let albumKey: String?
    @State private var thumbnail: UIImage?
    @State private var shared: SharedFile?
    @State private var showInfo = false

    var body: some View {
        // Перерисовка при изменении прогресса.
        let _ = app.revision
        let state = app.store.state(item.id)
        VStack(alignment: .leading, spacing: 4) {
            Color.gray.opacity(0.18)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").foregroundColor(.secondary)
                    }
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if item.duration > 0 {
                        Text(TimeFormat.clock(item.duration))
                            .font(.caption2.monospacedDigit())
                            .padding(3)
                            .background(Color.black.opacity(0.75))
                            .padding(4)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if app.store.isNew(item.id) {
                        Text("Новое")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                            .foregroundColor(.black)
                            .padding(4)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    GeometryReader { geometry in
                        if state.progress > 0 {
                            Rectangle()
                                .fill(Theme.accent)
                                .frame(width: geometry.size.width * state.progress, height: 3)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .cornerRadius(8)
            Text(item.name).font(.footnote).lineLimit(2).foregroundColor(.primary)
            Text(details).font(.caption2).foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
        .hoverEffect(.lift)
        .onTapGesture { app.play(item, from: list, albumKey: albumKey) }
        .task(id: item.id) { thumbnail = await ThumbnailLoader.shared.thumbnail(for: item) }
        .contextMenu { menu(state) }
        .sheet(item: $shared) { file in ActivityView(url: file.url) }
        .sheet(isPresented: $showInfo) { VideoInfoView(item: item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(details)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("video-\(item.name)")
        .accessibilityAction { app.play(item, from: list, albumKey: albumKey) }
    }

    private var details: String {
        var parts: [String] = []
        let size = TimeFormat.fileSize(item.size, locale: AppLanguage.locale)
        if !size.isEmpty { parts.append(size) }
        if item.date != .distantPast {
            parts.append(item.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted)
                .locale(AppLanguage.locale)))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func menu(_ state: VideoState) -> some View {
        Button {
            app.store.update(item.id) {
                $0.watched = true
                $0.position = 0
            }
            app.storeChanged()
        } label: {
            Label("Отметить просмотренным", systemImage: "checkmark.circle")
        }
        // Без места и без отметки о просмотре забывать нечего.
        if state.position > 0 || state.watched {
            Button {
                app.store.update(item.id) {
                    $0.watched = false
                    $0.position = 0
                }
                app.storeChanged()
            } label: {
                Label("Забыть место остановки", systemImage: "arrow.counterclockwise")
            }
        }
        Button {
            Task {
                do {
                    shared = SharedFile(url: try await LibraryModel.shareableFile(for: item))
                } catch {
                    app.library.message = error.localizedDescription
                }
            }
        } label: {
            Label("Поделиться", systemImage: "square.and.arrow.up")
        }
        Button {
            showInfo = true
        } label: {
            Label("Сведения", systemImage: "info.circle")
        }
        if let root = app.library.rootID(for: item) {
            Button {
                app.library.removeRoot(root)
            } label: {
                Label("Убрать из списка", systemImage: "minus.circle")
            }
        }
    }
}

@MainActor
struct VideoInfoView: View {
    let item: VideoItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                row("Имя", item.name)
                row("Папка", item.folderName)
                if item.duration > 0 { row("Длительность", TimeFormat.clock(item.duration)) }
                if item.size > 0 { row("Размер", TimeFormat.fileSize(item.size, locale: AppLanguage.locale)) }
                if item.date != .distantPast {
                    row("Дата", item.date.formatted(Date.FormatStyle(date: .long, time: .shortened)
                        .locale(AppLanguage.locale)))
                }
            }
            .navigationTitle("Сведения")
            .navigationBarTitleDisplayMode(.inline)
            .keepsNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundColor(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}
