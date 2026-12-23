import SwiftUI
import PlayerCore

/// «Ещё»: скорость, сон, ночной звук, отметки, что делать в конце и «Дополнительно».
@MainActor
struct MoreSheet: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var pip: PictureInPicture
    @State private var showExtra = false

    var body: some View {
        NavigationStack {
            List {
                speed
                sleep
                Section {
                    Toggle("Ночной звук", isOn: Binding(get: { settings.nightSound },
                                                        set: { _ in model.toggleNightSound() }))
                }
                marks
                Section("В конце") {
                    Picker("В конце", selection: $settings.endAction) {
                        Text("Дальше").tag(EndAction.next)
                        Text("Повтор").tag(EndAction.repeatOne)
                        Text("Стоп").tag(EndAction.stop)
                    }
                    .pickerStyle(.segmented)
                }
                extra
            }
            .navigationTitle("Ещё")
            .navigationBarTitleDisplayMode(.inline)
            .keepsNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { model.sheet = nil }
                        .accessibilityIdentifier("more.done")
                }
            }
        }
        .overlay(alignment: .bottom) { SheetFlash(text: model.flashText) }
        .presentationDetents([.medium, .large])
    }

    private var speed: some View {
        Section("Скорость") {
            HStack {
                Text(TimeFormat.speed(model.baseSpeed, locale: AppLanguage.locale)).font(.title3.monospacedDigit())
                Spacer()
                Button("−") { model.setSpeed(model.baseSpeed - SpeedRules.step) }
                    .buttonStyle(CompactButtonStyle())
                    .accessibilityLabel("Медленнее")
                Button("+") { model.setSpeed(model.baseSpeed + SpeedRules.step) }
                    .buttonStyle(CompactButtonStyle())
                    .accessibilityLabel("Быстрее")
            }
            HStack {
                ForEach(SpeedRules.presets, id: \.self) { value in
                    Button {
                        model.setSpeed(value)
                    } label: {
                        Text(TimeFormat.speed(value, locale: AppLanguage.locale))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var sleep: some View {
        Section("Таймер сна") {
            Picker("Выключить", selection: Binding(get: { model.sleep.mode }, set: { model.setSleep($0) })) {
                Text("Не выключать").tag(SleepTimer.Mode.off)
                ForEach(SleepTimer.choices, id: \.self) { minutes in
                    Text("Через \(minutes) мин").tag(SleepTimer.Mode.minutes(minutes))
                }
                Text("В конце видео").tag(SleepTimer.Mode.endOfVideo)
            }
            if let remaining = model.sleepRemaining {
                Text("Осталось \(TimeFormat.clock(remaining))").foregroundColor(.secondary).monospacedDigit()
            }
        }
    }

    private var marks: some View {
        Section {
            HStack {
                Button(model.abLoop.a.map { "A: \(TimeFormat.clock($0))" } ?? String(localized: "Отметить A")) { model.setPointA() }
                    .buttonStyle(CompactButtonStyle())
                Button(model.abLoop.b.map { "B: \(TimeFormat.clock($0))" } ?? String(localized: "Отметить B")) { model.setPointB() }
                    .buttonStyle(CompactButtonStyle())
                    .disabled(model.abLoop.a == nil)
                Spacer()
                if model.abLoop.a != nil {
                    Button("Убрать") { model.clearPoints() }.buttonStyle(.borderless)
                }
            }
            // Пока фрагмент вырезается, точки не трогают: иначе поздний ответ покажется за новые.
            .disabled(model.clipState == .working)
            if model.abLoop.isComplete { clip }
            Button("Добавить закладку") { model.addBookmark() }
            bookmarkRows
            if let folder = model.folderKey, folder != VideoItem.photosFolderKey {
                Button("Заставка начинается здесь") { model.markIntroStart() }
                Button("Заставка кончается здесь") { model.markIntroEnd() }
                if let intro = model.intro {
                    HStack {
                        Text("Заставка \(TimeFormat.clock(intro.start))–\(TimeFormat.clock(intro.end))")
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Убрать заставку", role: .destructive) { model.removeIntro() }
                            .buttonStyle(.borderless)
                    }
                }
            }
        } header: {
            Text("Отметки")
        } footer: {
            Text("A и B повторяют отрезок, его же можно вырезать. Закладку удаляют смахиванием.")
        }
    }

    /// Удалённая только что стоит строкой на своём месте, пока её можно вернуть.
    private var bookmarkRows: some View {
        let deleted = model.deletedBookmark.flatMap { model.bookmarks.contains($0) ? nil : $0 }
        let rows = (model.bookmarks + [deleted].compactMap { $0 }).sorted()
        return ForEach(rows, id: \.self) { mark in
            if mark == deleted {
                HStack {
                    Text("Закладка \(TimeFormat.clock(mark)) удалена").foregroundColor(.secondary)
                    Spacer()
                    Button("Вернуть") { model.restoreBookmark() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("more.undo")
                }
                .deleteDisabled(true)
            } else {
                Button("Закладка \(TimeFormat.clock(mark))") {
                    model.userTouched()
                    model.sheet = nil
                    model.userSeek(to: mark)
                }
            }
        }
        .onDelete { offsets in offsets.map { rows[$0] }.forEach(model.removeBookmark) }
    }

    @ViewBuilder
    private var clip: some View {
        switch model.clipState {
        case .idle:
            Button("Вырезать момент") { model.exportClip() }
        case .working:
            HStack {
                ProgressView()
                Text("Вырезаю…")
            }
        case .done(let url):
            Text("Готово. Качество не теряется, начало может чуть сдвинуться.")
                .foregroundColor(.secondary)
            // MKV «Фото» не принимает.
            if url.pathExtension != "mkv" { Button("Сохранить в «Фото»") { model.saveClip(url) } }
            ShareLink("Поделиться", item: url)
        case .failed(let message):
            Text(message).foregroundColor(.red)
            Button("Попробовать ещё раз") { model.exportClip() }
        }
    }

    private var extra: some View {
        Section {
            Button {
                showExtra.toggle()
            } label: {
                HStack {
                    Text("Дополнительно")
                    Spacer()
                    Image(systemName: showExtra ? "chevron.up" : "chevron.down")
                }
            }
            .accessibilityIdentifier("more.extra")
            if showExtra {
                if Orientation.canLock {
                    Button("Повернуть экран") { model.rotate() }
                        .accessibilityIdentifier("more.rotate")
                }
                Button("Сохранить кадр в «Фото»") { model.snapshot() }
                HStack {
                    Text("По кадрам")
                    Spacer()
                    Button("Назад") { model.stepFrame(-1) }.buttonStyle(CompactButtonStyle())
                    Button("Вперёд") { model.stepFrame(1) }.buttonStyle(CompactButtonStyle())
                }
                Toggle("Пропускать тишину", isOn: Binding(get: { settings.skipSilence },
                                                   set: { _ in model.toggleSkipSilence() }))
                if settings.skipSilence { silenceStatus }
                Button("Поиск по репликам") {
                    model.userTouched()
                    if model.timeline != nil {
                        model.sheet = .lineSearch
                    } else {
                        model.flash(String(localized: "Сначала откройте файл субтитров"), seconds: 3)
                    }
                }
                if pip.isPossible {
                    Button("Картинка в картинке") {
                        model.sheet = nil
                        pip.start()
                    }
                }
                Toggle("Играть в фоне", isOn: Binding(get: { settings.background }, set: {
                    settings.background = $0
                    model.engine.setBackgroundPlayback($0)
                }))
                NavigationLink("Настройки") {
                    SettingsForm(settings: settings)
                }
            }
        }
    }

    private var silenceStatus: some View {
        Group {
            switch model.silenceState {
            case .analyzing: Text("Ищу тихие места…")
            case .ready: Text("Пропущено тишины: \(TimeFormat.clock(model.skippedSeconds))")
            case .failed: Text("Звук этого видео разобрать не получилось")
            case .off: Text("Включится для этого видео")
            }
        }
        .foregroundColor(.secondary)
    }
}

extension View {
    /// iOS 27 в низком окне (iPhone Duo поперёк) прячет заголовок при прокрутке, а с ним кнопку «Готово».
    @ViewBuilder
    func keepsNavigationBar() -> some View {
        if #available(iOS 27.0, *) {
            toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            self
        }
    }
}

/// Выглядит как маленькая кнопка с подложкой, а нажимается по площади 44×44.
struct CompactButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let color = enabled ? Theme.accent : Color.gray
        configuration.label
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: 32, minHeight: 32)
            .background(Capsule().fill(color.opacity(configuration.isPressed ? 0.4 : 0.2)))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            // Строка списка не растёт: лишнее место берётся из её полей.
            .padding(.vertical, -6)
    }
}
