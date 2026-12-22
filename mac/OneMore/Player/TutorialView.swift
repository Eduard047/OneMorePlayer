import SwiftUI

/// Обучение поверх первого видео: карточка снизу, чтобы реакция видео оставалась видна.
struct TutorialView: View {
    @ObservedObject var model: PlayerModel
    let tutorial: Tutorial

    var body: some View {
        GeometryReader { geometry in
            let scale = min(1, (geometry.size.height - 20) / 330, (geometry.size.width - 20) / 420)
            card
                .scaleEffect(scale, anchor: .bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 10)
        }
    }

    private var card: some View {
        VStack(spacing: 10) {
            if let step = tutorial.step {
                let binding = KeyMap.binding(step)
                HStack(spacing: 8) {
                    KeyCap(text: step == .playPause ? L("tutorial.space") : binding.label, height: 28, font: 16, lit: true)
                    Text(binding.name).font(.title3.bold())
                }
                Text(L("tutorial.\(step.rawValue)"))
                    .font(.callout).multilineTextAlignment(.center)
                    .foregroundColor(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                KeyboardView(highlighted: binding.keyCode)
                HStack {
                    HStack(spacing: 6) {
                        ForEach(Tutorial.steps.indices, id: \.self) { i in
                            Circle().fill(i <= tutorial.index ? Theme.accent : Color.white.opacity(0.3)).frame(width: 7, height: 7)
                        }
                    }
                    Spacer()
                    Button(L("tutorial.skip")) { model.endTutorial() }
                        .buttonStyle(.plain).foregroundColor(.white.opacity(0.75))
                        .help("\(L("tutorial.skip")) (Esc)")
                }
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundColor(Theme.accent)
                Text(L("tutorial.done")).font(.title2.bold())
                Text(L("tutorial.doneText"))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    KeyCap(text: "?", height: 24, lit: true)
                    Text(L("tutorial.helpHint")).font(.callout).foregroundColor(.white.opacity(0.8))
                }
                Button(L("tutorial.close")) { model.endTutorial() }
                    .buttonStyle(AccentButton())
            }
        }
        .padding(14)
        .frame(width: 400)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.09).opacity(0.95)))
    }
}

struct AccentButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.bold())
            .foregroundColor(.black)
            .padding(.horizontal, 18).padding(.vertical, 7)
            .background(Capsule().fill(Theme.accent.opacity(configuration.isPressed ? 0.7 : 1)))
    }
}
