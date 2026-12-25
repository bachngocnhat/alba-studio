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

    private static func run(_ m: AppModel, _ out: URL, _ samples: URL) async {
        setvbuf(stdout, nil, _IONBF, 0)
        await wait(1)
        let window = NSApp.windows.first { $0.canBecomeMain }
        let fm = FileManager.default
        func snap(_ name: String) async { await wait(0.6); shot(window, out.appendingPathComponent(name + ".png")) }

        m.theme = .dark
        await snap("00-empty")
        m.importFiles([samples])
        await until("analysis") { m.session.photos.allSatisfy { $0.analysis != nil } }
        await until("thumbnails") { m.thumbnails.count == m.session.photos.count }
        for p in m.session.photos { print("     \(p.name) angle=\(p.analysis!.detectedAngle ?? 0) sure=\(p.analysis!.levelConfident) ev=\(p.analysis!.auto.exposure)") }
        await snap("01-grid-dark")
        m.grid = false
        m.select(m.session.photos.first { $0.name.hasPrefix("e_") }!.id)
        await until("preview") { m.preview != nil && !m.rendering }
        m.tool = .light
        await snap("02-light-dark")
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
        m.panelOnLeft = false
        m.theme = .dark
        m.tool = .effects
        await snap("06-effects-dark")
        m.tool = .info
        await snap("07-info-dark")
        m.tool = .camera
        await snap("08-camera-dark")

        let start = Date()
        let old = m.preview
        m.edit("speed") { $0.manual.contrast = 33 }
        await until("slider to screen", 3) { m.preview !== old }
        print(String(format: "     latency %.0f ms", Date().timeIntervalSince(start) * 1000))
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

        m.actualSize = true
        await until("100 percent view") { m.fullImage != nil }
        m.actualSize = false

        let backup = out.appendingPathComponent("backup"), watch = out.appendingPathComponent("watch")
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try? fm.createDirectory(at: watch, withIntermediateDirectories: true)
        m.setBackup(backup)
        m.useForNew()
        m.watch(watch)
        let before = m.session.photos.count
        let first = try! fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil).first { $0.pathExtension == "jpg" }!
        try? fm.copyItem(at: first, to: watch.appendingPathComponent("DSC00100.JPG"))
        await until("watched photo appears") { m.session.photos.count == before + 1 }
        await until("watched photo on screen") { m.focus == m.session.photos.last?.id && m.preview != nil && !m.rendering }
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
        if let d = m.output.displays.first(where: { !$0.isMainWindow }) {
            m.output.toggle(d.id)
            await until("external display shows photo") { m.output.isOn && m.output.image != nil }
            await wait(0.5)
            let w = NSApp.windows.first { $0.title == "Alba Studio Output" }
            print("     output=\(w?.frame ?? .zero) on=\(w?.screen?.frame ?? .zero) main=\(window?.frame ?? .zero) on=\(window?.screen?.frame ?? .zero) screens=\(NSScreen.screens.map(\.frame))")
            expect("covers whole screen", w?.frame == w?.screen?.frame && w?.screen !== window?.screen)
            shot(w, out.appendingPathComponent("09-external.png"))
            let shown = m.output.image
            m.output.mode = .hold
            m.select(m.session.photos[0].id)
            await wait(0.8)
            expect("hold keeps image", m.output.image === shown)
            m.output.mode = .selected
            await until("follows selection") { m.output.image !== shown }
            m.showClipping = true
            await wait(0.6)
            expect("clipping marks stay off external", m.output.image !== m.preview)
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
        print("DONE")
        NSApp.terminate(nil)
    }
}
#endif
