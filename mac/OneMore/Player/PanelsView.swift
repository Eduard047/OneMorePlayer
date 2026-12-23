import SwiftUI
import PlayerCore

/// «Карта», закладки, поиск по репликам и «Ещё»: всё ходится стрелками, Return выбирает, Esc закрывает.
struct OverlayView: View {
    @ObservedObject var model: PlayerModel
    let overlay: PlayerOverlay

    var body: some View {
        ZStack {
            // Кнопка, а не жест: щелчок мимо карточки должен срабатывать всегда.
            Button { model.closeOverlay() } label: {
                Color.black.opacity(overlay == .map || overlay == .recap ? 1 : 0.55).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            switch overlay {
            case .map: FrameMapView(model: model)
            case .marks: ListCard(model: model, title: L("panel.marks")) { MarkRows(model: model) }
            case .search: ListCard(model: model, title: L("key.search"), field: true) { LineRows(model: model) }
            case .more: ListCard(model: model, title: L("panel.more")) { MoreRows(model: model) }
            case .sleep: ListCard(model: model, title: L("key.sleep")) { SleepRows(model: model) }
            case .recap: RecapView(model: model)
            }
        }
    }
}

struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").font(.title3).frame(width: 24, height: 24) }
            .buttonStyle(.plain).foregroundColor(.white.opacity(0.6))
            .help("\(L("panel.close")) (Esc)")
            .accessibilityLabel(L("panel.close"))
    }
}

/// Кадры по всему фильму. Сетка целиком помещается в окно любого размера.
struct FrameMapView: View {
    @ObservedObject var model: PlayerModel
    private let gap: CGFloat = 6

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                HStack(spacing: 8) {
                    Text(L("key.map")).font(.headline).lineLimit(1)
                    Spacer()
                    CloseButton { model.closeOverlay() }
                }
                HStack(spacing: 4) {
                    ForEach(FrameMap.densities, id: \.self) { count in
                        Button { model.setMapCount(count) } label: {
                            Text("\(count)").font(.subheadline.monospacedDigit())
                                .frame(width: 34, height: 22)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(model.mapCount == count ? Theme.accent : Color.white.opacity(0.12)))
                                .foregroundColor(model.mapCount == count ? .black : .white)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(L("panel.frames")): \(count) (− =)")
                    }
                }
            }
            grid
        }
        .padding(.horizontal, 12)
        // Сверху кнопки окна.
        .padding(.top, 30)
        .padding(.bottom, 12)
    }

    private var grid: some View {
        GeometryReader { geometry in
            let times = model.mapTimes
            let columns = model.mapColumns
            let rows = max(1, (times.count + columns - 1) / columns)
            let byWidth = (geometry.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let byHeight = (geometry.size.height - gap * CGFloat(rows - 1)) / CGFloat(rows) * 16 / 9
            let width = max(8, floor(min(byWidth, byHeight)))
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(row * columns..<min(times.count, (row + 1) * columns), id: \.self) { index in
                            cell(index, time: times[index], width: width)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cell(_ index: Int, time: Double, width: CGFloat) -> some View {
        let height = (width * 9 / 16).rounded()
        let current = index == FrameMap.index(of: model.position, duration: model.duration, count: model.mapCount)
        let half = model.duration / Double(model.mapCount) / 2
        let marked = model.bookmarks.contains { abs($0 - time) <= half }
        return Button { model.overlayIndex = index; model.activate(index) } label: {
            ZStack(alignment: .bottom) {
                Color.white.opacity(0.08)
                if let image = model.mapImages[index] {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
                if time <= model.watchedUntil { Theme.accent.frame(height: 3) }
            }
            .frame(width: width, height: height)
            .overlay(alignment: .bottomTrailing) {
                Text(TimeFormat.clock(time))
                    .font(.system(size: width < 70 ? 8 : 11).monospacedDigit())
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.7))
                    .padding(.bottom, 3)
            }
            .overlay(alignment: .topLeading) {
                if marked { Image(systemName: "bookmark.fill").font(.caption).foregroundColor(Theme.accent).padding(3) }
            }
            // Текущее место обведено оранжевым, выбор стрелками белым.
            .overlay { if current { Rectangle().strokeBorder(Theme.accent, lineWidth: 3) } }
            .overlay { if index == model.overlayIndex { Rectangle().strokeBorder(Color.white, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("panel.frame", TimeFormat.clock(time)))
    }
}

/// Общая карточка списка: заголовок, при поиске поле, строки с прокруткой за выбором.
private struct ListCard<Rows: View>: View {
    @ObservedObject var model: PlayerModel
    let title: String
    var field = false
    @ViewBuilder let rows: () -> Rows
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            card(maxHeight: geometry.size.height - 12)
                .frame(width: min(440, geometry.size.width - 24))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Строка списка, за которой следит прокрутка.
    private var target: Int {
        guard model.overlay == .search else { return model.overlayIndex }
        let found = model.searchResults
        return found.indices.contains(model.overlayIndex) ? found[model.overlayIndex] : 0
    }

    private func card(maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                CloseButton { model.closeOverlay() }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            if field {
                TextField(L("panel.searchPrompt"), text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                    .onAppear { DispatchQueue.main.async { focused = true } }
            }
            ViewThatFits(in: .vertical) {
                list
                ScrollViewReader { proxy in
                    ScrollView { list.padding(.bottom, 20) }
                        // Низ растворяется: видно, что список листается, а не обрезан.
                        .mask(VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        })
                        .onAppear { proxy.scrollTo(target, anchor: .center) }
                        .onChange(of: target) { _, id in proxy.scrollTo(id) }
                }
            }
            if model.overlay == .marks, let notice = model.actionNotice {
                ActionNoticeView(model: model, notice: notice).padding(.horizontal, 8).padding(.top, 4)
            }
        }
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.11).opacity(0.98)))
        .contentShape(Rectangle())
        .onTapGesture {}
        .frame(maxHeight: maxHeight)
    }

    private var list: some View {
        VStack(spacing: 1) { rows() }.padding(.horizontal, 8)
    }
}

struct PanelRow: View {
    @ObservedObject var model: PlayerModel
    let index: Int
    let text: String
    var key: String? = nil
    var dimmed = false

    var body: some View {
        Button { model.overlayIndex = index; model.activate(index) } label: {
            HStack(spacing: 8) {
                Text(text).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let key { KeyCap(text: key, height: 19, font: 11) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 25)
            .background(RoundedRectangle(cornerRadius: 6).fill(model.overlayIndex == index ? Theme.accent.opacity(0.35) : .clear))
            .contentShape(Rectangle())
            .opacity(dimmed ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .id(index)
    }
}

private struct MarkRows: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        PanelRow(model: model, index: 0,
                 text: model.pointA.map { "A: \(TimeFormat.clock($0))" } ?? L("key.markA"), key: KeyMap.binding(.markA).label)
        PanelRow(model: model, index: 1,
                 text: model.pointB.map { "B: \(TimeFormat.clock($0))" } ?? L("key.markB"), key: KeyMap.binding(.markB).label,
                 dimmed: model.pointA == nil)
        PanelRow(model: model, index: 2, text: model.cutting ? L("flash.cutting") : L("key.cut"), key: KeyMap.binding(.cut).label,
                 dimmed: model.pointB == nil || model.cutting)
        PanelRow(model: model, index: 3, text: L("key.bookmark"), key: KeyMap.binding(.bookmark).label)
        if !model.bookmarks.isEmpty { Divider().padding(.vertical, 3) }
        ForEach(Array(model.bookmarks.enumerated()), id: \.element) { offset, time in
            HStack(spacing: 4) {
                PanelRow(model: model, index: PlayerModel.markRows + offset, text: L("panel.bookmark", TimeFormat.clock(time)))
                Button { model.removeBookmark(offset) } label: { Image(systemName: "trash").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(.white.opacity(0.6))
                    .help("\(L("panel.delete")) (⌫)")
                    .accessibilityLabel(L("panel.delete"))
            }
        }
        Text(L("panel.marksHint"))
            .font(.caption).foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, 6)
    }
}

private struct LineRows: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        let found = model.searchResults
        if found.isEmpty { Text(L("panel.nothing")).foregroundColor(.secondary).frame(minHeight: 32) }
        LazyVStack(spacing: 1) {
            ForEach(Array(found.enumerated()), id: \.element) { row, cue in
                if let timeline = model.timeline {
                    Button { model.overlayIndex = row; model.activate(row) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(TimeFormat.clock(timeline.start(of: cue)))
                                .font(.footnote.monospacedDigit()).foregroundColor(Theme.accent)
                                .frame(width: 46, alignment: .leading)
                            Text(timeline.cues[cue].text.replacingOccurrences(of: "\n", with: " ")).lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.overlayIndex == row ? Theme.accent.opacity(0.35) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct MoreRows: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ForEach(Array(model.moreItems.enumerated()), id: \.element) { index, item in
            let on = item == .night && model.nightSound || item == .silence && model.skipSilence || item == .sleep && model.sleep.isOn
            // Всплывающая строка под панелью не видна, скорость показывает сама строка.
            let speed = item == .slower || item == .faster ? "  \(TimeFormat.speed(model.baseSpeed, locale: appLocale))" : ""
            let end = item == .atEnd ? ": \(model.endAction.title)" : ""
            PanelRow(model: model, index: index, text: item.name + speed + end + (on ? "  ✓" : ""), key: item.action.map { KeyMap.binding($0).label })
        }
    }
}

/// Замок: щелчки, прокрутка и щипок никуда не проходят.
struct LockShield: NSViewRepresentable {
    final class Shield: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func scrollWheel(with event: NSEvent) {}
        override func magnify(with event: NSEvent) {}
    }

    func makeNSView(context: Context) -> Shield { Shield() }
    func updateNSView(_ view: Shield, context: Context) {}
}
