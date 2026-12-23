import SwiftUI
import PlayerCore

/// Панель как на iPhone: название сверху, пуск по центру, полоса и кнопки снизу.
struct ControlsView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ZStack {
            // Пуск стоит ровно по центру окна, какими бы ни были полосы сверху и снизу.
            if model.errorText == nil && model.nextCard == nil { center }
            VStack(spacing: 0) {
                Text(model.title)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 116)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(shade(.top, .bottom))
                    .allowsHitTesting(false)
                    .overlay(alignment: .leading) {
                        // Левее только кнопки окна.
                        button("square.grid.2x2", .library).padding(.leading, 78)
                    }
                Spacer(minLength: 0)
                if model.errorText == nil { bottom }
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
            // В узком окне подписи кнопок уступают место значкам.
            ViewThatFits(in: .horizontal) {
                row(titles: true)
                row(titles: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .background(shade(.bottom, .top))
    }

    private func row(titles: Bool) -> some View {
        HStack(spacing: 14) {
            button("quote.bubble", .replay, title: titles ? KeyMap.binding(.replay).name : nil)
            button("square.grid.3x3", .map, title: titles ? L("panel.map") : nil)
            Spacer(minLength: 0)
            button("questionmark.circle", .help)
            button(model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", .mute)
            volume
            soundButton
            moreButton
            button("arrow.up.left.and.arrow.down.right", .fullScreen)
        }
    }

    private var moreButton: some View {
        Button { model.openMore() } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15))
                .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("panel.more"))
        .accessibilityLabel(L("panel.more"))
    }

    /// Отметка посередине это 100 %: выше неё звук усиливается, и число становится оранжевым.
    private var volume: some View {
        let percent = Int((model.volume * 100).rounded())
        return HStack(spacing: 6) {
            Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...2)
                .frame(width: 90).tint(Theme.accent).controlSize(.small)
                .background(Rectangle().fill(Color.white.opacity(0.6)).frame(width: 1.5, height: 14))
            Text("\(percent) %")
                .font(.caption.monospacedDigit().weight(percent > 100 ? .bold : .regular))
                .foregroundColor(percent > 100 ? Theme.accent : .white.opacity(0.7))
                .frame(width: 40, alignment: .leading)
        }
        .help("\(L("panel.volume")) (\(KeyMap.binding(.volumeUp).label) \(KeyMap.binding(.volumeDown).label))")
    }

    private var soundButton: some View {
        Button { model.soundShown.toggle() } label: {
            Image(systemName: "captions.bubble").font(.system(size: 15))
                .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $model.soundShown, arrowEdge: .top) { SoundPopover(model: model) }
        .help("\(L("panel.sound")) (\(KeyMap.binding(.subtitles).label), \(KeyMap.binding(.audioTrack).label))")
        .accessibilityLabel(L("panel.sound"))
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

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let played = width * CGFloat(model.duration > 0 ? min(1, max(0, model.position / model.duration)) : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: 4)
                Capsule().fill(Theme.accent).frame(width: played, height: 4)
                marks(width: width)
                Circle().fill(Theme.accent).frame(width: 14, height: 14).offset(x: played - 7)
            }
            .frame(width: width, height: geometry.size.height)
            .overlay(SeekTrack(model: model))
            .overlay(alignment: .topLeading) {
                if let fraction = model.hover, model.duration > 0 {
                    let hover = CGFloat(min(max(fraction, 0), 1)) * width
                    Text(TimeFormat.clock(Double(hover / width) * model.duration))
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

    /// Закладки белыми рисками, отрезок A–B подсвеченной полосой.
    @ViewBuilder
    private func marks(width: CGFloat) -> some View {
        if model.duration > 0 {
            let x = { (time: Double) in width * CGFloat(min(1, max(0, time / model.duration))) }
            if let a = model.pointA {
                if let b = model.pointB {
                    Rectangle().fill(Theme.accent.opacity(0.45)).frame(width: max(2, x(b) - x(a)), height: 10).offset(x: x(a))
                }
                point("A", at: x(a))
            }
            if let b = model.pointB { point("B", at: x(b)) }
            ForEach(model.bookmarks, id: \.self) { time in
                RoundedRectangle(cornerRadius: 1).fill(Color.white).frame(width: 3, height: 12).offset(x: x(time) - 1.5)
            }
        }
    }

    private func point(_ name: String, at x: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: 1.5, height: 14)
            Text(name).font(.system(size: 9, weight: .bold)).offset(y: -13)
        }
        .frame(width: 12)
        .offset(x: x - 6)
    }
}

/// Мышь на полосе ловит настоящий NSView: жест SwiftUI уступил бы щелчок виду под ним,
/// и вместо перемотки поехало бы окно.
private struct SeekTrack: NSViewRepresentable {
    let model: PlayerModel

    func makeNSView(context: Context) -> Track {
        let view = Track()
        view.model = model
        return view
    }

    func updateNSView(_ view: Track, context: Context) { view.model = model }

    final class Track: NSView {
        weak var model: PlayerModel?
        private var dragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        private func fraction(_ event: NSEvent) -> Double {
            Double(min(max(convert(event.locationInWindow, from: nil).x / max(bounds.width, 1), 0), 1))
        }

        override func mouseMoved(with event: NSEvent) { model?.hover = fraction(event) }
        override func mouseExited(with event: NSEvent) { if !dragging { model?.hover = nil } }

        override func mouseDown(with event: NSEvent) {
            dragging = true
            model?.holdPanel()
            mouseDragged(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            let value = fraction(event)
            model?.hover = value
            model?.scrub(to: value, finished: false)
        }

        override func mouseUp(with event: NSEvent) {
            guard dragging else { return }
            model?.scrub(to: fraction(event), finished: true)
            finish()
        }

        /// Панель убрали посреди ведения: отпускания уже не будет.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil && dragging { finish() }
        }

        private func finish() {
            dragging = false
            model?.releasePanel()
        }
    }
}
