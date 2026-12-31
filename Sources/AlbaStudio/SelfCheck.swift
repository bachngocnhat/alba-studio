#if DEBUG && os(macOS)
import AppKit
import AlbaCore

@MainActor
enum SelfCheck {
    static func runIfRequested(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["ALBA_CHECK_OUT"], let samples = env["ALBA_CHECK_SAMPLES"], env["ALBA_HOME"] != nil else { return }
        if env["ALBA_CHECK_ONLY"] == "color" {
            Task { await onlyColor(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "export" {
            Task { await onlyExport(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "looks" {
            Task { await onlyLooks(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "face" {
            Task { await onlyFace(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "many" {
            Task { await onlyMany(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "raws" {
            Task { await onlyRaws(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "batch" {
            Task { await onlyBatch(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "keys" {
            Task { await onlyKeys(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "spots" {
            Task { await onlySpots(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "brush" {
            Task { await onlyBrush(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "zoom" {
            Task { await onlyZoom(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "panels" {
            Task { await onlyPanels(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "quit" {
            Task { await onlyQuitting(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        Task { await run(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
    }

    private static func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

    private static func until(_ name: String, _ limit: Double = 10, _ test: () -> Bool) async {
        let start = Date()
        while !test() {
            if Date().timeIntervalSince(start) > limit { return print("FAIL \(name)") }
            await wait(0.05)
        }
        print(String(format: "ok   %@ (%.2fs)", name, Date().timeIntervalSince(start)))
    }

    private static func expect(_ name: String, _ value: Bool) { print(value ? "ok   \(name)" : "FAIL \(name)") }

    private static func shot(_ window: NSWindow?, _ url: URL) {
        guard let v = window?.contentView?.superview ?? window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return print("FAIL shot \(url.lastPathComponent)") }
        window?.displayIfNeeded()
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func save(_ image: CGImage?, _ url: URL) {
        guard let image else { return print("FAIL no pixels \(url.lastPathComponent)") }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func same(_ a: CGImage?, _ b: CGImage?) -> Bool {
        guard let a = a?.dataProvider?.data, let b = b?.dataProvider?.data else { return false }
        return (a as Data) == (b as Data)
    }

    private static func drag(_ m: AppModel, _ name: String) async {
        await wait(0.6)
        var gaps: [Double] = [], i = 0
        var previous = DispatchTime.now().uptimeNanoseconds
        let begin = Date(), first = m.frameCount, seen = m.engine.displayedCount
        while Date().timeIntervalSince(begin) < 3 {
            let t = DispatchTime.now().uptimeNanoseconds
            gaps.append(Double(t - previous) / 1e6)
            previous = t
            i += 1
            m.edit("drag") { $0.manual.contrast = Double(i % 100) }
            await wait(0.012)
        }
        let onScreen = Double(m.engine.displayedCount - seen) / 3
        gaps.sort()
        print(String(format: "DRAG %@: images %.1f/s, on screen %.1f/s, ticks %.1f/s, main loop gap median %.1f p95 %.1f max %.1f ms", name, Double(m.frameCount - first) / 3, onScreen, Double(i) / 3, gaps[gaps.count / 2], gaps[gaps.count * 95 / 100], gaps.last!))
        await wait(0.5)
    }

    private static func sliders(_ v: NSView) -> [NSSlider] {
        (v as? NSSlider).map { [$0] } ?? v.subviews.flatMap(sliders)
    }

    private static func mouse(_ m: AppModel, _ window: NSWindow, _ name: String) async {
        await wait(0.8)
        guard let s = sliders(window.contentView!).first else { return print("FAIL no slider") }
        window.level = .floating
        window.orderFrontRegardless()
        _ = m.engine.takeTimes()
        let middle = (s.minValue + s.maxValue) / 2, reach = (s.maxValue - s.minValue) * 0.3
        var marks: [(Double, Double)] = [], slow: [Double] = []
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                MainActor.assumeIsolated {
                    func spin(_ end: Double) { while CACurrentMediaTime() < end { RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: end - CACurrentMediaTime())) } }
                    for _ in 0..<3 {
                        let a = CACurrentMediaTime()
                        var next = a
                        while CACurrentMediaTime() - a < 1.2 {
                            let t = CACurrentMediaTime()
                            s.doubleValue = middle + sin((t - a) / 1.2 * 2 * .pi) * reach
                            s.sendAction(s.action, to: s.target)
                            next = max(next + 0.008, CACurrentMediaTime())
                            spin(next)
                            slow.append((CACurrentMediaTime() - t) * 1000)
                        }
                        marks.append((a, CACurrentMediaTime()))
                        spin(CACurrentMediaTime() + 0.35)
                    }
                }
                finished.resume()
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        await wait(0.6)
        let t = m.engine.takeTimes().sorted { $0.shown < $1.shown }
        slow.sort()
        print(String(format: "MOUSE %@: main loop median %.1f p95 %.1f max %.1f ms, visible %d", name, slow[slow.count / 2], slow[slow.count * 95 / 100], slow.last!, window.occlusionState.contains(.visible) ? 1 : 0))
        for (part, (a, b)) in marks.enumerated() {
            let f = t.filter { $0.shown >= a && $0.shown <= b + 0.03 }
            let gaps = zip(f.dropFirst(), f).map { ($0.shown - $1.shown) * 1000 }.sorted(), lag = f.map { ($0.shown - $0.born) * 1000 }.sorted()
            guard gaps.count > 3 else { print("  part \(part): too few frames \(f.count)"); continue }
            print(String(format: "  part %d: %.0f fps, first %.0f ms, gap median %.1f p95 %.1f max %.1f, lag median %.1f p95 %.1f max %.1f", part, Double(f.count) / (b - a), (f[0].shown - a) * 1000, gaps[gaps.count / 2], gaps[gaps.count * 95 / 100], gaps.last!, lag[lag.count / 2], lag[lag.count * 95 / 100], lag.last!))
        }
    }

    private static func quitting(_ m: AppModel, _ window: NSWindow?, _ out: URL) async {
        expect("no question without changes", m.quitQuestion() == nil)
        if let id = m.session.photos.first?.id, let window {
            m.select(id)
            m.edit("quit") { $0.manual.contrast += 7 }
            expect("question after an edit", m.quitQuestion()?.urgent == false)
            m.undo()
            expect("no question after undo", m.quitQuestion() == nil)
            m.redo()
            for (name, close) in [("quit", { NSApp.terminate(nil) }), ("close button", { window.performClose(nil) })] as [(String, () -> Void)] {
                var asked = false
                let answer = Timer(timeInterval: 0.6, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        asked = NSApp.modalWindow != nil
                        shot(NSApp.modalWindow, out.appendingPathComponent("23-\(name).png"))
                        NSApp.stopModal(withCode: .alertSecondButtonReturn)
                    }
                }
                RunLoop.main.add(answer, forMode: .common)
                close()
                expect("\(name) asks, cancel keeps the window", asked && window.isVisible)
                answer.invalidate()
            }
            m.undo()
        }
    }

    private static func onlyColor(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return print("FAIL no window") }
        let files = (try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        m.importFiles(files.filter(ImageLoader.isImage))
        await until("photos added") { !m.session.photos.isEmpty && m.session.photos.allSatisfy { $0.analysis != nil } }
        m.select(m.session.photos[0].id)
        m.tool = .light
        m.grid = false
        m.edit("plain") { $0.autoEnabled = false }
        await wait(1)
        func click(_ x: CGFloat, _ y: CGFloat) {
            let r = m.canvas.imageRect, k = window.backingScaleFactor
            let p = m.canvas.convert(CGPoint(x: (r.minX + r.width * x) / k, y: (r.minY + r.height * y) / k), to: nil)
            m.canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func spread(_ i: CGImage?, _ x: CGFloat, _ y: CGFloat) -> Int {
            guard let i else { return 999 }
            let r = m.canvas.imageRect
            let c = NSBitmapImageRep(cgImage: i).colorAt(x: Int(r.minX + r.width * x), y: i.height - Int(r.minY + r.height * y))?.usingColorSpace(.sRGB)
            guard let c else { return 999 }
            let v = [c.redComponent, c.greenComponent, c.blueComponent]
            return Int(((v.max()! - v.min()!) * 255).rounded())
        }
        func pixels() async -> CGImage? {
            await wait(0.4)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        func pair() -> (Double, Double) { (m.settings.manual.temperature, m.settings.manual.tint) }
        print("     before spread \(spread(await pixels(), 0.2, 0.5))")
        save(await pixels(), out.appendingPathComponent("1-before.png"))
        m.startPicking()
        await wait(0.3)
        expect("picking is on", m.picking && m.canvas.picking)
        shot(window, out.appendingPathComponent("2-picking.png"))
        click(0.2, 1.02)
        await wait(0.3)
        expect("click outside keeps picking", m.picking && pair() == (0, 0))
        click(0.8, 0.9)
        await wait(0.3)
        expect("burnt spot is refused", m.picking && pair() == (0, 0) && m.toast != nil)
        click(0.2, 0.5)
        await until("eyedropper sets the balance", 3) { !m.picking && pair() != (0, 0) }
        await wait(0.6)
        print("     picked \(pair()) spread \(spread(await pixels(), 0.2, 0.5))")
        expect("clicked spot is neutral", spread(await pixels(), 0.2, 0.5) <= 4)
        save(await pixels(), out.appendingPathComponent("3-picked.png"))
        shot(window, out.appendingPathComponent("4-panel.png"))
        m.undo()
        expect("one undo restores it", pair() == (0, 0))
        m.edit("own") { $0.manual.temperature = 12; $0.manual.tint = -5 }
        m.autoBalance()
        await until("auto turns on", 3) { m.settings.balance?.automatic == true && pair() != (12, -5) }
        await wait(0.5)
        shot(window, out.appendingPathComponent("8-auto-on.png"))
        m.autoBalance()
        expect("auto again restores my own values", pair() == (12, -5) && m.settings.balance == nil)
        m.autoBalance()
        await until("auto on again", 3) { m.settings.balance?.automatic == true }
        m.startPicking()
        expect("eyedropper drops auto first", m.picking && pair() == (12, -5) && m.settings.balance == nil)
        await wait(0.5)
        shot(window, out.appendingPathComponent("9-picking.png"))
        m.startPicking()
        expect("eyedropper again cancels", !m.picking && pair() == (12, -5))
        m.startPicking()
        click(0.2, 0.5)
        await until("picked", 3) { m.settings.balance?.automatic == false }
        await wait(0.5)
        shot(window, out.appendingPathComponent("10-picked.png"))
        m.autoBalance()
        await until("switch from eyedropper to auto", 3) { m.settings.balance?.automatic == true }
        m.removeBalance()
        expect("restore returns to my own values", pair() == (12, -5) && m.settings.balance == nil)
        m.edit("zero") { $0.manual.temperature = 0; $0.manual.tint = 0 }
        m.edit("frame") { $0.frame.kind = .polaroid; $0.crop = CropSettings(ratioWidth: 1, ratioHeight: 1) }
        await wait(0.6)
        m.startPicking()
        click(0.2, 0.55)
        await until("works with crop and frame", 3) { pair() != (0, 0) }
        await wait(0.6)
        expect("clicked spot is neutral in the frame", spread(await pixels(), 0.2, 0.55) <= 4)
        m.undo()
        m.undo()
        m.startPicking()
        m.tool = .effects
        expect("changing tool stops picking", !m.picking)
        m.tool = .light
        m.autoBalance()
        await until("auto balance", 3) { pair() != (0, 0) }
        await wait(0.6)
        print("     auto \(pair()) spread \(spread(await pixels(), 0.2, 0.5))")
        expect("auto makes the gray card neutral", spread(await pixels(), 0.2, 0.5) <= 14)
        let plain = await pixels()
        m.edit("band") { $0.manual.bandSaturation[5] = -100 }
        await wait(0.6)
        expect("one color can be muted", spread(await pixels(), 0.62, 0.5) < spread(plain, 0.62, 0.5) / 2)
        expect("other colors stay", abs(spread(await pixels(), 0.45, 0.5) - spread(plain, 0.45, 0.5)) <= 1)
        save(await pixels(), out.appendingPathComponent("5-muted-blue.png"))
        for theme in [Theme.dark, .light] {
            m.theme = theme
            await wait(0.6)
            shot(window, out.appendingPathComponent("6-\(theme.rawValue).png"))
            func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
            for v in scrolls(window.contentView!) {
                guard let d = v.documentView, d.frame.height > v.contentSize.height + 40 else { continue }
                d.scroll(NSPoint(x: 0, y: d.isFlipped ? d.frame.height : 0))
            }
            await wait(0.4)
            shot(window, out.appendingPathComponent("7-\(theme.rawValue).png"))
        }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyExport(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }, fm = FileManager.default
        let kept = m.exportFolder
        defer { m.exportFolder = kept }
        m.exportFolder = nil
        let files = (try? fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        m.importFiles(Array(files.filter(ImageLoader.isImage).prefix(1)))
        await until("photo added") { !m.session.photos.isEmpty && m.session.photos.allSatisfy { $0.analysis != nil } }
        func count(_ u: URL) -> Int { (try? fm.contentsOfDirectory(atPath: u.path))?.count ?? 0 }
        func sheet(_ name: String) async {
            m.showExport = true
            await wait(0.7)
            shot(window?.attachedSheet, out.appendingPathComponent(name + ".png"))
            m.showExport = false
            await wait(0.5)
        }
        expect("default is the session folder", m.exportTarget == m.session.exports)
        await sheet("1-default")
        m.runExport(m.targets, to: m.exportTarget)
        await until("default export") { !m.export.running && count(m.session.exports) == 1 }
        let other = m.library.deletingLastPathComponent().appendingPathComponent("Client Photos")
        try? fm.createDirectory(at: other, withIntermediateDirectories: true)
        m.setExportFolder(other)
        m.runExport(m.targets, to: m.exportTarget)
        await until("chosen folder export") { !m.export.running && count(other) == 1 }
        expect("chosen folder is remembered", AppModel().exportFolder?.path == other.path)
        m.newSession("Another")
        expect("new session keeps the chosen folder", m.exportTarget == other)
        m.importFiles(Array(files.filter(ImageLoader.isImage).prefix(1)))
        await until("photo in new session") { !m.session.photos.isEmpty && m.session.photos.allSatisfy { $0.analysis != nil } }
        await sheet("2-chosen")
        let away = other.deletingLastPathComponent().appendingPathComponent("Unplugged")
        try? fm.moveItem(at: other, to: away)
        m.runExport(m.targets, to: m.exportTarget)
        expect("missing folder is reported", !m.export.running && m.export.problems.count == 1)
        expect("missing folder is not created", !fm.fileExists(atPath: other.path) && count(m.session.exports) == 0)
        await sheet("3-missing")
        try? fm.moveItem(at: away, to: other)
        m.runExport(m.targets, to: m.exportTarget)
        await until("works after reconnecting") { !m.export.running && count(other) == 2 && m.export.problems.isEmpty }
        m.setExportFolder(m.session.exports)
        expect("choosing the default clears it", m.exportFolder == nil && AppModel().exportFolder == nil)
        m.exportFolder = kept
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyLooks(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 20) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        guard let face = m.session.photos.first(where: { $0.analysis?.faces?.isEmpty == false }), let plain = m.session.photos.first(where: { $0.analysis?.faces?.isEmpty == true }) else { return print("FAIL need one portrait and one plain photo") }
        func show(_ id: UUID) { m.grid = false; m.focus = id; m.selection = [id]; m.refresh() }
        func snap(_ name: String) async { await wait(0.6); shot(window, out.appendingPathComponent(name + ".png")) }
        let all = m.presets.count + 1
        show(face.id)
        expect("no previews outside the preset panel", m.previews.images.isEmpty)
        m.tool = .preset
        await until("previews for a portrait") { m.previews.images.count == all }
        let first = m.previews.images[PresetPreviews.none]
        await snap("1-presets-portrait")
        m.choosePreset(m.presets[0].id)
        await wait(0.6)
        expect("choosing a preset keeps the previews", m.previews.images[PresetPreviews.none] === first)
        m.choosePreset(nil)
        m.edit("darker") { $0.manual.exposure = -1.5 }
        await until("previews follow edits") { m.previews.images[PresetPreviews.none] !== first }
        await wait(1)
        m.edit("darker") { $0.manual.exposure = 0 }
        show(plain.id)
        await until("previews for the next photo") { m.previews.images.count == all }
        await snap("2-presets-plain")
        m.tool = .effects
        await snap("3-effects-no-face")
        show(face.id)
        func pixels() async -> CGImage? {
            await wait(0.4)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        func bytes(_ i: CGImage?) -> [UInt8] { (i?.dataProvider?.data as Data?).map([UInt8].init) ?? [] }
        let before = bytes(await pixels())
        print("     pixels \(before.count) window visible \(window?.occlusionState.contains(.visible) == true) frame \(m.hasFrame)")
        expect("picture was captured", !before.isEmpty)
        var last = 0.0
        for level in [30.0, 60, 90] {
            m.edit("skin level \(level)") { $0.skin = level }
            let now = bytes(await pixels())
            let change = zip(before, now).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) }
            let touched = Double(zip(before, now).filter { $0 != $1 }.count) / Double(max(before.count, 1))
            print(String(format: "     level %.0f change %.0f touched %.3f", level, change, touched))
            expect("level \(Int(level)) is stronger and stays on the face", change > last * 1.15 && touched > 0.005 && touched < 0.4)
            last = change
        }
        for theme in [Theme.dark, .light] { m.theme = theme; await snap("4-effects-\(theme.rawValue)") }
        m.chooseSkin(90)
        expect("choosing the same level again turns it off", m.settings.skin == 0)
        expect("off restores the photo", bytes(await pixels()) == before)
        m.save()
        if var old = try? Session.load(m.session.folderURL), let i = old.photos.firstIndex(where: { $0.id == face.id }) {
            old.photos[i].analysis?.faces = nil
            old.photos[i].analysis?.auto.exposure = 0.77
            try? old.save()
            m.openSession(old.folderURL)
            await until("older sessions find faces later") { m.session.photos.first { $0.id == face.id }?.analysis?.faces?.isEmpty == false }
            expect("older sessions keep their Auto values", m.session.photos.first { $0.id == face.id }?.analysis?.auto.exposure == 0.77)
        } else { print("FAIL could not reload") }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyFace(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage)
        m.importFiles(files)
        await until("photos added", 20) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        guard let face = m.session.photos.first(where: { $0.analysis?.faces?.isEmpty == false }), let plain = m.session.photos.first(where: { $0.analysis?.faces?.isEmpty == true }), let parts = face.analysis?.faces?.first?.parts else { return print("FAIL need one portrait and one plain photo") }
        func pixels() async -> CGImage? {
            await wait(0.3)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        func show(_ id: UUID) async { m.grid = false; m.focus = id; m.selection = [id]; m.refresh(); await wait(0.8) }
        func moved(_ a: CGImage?, _ b: CGImage?) -> (share: Double, box: CGRect) {
            guard let a, let b, let x = a.dataProvider?.data as Data?, let y = b.dataProvider?.data as Data?, x.count == y.count else { return (1, .infinite) }
            var n = 0, box = CGRect.null
            for j in 0..<a.height { for i in 0..<a.width {
                let k = j * a.bytesPerRow + i * a.bitsPerPixel / 8
                if (0..<3).contains(where: { abs(Int(x[k + $0]) - Int(y[k + $0])) > 2 }) { n += 1; box = box.union(CGRect(x: Double(i) / Double(a.width), y: Double(j) / Double(a.height), width: 0, height: 0)) }
            } }
            return (Double(n) / Double(a.width * a.height), box)
        }
        expect("eyes and mouth are found", parts.eyes.count == 2 && parts.lips.count > 4 && parts.mouth.count > 2)
        m.tool = .effects
        await show(face.id)
        let clean = await pixels(), start = m.settings
        m.holdOriginal = true
        let original = await pixels()
        m.holdOriginal = false
        for (name, path) in [("eyes", \EditSettings.eyes), ("teeth", \EditSettings.teeth)] as [(String, WritableKeyPath<EditSettings, Double>)] {
            m.chooseLevel(path, 90)
            let d = moved(clean, await pixels())
            print("     \(name) share \(d.share) box \(d.box)")
            expect("\(name) change only a tiny area", d.share > 0 && d.share < 0.01)
            m.holdOriginal = true
            expect("\(name): original view is untouched", same(original, await pixels()))
            m.holdOriginal = false
            m.chooseLevel(path, 90)
            expect("\(name): same level again turns it off", m.settings == start)
            expect("\(name): photo is exactly as before", same(clean, await pixels()))
        }
        m.chooseSkin(60)
        let smooth = await pixels()
        m.chooseLevel(\.eyes, 60)
        m.chooseLevel(\.teeth, 60)
        let all = moved(smooth, await pixels())
        print("     all three share \(all.share)")
        expect("smoothing, eyes and teeth work together", all.share > 0 && all.share < 0.01)
        await wait(0.6)
        shot(window, out.appendingPathComponent("1-face.png"))
        let begin = Date()
        for i in 0..<20 { m.edit("speed") { $0.manual.exposure = Double(i) * 0.01 }; m.engine.sync() }
        print(String(format: "     redraw %.1f ms", Date().timeIntervalSince(begin) * 50))
        m.edit("speed") { $0.manual.exposure = 0 }
        await show(plain.id)
        let land = await pixels()
        m.chooseLevel(\.eyes, 90)
        m.chooseLevel(\.teeth, 90)
        expect("photo without a face does not change", same(land, await pixels()))
        var old = m.session
        for i in old.photos.indices { for j in (old.photos[i].analysis?.faces ?? []).indices { old.photos[i].analysis?.faces?[j].parts = nil } }
        let auto = old.photos.first { $0.id == face.id }?.analysis?.auto
        let place = URL(fileURLWithPath: old.folder)
        m.newSession("Other")
        do {
            try JSONEncoder().encode(old).write(to: place.appendingPathComponent("session.json"))
            m.openSession(place)
            await until("older sessions find eyes and mouth later") { m.session.photos.first { $0.id == face.id }?.analysis?.faces?.first?.parts?.teeth != nil }
            expect("older sessions keep their auto values", m.session.photos.first { $0.id == face.id }?.analysis?.auto == auto)
        } catch { print("FAIL old session \(error)") }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyKeys(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return print("FAIL no window") }
        func press(_ code: UInt16, _ c: String, _ flags: NSEvent.ModifierFlags = [], again: Bool = false, into w: NSWindow? = nil) async {
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (w ?? window).windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: again, keyCode: code)!, atStart: false)
            await wait(0.2)
        }
        window.makeFirstResponder(nil)
        await press(1, "s")
        expect("S without a photo only opens the panel", m.tool == .effects && !m.spotting)
        await press(13, "w")
        expect("W without a photo only opens the panel", m.tool == .light && !m.picking)
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 20) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        m.grid = false
        m.focus = m.session.photos.first?.id
        m.selection = Set([m.focus].compactMap { $0 })
        m.refresh()
        await until("photo shown") { m.hasFrame }
        await press(0, "a", .command)
        expect("command A selects every photo", m.selection.count == files.count && files.count > 1)
        m.selection = Set([m.focus].compactMap { $0 })
        let keys: [(UInt16, Tool)] = [(18, .camera), (19, .light), (20, .preset), (21, .effects), (23, .crop), (22, .frame), (26, .info)]
        for (code, t) in keys.reversed() {
            await press(code, t.key)
            expect("\(t.key) opens \(t.rawValue)", m.tool == t)
        }
        await press(1, "s")
        expect("S turns spot removal on", m.tool == .effects && m.spotting)
        let size = m.spotSize, brush = m.canvas.brush
        await press(30, "]")
        expect("] makes the circle larger", m.spotSize > size && m.canvas.brush > brush)
        await press(33, "[")
        await press(33, "\u{1B0}")
        expect("[ makes it smaller, also on a Vietnamese keyboard", m.spotSize < size && m.canvas.brush < brush)
        for _ in 0..<14 { await press(33, "[", again: true) }
        expect("holding [ stops at the smallest", m.spotSize == 0)
        m.spotSize = size
        await press(1, "s", again: true)
        await press(11, "b")
        expect("B opens the brush and closes spot removal", m.brushing && !m.spotting && m.tool == .light)
        let width = m.brush.size
        await press(30, "]")
        expect("brackets change the brush", m.brush.size == width + 5 && m.canvas.paintRadius > 0)
        await press(53, "\u{1B}")
        expect("Esc stops the brush", !m.brushing && m.canvas.paintRadius == 0)
        await press(1, "s")
        expect("holding S does not flicker", m.spotting)
        await wait(0.3)
        shot(window, out.appendingPathComponent("1-spots.png"))
        await press(1, "s")
        expect("S again turns it off", !m.spotting && m.tool == .effects)
        await press(30, "]")
        expect("brackets do nothing while the tool is off", m.spotSize == size)
        await press(1, "s")
        await press(13, "w")
        expect("W switches to the eyedropper", m.picking && !m.spotting && m.tool == .light)
        await press(13, "w")
        expect("W again turns it off", !m.picking)
        let before = m.settings
        await press(13, "W", .shift)
        await wait(1)
        print("     auto balance \(m.settings.balance != nil)")
        if m.settings.balance != nil {
            await press(13, "W", .shift)
            expect("shift W again restores the photo", m.settings == before)
        }
        let edits = m.settings
        await press(20, "3", .command)
        await press(1, "s", .control)
        await press(18, "!", .shift)
        expect("other modifiers do nothing", m.tool == .light && !m.spotting && m.settings == edits)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        for (code, c) in [(20, "3"), (1, "s"), (13, "w")] as [(UInt16, String)] { await press(code, c) }
        await press(0, "a", .command)
        expect("command A in a text box leaves photos alone", m.selection.count == 1)
        expect("typing in a text box stays typing", m.tool == .light && !m.spotting && !m.picking && field.currentEditor()?.string == "3sw")
        window.makeFirstResponder(nil)
        field.removeFromSuperview()
        m.showExport = true
        await wait(0.8)
        await press(20, "3")
        if let sheet = window.attachedSheet { await press(20, "3", into: sheet) } else { print("FAIL no export sheet") }
        expect("keys are ignored while exporting", m.tool == .light)
        m.showExport = false
        await wait(0.6)
        await press(20, "3")
        expect("keys work again afterwards", m.tool == .preset)
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    /// Zooms with real wheel events and looks at what reached the screen and when.
    private static func onlyZoom(_ m: AppModel, _ out: URL, _ samples: URL) async {
        setvbuf(stdout, nil, _IONBF, 0)
        await wait(0.6)
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return print("FAIL no window") }
        window.level = .floating
        window.orderFrontRegardless()
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 30) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        m.grid = false
        func roll(_ delta: Double, precise: Bool = false, _ flags: CGEventFlags = .maskCommand, x: Double = 0.4, y: Double = 0.6) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1, wheel1: Int32(delta.rounded()), wheel2: 0, wheel3: 0) else { return }
            if !precise { e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta) }
            let c = m.canvas, p = c.convert(NSPoint(x: c.bounds.width * x, y: c.bounds.height * y), to: nil)
            e.location = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
            e.flags = flags
            NSEvent(cgEvent: e).map(c.scrollWheel)
        }
        func pixels() async -> CGImage? {
            await wait(0.4)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        /// Each entry is a pause in seconds, then a wheel step.
        func run(_ name: String, precise: Bool = false, _ steps: [(Double, Double)]) async {
            _ = m.engine.takeWidths()
            // The user holds the key a moment before the wheel turns.
            NSApp.postEvent(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!, atStart: false)
            await wait(0.12)
            let before = m.canvas.imageRect.width, start = CACurrentMediaTime()
            var next = start, times: [Double] = []
            for (pause, delta) in steps {
                next += pause
                while CACurrentMediaTime() < next { await wait(max(next - CACurrentMediaTime(), 0.0005)) }
                times.append(CACurrentMediaTime())
                roll(delta, precise: precise)
            }
            let last = CACurrentMediaTime()
            await wait(0.6)
            let f = m.engine.takeWidths().sorted { $0.shown < $1.shown }
            guard let first = f.first(where: { abs($0.width / before - 1) > 0.004 }) else { return print("  \(name): nothing moved") }
            var old = before, moving: [Double] = [], jumps: [Double] = []
            for x in f {
                if abs(x.width - old) > 0.02 { moving.append(x.shown); jumps.append(abs(log(x.width / old)) * 100) }
                old = x.width
            }
            let gaps = zip(moving.dropFirst(), moving).map { ($0 - $1) * 1000 }.sorted()
            let answers = times.compactMap { s in moving.first { $0 > s }.map { ($0 - s) * 1000 } }.sorted()
            print(String(format: "  %@: first %.0f ms, answer median %.0f worst %.0f ms, %d moving frames, gap median %.0f p95 %.0f max %.0f ms, biggest jump %.1f%%, rest %.0f ms after the last step, %.2fx", name, (first.shown - start) * 1000, answers[answers.count / 2], answers.last!, moving.count,
                         gaps.isEmpty ? 0 : gaps[gaps.count / 2], gaps.isEmpty ? 0 : gaps[gaps.count * 95 / 100], gaps.last ?? 0, jumps.max() ?? 0, ((moving.last ?? last) - last) * 1000, m.canvas.imageRect.width / before))
        }
        func key(_ type: NSEvent.EventType, _ code: UInt16, _ c: String, _ again: Bool = false) async {
            NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: again, keyCode: code)!, atStart: false)
            await wait(0.08)
        }
        func drag(_ dx: CGFloat, _ dy: CGFloat) {
            func event(_ t: CGEventType) -> NSEvent? {
                let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: .zero, mouseButton: .left)
                e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
                e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
                return e.flatMap(NSEvent.init(cgEvent:))
            }
            event(.leftMouseDown).map(m.canvas.mouseDown)
            event(.leftMouseDragged).map(m.canvas.mouseDragged)
            event(.leftMouseUp).map(m.canvas.mouseUp)
        }
        func swipe(_ dx: Int32, _ dy: Int32) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
            NSEvent(cgEvent: e).map(m.canvas.scrollWheel)
        }
        if let photo = m.session.photos.first {
            m.select(photo.id)
            await wait(1.2)
            let c = m.canvas, view = c.viewPixels, home = c.imageRect
            swipe(40, 25)
            await wait(0.4)
            expect("a photo that fits moves in both directions", c.imageRect.minX > home.minX + 20 && abs(c.imageRect.minY - home.minY) > 20 && abs(c.imageRect.width - home.width) < 2 && m.actualSize)
            m.actualSize = false
            await wait(0.4)
            expect("fit brings it back", c.imageRect == home && !m.actualSize)
            func corner(_ x: CGFloat, _ y: CGFloat, _ spot: CGPoint) -> CGFloat {
                let r = c.imageRect
                return hypot(r.minX + r.width * x - spot.x, r.minY + r.height * y - spot.y)
            }
            for (x, y) in [(0.0, 0.0), (1, 1), (0, 1), (1, 0)] {
                let spot = CGPoint(x: home.minX + home.width * x, y: home.minY + home.height * y)
                for _ in 0..<8 { c.onZoom?(1.2, spot, false); await wait(0.05) }
                await wait(0.6)
                expect("zoom holds corner \(Int(x)) \(Int(y)) under the pointer, off by \(String(format: "%.1f", corner(x, y, spot))) px", corner(x, y, spot) < 2)
                m.actualSize = false
                await wait(0.3)
            }
            for _ in 0..<5 { m.canvas.onZoom?(1.2, CGPoint(x: view.width / 2, y: view.height / 2), false) }
            await wait(0.5)
            for _ in 0..<40 { swipe(300, 300); await wait(0.01) }
            await wait(0.5)
            let far = c.imageRect
            expect("the photo can leave the edge, its corner stops in the middle", abs(far.minX - view.width / 2) < 2 && abs(far.maxY - view.height / 2) < 2)
            save(await pixels(), out.appendingPathComponent("1-corner.png"))
            shot(window, out.appendingPathComponent("1-corner-ui.png"))
            for _ in 0..<12 { m.canvas.onZoom?(0.8, CGPoint(x: 100, y: 100), false); await wait(0.03) }
            await wait(0.6)
            expect("zooming out in one go stops at fit, in the middle", !m.actualSize && c.imageRect == home)
            for _ in 0..<12 { m.canvas.onZoom?(0.8, CGPoint(x: view.width / 2, y: view.height / 2), false); await wait(0.03) }
            await wait(0.6)
            expect("a second go makes it smaller, down to a quarter", abs(c.imageRect.width / home.width - 0.25) < 0.01)
            save(await pixels(), out.appendingPathComponent("2-small.png"))
            m.actualSize = false
            await wait(0.3)
            m.zoomStep(-1)
            await wait(0.6)
            expect("keys zoom out below fit", c.imageRect.width < home.width * 0.99)
            m.zoomStep(1)
            await wait(0.6)
            expect("and back to fit", !m.actualSize && c.imageRect == home)

            m.tool = .light
            m.toggleBrushing()
            await wait(0.4)
            // The pointer has to be over the photo for Space to count.
            let old = NSEvent.mouseLocation, top = NSScreen.screens.first?.frame.height ?? 0
            let middle = window.convertPoint(toScreen: c.convert(NSPoint(x: c.bounds.midX, y: c.bounds.midY), to: nil))
            CGWarpMouseCursorPosition(CGPoint(x: middle.x, y: top - middle.y))
            await wait(0.2)
            await key(.keyDown, 49, " ")
            await key(.keyDown, 49, " ", true)
            expect("Space turns on the hand", c.hand)
            drag(60, 40)
            await wait(0.4)
            expect("Space and drag moves the photo while brushing", m.brushing && m.settings.areas.isEmpty && abs(c.imageRect.minX - home.minX - 60 * window.backingScaleFactor) < 2 && abs(c.imageRect.minY - home.minY + 40 * window.backingScaleFactor) < 2)
            await key(.keyUp, 49, " ")
            expect("releasing Space gives the brush back", !c.hand && c.paintRadius > 0)
            CGWarpMouseCursorPosition(CGPoint(x: old.x, y: top - old.y))
            m.stopBrushing()
            m.actualSize = false
            await wait(0.4)

            m.canvas.onZoom?(1.5, CGPoint(x: view.width * 0.3, y: view.height * 0.7), false)
            await wait(0.12)
            m.edit("mid") { $0.manual.contrast = 12 }
            await wait(0.6)
            let placed = c.imageRect
            m.refresh()
            await wait(0.4)
            expect("an edit during a zoom ends in the right place", c.imageRect == placed && abs(placed.width / home.width - 1.5) < 0.01)
            for mode in [CompareMode.split, .side] {
                m.compare = mode
                await wait(0.4)
                for _ in 0..<4 { m.canvas.onZoom?(1.2, CGPoint(x: 300, y: 300), false); await wait(0.05) }
                await wait(0.6)
                save(await pixels(), out.appendingPathComponent("3-\(mode.rawValue).png"))
                m.actualSize = false
            }
            m.compare = .off
            m.undo()
            await wait(0.4)
            m.zoomStep(1)
            await wait(0.08)
            m.engine.capturing = true
            m.engine.sync()
            await wait(0.03)
            m.engine.capturing = false
            save(m.engine.captured[.main], out.appendingPathComponent("4-moving.png"))
            await wait(0.6)
            save(await pixels(), out.appendingPathComponent("4-rest.png"))
            m.actualSize = false
        }
        for photo in m.session.photos {
            m.select(photo.id)
            m.choosePreset("builtin.concept.rain")
            await wait(1.2)
            print(photo.name, window.occlusionState.contains(.visible) ? "visible" : "covered: speeds mean nothing")
            let notch = 0.06
            await run("one slow notch", [(0, 0.1)])
            m.actualSize = false; await wait(0.6)
            await run("wheel in", (0..<14).map { ($0 == 0 ? 0 : notch, [0.1, 0.4, 1, 1.4][min($0, 3)]) })
            await run("wheel out", (0..<14).map { ($0 == 0 ? 0 : notch, -[0.1, 0.4, 1, 1.4][min($0, 3)]) })
            m.actualSize = false; await wait(0.6)
            await run("notch by notch", (0..<8).map { ($0 == 0 ? 0 : 0.24, 1) })
            await run("with pauses", (0..<6).map { ($0 == 0 ? 0 : 0.5, $0 < 3 ? -1 : 1) })
            m.actualSize = false; await wait(0.6)
            await run("trackpad in", precise: true, (0..<60).map { _ in (0.0083, 4) })
            await run("trackpad out", precise: true, (0..<60).map { _ in (0.0083, -4) })
            m.actualSize = false; await wait(0.6)
        }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlySpots(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 20) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        guard let face = m.session.photos.first(where: { $0.analysis?.faces?.isEmpty == false }), let other = m.session.photos.first(where: { $0.id != face.id }), let f = face.analysis?.faces?.first else { return print("FAIL need two photos, one with a face") }
        m.grid = false
        m.tool = .effects
        m.focus = face.id
        m.selection = [face.id, other.id]
        m.refresh()
        await until("photo shown") { m.hasFrame }
        func pixels() async -> CGImage? {
            await wait(0.25)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        func bytes(_ i: CGImage?) -> [UInt8] { (i?.dataProvider?.data as Data?).map([UInt8].init) ?? [] }
        func changed(_ a: [UInt8], _ b: [UInt8]) -> Double { Double(zip(a, b).filter { $0 != $1 }.count) / Double(max(a.count, 1)) }
        guard let content = window?.contentView else { return print("FAIL no window") }
        func press(_ x: Double, _ y: Double, move: CGFloat = 0) {
            let c = m.canvas, r = c.imageRect, k = window?.backingScaleFactor ?? 1
            let p = c.convert(NSPoint(x: (r.minX + r.width * x) / k, y: (r.minY + r.height * y) / k), to: nil)
            func event(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            c.mouseDown(with: event(.leftMouseDown, p))
            c.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x + move, y: p.y)))
        }
        _ = content
        let clean = bytes(await pixels())
        expect("picture was captured", !clean.isEmpty)
        press(0.5, 0.5)
        expect("clicks do nothing while the tool is off", m.settings.spots.isEmpty)
        m.toggleSpotting()
        m.selection = [face.id, other.id]
        let x = f.center.x - 0.03, y = f.center.y - 0.03
        press(x, y)
        await until("click removes a spot", 3) { m.settings.spots.count == 1 }
        let one = bytes(await pixels()), share = changed(clean, one)
        print(String(format: "     changed %.4f", share))
        expect("only a small area changes", share > 0 && share < 0.02)
        expect("other selected photos are untouched", m.session.photos.first { $0.id == other.id }?.settings.spots.isEmpty == true)
        expect("circle is on the clicked place", m.canvas.marks.count == 1 && hypot(m.canvas.marks[0].center.x - x, m.canvas.marks[0].center.y - y) < 0.002)
        await wait(0.3)
        shot(window, out.appendingPathComponent("1-on.png"))
        press(x, y)
        expect("clicking the circle again removes it", m.settings.spots.isEmpty)
        expect("photo is exactly as before", bytes(await pixels()) == clean)
        func roll(_ lines: Int32, _ flags: CGEventFlags) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
            e.flags = flags
            NSEvent(cgEvent: e).map { m.canvas.scrollWheel(with: $0) }
        }
        let size = m.spotSize
        roll(3, .maskCommand)
        await wait(0.2)
        expect("command and scroll zooms and leaves the circle size alone", m.actualSize && m.spotSize == size && m.spotting)
        m.actualSize = false
        await wait(0.3)
        m.spotSize = 50
        press(x, y, move: 30)
        await wait(0.3)
        expect("dragging does not add a spot", m.settings.spots.isEmpty)
        var slowest = 0.0
        for i in 0..<24 {
            let angle = Double(i) * 0.9, r = 0.012 * Double(i % 6 + 1)
            let before = m.settings.spots.count, start = Date()
            press(f.center.x + cos(angle) * r, f.center.y + sin(angle) * r)
            while m.settings.spots.count == before && Date().timeIntervalSince(start) < 1 { await wait(0.005) }
            m.engine.sync()
            slowest = max(slowest, Date().timeIntervalSince(start))
        }
        print(String(format: "     %d spots, slowest click %.3fs", m.settings.spots.count, slowest))
        expect("clicks stay quick", slowest < 0.4)
        m.edit("turn", only: face.id) { $0.levelMode = .manual; $0.manualAngle = 6; $0.crop.ratioWidth = 4; $0.crop.ratioHeight = 5; $0.frame.kind = .polaroid }
        m.removeSpots()
        expect("reset removes all", m.settings.spots.isEmpty)
        await wait(0.4)
        press(0.45, 0.6)
        await until("works on a rotated, cropped and framed photo", 3) { m.settings.spots.count == 1 }
        expect("circle matches there too", m.canvas.marks.first.map { hypot($0.center.x - 0.45, $0.center.y - 0.6) < 0.002 } == true)
        m.actualSize = true
        m.viewCenter = CGPoint(x: 0.45, y: 0.6)
        m.refresh()
        await wait(0.3)
        await until("zoomed picture is sharp", 6) { !m.sharpening && m.canvas.imageRect.width > 2000 }
        let k = m.canvas.marks[0].center, near = bytes(await pixels())
        press(k.x, k.y)
        expect("zoomed click finds the same spot", m.settings.spots.isEmpty)
        expect("zoomed picture changes back", bytes(await pixels()) != near)
        press(k.x + 0.02, k.y + 0.02)
        await until("zoomed click adds a spot", 3) { m.settings.spots.count == 1 }
        m.actualSize = false
        m.copyEdits()
        expect("copied edits leave spots out", m.clipboard?.spots.isEmpty == true)
        let kept = m.settings.spots
        m.selection = [face.id]
        m.pasteEdits(confirmed: true)
        expect("paste keeps this photo's own spots", m.settings.spots == kept)
        m.editingDefaults = true
        expect("no circles while editing new-photo defaults", m.canvas.marks.isEmpty && !m.canvas.picking)
        m.editingDefaults = false
        m.save()
        expect("spots are saved", (try? Session.load(m.session.folderURL))?.photos.first { $0.id == face.id }?.settings.spots == kept)
        for theme in [Theme.dark, .light] { m.theme = theme; await wait(0.6); shot(window, out.appendingPathComponent("2-\(theme.rawValue).png")) }
        m.tool = .light
        expect("changing tool stops it", !m.spotting && !m.canvas.picking)
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    /// How the app feels with a full day of photos. Longest pause of the main thread per action.
    private static func onlyBrush(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return print("FAIL no window") }
        window.level = .floating
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 30) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        // The brush is tried on the first photo by name.
        guard files.count > 1, let first = m.session.photos.first(where: { $0.name.hasPrefix(files[0].deletingPathExtension().lastPathComponent) }), let other = m.session.photos.first(where: { $0.id != first.id }) else { return print("FAIL need two photos") }
        m.grid = false
        m.tool = .light
        m.focus = first.id
        m.selection = [first.id, other.id]
        m.refresh()
        await until("photo shown") { m.hasFrame }
        func pixels() async -> CGImage? {
            await wait(0.35)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        func event(_ t: NSEvent.EventType, _ x: Double, _ y: Double, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            let c = m.canvas, r = c.imageRect, k = window.backingScaleFactor
            let p = c.convert(NSPoint(x: (r.minX + r.width * x) / k, y: (r.minY + r.height * y) / k), to: nil)
            return NSEvent.mouseEvent(with: t, location: p, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(_ points: [(Double, Double)], _ flags: NSEvent.ModifierFlags = [], pause: Double = 0) async {
            m.canvas.mouseDown(with: event(.leftMouseDown, points[0].0, points[0].1, flags))
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                for k in 1...12 { m.canvas.mouseDragged(with: event(.leftMouseDragged, a.0 + (b.0 - a.0) * Double(k) / 12, a.1 + (b.1 - a.1) * Double(k) / 12, flags)); await wait(0.004) }
                if pause > 0 { await wait(pause) }
            }
            m.canvas.mouseUp(with: event(.leftMouseUp, points.last!.0, points.last!.1, flags))
        }
        func light(_ i: CGImage?, _ x: Double, _ y: Double) -> Double {
            guard let i, let d = i.dataProvider?.data as Data? else { return 0 }
            let r = m.canvas.imageRect, cx = Int(r.minX + r.width * x), cy = i.height - 1 - Int(r.minY + r.height * y)
            var sum = 0.0
            for v in cy - 3...cy + 3 { for u in cx - 3...cx + 3 { for c in 0..<3 { sum += Double(d[v * i.bytesPerRow + u * 4 + c]) } } }
            return sum / 147
        }
        let clean = await pixels()
        await drag([(0.3, 0.5), (0.4, 0.5)])
        expect("nothing is painted while the tool is off", m.settings.areas.isEmpty)
        m.brush.snap = false
        m.toggleBrushing()
        expect("the brush is on", m.brushing && m.canvas.picking && m.canvas.paintRadius > 0)
        await drag([(0.3, 0.5), (0.7, 0.5)], pause: 1)
        expect("one drag is one stroke in one area", m.settings.areas.count == 1 && m.settings.areas[0].strokes.count == 1 && m.settings.areas[0].strokes[0].count > 8)
        expect("other selected photos are untouched", m.session.photos.first { $0.id == other.id }?.settings.areas.isEmpty == true)
        let orange = await pixels()
        save(orange, out.appendingPathComponent("1-orange.png"))
        expect("the painted area is orange", !same(clean, orange))
        shot(window, out.appendingPathComponent("1-ui.png"))
        m.undo()
        expect("one undo takes the whole stroke back, even a slow one", m.settings.areas.isEmpty)
        m.redo()
        expect("redo brings it back", m.settings.areas.count == 1)
        m.adjustArea(\.exposure, 1)
        let bright = await pixels()
        save(bright, out.appendingPathComponent("2-bright.png"))
        print(String(format: "     inside %.0f to %.0f, outside %.0f to %.0f", light(clean, 0.5, 0.5), light(bright, 0.5, 0.5), light(clean, 0.5, 0.15), light(bright, 0.5, 0.15)))
        expect("only the painted part gets brighter", light(bright, 0.5, 0.5) > light(clean, 0.5, 0.5) + 8 && abs(light(bright, 0.5, 0.15) - light(clean, 0.5, 0.15)) < 0.01)
        expect("moving a slider hides the orange", m.markedArea == nil)
        await drag([(0.5, 0.35), (0.5, 0.65)], .option)
        let erased = await pixels()
        expect("option erases", m.settings.areas[0].strokes.last?.erase == true && abs(light(erased, 0.5, 0.5) - light(clean, 0.5, 0.5)) < 1.5 && light(erased, 0.35, 0.5) > light(clean, 0.35, 0.5) + 5)
        m.newArea()
        await drag([(0.3, 0.8), (0.6, 0.8)])
        expect("plus starts a second area", m.settings.areas.count == 2 && m.area?.id == m.settings.areas[1].id && m.area?.adjusted == false)
        m.chooseArea(m.settings.areas[0].id)
        m.adjustArea(\.saturation, -100)
        expect("sliders change the chosen area", m.settings.areas[0].saturation == -100 && m.settings.areas[1].saturation == 0)
        m.chooseArea(m.settings.areas[1].id)
        m.removeArea()
        expect("an area can be deleted", m.settings.areas.count == 1)
        m.copyEdits()
        expect("copied edits leave the brush out", m.clipboard?.areas.isEmpty == true)
        let kept = m.settings.areas
        m.selection = [first.id]
        m.pasteEdits(confirmed: true)
        expect("paste keeps this photo's own areas", m.settings.areas == kept)
        m.editingDefaults = true
        expect("no brush for new-photo defaults", m.canvas.paintRadius == 0 && m.area == nil)
        m.editingDefaults = false
        // Rotated, cropped, framed and zoomed: paint must land where the pointer is.
        m.edit("turn", only: first.id) { $0.areas = []; $0.levelMode = .manual; $0.manualAngle = 6; $0.crop.ratioWidth = 4; $0.crop.ratioHeight = 5; $0.frame.kind = .polaroid }
        m.brush.size = 30
        let turned = await pixels()
        await drag([(0.45, 0.6), (0.46, 0.6)])
        m.adjustArea(\.exposure, 1.5)
        let there = await pixels()
        expect("works on a rotated, cropped and framed photo", light(there, 0.455, 0.6) > light(turned, 0.455, 0.6) + 8 && abs(light(there, 0.2, 0.3) - light(turned, 0.2, 0.3)) < 0.01)
        let wide = m.settings.areas.first?.strokes.first?.radius ?? 0
        m.edit("clear", only: first.id) { $0.areas = [] }
        m.actualSize = true
        m.viewCenter = CGPoint(x: 0.45, y: 0.6)
        m.refresh()
        await wait(0.3)
        await until("zoomed picture is sharp", 8) { !m.sharpening && m.canvas.imageRect.width > 2000 }
        let near = await pixels()
        await drag([(0.45, 0.6), (0.455, 0.6)])
        m.adjustArea(\.exposure, 1.5)
        let after = await pixels()
        save(after, out.appendingPathComponent("3-zoomed.png"))
        expect("zoomed paint lands under the pointer and is finer", light(after, 0.4525, 0.6) > light(near, 0.4525, 0.6) + 8 && (m.settings.areas.first?.strokes.first?.radius ?? 1) < wide * 0.7)
        m.actualSize = false
        m.save()
        expect("areas are saved", (try? Session.load(m.session.folderURL))?.photos.first { $0.id == first.id }?.settings.areas == m.settings.areas)
        // The color matching brush, and how smooth all of it is.
        m.edit("fresh", only: first.id) { $0 = EditSettings() }
        m.brush.snap = true
        m.brush.size = 60
        m.guideBrush()
        await until("color guide is ready", 5) { m.photo?.analysis?.guide != nil }
        if let text = ProcessInfo.processInfo.environment["ALBA_CHECK_PATH"] {
            for part in text.split(separator: "|") { await drag(part.split(separator: " ").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 2 }.map { ($0[0], $0[1]) }) }
            save(await pixels(), out.appendingPathComponent("4-matched.png"))
            m.adjustArea(\.exposure, 1.2)
            save(await pixels(), out.appendingPathComponent("4-result.png"))
            if let p = m.photo {
                var options = ExportOptions()
                options.longEdge = 2000
                let file = out.appendingPathComponent("4-export.jpg"), start = Date()
                do { try Exporter.export(p.url, request: m.request(m.settings, p.analysis, p.info), options: options, to: file, renderer: m.pipeline.renderer) } catch { print("FAIL export \(error)") }
                print(String(format: "     export took %.1f s, session file %d KB", Date().timeIntervalSince(start), (try? Data(contentsOf: m.session.file).count / 1024) ?? 0))
            }
            m.adjustArea(\.exposure, 0)
        }
        func rate(_ name: String, _ seconds: Double = 1.5, _ tick: (Int) -> Void) async {
            await wait(0.4)
            let start = m.engine.displayedCount, t = CACurrentMediaTime()
            var i = 0
            while CACurrentMediaTime() - t < seconds { tick(i); i += 1; await wait(0.006) }
            print(String(format: "TICK %@: %.0f on screen/s of %.0f", name, Double(m.engine.displayedCount - start) / seconds, Double(i) / seconds))
        }
        for snap in [false, true] {
            m.brush.snap = snap
            for size in [45.0, 100] {
                m.brush.size = size
                m.canvas.mouseDown(with: event(.leftMouseDown, 0.2, 0.3, []))
                await rate("painting\(snap ? " matched" : "") size \(Int(size))") { i in
                    let a = Double(i) * 0.03
                    m.canvas.mouseDragged(with: event(.leftMouseDragged, 0.5 + cos(a) * 0.3, 0.5 + sin(a * 1.3) * 0.25, []))
                }
                m.canvas.mouseUp(with: event(.leftMouseUp, 0.5, 0.5, []))
            }
            await rate("slider\(snap ? " matched" : "")") { m.adjustArea(\.exposure, Double($0 % 60) / 40) }
            if !snap { m.edit("clear", only: first.id) { $0.areas = [] } }
        }
        m.brush.snap = false
        for n in 0..<3 { m.newArea(); await drag([(0.2, 0.2 + Double(n) * 0.2), (0.8, 0.2 + Double(n) * 0.2)]); m.adjustArea(\.exposure, 0.3); m.adjustArea(\.detail, 40) }
        await rate("four areas") { i in m.edit("tick", only: first.id) { $0.manual.contrast = Double(i % 60) } }
        for theme in [Theme.dark, .light] { m.theme = theme; await wait(0.6); shot(window, out.appendingPathComponent("5-\(theme.rawValue).png")) }
        _ = m.canvas
        m.stopBrushing()
        await wait(0.4)
        shot(window, out.appendingPathComponent("6-button.png"))
        m.toggleBrushing()
        m.tool = .effects
        expect("changing tool stops it", !m.brushing && !m.canvas.picking)
        print("DONE")
        fflush(stdout)
        exit(0)
    }
    private static func onlyMany(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        func pause(_ name: String, _ seconds: Double, _ work: () -> Void) async {
            var gaps: [Double] = [], last = CACurrentMediaTime()
            let begin = last
            work()
            while CACurrentMediaTime() - begin < seconds {
                await wait(0.004)
                let now = CACurrentMediaTime()
                gaps.append((now - last) * 1000)
                last = now
            }
            let late = gaps.filter { $0 > 25 }.reduce(0, +)
            print(String(format: "PAUSE %@: longest %.0f ms, blocked %.0f ms of %.0f", name, gaps.max() ?? 0, late, seconds * 1000))
        }
        let begin = CACurrentMediaTime()
        await pause("import \(files.count)", 3) { m.importFiles(files) }
        await until("photos added", 45) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        print(String(format: "     import took %.1f s", CACurrentMediaTime() - begin))
        await until("thumbnails", 30) { m.thumbnails.count == files.count }
        await wait(1)
        await pause("idle", 1) {}
        m.tool = .light
        await pause("grid select all", 1) { m.selectAll() }
        await pause("edit all in grid", 2) { m.edit("all") { $0.manual.contrast = 12 } }
        await until("thumbnails redrawn", 30) { m.session.photos.allSatisfy { $0.settings.manual.contrast == 12 } }
        await wait(3)
        m.select(m.session.photos[files.count / 2].id)
        await pause("leave grid", 1) { m.grid = false }
        for i in 0..<6 { await pause("next photo \(i)", 0.6) { m.step(1) } }
        await pause("one edit", 1) { m.edit("one") { $0.manual.contrast = 30 } }
        await drag(m, "\(files.count) photos")
        m.tool = .preset
        await wait(2)
        await pause("choose preset", 1) { m.choosePreset(m.presets[3].id) }
        for t in Tool.allCases { await pause("open \(t.rawValue)", 0.6) { m.tool = t } }
        await pause("save", 1) { m.save() }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    /// How long a RAW photo takes to appear, and how sliders keep up with the heavy effects on.
    private static func onlyRaws(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        // A covered window is not drawn, which would spoil the numbers.
        NSApp.windows.first { $0.canBecomeMain }?.level = .floating
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        await wait(Double(ProcessInfo.processInfo.environment["ALBA_CHECK_WAIT"] ?? "") ?? 0)
        let begin = CACurrentMediaTime()
        m.importFiles(files)
        await until("first picture", 30) { m.thumbnails.count > 0 }
        await until("thumbnails", 30) { m.thumbnails.count == files.count }
        print(String(format: "     all pictures after %.2f s", CACurrentMediaTime() - begin))
        await until("photos added", 30) { m.session.photos.allSatisfy { $0.analysis != nil } }
        print(String(format: "     import took %.2f s", CACurrentMediaTime() - begin))
        m.tool = .light
        m.select(m.session.photos[0].id)
        m.grid = false
        await wait(2)
        if ProcessInfo.processInfo.environment["ALBA_CHECK_WAIT"] != nil { print("DONE"); fflush(stdout); exit(0) }
        for i in 1..<files.count {
            let t = CACurrentMediaTime(), old = m.frameCount
            m.step(1)
            while m.frameCount == old && CACurrentMediaTime() - t < 5 { await wait(0.002) }
            print(String(format: "STEP %d: %.0f ms", i, (CACurrentMediaTime() - t) * 1000))
            await wait(1.2)
        }
        let face = m.session.photos.first { $0.analysis?.faces?.isEmpty == false }
        if let face { m.select(face.id) }
        await wait(1)
        let looks: [(String, (inout EditSettings) -> Void)] = [("plain", { _ in }), ("noise", { $0.noise = 50 }), ("subject", { $0.subjectLight = 0.5; $0.backgroundLight = -0.5 }),
            ("skin", { $0.skin = 60 }), ("eyes and teeth", { $0.eyes = 60; $0.teeth = 60 }), ("clarity and texture", { $0.manual.clarity = 20; $0.manual.texture = 20 })]
        func run(_ name: String) async {
            m.edit("tick") { $0.manual.contrast = 1 }
            await wait(0.4)
            let first = m.engine.displayedCount, t = CACurrentMediaTime()
            var i = 0
            while CACurrentMediaTime() - t < 1.5 { i += 1; m.edit("tick") { $0.manual.contrast = Double(i % 60) }; await wait(0.006) }
            print(String(format: "TICK %@: %.0f on screen/s of %.0f", name, Double(m.engine.displayedCount - first) / 1.5, Double(i) / 1.5))
            await wait(0.3)
        }
        for (name, change) in looks {
            m.edit("look") { $0 = EditSettings(); change(&$0) }
            await run(name)
        }
        m.edit("look") { s in looks.forEach { $0.1(&s) } }
        await run("everything")
        m.actualSize = true
        await wait(1.5)
        await run("everything at 100%")
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyBatch(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        window?.setContentSize(NSSize(width: 1100, height: 1250))
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).filter(ImageLoader.isImage).sorted { $0.lastPathComponent < $1.lastPathComponent }
        m.importFiles(files)
        await until("photos added", 30) { m.session.photos.count == files.count && m.session.photos.allSatisfy { $0.analysis != nil } }
        let faces = m.session.photos.filter { $0.analysis?.faces?.isEmpty == false }
        guard faces.count > 1, let face = faces.first, face.analysis?.subject?.isEmpty == false else { return print("FAIL need two portraits") }
        func show(_ id: UUID) async { m.grid = false; m.focus = id; m.selection = [id]; m.refresh(); await wait(0.8) }
        func snap(_ name: String) async { await wait(0.6); shot(window, out.appendingPathComponent(name + ".png")) }
        func pixels() async -> CGImage? {
            await wait(0.4)
            m.engine.capturing = true
            m.engine.redraw(.main)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[.main]
        }
        m.tool = .light
        await show(face.id)
        let clean = await pixels(), start = m.settings
        m.holdOriginal = true
        let original = await pixels()
        m.holdOriginal = false
        await snap("1-light")
        m.edit("subject") { $0.subjectLight = 0.6; $0.backgroundLight = -0.8 }
        expect("subject and background change the photo", !same(clean, await pixels()))
        m.holdOriginal = true
        expect("original view is untouched", same(original, await pixels()))
        m.holdOriginal = false
        await snap("2-subject")
        m.undo()
        let undone = await pixels()
        expect("undo restores the photo", m.settings == start && same(clean, undone))

        if let two = m.session.photos.first(where: { SubjectParts($0.analysis?.parts)?.count ?? 0 > 1 }), let window {
            await show(two.id)
            func click(_ x: CGFloat, _ y: CGFloat) {
                let r = m.canvas.imageRect, k = window.backingScaleFactor
                let p = m.canvas.convert(CGPoint(x: (r.minX + r.width * x) / k, y: (r.minY + r.height * y) / k), to: nil)
                m.canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            let plain = await pixels(), exposed = m.output.isOn
            m.toggleChoosing()
            save(await pixels(), out.appendingPathComponent("2b-choosing-all.png"))
            expect("subjects are tinted while choosing", m.choosing && m.canvas.picking && !same(plain, m.engine.captured[.main]) && !exposed)
            click(0.72, 0.6)
            await wait(0.3)
            expect("a click leaves one subject out", m.settings.skipped.count == 1)
            save(await pixels(), out.appendingPathComponent("2b-choosing-one.png"))
            await snap("2b-choosing-ui")
            click(0.2, 0.2)
            expect("the last subject stays", m.settings.skipped.count == 1 && m.toast != nil)
            click(0.05, 0.95)
            expect("the background is refused", m.settings.skipped.count == 1)
            m.toggleChoosing()
            let again = await pixels()
            expect("done shows the photo again", !m.choosing && same(plain, again))
            m.edit("one") { $0.subjectLight = 1; $0.backgroundLight = -0.5 }
            save(await pixels(), out.appendingPathComponent("2c-one-subject.png"))
            m.copyEdits()
            expect("the choice is not copied", m.clipboard?.skipped.isEmpty == true && m.clipboard?.subjectLight == 1)
            m.toggleChoosing()
            await show(face.id)
            expect("choosing ends on a photo with one subject", !m.choosing || m.subjectParts != nil)
            m.stopChoosing()
        } else { print("FAIL no photo with two subjects") }
        m.tool = .effects
        m.actualSize = true
        await until("full size is ready", 20) { !m.sharpening }
        let rough = await pixels()
        m.edit("noise") { $0.noise = 60 }
        expect("noise reduction changes the photo at 100%", !same(rough, await pixels()))
        await snap("3-noise")
        m.undo()
        m.actualSize = false

        m.tool = .preset
        let wanted = "builtin.concept.rain"
        m.toggleFavorite(wanted)
        expect("favorite is pinned first and only once", m.presetGroups.first?.1.map(\.id) == [wanted] && m.presetGroups.flatMap(\.1).filter { $0.id == wanted }.count == 1)
        expect("no preset is lost", m.presetGroups.flatMap(\.1).count == m.presets.count)
        m.choosePreset(nil)
        m.stepPreset(1)
        expect("arrow keys start with the favorites", m.settings.presetID == wanted)
        await snap("4-favorites")
        let count = m.presets.count
        m.learnPreset(from: Array(files.prefix(2)))
        await until("preset learned from photos", 20) { !m.learning && m.presets.count == count + 1 }
        expect("learned preset is chosen", m.settings.presetID == m.presets.first { !$0.builtIn }?.id)
        await wait(1)
        await snap("5-learned")

        m.choosePreset("builtin.concept.heritage")
        m.edit("bright") { $0.manual.exposure = 0.3 }
        m.tool = .light
        await wait(0.4)
        let old = m.session.photos.map(\.settings)
        m.selection = Set(m.session.photos.map(\.id))
        await snap("6-before-match")
        m.matchSelected()
        await until("photos matched", 20) { !m.matching }
        let model = m.photo!
        func skin(_ p: Photo) -> Double {
            guard let s = LookMatcher.skin(p.analysis, p.settings)?.colors.first else { return -1 }
            let c = ColorBaker.apply(s, m.request(p.settings, p.analysis, p.info).adjustments)
            return Double(c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722)
        }
        expect("reference is unchanged", model.settings == old[m.index(model.id)!])
        for p in m.session.photos where p.id != model.id {
            print(String(format: "     %@ skin %.3f reference %.3f exposure %+.2f", p.name, skin(p), skin(model), p.settings.manual.exposure))
            expect("same look", p.settings.presetID == model.settings.presetID)
            if skin(p) >= 0 { expect("same skin brightness", abs(skin(p) - skin(model)) < 0.04) }
        }
        await wait(1)
        m.grid = true
        await snap("7-matched")
        m.grid = false
        m.undo()
        expect("one undo restores every photo", m.session.photos.map(\.settings) == old)

        m.edit("batch export") { $0.subjectLight = 0.5; $0.noise = 40 }
        m.save()
        if let back = try? Session.load(m.session.folderURL) { expect("saved session keeps the new sliders", back.photos.allSatisfy { $0.settings.subjectLight == 0.5 && $0.settings.noise == 40 }) } else { print("FAIL could not reload") }
        m.runExport([face.id], to: out)
        await until("export finished", 60) { !m.export.running }
        expect("export worked", m.export.problems.isEmpty && m.export.done == 1)
        m.theme = .dark
        m.tool = .preset
        await snap("8-dark")
        if var saved = try? Session.load(m.session.folderURL), let i = saved.photos.firstIndex(where: { $0.id == face.id }) {
            saved.photos[i].analysis?.subject = nil
            saved.photos[i].analysis?.auto.exposure = 0.77
            try? saved.save()
            m.openSession(saved.folderURL)
            await until("older sessions find the subject later", 20) { m.session.photos.first { $0.id == face.id }?.analysis?.subject?.isEmpty == false }
            expect("older sessions keep their Auto values", m.session.photos.first { $0.id == face.id }?.analysis?.auto.exposure == 0.77)
        } else { print("FAIL could not reload") }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyPanels(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        shot(window, out.appendingPathComponent("empty.png"))
        let files = (try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        m.importFiles(Array(files.filter(ImageLoader.isImage).prefix(2)))
        await until("photos added") { !m.session.photos.isEmpty && m.session.photos.allSatisfy { $0.analysis != nil } }
        for theme in [Theme.dark, .light] {
            m.theme = theme
            for t in Tool.allCases {
                m.tool = t
                if t == .frame { m.edit("frame") { $0.frame.kind = .film } }
                await wait(0.7)
                shot(window, out.appendingPathComponent("\(theme.rawValue)-\(t.rawValue).png"))
            }
            m.showExport = true
            await wait(0.8)
            shot(window?.attachedSheet, out.appendingPathComponent("\(theme.rawValue)-export.png"))
            m.showExport = false
            await wait(0.5)
        }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private static func onlyQuitting(_ m: AppModel, _ out: URL, _ samples: URL) async {
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        expect("window found", window != nil)
        expect("no question for an empty session", m.quitQuestion() == nil)
        let files = (try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        m.importFiles(Array(files.filter(ImageLoader.isImage).prefix(2)))
        await until("photos added") { !m.session.photos.isEmpty && m.session.photos.allSatisfy { $0.analysis != nil } }
        expect("question after adding photos", m.quitQuestion()?.urgent == false)
        m.openSession(m.session.folderURL)
        await quitting(m, window, out)
        m.edit("english") { $0.manual.contrast += 3 }
        m.language = .english
        print("     " + (m.quitQuestion()?.text ?? "none"))
        m.undo()
        print("DONE")
        fflush(stdout)
        NSApp.terminate(nil)
        print("FAIL app did not quit without changes")
    }

    private static func run(_ m: AppModel, _ out: URL, _ samples: URL) async {
        setvbuf(stdout, nil, _IONBF, 0)
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        let fm = FileManager.default
        func snap(_ name: String) async { await wait(0.6); shot(window, out.appendingPathComponent(name + ".png")) }
        func pixels(_ c: LiveChannel = .main) async -> CGImage? {
            await wait(0.4)
            m.engine.capturing = true
            m.engine.redraw(c)
            m.engine.sync()
            m.engine.capturing = false
            return m.engine.captured[c]
        }

        m.theme = .dark
        await snap("00-empty")
        m.theme = .light
        await snap("00-empty-light")
        m.theme = .dark
        m.importFiles([samples])
        await until("analysis") { m.session.photos.allSatisfy { $0.analysis != nil } }
        await until("thumbnails") { m.thumbnails.count == m.session.photos.count }
        for p in m.session.photos { print("     \(p.name) angle=\(p.analysis!.detectedAngle ?? 0) sure=\(p.analysis!.levelConfident) ev=\(p.analysis!.auto.exposure)") }
        await snap("01-grid-dark")
        m.grid = false
        m.select(m.session.photos.first { $0.name.hasPrefix("e_") }!.id)
        await until("preview") { m.hasFrame && m.frameCount > 0 }
        if ProcessInfo.processInfo.environment["ALBA_CHECK_DRAG"] != nil {
            for t in [Tool.light, .effects] { m.tool = t; await mouse(m, window!, t.rawValue) }
            m.selectAll()
            m.tool = .light
            await mouse(m, window!, "light, all selected")
            m.select(m.session.photos.first { $0.name.hasPrefix("e_") }!.id)
            m.tool = .frame
            m.edit("film") { $0.frame.kind = .film }
            await wait(0.5)
            for f in FilmStyle.allCases { m.edit("film") { $0.frame.film = f }; await mouse(m, window!, "film frame \(f.rawValue), thickness") }
            m.edit("film") { $0.frame.kind = .none }
            m.tool = .light
            m.actualSize = true
            await wait(1)
            await mouse(m, window!, "light, 100 percent")
            m.actualSize = false
            if let d = m.output.displays.first(where: { !$0.isMainWindow }) {
                m.output.toggle(d.id)
                await mouse(m, window!, "light, external display on")
                m.output.stop()
            }
            if ProcessInfo.processInfo.environment["ALBA_CHECK_DRAG"] == "mouse" { print("DONE"); return NSApp.terminate(nil) }
            for t in [Tool.light, .info, .crop] { m.tool = t; await drag(m, t.rawValue) }
            m.tool = .light
            m.edit("heavy") { $0.manual.clarity = 20; $0.manual.texture = 10; $0.manual.grain = 20; $0.manual.vignette = -20 }
            await drag(m, "light + effects")
            m.actualSize = true
            await until("100 percent ready") { m.canvas.imageRect.width > 4000 && !m.sharpening }
            await drag(m, "100 percent + effects")
            print("DONE")
            return NSApp.terminate(nil)
        }
        m.tool = .light
        await snap("02-light-dark")
        if let window {
            func rows() -> [CGFloat] { sliders(window.contentView!).map { $0.convert($0.bounds, to: nil).minY } }
            func values() -> [Double] { sliders(window.contentView!).map(\.doubleValue) }
            let auto = m.photo!.analysis!.auto, on = rows()
            expect("sliders show Auto", zip(values(), [auto.exposure, auto.contrast, auto.highlights, auto.shadows, auto.whites, auto.blacks]).allSatisfy { abs($0 - $1) < 0.01 })
            m.edit("auto off") { $0.autoEnabled = false }
            await snap("02-auto-off")
            expect("sliders stay in place without Auto", rows() == on && values().allSatisfy { $0 == 0 })
            m.editingDefaults = true
            await wait(0.4)
            expect("sliders stay in place for new photos", rows() == on)
            m.editingDefaults = false
            m.edit("auto on") { $0.autoEnabled = true }
            await wait(0.4)
            expect("sliders stay in place with Auto", rows() == on)
        }
        expect("leveling is off by default", EditSettings().levelMode == .off && m.photo?.settings.levelMode == .off)
        save(await pixels(), out.appendingPathComponent("02-canvas.png"))
        m.theme = .light
        m.tool = .preset
        m.edit("preset") { $0.presetID = m.presets[0].id }
        await snap("03-preset-light")
        if let file = ProcessInfo.processInfo.environment["ALBA_CHECK_PRESET"] {
            m.importPresets([URL(fileURLWithPath: file)])
            expect("import preset", m.presets.first?.builtIn == false)
            m.select(m.session.photos.first { $0.name.hasPrefix("b_") }!.id)
            m.edit("real") { $0.presetID = m.presets[0].id }
            await snap("03b-real-preset")
            m.select(m.session.photos.first { $0.name.hasPrefix("e_") }!.id)
        }
        m.tool = .crop
        m.edit("ratio") { $0.crop.ratioWidth = 4; $0.crop.ratioHeight = 5 }
        await snap("04-crop-light")
        m.tool = .frame
        m.panelOnLeft = true
        m.edit("kind") { $0.frame.kind = .polaroid }
        await snap("05-frame-left")
        let e = await pixels()
        save(e, out.appendingPathComponent("05-canvas.png"))
        m.grid = true
        await wait(0.4)
        m.select(m.session.photos.first { $0.name.hasPrefix("b_") }!.id)
        await wait(0.4)
        let atGrid = m.frameCount
        m.grid = false
        await until("photo picked in grid is drawn in viewer", 3) { m.frameCount > atGrid }
        expect("viewer changed photo", !same(e, await pixels()))
        m.select(m.session.photos.first { $0.name.hasPrefix("e_") }!.id)
        m.panelOnLeft = false
        let spoken = m.language
        for l in [Language.vietnamese, .english] {
            m.language = l
            for t in Tool.allCases {
                m.tool = t
                if t == .frame { m.edit("film") { $0.frame.kind = .film; $0.frame.film = .scan } }
                await snap("20-\(l.rawValue)-\(t.rawValue)")
            }
            save(await pixels(), out.appendingPathComponent("20-\(l.rawValue)-canvas.png"))
            m.tool = .frame
            m.edit("shot") { $0.frame.kind = .shot; $0.frame.width = ShotCaption.defaultWidth }
            await snap("22-\(l.rawValue)-shot")
            save(await pixels(), out.appendingPathComponent("22-\(l.rawValue)-shot-canvas.png"))
            m.edit("shot off") { $0.frame.kind = .film; $0.frame.width = 4 }
            m.showExport = true
            await wait(0.8)
            shot(window?.attachedSheet, out.appendingPathComponent("20-\(l.rawValue)-export.png"))
            m.showExport = false
            await wait(0.4)
        }
        m.language = spoken
        m.edit("kind") { $0.frame.kind = .polaroid }
        m.theme = .dark
        m.tool = .effects
        await snap("06-effects-dark")
        m.tool = .info
        await snap("07-info-dark")
        m.tool = .camera
        await snap("08-camera-dark")
        m.tool = .light
        let untouched = m.settings.manual
        m.edit("accent") { $0.manual.contrast = 24; $0.manual.shadows = -18 }
        NSApp.activate(ignoringOtherApps: true)
        await snap("08-accent-dark")
        m.theme = .light
        NSApp.activate(ignoringOtherApps: true)
        await snap("08-accent-light")
        m.theme = .dark
        if let window, let s = sliders(window.contentView!).first {
            s.doubleValue = 1.5
            s.sendAction(s.action, to: s.target)
            await wait(0.3)
            expect("slider edits photo", abs(m.autoValue(\.exposure) + m.live.settings.manual.exposure - 1.5) < 0.01)
            m.undo()
            await wait(0.3)
            expect("slider follows undo", abs(s.doubleValue - m.autoValue(\.exposure) - m.live.settings.manual.exposure) < 0.01)
        } else { print("FAIL no slider") }
        m.edit("accent back") { $0.manual = untouched }
        await wait(0.4)

        let start = Date()
        let old = m.frameCount
        m.edit("speed") { $0.manual.contrast = 33 }
        await until("slider to screen", 3) { m.frameCount > old }
        print(String(format: "     latency %.0f ms", Date().timeIntervalSince(start) * 1000))
        await wait(0.4)
        m.undo()
        expect("undo", m.photo?.settings.manual.contrast == 0)
        m.redo()
        expect("redo", m.photo?.settings.manual.contrast == 33)

        m.copyEdits()
        m.selectAll()
        m.pasteEdits()
        expect("paste asks before overwriting", m.pasteWarning)
        m.pasteWarning = false
        m.pasteEdits(confirmed: true)
        expect("paste to all", m.session.photos.allSatisfy { $0.settings.frame.kind == .polaroid })
        let angles = Set(m.session.photos.map { $0.analysis!.auto.exposure })
        expect("auto stays per photo", angles.count > 1)

        let zoomStart = m.frameCount
        m.actualSize = true
        await until("100 percent view") { m.frameCount > zoomStart && m.canvas.imageRect.width > 4000 && !m.sharpening }
        save(await pixels(), out.appendingPathComponent("08-zoom.png"))
        m.actualSize = false

        if let window {
            let fitted = await pixels()
            func under(_ p: CGPoint) -> CGPoint { let r = m.canvas.imageRect; return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
            let r = m.canvas.imageRect, spot = CGPoint(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.65)
            var drift = 0.0, sizes: [CGFloat] = []
            var target: CGPoint?
            for _ in 0..<24 {
                m.canvas.onZoom?(1.25, spot, false)
                await wait(0.12)
                sizes.append(m.canvas.imageRect.width)
                if m.canvas.imageRect.width > m.canvas.viewPixels.width * 1.8, m.canvas.imageRect.height > m.canvas.viewPixels.height * 1.8 {
                    let u = under(spot)
                    if let target { drift = max(drift, abs(u.x - target.x) * m.canvas.imageRect.width, abs(u.y - target.y) * m.canvas.imageRect.height) }
                    target = u
                }
            }
            expect("zoom grows, stops at 1600%", zip(sizes, sizes.dropFirst()).allSatisfy { $0 <= $1 + 1 } && abs(m.zoomScale - 16) < 0.001)
            expect("zoom keeps the spot under the cursor, off by \(String(format: "%.1f", drift)) px", drift < 3)
            await until("zoom is sharp") { !m.sharpening }
            save(await pixels(), out.appendingPathComponent("19-zoom-max.png"))
            m.canvas.onZoom?(0.05, spot, false)
            await wait(0.6)
            save(await pixels(), out.appendingPathComponent("19-zoom-80.png"))
            await snap("19-zoom-ui")
            for _ in 0..<12 { m.canvas.onZoom?(0.7, spot, false) }
            expect("zooming out returns to fit", !m.actualSize)
            await until("zooming comes to rest", 2) { !m.engine.gliding }
            await wait(0.3)
            let back = await pixels()
            expect("fit looks the same again", same(back, fitted))
            if let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 60, wheel2: 0, wheel3: 0) {
                c.flags = .maskCommand
                NSEvent(cgEvent: c).map(m.canvas.scrollWheel)
                expect("command scroll zooms", m.actualSize)
            }
            m.zoomStep(1); m.zoomStep(1)
            m.actualSize = false

            func press(_ code: UInt16) async {
                let scalar = [126: 0xF700, 125: 0xF701, 123: 0xF702, 124: 0xF703][Int(code)]!
                let c = String(UnicodeScalar(scalar)!)
                NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false)
                await wait(0.15)
            }
            window.makeFirstResponder(nil)
            let tool = m.tool, order = m.presetGroups.flatMap(\.1).map(\.id)
            m.tool = .preset
            m.choosePreset(nil)
            await wait(0.3)
            await press(126)
            expect("up at the top stays", m.settings.presetID == nil)
            for _ in 0..<20 { await press(125) }
            expect("down moves through presets", m.settings.presetID == order[19])
            await snap("20-keys-preset")
            m.choosePreset("builtin.country.summer")
            await wait(0.6)
            await snap("21-country")
            m.choosePreset(order[19])
            await wait(0.2)
            await press(126)
            expect("up moves back", m.settings.presetID == order[18])
            let here = m.focus
            await press(123)
            expect("left shows the previous photo", m.focus != here)
            await press(124)
            expect("right returns", m.focus == here)
            m.tool = .light
            let kept = m.settings.presetID
            await press(125)
            expect("arrows leave presets alone elsewhere", m.settings.presetID == kept)
            m.tool = tool
            m.selectAll()
        }
        m.edit("compare look") { $0.presetID = "fuji.chrome"; $0.manual.exposure = 0.6 }
        await wait(0.6)
        let edited = await pixels()
        m.holdOriginal = true
        let held = await pixels()
        save(held, out.appendingPathComponent("15-hold.png"))
        await snap("15-hold-ui")
        m.holdOriginal = false
        let released = await pixels()
        expect("hold shows original", !same(held, edited))
        expect("release restores edit", same(released, edited))
        m.toggleCompare(.split)
        await wait(0.4)
        save(await pixels(), out.appendingPathComponent("16-split.png"))
        await snap("16-split-ui")
        if let window {
            func key(_ type: NSEvent.EventType) {
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\\", charactersIgnoringModifiers: "\\", isARepeat: false, keyCode: 42)!, atStart: false)
            }
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
                let c = m.canvas, r = c.imageRect, k = window.backingScaleFactor
                let p = c.convert(NSPoint(x: (r.minX + r.width * x) / k, y: r.midY / k), to: nil)
                let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type {
                case .leftMouseDown: c.mouseDown(with: e)
                case .leftMouseDragged: c.mouseDragged(with: e)
                default: c.mouseUp(with: e)
                }
            }
            window.makeFirstResponder(nil)
            key(.keyDown)
            await wait(0.3)
            expect("backslash down shows original", m.holdOriginal)
            key(.keyUp)
            await wait(0.3)
            expect("backslash up restores", !m.holdOriginal)
            mouse(.leftMouseDown, 0.5)
            mouse(.leftMouseDragged, 0.7)
            mouse(.leftMouseUp, 0.7)
            await wait(0.4)
            expect("divider follows the mouse", abs(m.canvas.split - 0.7) < 0.02)
        }
        m.canvas.onSplit?(0, true)
        expect("split at left edge is all edited", same(await pixels(), edited))
        m.canvas.onSplit?(0.25, true)
        save(await pixels(), out.appendingPathComponent("16-split-quarter.png"))
        m.canvas.onSplit?(0.5, true)
        m.actualSize = true
        await wait(0.3)
        await until("split at 100 percent is sharp") { !m.sharpening }
        save(await pixels(), out.appendingPathComponent("17-split-zoom.png"))
        m.toggleCompare(.side)
        await wait(0.5)
        await until("side by side at 100 percent is sharp") { !m.sharpening }
        save(await pixels(), out.appendingPathComponent("17-side-zoom.png"))
        m.actualSize = false
        await wait(0.3)
        save(await pixels(), out.appendingPathComponent("18-side.png"))
        await snap("18-side-ui")
        m.toggleCompare(.side)
        expect("compare off restores edit", same(await pixels(), edited))

        let backup = out.appendingPathComponent("backup"), watch = out.appendingPathComponent("watch")
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try? fm.createDirectory(at: watch, withIntermediateDirectories: true)
        m.setBackup(backup)
        m.tool = .preset
        await snap("12-use-for-new")
        m.useForNew()
        expect("new photos match", m.newPhotosMatch)
        await snap("13-new-photos-match")
        m.watch(watch)
        let before = m.session.photos.count
        let first = try! fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil).first { $0.pathExtension == "jpg" }!
        try? fm.copyItem(at: first, to: watch.appendingPathComponent("DSC00100.JPG"))
        await until("watched photo appears") { m.session.photos.count == before + 1 }
        await until("watched photo on screen") { m.focus == m.session.photos.last?.id && m.hasFrame && m.frameCount > 0 }
        await wait(1)
        for place in [StripPlace.left, .right, .bottom] {
            m.filmstrip = place
            await snap("14-strip-\(place.rawValue)")
        }
        m.filmstrip = .left
        expect("new photo gets defaults", m.photo?.settings.frame.kind == .polaroid)
        expect("shot count", m.session.shots == 1)
        await until("backup") { m.session.photos.last?.backup == .done }
        m.watch(nil)

        m.exportOptions = ExportOptions()
        m.exportOptions.longEdge = 1080
        let target = out.appendingPathComponent("export")
        m.runExport(m.session.photos.map(\.id), to: target)
        await until("export all", 40) { !m.export.running }
        expect("export files", (try? fm.contentsOfDirectory(atPath: target.path).count) == m.session.photos.count && m.export.problems.isEmpty)

        print("     displays: \(m.output.displays.map { "\($0.name)\($0.isMainWindow ? "*" : "")" })")
        if ProcessInfo.processInfo.environment["ALBA_CHECK_UI"] == nil, let d = m.output.displays.first(where: { !$0.isMainWindow }) {
            m.output.toggle(d.id)
            await until("external display shows photo") { m.output.isOn && m.output.shown == m.focus }
            await wait(0.5)
            let w = NSApp.windows.first { $0.title == "Alba Studio Output" }
            print("     output=\(w?.frame ?? .zero) on=\(w?.screen?.frame ?? .zero) main=\(window?.frame ?? .zero) on=\(window?.screen?.frame ?? .zero) screens=\(NSScreen.screens.map(\.frame))")
            expect("covers whole screen", w?.frame == w?.screen?.frame && w?.screen !== window?.screen)
            let shown = await pixels(.output)
            save(shown, out.appendingPathComponent("09-external.png"))
            await wait(0.3)
            let held = m.output.drawn, heldID = m.output.shown
            m.output.mode = .hold
            m.select(m.session.photos[0].id)
            await wait(0.8)
            expect("hold keeps image", m.output.drawn == held && m.output.shown == heldID && m.focus != heldID)
            expect("hold keeps pixels", same(shown, await pixels(.output)))
            m.output.mode = .selected
            await wait(0.1)
            await until("follows selection") { m.output.shown == m.focus && m.output.drawn > held }
            let plain = await pixels(.output), plainMain = await pixels()
            m.showClipping = true
            await wait(0.6)
            expect("clipping marks show in app", !same(plainMain, await pixels()))
            expect("clipping marks stay off external", same(plain, await pixels(.output)))
            m.showClipping = false
            if let target = NSScreen.screens.first(where: { OutputController.identifier($0) == d.id }), let window {
                let origin = window.frame.origin
                window.setFrameOrigin(NSPoint(x: target.frame.minX + 60, y: target.frame.minY + 60))
                await until("moving app onto that screen stops it", 3) { !m.output.isOn }
                expect("display list follows app", m.output.displays.first { $0.id == d.id }?.isMainWindow == true)
                window.setFrameOrigin(origin)
                await until("display list follows back", 3) { m.output.displays.first { $0.id == d.id }?.isMainWindow == false }
                m.output.toggle(d.id)
                expect("external on again", m.output.isOn)
            }
            m.output.stop()
            expect("external off", !m.output.isOn)
        }
        m.save()
        let again = try? Session.load(m.session.folderURL)
        expect("session reload", again?.photos.count == m.session.photos.count)
        m.showExport = true
        await wait(0.8)
        shot(window?.attachedSheet, out.appendingPathComponent("10-export.png"))
        m.showExport = false
        m.save()
        let used = m.session, next = AppModel.startingSession(after: used, in: m.library)
        expect("next launch starts empty", next.photos.isEmpty && next.folder != used.folder && next.defaults == EditSettings() && next.backupFolder == used.backupFolder)
        expect("previous session is kept", (try? Session.load(used.folderURL))?.photos.count == used.photos.count && !used.photos.isEmpty)
        try? next.save()
        expect("unused session is reused", AppModel.startingSession(after: next, in: m.library).folder == next.folder)
        if let old = ProcessInfo.processInfo.environment["ALBA_CHECK_SESSION"] {
            await wait(0.5)
            let count = (try? Session.load(URL(fileURLWithPath: old)))?.photos.count
            m.openSession(URL(fileURLWithPath: old))
            expect("older session opens, \(count ?? -1) photos", count != nil && m.session.photos.count == count && m.session.folder == old)
            await snap("11-older-session")
        }
        await quitting(m, window, out)
        print("DONE")
        fflush(stdout)
        NSApp.terminate(nil)
        print("FAIL app did not quit without changes")
    }
}
#endif
