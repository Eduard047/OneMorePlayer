import SwiftUI

@main
@MainActor
struct OneMoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
        }
    }
}

@MainActor
struct RootView: View {
    @ObservedObject var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        LibraryView(app: app, library: app.library, settings: app.settings)
            .fullScreenCover(item: $app.playing) { request in
                PlayerView(app: app, request: request, onClose: { app.playing = nil })
                    .id(request.id)
                    .tint(Theme.accent)
            }
            .onOpenURL { app.openExternal($0) }
            .onAppear { app.library.reload() }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    app.cloud.refresh()
                    app.library.reload()
                }
            }
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }
}

enum Theme {
    static let accent = Color(red: 1, green: 138 / 255, blue: 61 / 255)
}
