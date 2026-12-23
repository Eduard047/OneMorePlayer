import SwiftUI
import UniformTypeIdentifiers
import PlayerCore

/// «Звук и субтитры»: дорожки, файл субтитров, сдвиг и вид.
@MainActor
struct SoundSheet: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var settings: AppSettings
    @State private var importing = false

    private var subtitleTypes: [UTType] {
        [UTType(filenameExtension: "srt"), UTType(filenameExtension: "vtt"), .plainText].compactMap { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Звук") {
                    if model.trackList.audio.isEmpty {
                        Text("Выбирать не из чего: дорожка одна или звука нет").foregroundColor(.secondary)
                    }
                    ForEach(model.trackList.audio) { track in
                        choice(track.name, selected: model.trackList.selectedAudio == track.id) {
                            model.chooseAudio(track.id)
                        }
                    }
                }
                Section("Субтитры") {
                    choice(String(localized: "Выключены"),
                           selected: !model.externalSubtitlesOn && model.trackList.selectedSubtitle == nil) {
                        model.chooseEmbeddedSubtitles(nil)
                    }
                    ForEach(model.trackList.subtitles) { track in
                        choice(track.name,
                               selected: !model.externalSubtitlesOn && model.trackList.selectedSubtitle == track.id) {
                            model.chooseEmbeddedSubtitles(track.id)
                        }
                    }
                    if model.timeline != nil {
                        choice(String(localized: "Из файла"), selected: model.externalSubtitlesOn) {
                            model.chooseExternalSubtitles()
                        }
                    }
                    Button("Загрузить файл SRT или VTT…") { importing = true }
                }
                if let timeline = model.timeline, model.externalSubtitlesOn {
                    Section("Сдвиг субтитров из файла") {
                        HStack {
                            Text("\(String(format: "%+.1f", locale: AppLanguage.locale, timeline.offset)) с").monospacedDigit()
                            Spacer()
                            Button("−0,1") { model.shiftSubtitles(by: -0.1) }
                                .buttonStyle(CompactButtonStyle())
                            Button("+0,1") { model.shiftSubtitles(by: 0.1) }
                                .buttonStyle(CompactButtonStyle())
                        }
                    }
                }
                Section("Вид субтитров из файла") {
                    Picker("Размер", selection: $settings.subtitleScale) {
                        Text("Как в системе").tag(0.0)
                        Text("Мелкий").tag(0.8)
                        Text("Обычный").tag(1.0)
                        Text("Крупный").tag(1.3)
                        Text("Очень крупный").tag(1.7)
                    }
                    Picker("Фон", selection: $settings.subtitleBackground) {
                        Text("Как в системе").tag(SubtitleBackground.system)
                        Text("С фоном").tag(SubtitleBackground.on)
                        Text("Без фона").tag(SubtitleBackground.off)
                    }
                }
            }
            .navigationTitle("Звук и субтитры")
            .navigationBarTitleDisplayMode(.inline)
            .keepsNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { model.sheet = nil }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: subtitleTypes) { result in
                if case .success(let url) = result {
                    model.loadSubtitleFile(url)
                }
            }
        }
        .overlay(alignment: .bottom) { SheetFlash(text: model.flashText) }
        .presentationDetents([.medium, .large])
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundColor(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundColor(Theme.accent) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
