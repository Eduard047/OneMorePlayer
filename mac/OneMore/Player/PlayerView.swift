import SwiftUI
import PlayerCore
import UniformTypeIdentifiers

enum Theme {
    static let accent = Color(red: 1, green: 0x8A / 255.0, blue: 0x3D / 255.0)
}

/// Всё, что лежит поверх видео.
struct PlayerView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ZStack {
            InputArea(model: model)
            if model.url == nil { empty }
            if model.panel.isVisible && model.url != nil { ControlsView(model: model) }
            badges
            cards
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onContinuousHover { phase in
            if case .active = phase { model.showPanel() }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { model.open(url) } }
            }
            return true
        }
        .sheet(isPresented: $model.helpShown) {
            // Заглушка: список клавиш и обучение будут на этапе 3.
            VStack(spacing: 16) {
                Text(L("key.help")).font(.title2.bold())
                Button(L("panel.close")) { model.helpShown = false }.keyboardShortcut(.cancelAction)
            }
            .frame(width: 360, height: 200)
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text(L("panel.openFile")).font(.title3)
            Button(L("key.open")) { model.onOpen?() }.help(KeyMap.tooltip(.open))
        }
    }

    @ViewBuilder
    private var badges: some View {
        if let total = model.seekBadge {
            HStack {
                if total >= 0 { Spacer() }
                VStack(spacing: 6) {
                    Image(systemName: total >= 0 ? "forward.fill" : "backward.fill").font(.title)
                    Text(L("seek.seconds", total >= 0 ? "+" : "−", Int(abs(total).rounded())))
                        .font(.title3.bold().monospacedDigit())
                }
                .padding(20)
                .background(Circle().fill(Color.black.opacity(0.55)))
                .padding(.horizontal, 48)
                if total < 0 { Spacer() }
            }
            .allowsHitTesting(false)
        }
        if let text = model.flashText {
            VStack {
                Text(text)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.7)))
                    .padding(.top, 56)
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var cards: some View {
        if let error = model.errorText {
            VStack(spacing: 12) {
                Text(error).multilineTextAlignment(.center).lineLimit(4)
                if model.hasNext {
                    Button(L("key.nextVideo")) { model.playNext() }.help(KeyMap.tooltip(.nextVideo))
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.12)))
        }
        if let card = model.nextCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("card.title")).font(.title2.bold())
                Text(card.url.lastPathComponent).lineLimit(2)
                if let seconds = card.secondsLeft {
                    Text(L("card.in", seconds)).foregroundColor(.secondary).monospacedDigit()
                }
                HStack(spacing: 24) {
                    Button(L("card.cancel")) { model.nextCard = nil }.help(KeyMap.tooltip(.exitFullScreen))
                    Button(L("card.play")) { model.playNext() }
                        .foregroundColor(Theme.accent).font(.body.bold())
                        .help(KeyMap.tooltip(.playPause))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: 360, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.9)))
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }
}
