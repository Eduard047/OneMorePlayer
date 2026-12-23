import SwiftUI
import UIKit
import PlayerCore

/// «Карта фильма»: сетка кадров по всему видео.
@MainActor
struct FrameMapSheet: View {
    @ObservedObject var model: PlayerModel
    @State private var count = 24

    private var minimumWidth: CGFloat {
        switch count {
        case 12: return 200
        case 24: return 140
        default: return 96
        }
    }

    var body: some View {
        NavigationStack {
            let times = FrameMap.times(duration: model.duration, count: count)
            let current = FrameMap.index(of: model.position, duration: model.duration, count: count)
            let seen = max(model.position, model.store.state(model.item.id).position)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 6)], spacing: 6) {
                        ForEach(Array(times.enumerated()), id: \.element) { index, time in
                            Button {
                                model.userTouched()
                                model.sheet = nil
                                model.userSeek(to: time)
                            } label: {
                                FrameCell(provider: model.mapFrames, time: time,
                                          current: index == current, seen: time <= seen,
                                          marked: hasBookmark(around: time))
                            }
                            .buttonStyle(.plain)
                            .id(index)
                        }
                    }
                    .padding(8)
                }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .simultaneousGesture(MagnificationGesture().onEnded { scale in
                count = FrameMap.density(after: count, pinchScale: Double(scale))
            })
            .navigationTitle("Карта фильма")
            .navigationBarTitleDisplayMode(.inline)
            .keepsNavigationBar()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Кадров", selection: $count) {
                        ForEach(FrameMap.densities, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { model.sheet = nil }
                }
            }
        }
    }

    private func hasBookmark(around time: Double) -> Bool {
        let half = model.duration / Double(count) / 2
        return model.bookmarks.contains { abs($0 - time) <= half }
    }
}

@MainActor
private struct FrameCell: View {
    let provider: FrameProvider?
    let time: Double
    let current: Bool
    let seen: Bool
    let marked: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.gray.opacity(0.2)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                }
            Text(TimeFormat.clock(time))
                .font(.caption2.monospacedDigit())
                .padding(3)
                .background(Color.black.opacity(0.7))
            if seen {
                Rectangle().fill(Theme.accent.opacity(0.8)).frame(height: 3).frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .topLeading) {
            if marked { Image(systemName: "bookmark.fill").foregroundColor(Theme.accent).padding(3) }
        }
        .overlay { if current { Rectangle().stroke(Theme.accent, lineWidth: 3) } }
        .task(id: time) {
            image = await provider?.image(at: time)
        }
        .accessibilityLabel(String(localized: "Кадр \(TimeFormat.clock(time))") + (current ? String(localized: ", сейчас") : ""))
    }
}
