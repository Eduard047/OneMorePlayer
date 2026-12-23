import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var orientationMask: UIInterfaceOrientationMask = defaultMask

    @MainActor static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationMask
    }
}

/// Поворот по видео и по кнопке. На iPad система не даёт приложению поворачивать экран, поэтому там не используется.
@MainActor
enum Orientation {
    /// На большом окне (раскрытый экран) система поворот не фиксирует.
    static var canLock: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        guard let traits = scene?.traitCollection else { return true }
        return traits.horizontalSizeClass != .regular || traits.verticalSizeClass != .regular
    }

    static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    static var topController: UIViewController? {
        let windows = scene?.windows ?? []
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    static var isLandscape: Bool {
        scene?.interfaceOrientation.isLandscape ?? false
    }

    static func lock(_ mask: UIInterfaceOrientationMask) {
        guard canLock else { return }
        set(mask)
    }

    static func unlock() {
        // Снимать можно всегда: замок могли поставить до того, как экран раскрыли.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        set(AppDelegate.defaultMask)
    }

    private static func set(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.orientationMask = mask
        var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
