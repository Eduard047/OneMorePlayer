import AppKit
import ImageIO
import PlayerCore
import UniformTypeIdentifiers

enum PlayerOverlay: Equatable { case map, marks, search, more, sleep, recap }

/// Что лежит в меню «Ещё»: порядок как на iPhone (скорость, отметки, дополнительно).
enum MoreItem: String, CaseIterable {
    case slower, faster, night, silence, sleep, marks, markA, markB, cut, bookmark, atEnd, recap, introStart, introEnd, removeIntro, screenshot, frameBack, frameForward, search, pip, lock, onTop, settings

    var action: PlayerAction? { PlayerAction(rawValue: rawValue) }
    var name: String { action.map { KeyMap.binding($0).name } ?? L(self == .marks ? "panel.marks" : self == .atEnd ? "settings.atEnd" : "panel.removeIntro") }
}

extension PlayerModel {
    func resetFeatures() {
        closeOverlay()
        actionNotice = nil
        mapImages = [:]
        bookmarks = []
        pointA = nil
        pointB = nil
        applyLoop()
        savedFile = nil
        query = ""
        cancelAnalysis()
        banners.removeAll()
        sleptTarget = nil
        returnTarget = nil
        recapPosition = nil
        recapImages = [:]
        intro = nil
        introStart = nil
        introSkipper = IntroSkipper()
        skippedSeconds = 0
    }

    func closeOverlay() {
        mapFlag?.set()
        mapFlag = nil
        overlay = nil
    }

    func show(_ new: PlayerOverlay, index: Int = 0) {
        guard tutorial == nil else { return }
        helpShown = false
        soundShown = false
        closeOverlay()
        overlayIndex = index
        overlay = new
    }

    // MARK: «Карта»

    var mapColumns: Int { mapCount == 12 ? 4 : mapCount == 24 ? 6 : 8 }
    var mapTimes: [Double] { FrameMap.times(duration: duration, count: mapCount) }
    var watchedUntil: Double { max(position, url.map { store.state($0.path).position } ?? 0) }

    func openMap() {
        guard ready, duration > 0 else { return }
        show(.map, index: FrameMap.index(of: position, duration: duration, count: mapCount))
        loadMap()
    }

    func setMapCount(_ count: Int) {
        guard overlay == .map, count != mapCount else { return }
        mapFlag?.set()
        mapCount = count
        mapImages = [:]
        overlayIndex = FrameMap.index(of: position, duration: duration, count: count)
        loadMap()
    }

    /// Три отдельных экземпляра mpv берут кадры по очереди: сетка заполняется на глазах.
    private func loadMap() {
        guard let url else { return }
        let flag = Offline.Flag()
        mapFlag = flag
        let count = mapCount, current = generation, lanes = 3
        for lane in 0..<lanes {
            Thread.detachNewThread { [weak self] in
                Offline.frames(url: url, count: count, first: lane, step: lanes, cancel: flag) { index, image, _ in
                    if flag.value { return false }
                    DispatchQueue.main.async {
                        guard let self, !flag.value, self.generation == current else { return }
                        self.mapImages[index] = image
                    }
                    return true
                }
            }
        }
    }

    // MARK: клавиши в открытой панели

    var searchResults: [Int] {
        guard let timeline else { return [] }
        return query.trimmingCharacters(in: .whitespaces).isEmpty ? Array(timeline.cues.indices) : timeline.search(query)
    }

    /// Строки панели «Закладки и отметки»: A, B, вырезать, добавить закладку, затем сами закладки.
    static let markRows = 4

    private var overlayCount: Int {
        switch overlay {
        case .map: return mapTimes.count
        case .marks: return Self.markRows + bookmarks.count
        case .search: return searchResults.count
        case .more: return moreItems.count
        case .sleep: return SleepRows.modes.count
        case .recap: return recapTimes.count
        case nil: return 0
        }
    }

    /// true, если клавиша досталась панели.
    func overlayKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let overlay, modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        if overlay == .map, code == 27 || code == 24 {
            let at = FrameMap.densities.firstIndex(of: mapCount) ?? 1
            setMapCount(FrameMap.densities[min(max(at + (code == 24 ? 1 : -1), 0), FrameMap.densities.count - 1)])
            return true
        }
        let row = overlay == .map ? mapColumns : overlay == .recap ? 3 : 1
        var step = 0
        switch code {
        case 53: overlay == .recap ? closeRecap() : closeOverlay(); return true
        case 126: step = -row
        case 125: step = row
        case 123, 124:
            // В поле поиска боковые стрелки двигают курсор; в списках не мотают под панелью.
            guard overlay == .map || overlay == .recap else { return overlay != .search }
            step = code == 123 ? -1 : 1
        case 36, 76: activate(overlayIndex); return true
        case 49: guard overlay != .search else { return false }; activate(overlayIndex); return true
        case 51, 117:
            guard overlay == .marks else { return false }
            removeBookmark(overlayIndex - Self.markRows)
            return true
        default: return false
        }
        let next = overlayIndex + step
        if next >= 0 && next < overlayCount { overlayIndex = next }
        return true
    }

    func activate(_ index: Int) {
        guard index >= 0, index < overlayCount else { return }
        switch overlay {
        case .map:
            let time = mapTimes[index]
            closeOverlay()
            seek(to: time, exact: true)
        case .marks:
            switch index {
            case 0: setPointA()
            case 1: setPointB()
            case 2: cut()
            case 3: addBookmark()
            default:
                let time = bookmarks[index - Self.markRows]
                closeOverlay()
                seek(to: time, exact: true)
            }
        case .search:
            guard let timeline else { return }
            let time = timeline.start(of: searchResults[index])
            closeOverlay()
            seek(to: time, exact: true)
        case .more:
            let item = moreItems[index]
            // Скорость и кадры жмут по нескольку раз: меню остаётся.
            let stays: Set<MoreItem> = [.slower, .faster, .frameBack, .frameForward, .atEnd]
            if !stays.contains(item) { closeOverlay() }
            if let action = item.action { perform(action) } else if item == .marks { openMarks() } else if item == .atEnd { cycleEndAction() } else { removeIntro() }
        case .sleep:
            closeOverlay()
            setSleep(SleepRows.modes[index])
        case .recap:
            let time = recapTimes[index]
            closeOverlay()
            seek(to: time, exact: true)
            play()
        case nil: break
        }
    }

    var moreItems: [MoreItem] { MoreItem.allCases.filter { $0 != .removeIntro || intro != nil } }

    func openSleep() { if ready { show(.sleep, index: SleepRows.modes.firstIndex(of: sleep.mode) ?? 0) } }

    func closeRecap() {
        guard overlay == .recap else { return }
        closeOverlay()
        play()
    }

    func openMarks() {
        guard ready else { return }
        show(.marks)
    }

    func openMore() {
        if overlay == .more { closeOverlay() } else if ready { show(.more) }
    }

    func openSearch() {
        guard ready else { return }
        if overlay == .search { closeOverlay(); return }
        guard let timeline else { flash(L("flash.noLines"), seconds: 2.5); return }
        query = ""
        show(.search, index: max(0, timeline.lastIndex(startingBefore: position) ?? 0))
    }

    // MARK: закладки и отрезок

    func addBookmark() {
        guard ready, let url else { return }
        userTouched()
        let time = position
        if bookmarks.contains(where: { abs($0 - time) < 1 }) { flash(L("flash.bookmarkExists")); return }
        bookmarks = (bookmarks + [time]).sorted()
        store.update(url.path) { $0.bookmarks = bookmarks }
        store.save()
        flash(L("flash.bookmark", TimeFormat.clock(time)))
    }

    func removeBookmark(_ index: Int) {
        guard let url, bookmarks.indices.contains(index) else { return }
        let time = bookmarks.remove(at: index)
        store.update(url.path) { $0.bookmarks = bookmarks }
        store.save()
        overlayIndex = min(overlayIndex, Self.markRows + bookmarks.count - 1)
        offer(ActionNotice(text: L("notice.bookmarkRemoved", TimeFormat.clock(time)), button: L("notice.undo"),
                           end: now + 6) { [weak self] in self?.restoreBookmark(time, path: url.path) })
    }

    func restoreBookmark(_ time: Double, path: String) {
        actionNotice = nil
        guard url?.path == path, !bookmarks.contains(time) else { return }
        bookmarks = (bookmarks + [time]).sorted()
        store.update(path) { $0.bookmarks = bookmarks }
        store.save()
    }

    private func applyLoop() {
        engine.core?.set("ab-loop-a", pointA.map { String($0) } ?? "no")
        engine.core?.set("ab-loop-b", pointB.map { String($0) } ?? "no")
    }

    /// Повторное нажатие в том же месте убирает обе отметки.
    func setPointA() {
        guard ready else { return }
        userTouched()
        if let a = pointA, abs(a - position) < 0.5 { clearPoints(); return }
        pointA = position
        if let b = pointB, b <= position + 0.5 { pointB = nil }
        applyLoop()
        flash(L("flash.pointA", TimeFormat.clock(position)))
    }

    func setPointB() {
        guard ready else { return }
        userTouched()
        guard let a = pointA, position > a + 0.5 else { flash(L("flash.needA")); return }
        pointB = position
        applyLoop()
        flash(L("flash.pointB", TimeFormat.clock(position)))
        seek(to: a, exact: true)
    }

    func clearPoints() {
        pointA = nil
        pointB = nil
        applyLoop()
        flash(L("flash.pointsOff"))
    }

    func cut() {
        guard ready, !cutting, let url else { return }
        userTouched()
        guard let a = pointA, let b = pointB else { flash(L("flash.needAB"), seconds: 2.5); return }
        cutting = true
        flash(L("flash.cutting"), seconds: 600)
        let folder = moviesFolder
        let stamp = { (t: Double) in TimeFormat.clock(t).replacingOccurrences(of: ":", with: ".") }
        let base = "\(url.deletingPathExtension().lastPathComponent) \(stamp(a))-\(stamp(b))"
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> URL? in
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let output = ClipExport.freeName(in: folder, base: base, ext: ClipExport.fileExtension(for: url))
                    try ClipExport.export(source: url, from: a, to: b, output: output)
                    return output
                } catch {
                    NSLog("cut: %@", String(describing: error))
                    return nil
                }
            }.value
            cutting = false
            flash("", seconds: 0)
            if let result { saved(result) } else { flash(L("flash.cutFailed"), seconds: 3) }
        }
    }

    private func saved(_ file: URL) {
        savedFile = file
        savedEnd = now + 6
    }

    func revealSaved() {
        if let savedFile { NSWorkspace.shared.activateFileViewerSelecting([savedFile]) }
    }

    // MARK: снимок кадра

    func snapshotFrame() {
        guard ready, let url, let core = engine.core else { return }
        userTouched()
        let folder = picturesFolder
        let base = "\(url.deletingPathExtension().lastPathComponent) \(TimeFormat.clock(position).replacingOccurrences(of: ":", with: "."))"
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> URL? in
                guard let image = core.screenshot() else { return nil }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let output = ClipExport.freeName(in: folder, base: base, ext: "png")
                guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(destination, image, nil)
                return CGImageDestinationFinalize(destination) ? output : nil
            }.value
            if let result { saved(result) } else { flash(L("flash.snapshotFailed"), seconds: 3) }
        }
    }

    // MARK: замок

    func lock() {
        guard url != nil else { return }
        closeOverlay()
        soundShown = false
        helpShown = false
        locked = true
        flash(L("flash.locked"), seconds: 2.5)
    }

    /// L держат секунду.
    func unlockKey(down: Bool) {
        if !down { unlockWork?.cancel(); unlockWork = nil; return }
        guard unlockWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.locked = false
                self.unlockWork = nil
                self.showPanel()
                self.flash(L("flash.unlocked"))
            }
        }
        unlockWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
