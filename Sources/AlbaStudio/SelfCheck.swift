#if DEBUG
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
        if env["ALBA_CHECK_ONLY"] == "keys" {
            Task { await onlyKeys(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
            return
        }
        if env["ALBA_CHECK_ONLY"] == "spots" {
            Task { await onlySpots(model, URL(fileURLWithPath: out), URL(fileURLWithPath: samples)) }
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
        m.canvas.setCenter(m.viewCenter)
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
            await until("100 percent ready") { m.canvas.contentSize.width > 4000 && !m.sharpening }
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
        await until("100 percent view") { m.frameCount > zoomStart && m.canvas.contentSize.width > 4000 && !m.sharpening }
        save(await pixels(), out.appendingPathComponent("08-zoom.png"))
        m.actualSize = false

        if let window {
            let fitted = await pixels()
            func under(_ p: CGPoint) -> CGPoint { let r = m.canvas.imageRect; return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
            let r = m.canvas.imageRect, spot = CGPoint(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.65)
            var drift = 0.0, sizes: [CGFloat] = []
            var target: CGPoint?
            for _ in 0..<18 {
                m.canvas.onZoom?(1.25, spot)
                await wait(0.12)
                sizes.append(m.canvas.imageRect.width)
                if m.canvas.imageRect.width > m.canvas.viewPixels.width * 1.8, m.canvas.imageRect.height > m.canvas.viewPixels.height * 1.8 {
                    let u = under(spot)
                    if let target { drift = max(drift, abs(u.x - target.x) * m.canvas.imageRect.width, abs(u.y - target.y) * m.canvas.imageRect.height) }
                    target = u
                }
            }
            expect("zoom grows, stops at 400%", zip(sizes, sizes.dropFirst()).allSatisfy { $0 <= $1 + 1 } && abs(m.zoomScale - 4) < 0.001)
            expect("zoom keeps the spot under the cursor, off by \(String(format: "%.1f", drift)) px", drift < 3)
            await until("zoom is sharp") { !m.sharpening }
            save(await pixels(), out.appendingPathComponent("19-zoom-400.png"))
            m.canvas.onZoom?(0.2, spot)
            await wait(0.6)
            save(await pixels(), out.appendingPathComponent("19-zoom-80.png"))
            await snap("19-zoom-ui")
            for _ in 0..<12 { m.canvas.onZoom?(0.7, spot) }
            expect("zooming out returns to fit", !m.actualSize)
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
