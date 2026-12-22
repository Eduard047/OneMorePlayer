import AppKit

// main.swift выполняется на главном потоке, но компилятор об этом не знает.
MainActor.assumeIsolated {
    // Пути из аргументов разбираем сами: иначе AppKit открывает их второй раз.
    UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.run()
}
