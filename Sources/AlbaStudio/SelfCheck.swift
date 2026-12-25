#if DEBUG
import AppKit
import AlbaCore

@MainActor
enum SelfCheck {
    static func runIfRequested(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["ALBA_CHECK_OUT"], let samples = env["ALBA_CHECK_SAMPLES"], env["ALBA_HOME"] != nil else { return }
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
            expect("slider edits photo", abs(m.live.settings.manual.exposure - 1.5) < 0.01)
            m.undo()
            await wait(0.3)
            expect("slider follows undo", abs(s.doubleValue - m.live.settings.manual.exposure) < 0.01)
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
        if let old = ProcessInfo.processInfo.environment["ALBA_CHECK_SESSION"] {
            await wait(0.5)
            let count = (try? Session.load(URL(fileURLWithPath: old)))?.photos.count
            m.openSession(URL(fileURLWithPath: old))
            expect("older session opens, \(count ?? -1) photos", count != nil && m.session.photos.count == count && m.session.folder == old)
            await snap("11-older-session")
        }
        print("DONE")
        NSApp.terminate(nil)
    }
}
#endif
