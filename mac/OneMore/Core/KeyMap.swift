import AppKit

/// Одна таблица на всё: обработчик клавиш, меню, подсказки, позже справка и обучение.
/// Клавиши по keyCode (физическому положению), поэтому раскладка не важна.
enum PlayerAction: String, CaseIterable {
    case playPause, playPauseK
    case back, forward, backSmall, forwardSmall, backBig, forwardBig, previousVideo, nextVideo
    case volumeUp, volumeDown, mute
    case fullScreen, exitFullScreen, onTop
    case slower, faster, normalSpeed, frameBack, frameForward
    case jump0, jump1, jump2, jump3, jump4, jump5, jump6, jump7, jump8, jump9
    case subtitles, audioTrack, replay, help, open, library
    // Следующие этапы.
    case map, night, silence, markA, markB, cut, bookmark, search, screenshot, pip, lock
    case sleep, recap, introStart, introEnd, skipIntro, undoJump, settings
}

enum KeyGroup: String, CaseIterable { case file, playback, seek, sound, view, help }

struct KeyBinding {
    let action: PlayerAction
    let keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags = []
    /// Как клавиша подписана в подсказках.
    let label: String
    /// Символ для пункта меню.
    let menuKey: String
    let group: KeyGroup
    var ready = true
    /// Удержание повторяет действие.
    var repeats = false

    var nameKey: String {
        switch action {
        case .playPauseK: return "key.playPause"
        case .jump0, .jump1, .jump2, .jump3, .jump4, .jump5, .jump6, .jump7, .jump8, .jump9: return "key.jump"
        default: return "key.\(action.rawValue)"
        }
    }

    var name: String {
        if let digit = digit { return L(nameKey, digit * 10) }
        if action == .back || action == .forward { return L(nameKey, KeyMap.seekStep) }
        return L(nameKey)
    }

    var digit: Int? {
        action.rawValue.hasPrefix("jump") ? Int(action.rawValue.dropFirst(4)) : nil
    }
}

enum KeyMap {
    /// Шаг стрелок из настроек: по нему называются пункты меню и подсказки.
    nonisolated(unsafe) static var seekStep = 5
    static let mask: NSEvent.ModifierFlags = [.shift, .control, .option, .command]

    private static func key(_ code: Int) -> String { String(UnicodeScalar(code)!) }
    private static let left = key(NSLeftArrowFunctionKey), right = key(NSRightArrowFunctionKey)
    private static let up = key(NSUpArrowFunctionKey), down = key(NSDownArrowFunctionKey)

    static let bindings: [KeyBinding] = {
        var list: [KeyBinding] = [
            .init(action: .open, keyCode: 31, modifiers: .command, label: "⌘O", menuKey: "o", group: .file),
            .init(action: .library, keyCode: 33, modifiers: .command, label: "⌘[", menuKey: "[", group: .file),
            .init(action: .playPause, keyCode: 49, label: "␣", menuKey: " ", group: .playback),
            .init(action: .playPauseK, keyCode: 40, label: "K", menuKey: "k", group: .playback),
            .init(action: .back, keyCode: 123, label: "←", menuKey: left, group: .seek, repeats: true),
            .init(action: .forward, keyCode: 124, label: "→", menuKey: right, group: .seek, repeats: true),
            .init(action: .backSmall, keyCode: 123, modifiers: .shift, label: "⇧←", menuKey: left, group: .seek, repeats: true),
            .init(action: .forwardSmall, keyCode: 124, modifiers: .shift, label: "⇧→", menuKey: right, group: .seek, repeats: true),
            .init(action: .backBig, keyCode: 123, modifiers: .option, label: "⌥←", menuKey: left, group: .seek, repeats: true),
            .init(action: .forwardBig, keyCode: 124, modifiers: .option, label: "⌥→", menuKey: right, group: .seek, repeats: true),
            .init(action: .previousVideo, keyCode: 123, modifiers: .command, label: "⌘←", menuKey: left, group: .playback),
            .init(action: .nextVideo, keyCode: 124, modifiers: .command, label: "⌘→", menuKey: right, group: .playback),
            .init(action: .frameBack, keyCode: 43, label: ",", menuKey: ",", group: .seek, repeats: true),
            .init(action: .frameForward, keyCode: 47, label: ".", menuKey: ".", group: .seek, repeats: true),
            .init(action: .slower, keyCode: 33, label: "[", menuKey: "[", group: .playback),
            .init(action: .faster, keyCode: 30, label: "]", menuKey: "]", group: .playback),
            .init(action: .normalSpeed, keyCode: 51, label: "⌫", menuKey: "\u{8}", group: .playback),
            .init(action: .replay, keyCode: 15, label: "R", menuKey: "r", group: .playback),
            .init(action: .volumeUp, keyCode: 126, label: "↑", menuKey: up, group: .sound, repeats: true),
            .init(action: .volumeDown, keyCode: 125, label: "↓", menuKey: down, group: .sound, repeats: true),
            .init(action: .mute, keyCode: 46, label: "M", menuKey: "m", group: .sound),
            .init(action: .subtitles, keyCode: 1, label: "S", menuKey: "s", group: .sound),
            .init(action: .audioTrack, keyCode: 0, label: "A", menuKey: "a", group: .sound),
            .init(action: .fullScreen, keyCode: 3, label: "F", menuKey: "f", group: .view),
            .init(action: .exitFullScreen, keyCode: 53, label: "Esc", menuKey: "\u{1b}", group: .view),
            .init(action: .onTop, keyCode: 17, modifiers: .command, label: "⌘T", menuKey: "t", group: .view),
            .init(action: .help, keyCode: 44, modifiers: .shift, label: "?", menuKey: "?", group: .help),
            .init(action: .map, keyCode: 5, label: "G", menuKey: "g", group: .view),
            .init(action: .night, keyCode: 45, label: "N", menuKey: "n", group: .sound),
            .init(action: .silence, keyCode: 17, label: "T", menuKey: "t", group: .playback),
            .init(action: .markA, keyCode: 34, label: "I", menuKey: "i", group: .playback),
            .init(action: .markB, keyCode: 31, label: "O", menuKey: "o", group: .playback),
            .init(action: .cut, keyCode: 7, label: "X", menuKey: "x", group: .playback),
            .init(action: .bookmark, keyCode: 11, label: "B", menuKey: "b", group: .playback),
            .init(action: .search, keyCode: 3, modifiers: .command, label: "⌘F", menuKey: "f", group: .view),
            .init(action: .screenshot, keyCode: 8, label: "C", menuKey: "c", group: .view),
            .init(action: .pip, keyCode: 35, label: "P", menuKey: "p", group: .view),
            .init(action: .lock, keyCode: 37, label: "L", menuKey: "l", group: .view),
            .init(action: .sleep, keyCode: 6, label: "Z", menuKey: "z", group: .playback),
            .init(action: .recap, keyCode: 9, label: "V", menuKey: "v", group: .playback),
            .init(action: .introStart, keyCode: 34, modifiers: .shift, label: "⇧I", menuKey: "i", group: .playback),
            .init(action: .introEnd, keyCode: 31, modifiers: .shift, label: "⇧O", menuKey: "o", group: .playback),
            .init(action: .skipIntro, keyCode: 36, label: "⏎", menuKey: "\r", group: .playback),
            .init(action: .undoJump, keyCode: 6, modifiers: .command, label: "⌘Z", menuKey: "z", group: .seek),
            .init(action: .settings, keyCode: 43, modifiers: .command, label: "⌘,", menuKey: ",", group: .file),
        ]
        let digits: [(PlayerAction, UInt16)] = [
            (.jump0, 29), (.jump1, 18), (.jump2, 19), (.jump3, 20), (.jump4, 21),
            (.jump5, 23), (.jump6, 22), (.jump7, 26), (.jump8, 28), (.jump9, 25),
        ]
        for (number, (action, code)) in digits.enumerated() {
            list.append(.init(action: action, keyCode: code, label: "\(number)", menuKey: "\(number)", group: .seek))
        }
        return list
    }()

    static func binding(_ action: PlayerAction) -> KeyBinding { bindings.first { $0.action == action }! }

    /// Только готовые действия: остальные клавиши пока проходят дальше.
    static func match(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> KeyBinding? {
        let modifiers = modifiers.intersection(mask)
        return bindings.first { $0.ready && $0.keyCode == keyCode && $0.modifiers == modifiers }
    }

    /// Подсказка кнопки: название и клавиша.
    static func tooltip(_ action: PlayerAction) -> String {
        let b = binding(action)
        return "\(b.name) (\(b.label))"
    }
}
