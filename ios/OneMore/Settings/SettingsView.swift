import SwiftUI
import PlayerCore

/// Переключатели только у того, что действует само, плюс шаг двойного касания.
@MainActor
struct SettingsForm: View {
    @ObservedObject var settings: AppSettings
    @State private var askDelete = false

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
            Section {
                Toggle("Место просмотра в iCloud", isOn: $settings.cloudSync)
                    .onChange(of: settings.cloudSync) { on in
                        if !on { askDelete = true }
                    }
                    .confirmationDialog("Удалить сохранённые места из iCloud?", isPresented: $askDelete,
                                        titleVisibility: .visible) {
                        Button("Удалить из iCloud", role: .destructive) { settings.deleteCloudPlaces() }
                        Button("Оставить", role: .cancel) {}
                    } message: {
                        Text("На этом устройстве они останутся.")
                    }
            } footer: {
                Text("Один и тот же файл на iPhone, iPad и Mac продолжается с того же места; в вашем iCloud хранится только это место.")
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
                NavigationLink("Конфиденциальность") { PrivacyView() }
                NavigationLink("Лицензии") { LicencesView() }
            }
        }
        .navigationTitle("Настройки")
        .keepsNavigationBar()
    }
}

/// Текст политики внутри приложения: сеть для него не нужна.
struct PrivacyView: View {
    /// Адрес политики в интернете.
    static let address = "https://github.com/Eduard047/OneMorePlayer/blob/main/PRIVACY.md"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("privacy.text").textSelection(.enabled)
                if !Self.address.isEmpty, let url = URL(string: Self.address) {
                    Link(Self.address, destination: url)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Конфиденциальность")
        .keepsNavigationBar()
    }
}

/// Лицензии библиотек второго движка: LGPL требует показывать их вместе с программой.
struct LicencesView: View {
    private static let parts: [String] = {
        guard let url = Bundle.main.url(forResource: "Licences", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n")
    }()

    var body: some View {
        ScrollView {
            // Частями: одним куском длинный текст не рисуется.
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Self.parts.indices, id: \.self) { Text(verbatim: Self.parts[$0]).font(.footnote) }
            }
            .textSelection(.enabled)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Лицензии")
        .keepsNavigationBar()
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
