import SwiftUI
import PlayerCore

@MainActor
struct PlayerView: View {
    @StateObject private var model: PlayerModel
    @ObservedObject private var settings: AppSettings
    private let onClose: () -> Void

    init(app: AppModel, request: PlayRequest, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlayerModel(app: app, request: request))
        settings = app.settings
        self.onClose = onClose
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(videoView: model.engine.videoView, zoom: model.zoom)
                .ignoresSafeArea()
            SubtitleOverlay(model: model, settings: settings)
            GestureSurface(model: model)
                .ignoresSafeArea()
            if model.locked {
                LockOverlay(model: model)
            } else if model.panel.isVisible {
                ControlsView(model: model, onClose: onClose)
            }
            HUDOverlay(model: model, settings: settings)
            BannerOverlay(model: model)
            NextCardOverlay(model: model)
            if model.isLoading {
                ProgressView().scaleEffect(1.5).allowsHitTesting(false)
            }
            if model.guideVisible {
                GestureGuideOverlay(step: settings.step)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .sound: SoundSheet(model: model, settings: settings)
            case .more: MoreSheet(model: model, settings: settings, pip: model.pip)
            case .frameMap: FrameMapSheet(model: model)
            case .lineSearch: LineSearchSheet(model: model)
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.close() }
    }
}
