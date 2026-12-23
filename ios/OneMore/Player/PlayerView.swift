import SwiftUI
import PlayerCore

@MainActor
struct PlayerView: View {
    @StateObject private var model: PlayerModel
    @ObservedObject private var settings: AppSettings
    private let onClose: () -> Void
    @State private var room = Room()
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    private var largeWindow: Bool { widthClass == .regular && heightClass == .regular }

    /// Размер всего окна плеера и место сгиба в нём.
    private var roomReader: some View {
        Color.clear
            .onGeometryChange(for: Room.self) { proxy in
                var room = Room(size: proxy.size)
                if #available(iOS 27.1, *) {
                    room.fold = proxy.reservedRegions(kind: .division).first?.frame
                }
                return room
            } action: { room = $0 }
            .ignoresSafeArea()
    }

    init(app: AppModel, request: PlayRequest, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlayerModel(app: app, request: request))
        settings = app.settings
        self.onClose = onClose
    }

    var body: some View {
        let cut = room.cut
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(videoView: model.engine.videoView, zoom: model.zoom)
                .padding(.bottom, cut)
                .ignoresSafeArea()
            // Жесты на всём экране: в «стойке» нижняя половина тоже их принимает.
            GestureSurface(model: model, takesKeys: model.sheet == nil)
                .ignoresSafeArea()
            if model.locked {
                LockOverlay(model: model, shift: room.shift)
                    .belowFold(room.foldBottom)
            } else if model.panel.isVisible || cut > 0 {
                // Под сгибом кнопки видео не закрывают, поэтому не прячутся.
                ControlsView(model: model, onClose: onClose, centerShift: room.shift)
                    .belowFold(room.foldBottom)
            }
            HUDOverlay(model: model, settings: settings)
                .aboveFold(cut)
            BannerOverlay(model: model, settings: settings, split: cut > 0, shift: room.shift)
                .aboveFold(cut)
            NextCardOverlay(model: model)
                .offset(x: room.shift)
                .aboveFold(cut)
            if model.isLoading {
                ProgressView().scaleEffect(1.5).allowsHitTesting(false)
                    .aboveFold(cut)
            }
            if model.guideVisible {
                GestureGuideOverlay(step: settings.step)
                    .aboveFold(cut)
            }
        }
        .background(roomReader)
        .onChange(of: cut) { cut in
            model.setVideoHeight(cut > 0 ? Double(room.size.height - cut) : nil)
        }
        // Субтитры-картинки из-под полосы поднимаются; под сгибом кнопки видео не закрывают.
        .onChange(of: ControlsCover(points: model.panel.isVisible && !model.locked && cut == 0 ? 88 : 0,
                                    size: room.size)) { cover in
            model.engine.setControlsCover(cover.points)
        }
        // Экран сложили: на маленьком снова поворачиваемся по видео.
        .onChange(of: largeWindow) { large in
            if !large { model.applyOrientation() }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sheet(item: $model.sheet) { sheet in
            // Плеер статус-бар прячет, шторка тоже должна: иначе на iPad, пока её тянут до полной высоты,
            // UIKit на каждом шаге заново показывает статус-бар и перекладывает всё окно — главный поток не освобождается.
            sheetContent(sheet).opaqueSheetBackground().statusBarHidden(true)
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

private struct ControlsCover: Equatable {
    var points: Double
    var size: CGSize
}

/// Что сгиб полусложенного экрана делает с плеером. Без сгиба всё по нулям.
private struct Room: Equatable {
    var size = CGSize.zero
    var fold: CGRect?

    /// Сгиб поперёк («стойка»): сколько высоты снизу видео не занимает.
    var cut: CGFloat {
        guard let fold, fold.width > fold.height else { return 0 }
        return max(0, size.height - fold.minY)
    }

    var foldBottom: CGFloat {
        cut > 0 ? fold?.maxY ?? 0 : 0
    }

    /// Сгиб вдоль («книга»): на сколько увести кнопки из середины в правую половину.
    var shift: CGFloat {
        guard let fold, fold.height > fold.width else { return 0 }
        return size.width / 4
    }
}

private extension View {
    func aboveFold(_ cut: CGFloat) -> some View {
        padding(.bottom, cut).ignoresSafeArea(.container, edges: cut > 0 ? .bottom : [])
    }

    func belowFold(_ top: CGFloat) -> some View {
        padding(.top, top).ignoresSafeArea(.container, edges: top > 0 ? .top : [])
    }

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
