import SwiftUI
import PlayerCore

extension EndAction {
    var title: String { L(self == .next ? "end.next" : self == .repeatOne ? "end.repeat" : "end.stop") }
}

/// Одна плашка сверху: не закрывает ни субтитры, ни кнопки панели.
struct NoticeView: View {
    @ObservedObject var model: PlayerModel
    let kind: BannerKind

    var body: some View {
        let notice = model.noticeText(kind)
        VStack {
            HStack(spacing: 10) {
                if !notice.text.isEmpty { Text(notice.text).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                if let button = notice.button {
                    Button { model.acceptNotice(kind) } label: {
                        HStack(spacing: 6) {
                            Text(button).lineLimit(1)
                            if let key = model.noticeKey(kind) { KeyCap(text: key, height: 18, font: 11) }
                        }
                    }
                    .buttonStyle(AccentButton())
                    .fixedSize()
                }
                if kind != .hint {
                    CloseButton { model.unpost(kind) }
                }
            }
            .padding(.leading, 14).padding(.trailing, kind == .hint ? 14 : 6).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.75)))
            .padding(.horizontal, 16)
            .padding(.top, 48)
            Spacer()
        }
    }
}

/// Действие, которое предлагается после шага человека. end == nil: ждёт, пока не закроют.
struct ActionNotice {
    let text: String
    let button: String
    var key: String?
    let end: Double?
    /// Плашку закрыли крестиком.
    var close: (() -> Void)?
    let action: () -> Void
}

struct ActionNoticeView: View {
    @ObservedObject var model: PlayerModel
    let notice: ActionNotice

    var body: some View {
        HStack(spacing: 10) {
            // В мини-окне помещается только сама кнопка.
            if !model.compact { Text(notice.text).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            Button(action: notice.action) {
                HStack(spacing: 6) {
                    Text(notice.button).lineLimit(1)
                    // В мини-окне клавиши не помещаются.
                    if let key = notice.key, !model.compact { KeyCap(text: key, height: 18, font: 11) }
                }
            }
            .buttonStyle(AccentButton())
            .fixedSize()
            CloseButton { notice.close?(); model.actionNotice = nil }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.85)))
    }
}

struct SleepRows: View {
    @ObservedObject var model: PlayerModel
    static let modes: [SleepTimer.Mode] = [.off] + SleepTimer.choices.map { .minutes($0) } + [.endOfVideo]

    static func name(_ mode: SleepTimer.Mode) -> String {
        switch mode {
        case .off: return L("sleep.off")
        case .minutes(let m): return L("sleep.minutes", m)
        case .endOfVideo: return L("sleep.end")
        }
    }

    var body: some View {
        ForEach(Array(Self.modes.enumerated()), id: \.element) { index, mode in
            PanelRow(model: model, index: index, text: Self.name(mode) + (model.sleep.mode == mode ? "  ✓" : ""))
        }
        if model.sleepDetect {
            Text(L("sleep.hint"))
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.top, 6)
        }
    }
}

/// Шесть кадров последних пяти минут.
struct RecapView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        GeometryReader { geometry in
            let width = floor(min((min(geometry.size.width, 900) - 56) / 3, (geometry.size.height - 130) / 2 * 16 / 9))
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text(L("key.recap")).font(.headline).lineLimit(1)
                    Spacer(minLength: 8)
                    CloseButton { model.closeRecap() }
                }
                .frame(width: width * 3 + 12)
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row * 3..<row * 3 + 3, id: \.self) { index in cell(index, width: width) }
                    }
                }
                Button(L("card.play")) { model.closeRecap() }.buttonStyle(AccentButton())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 14)
        }
    }

    @ViewBuilder
    private func cell(_ index: Int, width: CGFloat) -> some View {
        if model.recapTimes.indices.contains(index) {
            let time = model.recapTimes[index]
            Button { model.overlayIndex = index; model.activate(index) } label: {
                ZStack {
                    Color.white.opacity(0.08)
                    if let image = model.recapImages[index] { Image(decorative: image, scale: 1).resizable().scaledToFit() }
                }
                .frame(width: width, height: (width * 9 / 16).rounded())
                .overlay(alignment: .bottomTrailing) {
                    Text(TimeFormat.clock(time)).font(.caption.monospacedDigit()).lineLimit(1).fixedSize()
                        .padding(.horizontal, 3).background(Color.black.opacity(0.7)).padding(3)
                }
                .overlay { if index == model.overlayIndex { Rectangle().strokeBorder(Color.white, lineWidth: 2) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Мини-окно: только пауза и возврат.
struct CompactControls: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 18) {
                button(model.isPlaying ? "pause.fill" : "play.fill", .playPause) { model.togglePlay() }
                button("arrow.up.left.and.arrow.down.right", .pip) { model.toggleCompact() }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Capsule().fill(Color.black.opacity(0.65)))
            .padding(.bottom, 8)
        }
    }

    private func button(_ icon: String, _ action: PlayerAction, run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).frame(width: 28, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(KeyMap.tooltip(action))
            .accessibilityLabel(KeyMap.binding(action).name)
    }
}

/// Cmd+,
struct SettingsView: View {
    @ObservedObject var model: PlayerModel
    var openLicences: () -> Void
    var openPrivacy: () -> Void
    @State private var askDelete = false

    var body: some View {
        Form {
            Picker(L("settings.seekStep"), selection: $model.seekStep) {
                ForEach([5, 10, 15, 30], id: \.self) { Text(L("sleep.seconds", $0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker(L("settings.atEnd"), selection: $model.endAction) {
                ForEach(EndAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle(L("settings.sleepDetect"), isOn: $model.sleepDetect)
            Toggle(L("settings.recap"), isOn: $model.remind)
            Toggle(L("settings.autoSkip"), isOn: $model.autoSkipIntro)
            Section(L("panel.subtitles")) {
                Stepper(value: Binding(get: { model.subtitleScale }, set: { model.scaleSubtitles($0 - model.subtitleScale) }), in: 0.5...2, step: 0.1) {
                    Text("\(L("panel.size")): \(Int((model.subtitleScale * 100).rounded())) %")
                }
                Toggle(L("settings.subtitleBox"), isOn: $model.subtitleBox)
            }
            if model.cloud != nil {
                Section {
                    Toggle(L("settings.cloud"), isOn: $model.cloudSync)
                        .onChange(of: model.cloudSync) { _, on in if !on { askDelete = true } }
                        .confirmationDialog(L("cloud.delete.title"), isPresented: $askDelete, titleVisibility: .visible) {
                            Button(L("cloud.delete.yes"), role: .destructive) { model.cloud?.deletePlaces() }
                            Button(L("cloud.delete.keep"), role: .cancel) {}
                        } message: {
                            Text(L("cloud.delete.message"))
                        }
                } footer: {
                    Text(L("settings.cloudFooter")).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(L("settings.about")) {
                Text("One More \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                Text(L("settings.components")).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("settings.licences"), action: openLicences)
                Button(L("settings.privacy"), action: openPrivacy)
                Button(L("help.tutorial")) { model.startTutorial() }.disabled(model.url == nil)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: model.cloud == nil ? 660 : 760)
    }
}

/// Текст политики внутри приложения: сеть для него не нужна.
struct PrivacyView: View {
    /// Адрес политики в интернете.
    static let address = "https://github.com/Eduard047/OneMorePlayer/blob/main/PRIVACY.md"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("privacy.text")).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !Self.address.isEmpty, let url = URL(string: Self.address) {
                    Link(Self.address, destination: url)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 520, minHeight: 420)
    }
}

/// Полные тексты лицензий из ресурсов приложения.
struct LicencesView: View {
    static var text: [String] {
        let file = Bundle.main.url(forResource: "Licences", withExtension: "txt")
        return (file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "").components(separatedBy: "\n\n")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Self.text.enumerated()), id: \.offset) { _, part in
                    Text(part).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 620, minHeight: 480)
    }
}
