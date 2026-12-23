import AppKit
import PlayerCore

/// Строка меню из той же таблицы, что и клавиши.
@MainActor
enum MainMenu {
    static func build(target: AnyObject, action: Selector, tutorial: Selector, atEnd: Selector, privacy: Selector) -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let sub = NSMenu(title: title)
            item.submenu = sub
            bar.addItem(item)
            return sub
        }
        let app = menu("One More")
        app.addItem(withTitle: L("menu.about"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: L("menu.hide"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let groups: [(KeyGroup, String)] = [(.file, "menu.file"), (.playback, "menu.playback"), (.seek, "menu.seek"),
                                            (.sound, "menu.sound"), (.view, "menu.view")]
        var menus: [KeyGroup: NSMenu] = [:]
        for (group, key) in groups { menus[group] = menu(L(key)) }
        let window = menu(L("menu.window"))
        window.addItem(withTitle: L("menu.minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = window
        menus[.help] = menu(L("menu.help"))

        for binding in KeyMap.bindings where binding.ready && binding.action != .playPauseK {
            let item = NSMenuItem(title: binding.name, action: action, keyEquivalent: binding.menuKey)
            item.keyEquivalentModifierMask = binding.modifiers
            item.target = target
            item.representedObject = binding.action.rawValue
            menus[binding.group]?.addItem(item)
        }
        let end = NSMenu(title: L("settings.atEnd"))
        for choice in EndAction.allCases {
            let item = NSMenuItem(title: choice.title, action: atEnd, keyEquivalent: "")
            item.target = target
            item.representedObject = choice.rawValue
            end.addItem(item)
        }
        menus[.playback]?.addItem(withTitle: end.title, action: nil, keyEquivalent: "").submenu = end
        let learn = NSMenuItem(title: L("help.tutorial"), action: tutorial, keyEquivalent: "")
        learn.target = target
        menus[.help]?.addItem(learn)
        let policy = NSMenuItem(title: L("menu.privacy"), action: privacy, keyEquivalent: "")
        policy.target = target
        menus[.help]?.addItem(policy)
        menus[.file]?.addItem(withTitle: L("menu.closeWindow"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return bar
    }
}
