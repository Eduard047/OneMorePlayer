import SwiftUI
import UIKit
import PlayerCore

@MainActor
private struct SubtitleLine: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var settings: AppSettings
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        Group {
            if let text = model.subtitleText {
                Text(text)
                    .font(.system(size: size, weight: .medium))
                    .multilineTextAlignment(.center)
                    .foregroundColor(model.captionStyle.textColor)
                    .shadow(color: .black, radius: 2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(backdrop)
                    .cornerRadius(4)
                    .accessibilityIdentifier("player.subtitle")
            }
        }
        .padding(.horizontal, 16)
        .allowsHitTesting(false)
    }

    private var size: CGFloat {
        // Большое окно (планшет, раскрытый экран) читают с большего расстояния.
        let base: CGFloat = width == .regular && height == .regular ? 28 : 19
        let scale = settings.subtitleScale > 0 ? CGFloat(settings.subtitleScale) : model.captionStyle.relativeSize
        return base * scale
    }

    private var backdrop: Color {
        switch settings.subtitleBackground {
        case .system: return model.captionStyle.background
        case .on: return Color.black.opacity(0.7)
        case .off: return Color.clear
        }
    }
}

/// Значки и числа поверх видео во время жестов. Касания не перехватывают.
@MainActor
struct HUDOverlay: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        ZStack {
            if let badge = model.seekBadge { seekBadge(badge) }
            VStack(spacing: 8) {
                if let speed = model.holdSpeed {
                    capsule(TimeFormat.speed(speed, locale: AppLanguage.locale))
                } else if model.replay == nil && !SpeedRules.isNormal(model.baseSpeed) {
                    capsule(TimeFormat.speed(model.baseSpeed, locale: AppLanguage.locale))
                        .accessibilityIdentifier("player.speedBadge")
                }
                if let text = model.scrubText { capsule(text).font(.title2.monospacedDigit()) }
                if let level = model.levelHUD { levelView(level) }
                if let text = model.flashText { capsule(text) }
                Spacer()
            }
            .padding(.top, 56)
        }
        .foregroundColor(.white)
        .allowsHitTesting(false)
    }

    private func capsule(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.65)))
    }

    private func levelView(_ level: LevelHUD) -> some View {
        HStack(spacing: 10) {
            Image(systemName: level.kind == .volume ? "speaker.wave.2.fill" : "sun.max.fill")
            ProgressView(value: level.value).frame(width: 140).tint(Theme.accent)
            Text("\(Int((level.value * 100).rounded())) %").monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Capsule().fill(Color.black.opacity(0.65)))
        .accessibilityElement(children: .combine)
    }

    /// Полукруг с той стороны, по которой касаются.
    private func seekBadge(_ badge: SeekBadge) -> some View {
        GeometryReader { geometry in
            let right = badge.side == .right
            let diameter = geometry.size.height * 1.4
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: diameter, height: diameter)
                    .position(x: right ? geometry.size.width * 0.66 + diameter / 2
                                       : geometry.size.width * 0.34 - diameter / 2,
                              y: geometry.size.height / 2)
                VStack(spacing: 6) {
                    Image(systemName: right ? "forward.fill" : "backward.fill").font(.title)
                    Text(badge.text)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityIdentifier("player.seekBadge")
                }
                // Как на Mac: тёмный круг, иначе на светлом кадре белый значок не прочитать.
                .padding(.horizontal, 8)
                .frame(width: 100, height: 100)
                .background(Circle().fill(Color.black.opacity(0.55)))
                .position(x: geometry.size.width * (right ? 0.82 : 0.18), y: geometry.size.height / 2)
                .id(badge.text)
                .transition(.scale.combined(with: .opacity))
            }
            .animation(.easeOut(duration: 0.2), value: badge.text)
        }
        .ignoresSafeArea()
    }
}

/// Одно место для плашек и подсказок: видна одна, самая важная.
/// Субтитры в том же столбце, чтобы плашка их не закрывала.
@MainActor
struct BannerOverlay: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var settings: AppSettings
    /// Кнопки под сгибом: над ними место не нужно.
    var split = false
    var shift: CGFloat = 0

    @Environment(\.verticalSizeClass) private var height

    private var visible: BannerKind? {
        guard let kind = model.banners.current, !model.locked || kind == .error || kind == .hint else { return nil }
        return kind
    }

    /// На лежащем телефоне над панелью нет места и для реплики, и для плашки:
    /// реплика попала бы на кнопку паузы. Тогда плашка стоит сверху, под названием.
    /// Отметка заставки ждёт долго и высокая: над панелью она закрыла бы паузу и без реплики.
    private var onTop: Bool {
        !split && height == .compact && model.panel.isVisible && !model.locked
            && (visible == .introEnd || model.externalSubtitlesOn || model.embeddedText != nil)
    }

    private var bottom: CGFloat {
        if split { return 16 }
        if visible == nil || onTop { return model.panel.isVisible ? 110 : 16 }
        return model.locked ? 140 : model.panel.isVisible ? 112 : 20
    }

    var body: some View {
        VStack {
            if onTop { banner.padding(.top, 44) }
            Spacer()
            SubtitleLine(model: model, settings: settings)
            if !onTop { banner }
        }
        .padding(.bottom, bottom)
        .foregroundColor(.white)
    }

    @ViewBuilder
    private var banner: some View {
        if let kind = visible {
            content(kind)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.82)))
                .padding(.horizontal, 16)
                // Подсказка не должна мешать жестам.
                .allowsHitTesting(kind != .hint)
                // Сгиб вдоль: плашка целиком в правой половине.
                .frame(maxWidth: shift > 0 ? shift * 2 : .infinity)
                .offset(x: shift)
        }
    }

    @ViewBuilder
    private func content(_ kind: BannerKind) -> some View {
        switch kind {
        case .error:
            VStack(spacing: 8) {
                Text(model.errorText).multilineTextAlignment(.center)
                if model.queue.next != nil {
                    action("Следующее видео") { model.playNext(automatic: false) }
                }
            }
        case .introEnd:
            // Лежащий телефон: в одну строку, в две плашка достаёт до кнопки паузы.
            let layout = height == .compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                Text("Начало заставки \(TimeFormat.clock(model.pendingIntroStart ?? 0))")
                    .accessibilityIdentifier("player.introStart")
                action("Заставка кончается здесь") { model.markIntroEnd() }
                    .accessibilityIdentifier("player.introEnd")
                Button {
                    model.cancelIntroMark()
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Закрыть")
                .accessibilityIdentifier("player.introClose")
            }
        case .skipIntro:
            action("Пропустить заставку") { model.skipIntro() }
        case .returnPoint:
            action("Вернуться на \(TimeFormat.clock(model.returnTarget))") { model.returnBack() }
        case .sleptAfter:
            // В две строки: на узком экране фраза, кнопка и крестик в одну не помещаются.
            VStack(spacing: 2) {
                HStack {
                    Text("Похоже, вы уснули после \(TimeFormat.clock(model.sleptTarget))")
                    Spacer(minLength: 4)
                    close(.sleptAfter)
                }
                action("Вернуться туда") { model.goToSleptPoint() }
            }
            .frame(maxWidth: 500)
        case .recap:
            VStack(spacing: 6) {
                HStack {
                    Text("Напомнить, что было").font(.subheadline)
                    Spacer()
                    close(.recap)
                }
                if !model.recapHint.isEmpty {
                    Text(model.recapHint).font(.footnote).multilineTextAlignment(.center)
                }
                HStack(spacing: 4) {
                    ForEach(model.recapFrames) { frame in
                        Button {
                            model.userTouched()
                            model.dismiss(.recap)
                            model.userSeek(to: frame.time, offerReturn: true)
                        } label: {
                            Image(uiImage: frame.image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 110, maxHeight: 70)
                        }
                        .accessibilityLabel("Начать с \(TimeFormat.clock(frame.time))")
                    }
                }
            }
            .frame(maxWidth: 700)
        case .resumed:
            HStack {
                Text("Продолжено с \(TimeFormat.clock(model.resumedFrom))")
                action("Сначала") {
                    model.userTouched()
                    model.dismiss(.resumed)
                    model.userSeek(to: 0, offerReturn: false)
                }
            }
        case .hint:
            Text(model.hintText).multilineTextAlignment(.center)
        }
    }

    private func action(_ title: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .font(.subheadline.bold())
        .foregroundColor(Theme.accent)
    }

    private func close(_ kind: BannerKind) -> some View {
        Button {
            model.dismiss(kind)
        } label: {
            Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Закрыть")
    }
}

/// Короткий ответ поверх шторки: сообщения на самом видео из-под неё не видны.
@MainActor
struct SheetFlash: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.85)))
                .foregroundColor(.white)
                .padding()
                .allowsHitTesting(false)
        }
    }
}

/// «Ещё одну?» в конце видео.
@MainActor
struct NextCardOverlay: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        if let card = model.nextCard, !model.locked {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ещё одну?").font(.title2.bold())
                Text(card.name).lineLimit(2)
                if let seconds = card.secondsLeft {
                    Text("Через \(seconds) с").foregroundColor(.secondary).monospacedDigit()
                }
                HStack(spacing: 24) {
                    Button {
                        model.userTouched()
                        model.nextCard = nil
                    } label: {
                        choice("Отмена")
                    }
                    Button {
                        model.playNext(automatic: false)
                    } label: {
                        choice("Включить")
                    }
                    .font(.body.bold())
                    .foregroundColor(Theme.accent)
                }
            }
            .padding(16)
            .frame(maxWidth: 360, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.88)))
            .foregroundColor(.white)
            .padding()
        }
    }

    private func choice(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// Замок: всё спрятано, снимается удержанием кнопки.
@MainActor
struct LockOverlay: View {
    @ObservedObject var model: PlayerModel
    var shift: CGFloat = 0

    var body: some View {
        VStack {
            Spacer()
            if model.unlockVisible {
                VStack(spacing: 4) {
                    Image(systemName: "lock.fill").font(.title)
                    Text("Удерживайте").font(.caption)
                }
                .frame(width: 112, height: 80)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.75)))
                .foregroundColor(.white)
                // Пока палец на кнопке, она не должна исчезнуть из-под него.
                .onLongPressGesture(minimumDuration: 0.8, perform: { model.unlock() },
                                    onPressingChanged: { if $0 { model.showUnlock() } })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Разблокировать")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("player.unlock")
                .accessibilityAction { model.unlock() }
                .offset(x: shift)
            }
        }
        // Во всю ширину, иначе черта под кнопкой получает ширину самой кнопки.
        .frame(maxWidth: .infinity)
        .padding(.bottom, 40)
        // Под кнопкой, не сдвигая её: над ней место подсказки.
        .overlay(alignment: .bottom) {
            if model.unlockVisible && model.duration > 0 { timeLine }
        }
    }

    /// Сколько прошло: тонкая черта, её нельзя потянуть.
    private var timeLine: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3))
                Capsule().fill(Theme.accent)
                    .frame(width: geometry.size.width * CGFloat(min(1, max(0, model.position / model.duration))))
            }
        }
        .frame(height: 4)
        // Тёмная подложка: на светлом кадре черту иначе не видно.
        .padding(3)
        .background(Capsule().fill(Color.black.opacity(0.75)))
        .padding(.horizontal, 24)
        // Низко, чтобы не задевать реплику субтитров; домашняя полоска ниже безопасной зоны.
        .padding(.bottom, 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Три главных жеста над самым первым видео. Касаний не берёт: первое же касание убирает
/// подсказку и сразу действует как жест.
@MainActor
struct GestureGuideOverlay: View {
    let step: Int

    var body: some View {
        VStack(spacing: 4) {
            Text("Дважды коснитесь слева или справа")
            HStack {
                Text("« −\(step) с").frame(maxWidth: .infinity)
                Rectangle().fill(Color.white.opacity(0.5)).frame(width: 1, height: 40)
                Text("+\(step) с »").frame(maxWidth: .infinity)
            }
            .font(.title2.bold())
            .foregroundColor(Theme.accent)
            line("speedometer", "Удерживайте палец — быстрее")
                .padding(.top, 16)
            line("arrow.left.and.right", "Проведите вбок — перемотка")
                .padding(.top, 8)
        }
        .font(.body.bold())
        .multilineTextAlignment(.center)
        .foregroundColor(.white)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea())
        .allowsHitTesting(false)
    }

    private func line(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(Theme.accent)
                .frame(width: 32)
            Text(text)
        }
    }
}
