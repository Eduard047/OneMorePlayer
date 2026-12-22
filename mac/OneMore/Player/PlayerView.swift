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
            if model.panel.isVisible && model.url != nil && model.tutorial == nil { ControlsView(model: model) }
            cards
            if let tutorial = model.tutorial { TutorialView(model: model, tutorial: tutorial) }
            // Ответ на клавишу виден и во время обучения.
            badges
            if model.helpShown { HelpView(model: model) }
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onContinuousHover { phase in
            if case .active = phase { model.showPanel() }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { model.drop($0) }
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

    /// Карточки по центру и не шире своего содержимого.
    @ViewBuilder
    private var cards: some View {
        if let error = model.errorText {
            Hug(maxWidth: 380) {
                VStack(spacing: 12) {
                    Text(error).multilineTextAlignment(.center).lineLimit(4)
                    if model.hasNext {
                        Button(L("key.nextVideo")) { model.playNext() }
                            .buttonStyle(AccentButton())
                            .help(KeyMap.tooltip(.nextVideo))
                    }
                }
                .padding(20)
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.12)))
            .padding()
        }
        if let card = model.nextCard, model.tutorial == nil {
            Hug(maxWidth: 380) {
                VStack(spacing: 8) {
                    Text(L("card.title")).font(.title2.bold())
                    Text(card.url.lastPathComponent).lineLimit(2).multilineTextAlignment(.center)
                    if let seconds = card.secondsLeft {
                        Text(L("card.in", seconds)).foregroundColor(.secondary).monospacedDigit()
                    }
                    HStack(spacing: 18) {
                        Button(L("card.cancel")) { model.nextCard = nil }
                            .buttonStyle(.plain)
                            .help(KeyMap.tooltip(.exitFullScreen))
                        Button(L("card.play")) { model.playNext() }
                            .buttonStyle(AccentButton())
                            .help(KeyMap.tooltip(.playPause))
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 28).padding(.vertical, 18)
            }
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.9)))
            .padding()
        }
    }
}

/// frame(maxWidth:) растягивает карточку до предела; эта обёртка берёт ширину по содержимому.
struct Hug: Layout {
    let maxWidth: CGFloat

    private func fit(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(fit(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
