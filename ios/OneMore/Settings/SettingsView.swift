import SwiftUI
import PlayerCore

/// Переключатели только у того, что действует само, плюс шаг двойного касания.
@MainActor
struct SettingsForm: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Двойное касание") {
                Picker("Перематывает на", selection: $settings.step) {
                    ForEach(AppSettings.steps, id: \.self) { Text("\($0) с").tag($0) }
                }
            }
            Section("Само по себе") {
                Toggle("Включать следующее видео", isOn: $settings.autoplayNext)
                Toggle("Напоминать, что было", isOn: $settings.recap)
                Toggle("Самому пропускать заставку", isOn: $settings.autoSkipIntro)
                Toggle("«Уснул?»: затихать и помнить место", isOn: $settings.sleepDetect)
                Toggle("Играть в фоне", isOn: $settings.background)
            }
            Section("О приложении") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("One More Player").font(.headline)
                    Text("Ещё одну серию — и спать").foregroundColor(.secondary)
                }
                HStack {
                    Text("Версия")
                    Spacer()
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Настройки")
    }
}

@MainActor
struct SettingsSheet: View {
    let settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm(settings: settings)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { dismiss() }
                    }
                }
        }
    }
}
