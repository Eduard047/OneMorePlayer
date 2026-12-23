#if DEBUG
import AppKit
import PlayerCore

/// Второй проход руками, только изнутри приложения: плашки, «Ещё», настройки, библиотека, размеры.
extension SelfTest {
    private func frame(_ width: CGFloat, _ height: CGFloat) async {
        window.contentMinSize = NSSize(width: 480, height: 270)
        window.setFrame(NSRect(x: 40, y: 80, width: width, height: height), display: true)
        await sleep(0.5)
    }

    private func language(_ code: String) {
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) { Strings.bundle = bundle }
        model.objectWillChange.send()
    }

    private func play(_ url: URL) async {
        model.open(url)
        await wait { model.title == url.lastPathComponent && model.duration > 1 && model.engine.currentTime >= 0 }
        await sleep(0.6)
        model.pause()
        await settle()
    }

    private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        view.subviews.flatMap { all(type, in: $0) } + ((view as? T).map { [$0] } ?? [])
    }

    func pass3() async {
        let footage = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OM_FOOTAGE"] ?? "")
        let film = footage.appendingPathComponent("Big Buck Bunny.mp4")
        guard FileManager.default.fileExists(atPath: film.path) else { check("pass3 footage (OM_FOOTAGE)", false, footage.path); return }
        model.showsTutorial = false
        model.endTutorial()
        model.closeOverlay()
        await notices(film)
        await tracksAndSubtitles(footage)
        await moreRows(film)
        await settingsSwitches()
        await parity(film)
        await pointer(film)
        await shapes(footage)
        await libraryCases(footage)
    }

    private func notices(_ film: URL) async {
        await play(film)
        model.seek(to: 11, exact: true); await settle()
        for (width, height) in [(960.0, 540.0), (480.0, 270.0), (480.0, 300.0)] {
            await frame(width, height)
            for code in ["ru", "en", "uk"] {
                language(code)
                let tag = "\(Int(width))x\(Int(height))-\(code)"
                model.addBookmark(); model.removeBookmark(model.bookmarks.count - 1)
                model.showPanel()
                check("undo notice is not covered by a toast \(tag)", model.flashText == nil && model.actionNotice != nil, model.flashText ?? "-")
                await snapshot("p3-undo-\(tag)")
                model.actionNotice = nil
                model.markIntroStart()
                await snapshot("p3-intro-\(tag)")
                model.actionNotice = nil
                model.introStart = nil
                model.addBookmark(); model.addBookmark()
                model.openMarks()
                model.removeBookmark(0)
                await snapshot("p3-marks-undo-\(tag)")
                check("toast hidden over panel, notice stays \(tag)", model.overlay == .marks && model.actionNotice != nil, model.flashText ?? "-")
                model.actionNotice = nil
                model.closeOverlay()
            }
        }
        Strings.bundle = .main
        await frame(960, 540)
    }

    private func tracksAndSubtitles(_ footage: URL) async {
        await play(footage.appendingPathComponent("multi.mkv"))
        let audio = model.tracks.audio
        check("multi.mkv has several audio tracks", audio.count > 1, audio.map(\.name))
        if let second = audio.last {
            model.selectAudio(second.id); await sleep(0.5)
            let aid = await property("aid")
            check("audio track row switches mpv", model.tracks.selectedAudio == second.id && aid == "\(second.id)", "\(aid ?? "-") ждали \(second.id)")
        }
        let before = model.tracks.subtitles.count
        model.addSubtitles(footage.appendingPathComponent("utf8.srt")); await sleep(0.8)
        let sid = await property("sid")
        check("subtitle file is added and selected", model.tracks.subtitles.count == before + 1 && model.tracks.selectedSubtitle != nil && sid != "no",
              "\(model.tracks.subtitles.map(\.name)) sid \(sid ?? "-")")
        model.selectSubtitle(nil); await sleep(0.4)
        let off = await property("sid")
        check("«Выключены» turns subtitles off", model.tracks.selectedSubtitle == nil && off == "no", off ?? "-")
    }

    private func row(_ item: MoreItem) async {
        model.closeOverlay()
        model.openMore()
        await sleep(0.1)
        model.activate(model.moreItems.firstIndex(of: item)!)
        await sleep(0.4)
    }

    private func moreRows(_ film: URL) async {
        await play(film)
        model.seek(to: 100, exact: true); await settle()
        model.clearPoints()
        var seen: Set<MoreItem> = []
        func done(_ item: MoreItem, _ ok: Bool, _ got: Any) { seen.insert(item); check("«Ещё» row \(item.rawValue)", ok, got) }

        let speed = model.baseSpeed
        await row(.faster)
        model.flash("x", seconds: 2)
        await snapshot("p3-more-speed")
        done(.faster, model.baseSpeed > speed && model.overlay == .more, model.baseSpeed)
        await row(.slower); done(.slower, model.baseSpeed == speed, model.baseSpeed)
        let night = model.nightSound
        await row(.night); done(.night, model.nightSound != night, model.nightSound); await row(.night)
        let silence = model.skipSilence
        await row(.silence); done(.silence, model.skipSilence != silence, model.skipSilence); await row(.silence)
        await row(.sleep); done(.sleep, model.overlay == .sleep, "\(String(describing: model.overlay))")
        await snapshot("p3-sleep")
        for (index, mode) in SleepRows.modes.enumerated().reversed() {
            model.openSleep(); model.activate(index); await sleep(0.1)
            check("sleep row \(SleepRows.name(mode))", model.sleep.mode == mode && model.overlay == nil, "\(model.sleep.mode)")
        }
        await row(.marks); done(.marks, model.overlay == .marks, "\(String(describing: model.overlay))")
        await row(.markA); done(.markA, model.pointA != nil, model.pointA ?? -1)
        model.seek(to: 103, exact: true); await settle()
        await row(.markB); done(.markB, model.pointB != nil, model.pointB ?? -1)
        model.savedFile = nil
        await row(.cut)
        await wait(20) { model.savedFile != nil && !model.cutting }
        done(.cut, model.savedFile != nil, model.savedFile?.lastPathComponent ?? "-")
        await snapshot("p3-cut-saved")
        model.savedFile = nil
        model.clearPoints()
        let marks = model.bookmarks.count
        model.seek(to: 200, exact: true); await settle()
        await row(.bookmark); done(.bookmark, model.bookmarks.count == marks + 1, model.bookmarks)
        let end = model.endAction
        await row(.atEnd); done(.atEnd, model.endAction != end && model.overlay == .more, model.endAction)
        await snapshot("p3-more-end")
        while model.endAction != end { await row(.atEnd) }
        await row(.recap)
        await sleep(1.5)
        done(.recap, model.overlay == .recap, "\(String(describing: model.overlay))")
        await snapshot("p3-recap")
        model.closeRecap(); model.pause()
        model.seek(to: 30, exact: true); await settle()
        await row(.introStart); done(.introStart, model.introStart != nil && model.actionNotice != nil, model.introStart ?? -1)
        model.seek(to: 60, exact: true); await settle()
        await row(.introEnd); done(.introEnd, model.intro != nil && model.actionNotice == nil, "\(String(describing: model.intro))")
        check("«Убрать заставку» row appears", model.moreItems.contains(.removeIntro), model.moreItems.count)
        await row(.removeIntro); done(.removeIntro, model.intro == nil, "\(String(describing: model.intro))")
        model.savedFile = nil
        await row(.screenshot)
        await wait(10) { model.savedFile != nil }
        done(.screenshot, model.savedFile != nil, model.savedFile?.lastPathComponent ?? "-")
        model.savedFile = nil
        var time = model.engine.currentTime
        await row(.frameForward); await settle(); done(.frameForward, model.engine.currentTime > time, model.engine.currentTime - time)
        time = model.engine.currentTime
        await row(.frameBack); await settle(); done(.frameBack, model.engine.currentTime < time, model.engine.currentTime - time)
        await row(.search); done(.search, model.overlay == .search, "\(String(describing: model.overlay))")
        await snapshot("p3-search")
        model.closeOverlay()
        await row(.pip); done(.pip, model.compact, window.frame)
        model.showPanel(); await snapshot("p3-mini")
        model.markIntroStart(); await snapshot("p3-mini-intro")
        model.actionNotice = nil; model.introStart = nil
        model.perform(.pip); await sleep(0.4)
        await row(.lock); done(.lock, model.locked, model.locked)
        await snapshot("p3-lock")
        model.locked = false
        let level = window.level
        await row(.onTop); done(.onTop, window.level != level, window.level.rawValue); await row(.onTop)
        await row(.settings)
        let settings = NSApp.windows.first { $0.title == L("key.settings") && $0.isVisible }
        done(.settings, settings != nil, settings?.frame ?? .zero)
        check("every «Ещё» row was driven", seen == Set(MoreItem.allCases), MoreItem.allCases.filter { !seen.contains($0) })
        model.closeOverlay()
    }

    /// «В конце», «Уснул?», отмотка после паузы и пункты меню.
    private func parity(_ film: URL) async {
        let suite = "selftest-end", old = UserDefaults(suiteName: suite)!
        old.removePersistentDomain(forName: suite)
        check("end action: no setting is next", PlayerModel.storedEndAction(old) == .next, "")
        old.set(false, forKey: "autoNext")
        check("end action: old switch off is stop", PlayerModel.storedEndAction(old) == .stop, "")
        old.set(true, forKey: "autoNext")
        check("end action: old switch on is next", PlayerModel.storedEndAction(old) == .next, "")
        old.set("repeatOne", forKey: "endAction")
        check("end action: new setting wins", PlayerModel.storedEndAction(old) == .repeatOne, "")
        old.removePersistentDomain(forName: suite)

        NSApp.windows.filter { $0.title == L("key.settings") }.forEach { $0.close() }
        window.makeKeyAndOrderFront(nil)
        await play(film)
        let was = model.endAction
        model.endAction = .repeatOne
        model.seek(to: model.duration - 1.5, exact: true, jump: false); await settle(); model.play()
        await wait(8) { model.position < 10 && model.isPlaying }
        check("repeat starts again without the end card", model.position < 10 && model.isPlaying && model.nextCard == nil, model.position)
        model.endAction = .stop
        model.seek(to: model.duration - 1.5, exact: true, jump: false); await settle(); model.play()
        await wait(8) { !model.isPlaying && model.position > model.duration - 0.5 }
        await sleep(0.8)
        check("stop stays at the end without a card", !model.isPlaying && model.nextCard == nil && model.position > model.duration - 0.5, model.position)

        let clock = model.wallClock
        var later = 0.0
        model.wallClock = { clock() + later }
        func resume(_ name: String, back: Double, pause: () -> Void, wait seconds: Double = 0) async {
            model.seek(to: 60, exact: true, jump: false); await settle()
            model.play(); await wait(5) { model.isPlaying }
            await sleep(1)
            pause()
            await wait(5) { !model.isPlaying }
            await sleep(0.4)
            let at = model.engine.currentTime
            later += seconds
            model.play(); await wait(5) { model.isPlaying }
            await settle(); await sleep(0.3)
            let gone = at - model.engine.currentTime
            check(name, back == 0 ? gone <= 0 && gone > -1 : gone < back && gone > back - 1, String(format: "went back %.2f s", gone))
            model.pause(); await wait(5) { !model.isPlaying }
        }
        await resume("output lost: 5 s back on resume", back: 5) { model.outputLost() }
        await resume("short pause: same place", back: 0) { model.pause() }
        await resume("pause over a minute: 3 s back", back: 3, pause: { model.pause() }, wait: 61)
        await resume("pause over ten minutes: 5 s back", back: 5, pause: { model.pause() }, wait: 601)
        model.wallClock = clock

        model.sleepDetect = false
        model.seek(to: 100, exact: true, jump: false); await settle(); model.play(); await wait(5) { model.isPlaying }
        model.sleep.set(.minutes(1), now: model.now - 40)
        await sleep(1)
        check("«Уснул?» off: no fade", model.fade == 1, model.fade)
        model.store.update(film.path) { $0.sleptAfter = nil }
        model.sleep.set(.minutes(1), now: model.now - 59.5)
        await wait(5) { !model.isPlaying }
        check("«Уснул?» off: the timer pauses, no place is kept", !model.isPlaying && model.store.state(film.path).sleptAfter == nil, "\(String(describing: model.store.state(film.path).sleptAfter))")
        model.sleepDetect = true
        model.sleep.set(.off, now: model.now)
        model.endAction = was

        guard let menu = NSApp.mainMenu else { check("main menu", false, "-"); return }
        let subs = menu.items.compactMap(\.submenu)
        let end = subs.flatMap(\.items).first { $0.submenu?.title == L("settings.atEnd") }?.submenu
        check("menu «At the end» has three choices", end?.items.count == 3, end?.items.map(\.title) ?? [])
        if let end, end.items.count == 3 {
            end.performActionForItem(at: 1); end.update()
            check("menu choice sets and ticks it", model.endAction == .repeatOne && end.items.map(\.state) == [.off, .on, .off], model.endAction)
            model.endAction = was
        }
        let help = subs.last
        if let help, let at = help.items.firstIndex(where: { $0.title == L("menu.privacy") }) {
            help.performActionForItem(at: at); await sleep(0.5)
            let page = NSApp.windows.first { $0.title == L("settings.privacy") && $0.isVisible }
            check("Help opens the privacy page", page != nil, page?.frame ?? .zero)
            page?.close()
        } else { check("Help has Privacy Policy", false, help?.items.map(\.title) ?? []) }
        window.makeKeyAndOrderFront(nil)

        let windows = NSApp.windowsMenu
        for code in ["ru", "en"] {
            language(code)
            let built = MainMenu.build(target: self, action: #selector(NSObject.copy), tutorial: #selector(NSObject.copy),
                                       atEnd: #selector(NSObject.copy), privacy: #selector(NSObject.copy))
            let lines = built.items.compactMap(\.submenu).map { sub in
                "\(sub.title): " + sub.items.map { $0.submenu.map { "\($0.title) [\($0.items.map(\.title).joined(separator: ", "))]" } ?? $0.title }.filter { !$0.isEmpty }.joined(separator: " | ")
            }
            print("MENU \(code)\n" + lines.joined(separator: "\n"))
            await play(film); model.pause()
            model.show(.more, index: model.moreItems.firstIndex(of: .atEnd) ?? 0); await sleep(0.5)
            await snapshot("p3-more-\(code)")
            model.closeOverlay()
        }
        NSApp.windowsMenu = windows
    }

    private func settingsSwitches() async {
        guard let settings = NSApp.windows.first(where: { $0.title == L("key.settings") && $0.isVisible }),
              let view = settings.contentView else { check("settings window", false, "нет окна"); return }
        func state() -> [Bool] { [model.sleepDetect, model.remind, model.autoSkipIntro, model.subtitleBox] }
        let switches = all(NSControl.self, in: view).filter { $0 is NSSwitch || ($0 as? NSButton)?.cell.map { String(describing: type(of: $0)).contains("Switch") || String(describing: type(of: $0)).contains("Button") } == true }
        var changed: Set<Int> = []
        for control in switches {
            let before = state()
            if let toggle = control as? NSSwitch { toggle.performClick(nil) } else if (control as? NSButton)?.title.isEmpty == true { (control as? NSButton)?.performClick(nil) } else { continue }
            await sleep(0.3)
            let after = state()
            for i in 0..<4 where before[i] != after[i] { changed.insert(i) }
        }
        check("every settings switch flips its setting", changed.count == 4, "\(changed.sorted()) из \(switches.map { String(describing: type(of: $0)) })")
        for code in ["ru", "en", "uk"] {
            language(code)
            await sleep(0.4)
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let image = rep.cgImage { write(image, "p3-settings-\(code).png"); shots.append(("p3-settings-\(code)", image)) }
            }
        }
        Strings.bundle = .main
        settings.close()
    }

    private func pointer(_ film: URL) async {
        await play(film)
        await frame(720, 405)
        model.seek(to: 300, exact: true); await settle()
        await expect("double click left zone -5", delta: -5) { click(0.12, 0.55, count: 2) }
        await expect("double click right zone +5", delta: 5) { click(0.88, 0.55, count: 2) }
        for (name, at) in [("start", 0.0), ("middle", 0.5), ("end", 1.0)] {
            model.showPanel()
            model.hover = at
            await snapshot("p3-hover-\(name)")
        }
        model.hover = nil
    }

    private func shapes(_ footage: URL) async {
        await play(footage.appendingPathComponent("vertical_noaudio.mp4"))
        model.showPanel(); await snapshot("p3-vertical")
        let long = (try? FileManager.default.contentsOfDirectory(at: footage, includingPropertiesForKeys: nil))?
            .first { $0.lastPathComponent.count > 100 }
        if let long {
            await play(long)
            await frame(480, 300)
            model.showPanel(); await snapshot("p3-long-name")
        } else { check("long name file", false, "нет") }
        await play(footage.appendingPathComponent("Big Buck Bunny.mp4"))
        for (width, height) in [(480.0, 300.0), (1600.0, 500.0), (500.0, 900.0)] {
            await frame(width, height)
            model.showPanel(); await snapshot("p3-size-\(Int(width))x\(Int(height))")
            model.openMore(); await snapshot("p3-size-\(Int(width))x\(Int(height))-more"); model.closeOverlay()
        }
    }

    private func libraryCases(_ footage: URL) async {
        let manager = FileManager.default
        let library = model.library
        model.closeVideo()
        await frame(720, 405)
        let folder = SelfTest.fresh("p3-library"), empty = SelfTest.fresh("p3-empty"), many = SelfTest.fresh("p3-many")
        let short = footage.appendingPathComponent("vertical_noaudio.mp4")
        func copy(_ name: String, to: URL) { try? manager.copyItem(at: short, to: to.appendingPathComponent(name)) }
        for name in ["b.mp4", "a.mp4", "c.mp4"] { copy(name, to: folder) }
        library.add([folder])
        func listed(_ name: String) -> Bool { library.grid.contains { $0.name == name } }
        await wait { listed("c.mp4") }
        var orders: [[String]] = []
        for sort in LibrarySort.allCases {
            library.sort = sort
            orders.append(library.grid.filter { $0.folder.hasSuffix("p3-library") }.map(\.name))
        }
        check("sort by name", orders.contains(["a.mp4", "b.mp4", "c.mp4"]), orders)
        library.query = "a.m"; await sleep(0.3)
        check("search narrows the list", library.grid.map(\.name) == ["a.mp4"], library.grid.map(\.name))
        library.query = "zzz"; await snapshot("p3-search-nothing")
        library.query = ""
        try? manager.moveItem(at: folder.appendingPathComponent("a.mp4"), to: folder.appendingPathComponent("renamed.mp4"))
        await wait { listed("renamed.mp4") && !listed("a.mp4") }
        check("renamed file updates in the list", listed("renamed.mp4") && !listed("a.mp4"), library.grid.map(\.name))
        try? manager.moveItem(at: folder.appendingPathComponent("b.mp4"), to: empty.appendingPathComponent("b.mp4"))
        await wait { !listed("b.mp4") }
        check("moved away file leaves the list", !listed("b.mp4"), library.grid.map(\.name))
        try? manager.removeItem(at: empty.appendingPathComponent("b.mp4"))
        let count = library.items.count
        library.add([empty]); await sleep(1)
        library.tab = .folders; await snapshot("p3-folders-empty")
        check("empty folder adds nothing and nothing breaks", library.items.count == count, library.items.count)
        library.tab = .videos

        for i in 1...300 { copy(String(format: "clip %03d.mp4", i), to: many) }
        var start = Date()
        library.add([many])
        await wait(60) { library.items.count >= count + 300 }
        controller.overlay.layoutSubtreeIfNeeded()
        controller.overlay.displayIfNeeded()
        let shown = Date().timeIntervalSince(start)
        check("300 files listed within 3 s", library.items.count >= count + 300 && shown < 3, String(format: "%.2f с, %d", shown, library.items.count))
        await sleep(1)
        if let scroll = all(NSScrollView.self, in: controller.overlay).first, let document = scroll.documentView {
            let height = document.bounds.height - scroll.contentSize.height
            var worst = 0.0
            start = Date()
            for step in 1...40 {
                let t = Date()
                scroll.contentView.scroll(to: NSPoint(x: 0, y: height * CGFloat(step) / 40))
                scroll.reflectScrolledClipView(scroll.contentView)
                controller.overlay.layoutSubtreeIfNeeded()
                controller.overlay.displayIfNeeded()
                worst = max(worst, Date().timeIntervalSince(t))
                await Task.yield()
            }
            check("300 files scroll", height > 0 && worst < 0.25, String(format: "40 шагов %.2f с, худший %.0f мс, высота %.0f", Date().timeIntervalSince(start), worst * 1000, height))
            await snapshot("p3-many-bottom")
        } else { check("300 files scroll", false, "нет прокрутки") }
        for root in [folder, empty, many] { library.remove(root.path) }
    }
}
#endif
