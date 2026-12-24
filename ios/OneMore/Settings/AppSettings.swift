import Combine
import Foundation
import PlayerCore

enum SubtitleBackground: String, CaseIterable {
    case system, on, off
}

/// Настройки. Переключатели есть только у того, что действует само.
@MainActor
final class AppSettings: ObservableObject {
    static let steps = [5, 10, 15, 30]

    private let defaults: UserDefaults

    @Published var step: Int { didSet { defaults.set(step, forKey: "step") } }
    @Published var endAction: EndAction { didSet { defaults.set(endAction.rawValue, forKey: "endAction") } }
    @Published var recap: Bool { didSet { defaults.set(recap, forKey: "recap") } }
    @Published var autoSkipIntro: Bool { didSet { defaults.set(autoSkipIntro, forKey: "autoSkipIntro") } }
    @Published var sleepDetect: Bool { didSet { defaults.set(sleepDetect, forKey: "sleepDetect") } }
    @Published var background: Bool { didSet { defaults.set(background, forKey: "background") } }
    @Published var speed: Double { didSet { defaults.set(speed, forKey: "speed") } }
    @Published var nightSound: Bool { didSet { defaults.set(nightSound, forKey: "nightSound") } }
    @Published var skipSilence: Bool { didSet { defaults.set(skipSilence, forKey: "skipSilence") } }
    @Published var sort: LibrarySort { didSet { defaults.set(sort.rawValue, forKey: "sort") } }
    /// 0: размер из системных настроек субтитров.
    @Published var subtitleScale: Double { didSet { defaults.set(subtitleScale, forKey: "subtitleScale") } }
    @Published var subtitleBackground: SubtitleBackground {
        didSet { defaults.set(subtitleBackground.rawValue, forKey: "subtitleBackground") }
    }

    /// Обмен местом просмотра между устройствами через iCloud.
    @Published var cloudSync: Bool { didSet { defaults.set(cloudSync, forKey: "cloudSync") } }
    var deleteCloudPlaces: () -> Void = {}

    /// Переключатель «Автопереход» это тот же выбор, что «В конце» в плеере.
    var autoplayNext: Bool {
        get { endAction == .next }
        set { endAction = newValue ? .next : .stop }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        let savedStep = defaults.integer(forKey: "step")
        step = Self.steps.contains(savedStep) ? savedStep : 10
        endAction = EndAction(rawValue: defaults.string(forKey: "endAction") ?? "") ?? .next
        recap = flag("recap", true)
        autoSkipIntro = flag("autoSkipIntro", false)
        cloudSync = flag("cloudSync", true)
        sleepDetect = flag("sleepDetect", true)
        background = flag("background", true)
        let savedSpeed = defaults.double(forKey: "speed")
        speed = savedSpeed > 0 ? SpeedRules.snap(savedSpeed) : 1
        nightSound = flag("nightSound", false)
        skipSilence = flag("skipSilence", false)
        sort = LibrarySort(rawValue: defaults.string(forKey: "sort") ?? "") ?? .date
        subtitleScale = defaults.double(forKey: "subtitleScale")
        subtitleBackground = SubtitleBackground(rawValue: defaults.string(forKey: "subtitleBackground") ?? "") ?? .system
    }
}

/// Язык, на котором сейчас показаны тексты, и подходящий для него формат чисел и дат.
/// Регион берётся из настроек телефона, только если совпадает язык: при немецком языке
/// тексты английские, и числа тоже должны быть английскими.
enum AppLanguage {
    static let locale: Locale = {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let current = Locale.current
        return current.identifier.hasPrefix(language) ? current : Locale(identifier: language)
    }()

    /// Язык телефона, даже если приложение на него не переведено: немцу нужны немецкие субтитры.
    static var subtitles: String {
        Locale(identifier: Locale.preferredLanguages.first ?? "en").language.languageCode?.identifier ?? "en"
    }
}
