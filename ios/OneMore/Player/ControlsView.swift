import SwiftUI
import PlayerCore

/// Панель: сверху назад, название, «Звук и субтитры», «ещё»; в центре пауза и следующая серия;
/// снизу полоса и три кнопки. Больше на панели ничего.
@MainActor
struct ControlsView: View {
    @ObservedObject var model: PlayerModel
    let onClose: () -> Void
    var centerShift: CGFloat = 0
    @State private var showRemaining = false

    var body: some View {
        VStack(spacing: 0) {
            top
            Spacer(minLength: 0)
            if !model.failed {
                center.offset(x: centerShift)
                Spacer(minLength: 0)
                bottom
            }
        }
        .foregroundColor(.white)
    }

    private var top: some View {
        HStack(spacing: 4) {
            PanelButton("chevron.left", label: "Назад", id: "player.close", action: onClose)
            Text(model.item.name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .allowsHitTesting(false)
            Spacer(minLength: 8)
            if !model.failed {
                PanelButton("captions.bubble", label: "Звук и субтитры", id: "player.sound") {
                    model.userTouched()
                    model.sheet = .sound
                }
            }
            PanelButton("ellipsis.circle", label: "Ещё", id: "player.more") {
                model.userTouched()
                model.sheet = .more
            }
        }
        .padding(.horizontal, 8)
        .background(shade(from: .top, to: .bottom))
    }

    private var center: some View {
        HStack(spacing: 48) {
            if model.queue.isSeries && model.queue.next != nil {
                // Пустое место слева той же ширины: пауза остаётся по центру.
                Color.clear.frame(width: 64, height: 64).allowsHitTesting(false)
            }
            PanelButton(model.isPlaying ? "pause.fill" : "play.fill",
                        label: model.isPlaying ? "Пауза" : "Пуск",
                        id: "player.playPause", size: 40, side: 80) {
                model.togglePlay()
            }
            .background(Circle().fill(Color.black.opacity(0.45)))
            if model.queue.isSeries && model.queue.next != nil {
                PanelButton("forward.end.fill", label: "Следующая серия", id: "player.next", size: 28, side: 64) {
                    model.playNext(automatic: false)
                }
                .background(Circle().fill(Color.black.opacity(0.45)))
            }
        }
    }

    private var bottom: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(TimeFormat.clock(model.position))
                    .accessibilityIdentifier("player.timeCurrent")
                SeekBar(model: model)
                Button {
                    model.userTouched()
                    showRemaining.toggle()
                } label: {
                    Text(showRemaining
                         ? "−" + TimeFormat.clock(model.duration - model.position)
                         : TimeFormat.clock(model.duration))
                        .frame(minWidth: 48, minHeight: 44)
                }
                .accessibilityIdentifier("player.timeTotal")
            }
            .font(.footnote.monospacedDigit())
            HStack {
                PanelButton("quote.bubble", label: "Что он сказал?", id: "player.replay", title: "Что он сказал?") {
                    model.sayAgain()
                }
                Spacer()
                PanelButton("square.grid.3x3", label: "Карта фильма", id: "player.map", title: "Карта") {
                    model.openFrameMap()
                }
                Spacer()
                PanelButton("lock", label: "Замок", id: "player.lock", title: "Замок") {
                    model.lock()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .background(shade(from: .bottom, to: .top))
    }

    /// Тень только под полосами, экран целиком не темнеет.
    private func shade(from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(colors: [Color.black.opacity(0.75), Color.black.opacity(0)], startPoint: from, endPoint: to)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

@MainActor
struct PanelButton: View {
    let icon: String
    let label: LocalizedStringKey
    let id: String
    var title: LocalizedStringKey?
    var size: CGFloat
    var side: CGFloat
    let action: () -> Void

    init(_ icon: String, label: LocalizedStringKey, id: String, title: LocalizedStringKey? = nil,
         size: CGFloat = 22, side: CGFloat = 48, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.id = id
        self.title = title
        self.size = size
        self.side = side
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: size))
                if let title {
                    Text(title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(minWidth: side, minHeight: side)
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// Полоса перемотки с метками закладок и A–B. Палец выше полосы: точнее.
@MainActor
struct SeekBar: View {
    @ObservedObject var model: PlayerModel
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: 4)
                Capsule().fill(Theme.accent).frame(width: x(model.position, width), height: 4)
                if let a = model.abLoop.a {
                    Rectangle()
                        .fill(Color.yellow.opacity(0.6))
                        .frame(width: max(2, x(model.abLoop.b ?? a, width) - x(a, width)), height: 8)
                        .offset(x: x(a, width))
                }
                ForEach(model.bookmarks, id: \.self) { mark in
                    Rectangle().fill(Color.white).frame(width: 2, height: 12).offset(x: x(mark, width))
                }
                Circle().fill(Theme.accent).frame(width: 16, height: 16).offset(x: x(model.position, width) - 8)
            }
            .frame(width: width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let above = max(0, geometry.size.height / 2 - value.location.y)
                        model.barDrag(x: Double(value.location.x), above: Double(above), width: Double(width))
                    }
                    .onEnded { _ in model.barDragEnded() }
            )
        }
        .frame(height: 44)
        // Если система отобрала жест, onEnded не придёт.
        .onChange(of: dragging) { active in
            if !active { model.barDragEnded() }
        }
        .onDisappear { model.barDragEnded() }
        .accessibilityElement()
        .accessibilityLabel("Позиция")
        .accessibilityValue("\(TimeFormat.clock(model.position)) из \(TimeFormat.clock(model.duration))")
        .accessibilityAdjustableAction { direction in
            let step = Double(model.settings.step)
            switch direction {
            case .increment: model.userSeek(to: model.position + step, offerReturn: false)
            case .decrement: model.userSeek(to: model.position - step, offerReturn: false)
            @unknown default: break
            }
        }
    }

    private func x(_ time: Double, _ width: CGFloat) -> CGFloat {
        guard model.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, time / model.duration))) * width
    }
}
