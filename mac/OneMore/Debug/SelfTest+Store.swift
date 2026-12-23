#if DEBUG
import AppKit
import PlayerCore

/// «--store фильм папка_сериала»: шесть кадров для витрины на трёх языках, в 2x и со светофором.
/// Субтитры берутся рядом с фильмом: «имя.en.srt», «имя.ru.srt», «имя.uk.srt».
extension SelfTest {
    func storeTour() async {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--store"), arguments.count > flag + 2 else {
            print("STORE: нужны фильм и папка сериала"); return
        }
        let series = URL(fileURLWithPath: arguments[flag + 2])
        // Без «/private»: тем же путём фильм знает и список библиотеки.
        let folder = Self.fresh("shelf").standardizedFileURL
        let film = folder.appendingPathComponent(file.lastPathComponent)
        let episodes = folder.appendingPathComponent(series.lastPathComponent)
        try? FileManager.default.copyItem(at: file, to: film)
        try? FileManager.default.copyItem(at: series, to: episodes)
        window.setFrame(NSRect(x: 40, y: 80, width: 1152, height: 648), display: true)
        model.library.reset()

        for (language, word) in [("en", "butterfl"), ("ru", "бабоч"), ("uk", "метелик")] {
            if let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
            model.objectWillChange.send()
            model.store.update(film.path) { $0.position = 0; $0.bookmarks = [] }

            // Подсказка с клавиатурой: стрелка вправо.
            await watch(film, at: 97)
            model.startTutorial()
            await sleep(1)
            await snap("\(language)-1-keyboard", delay: 0.3)
            model.endTutorial()

            // Волна «+15».
            await watch(film, at: 421)
            await sleep(3)
            key(124); key(124); key(124)
            await snap("\(language)-2-skip", delay: 0.3)

            // Реплика ещё раз.
            await watch(film, at: 110)
            model.addSubtitles(file.deletingPathExtension().appendingPathExtension("\(language).srt"))
            await sleep(1)
            model.seek(to: 111.5, exact: true, jump: false)
            await settle()
            model.play()
            await sleep(3)
            key(15)
            await sleep(0.8)
            await snap("\(language)-3-replay", delay: 0.2)
            key(51)

            // Карта фильма с двумя закладками.
            model.pause()
            for time in [97.0, 421.0] {
                model.seek(to: time, exact: true, jump: false)
                await settle()
                key(11)
                await sleep(0.4)
            }
            model.seek(to: 200, exact: true, jump: false)
            await settle()
            await sleep(3)
            key(5)
            await wait(30) { model.mapImages.count == 24 }
            await sleep(1)
            await snap("\(language)-4-map", delay: 0.3)
            key(53)
            await sleep(0.5)

            // Поиск реплики.
            model.seek(to: 112, exact: true, jump: false)
            await settle()
            model.openSearch()
            await sleep(0.5)
            model.query = word
            await sleep(0.8)
            await snap("\(language)-6-lines", delay: 0.3)
            model.closeOverlay()

            // Библиотека с «Продолжить просмотр».
            model.seek(to: 250, exact: true, jump: false)
            await settle()
            key(33, .command)
            await wait(5) { model.url == nil }
            model.library.add([film, episodes])
            await wait(8) { model.library.items.count == 5 }
            model.library.items.forEach(model.library.thumbnails.request)
            await wait(20) { model.library.items.allSatisfy { model.library.thumbnails.info($0)?.image != nil } }
            let parts = [("Episode 01.mp4", 1.0), ("Episode 02.mp4", 0.55), ("Episode 03.mp4", 0.2)]
            for (name, part) in parts {
                guard let item = model.library.items.first(where: { $0.name == name }) else { continue }
                model.store.update(item.id) {
                    $0.duration = 90; $0.position = part < 1 ? 90 * part : 0; $0.watched = part == 1
                    $0.lastOpened = Date().addingTimeInterval(-600 * part)
                }
            }
            model.store.update(film.path) { $0.position = $0.duration * 0.4; $0.lastOpened = Date() }
            model.library.shown()
            await wait(5) { !model.library.loading }
            model.library.selection = nil
            await sleep(1)
            await snap("\(language)-5-library", delay: 0.5)
        }
        Strings.bundle = .main
    }

    private func watch(_ film: URL, at time: Double) async {
        let opening = model.url == nil || model.title != film.lastPathComponent
        if opening { model.open(film) }
        await wait(20) { model.ready && model.duration > 400 }
        // Плашка «Продолжаем с…» успевает уйти.
        if opening { await sleep(3.5) }
        model.closeOverlay()
        model.unpost(.sleptAfter)
        model.unpost(.recap)
        model.seek(to: time, exact: true, jump: false)
        await settle()
        model.play()
        await sleep(0.3)
    }

    /// Окно в 2x без захвата экрана: кадр у mpv, интерфейс у SwiftUI, светофор рисуется по кнопкам окна.
    private func snap(_ name: String, delay: Double) async {
        await sleep(delay)
        let view = controller.overlay
        let size = view.bounds.size
        let width = Int(size.width * 2), height = Int(size.height * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        context.interpolationQuality = .high
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if model.url != nil, let core = model.engine.core,
           let image = await Task.detached(operation: { core.screenshot("subtitles") }).value {
            let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        }
        if let overlay = rep.cgImage { context.draw(overlay, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        let buttons: [(NSWindow.ButtonType, UInt32)] = [(.closeButton, 0xFF5F57), (.miniaturizeButton, 0xFEBC2E), (.zoomButton, 0x28C840)]
        for (type, color) in buttons {
            guard let button = window.standardWindowButton(type) else { continue }
            let frame = button.convert(button.bounds, to: nil)
            context.setFillColor(red: CGFloat(color >> 16 & 255) / 255, green: CGFloat(color >> 8 & 255) / 255,
                                 blue: CGFloat(color & 255) / 255, alpha: 1)
            context.fillEllipse(in: CGRect(x: (frame.midX - 6) * 2, y: (frame.midY - 6) * 2, width: 24, height: 24))
        }
        if let result = context.makeImage() {
            write(result, "\(name).png")
            print("STORE \(name) \(width)x\(height)")
            fflush(stdout)
        }
    }
}
#endif
