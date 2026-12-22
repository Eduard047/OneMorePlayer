import SwiftUI
import PlayerCore

/// Панель как на iPhone: название сверху, пуск по центру, полоса и кнопки снизу.
struct ControlsView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        VStack(spacing: 0) {
            Text(model.title)
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 84)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(shade(.top, .bottom))
                .allowsHitTesting(false)
            Spacer(minLength: 0)
            if model.errorText == nil {
                // Карточка «Ещё одну?» не должна ложиться на кнопки.
                if model.nextCard == nil { center }
                Spacer(minLength: 0)
                bottom
            }
        }
    }

    private var center: some View {
        HStack(spacing: 40) {
            round("backward.end.fill", .previousVideo, size: 20, side: 52, enabled: model.hasPrevious)
            round(model.isPlaying ? "pause.fill" : "play.fill", .playPause, size: 34, side: 76, enabled: true)
            round("forward.end.fill", .nextVideo, size: 20, side: 52, enabled: model.hasNext)
        }
    }

    private func round(_ icon: String, _ action: PlayerAction, size: CGFloat, side: CGFloat, enabled: Bool) -> some View {
        Button { model.perform(action) } label: {
            Image(systemName: icon).font(.system(size: size))
                .frame(width: side, height: side)
                .background(Circle().fill(Color.black.opacity(0.5)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0)
        .disabled(!enabled)
        .help(KeyMap.tooltip(action))
        .accessibilityLabel(KeyMap.binding(action).name)
    }

    private var bottom: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(TimeFormat.clock(model.position))
                SeekBar(model: model)
                Text(TimeFormat.clock(model.duration))
            }
            .font(.footnote.monospacedDigit())
            HStack(spacing: 14) {
                button("quote.bubble", .replay, title: KeyMap.binding(.replay).name)
                // «Карта» появится вместе со своим этапом.
                if KeyMap.binding(.map).ready { button("square.grid.3x3", .map, title: L("panel.map")) }
                Spacer()
                button("questionmark.circle", .help)
                button(model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", .mute)
                Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...2)
                    .frame(width: 90).tint(Theme.accent).controlSize(.small)
                    .help("\(L("panel.volume")) (\(KeyMap.binding(.volumeUp).label) \(KeyMap.binding(.volumeDown).label))")
                soundMenu
                button("arrow.up.left.and.arrow.down.right", .fullScreen)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .background(shade(.bottom, .top))
    }

    private var soundMenu: some View {
        Menu {
            Section(L("panel.audio")) {
                ForEach(model.tracks.audio) { track in
                    Toggle(track.name, isOn: Binding(get: { model.tracks.selectedAudio == track.id },
                                                     set: { _ in model.selectAudio(track.id) }))
                }
            }
            Section(L("panel.subtitles")) {
                Toggle(L("panel.off"), isOn: Binding(get: { model.tracks.selectedSubtitle == nil },
                                                     set: { _ in model.selectSubtitle(nil) }))
                ForEach(model.tracks.subtitles) { track in
                    Toggle(track.name, isOn: Binding(get: { model.tracks.selectedSubtitle == track.id },
                                                     set: { _ in model.selectSubtitle(track.id) }))
                }
            }
        } label: {
            Image(systemName: "captions.bubble")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("\(L("panel.sound")) (\(KeyMap.binding(.subtitles).label), \(KeyMap.binding(.audioTrack).label))")
    }

    private func button(_ icon: String, _ action: PlayerAction, title: String? = nil) -> some View {
        Button { model.perform(action) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15))
                if let title { Text(title).font(.subheadline).lineLimit(1) }
            }
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(KeyMap.tooltip(action))
        .accessibilityLabel(KeyMap.binding(action).name)
    }

    /// Тень только под полосами, весь кадр не темнеет.
    private func shade(_ from: UnitPoint, _ to: UnitPoint) -> some View {
        LinearGradient(colors: [Color.black.opacity(0.75), .clear], startPoint: from, endPoint: to)
            .allowsHitTesting(false)
    }
}

struct SeekBar: View {
    @ObservedObject var model: PlayerModel
    @State private var hover: CGFloat?
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let played = width * CGFloat(model.duration > 0 ? min(1, max(0, model.position / model.duration)) : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: 4)
                Capsule().fill(Theme.accent).frame(width: played, height: 4)
                Circle().fill(Theme.accent).frame(width: 14, height: 14).offset(x: played - 7)
            }
            .frame(width: width, height: geometry.size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = point.x } else { hover = nil }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging { dragging = true; model.holdPanel() }
                        hover = value.location.x
                        model.scrub(to: Double(value.location.x / width), finished: false)
                    }
                    .onEnded { value in
                        dragging = false
                        model.releasePanel()
                        model.scrub(to: Double(value.location.x / width), finished: true)
                    }
            )
            .overlay(alignment: .topLeading) {
                if let hover, model.duration > 0 {
                    Text(TimeFormat.clock(Double(min(max(hover / width, 0), 1)) * model.duration))
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.85)))
                        .fixedSize()
                        .offset(x: min(max(hover - 24, 0), width - 56), y: -20)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel(L("panel.position"))
        .accessibilityValue("\(TimeFormat.clock(model.position)) / \(TimeFormat.clock(model.duration))")
        .accessibilityAdjustableAction { model.perform($0 == .increment ? .forward : .back) }
    }
}
