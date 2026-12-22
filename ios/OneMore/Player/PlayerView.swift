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
            GestureSurface(model: model)
                .ignoresSafeArea()
            if model.locked {
                LockOverlay(model: model)
            } else if model.panel.isVisible {
                ControlsView(model: model, onClose: onClose)
            }
            HUDOverlay(model: model, settings: settings)
            BannerOverlay(model: model, settings: settings)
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
            sheetContent(sheet).opaqueSheetBackground()
        }
        .onAppear { model.start() }
        .onDisappear { model.close() }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: PlayerSheet) -> some View {
        switch sheet {
        case .sound: SoundSheet(model: model, settings: settings)
        case .more: MoreSheet(model: model, settings: settings, pip: model.pip)
        case .frameMap: FrameMapSheet(model: model)
        case .lineSearch: LineSearchSheet(model: model)
        }
    }
}

private extension View {
    /// Стеклянную шторку в пол-экрана над ярким видео не прочитать: фон сплошной.
    @ViewBuilder
    func opaqueSheetBackground() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(Color(UIColor.systemGroupedBackground))
        } else {
            self
        }
    }
}
