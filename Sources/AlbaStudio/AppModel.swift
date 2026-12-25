import AppKit
import CoreImage
import SwiftUI
import AlbaCore

enum Tool: String, CaseIterable, Identifiable {
    case camera, light, preset, effects, crop, frame, info
    var id: String { rawValue }
    var title: String {
        switch self {
        case .camera: "Máy ảnh"
        case .light: "Ánh sáng"
        case .preset: "Preset"
        case .effects: "Hiệu ứng"
        case .crop: "Cắt, cân"
        case .frame: "Khung"
        case .info: "Thông tin"
        }
    }
    var icon: String {
        switch self {
        case .camera: "camera"
        case .light: "slider.horizontal.3"
        case .preset: "camera.filters"
        case .effects: "sparkles"
        case .crop: "crop.rotate"
        case .frame: "photo.artframe"
        case .info: "info.circle"
        }
    }
}

enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { ["system": "Theo hệ thống", "light": "Sáng", "dark": "Tối"][rawValue]! }
    var icon: String { ["system": "circle.lefthalf.filled", "light": "sun.max", "dark": "moon"][rawValue]! }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct ExportProgress {
    var total = 0
    var done = 0
    var running = false
    var folder: URL?
    var problems: [String] = []
    var notes: [String] = []
}

@MainActor
@Observable
final class AppModel {
    var session: Session
    var selection: Set<UUID> = []
    var focus: UUID?
    var editingDefaults = false
    var tool: Tool = .camera
    var grid = false
    var showOriginal = false { didSet { refresh() } }
    var showClipping = false { didSet { refresh() } }
    var actualSize = false { didSet { loadFull() } }
    var followNew = true
    var preview: CGImage?
    var fullImage: CGImage?
    var histogram = Histogram()
    var rendering = false
    var thumbnails: [UUID: CGImage] = [:]
    var broken: Set<UUID> = []
    var toast: String?
    var watching: URL?
    var export = ExportProgress()
    var exportOptions = ExportOptions() { didSet { store(exportOptions, "exportOptions") } }
    var showExport = false
    var showSession = false
    var importing = 0
    var clipboard: EditSettings?
    var pasteWarning = false
    var presets: [Preset] = []
    var frames: [FrameTemplate] = []
    var theme: Theme { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme"); NSApp.appearance = theme.appearance } }
    var panelOnLeft: Bool { didSet { UserDefaults.standard.set(panelOnLeft, forKey: "panelOnLeft") } }

    let camera = CameraService()
    let output = OutputController()
    @ObservationIgnored let pipeline = RenderPipeline()
    @ObservationIgnored let presetStore: PresetStore
    @ObservationIgnored let frameStore: FrameStore
    @ObservationIgnored let library: URL
    @ObservationIgnored private var frameImages: [String: CIImage] = [:]
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var fullTask: Task<Void, Never>?
    @ObservationIgnored private var thumbTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var exportCancelled = false
    @ObservationIgnored private var undoStack: [(key: String, time: Date, photos: [UUID: EditSettings], defaults: EditSettings)] = []
    @ObservationIgnored private var redoStack: [(photos: [UUID: EditSettings], defaults: EditSettings)] = []
    @ObservationIgnored private let backupQueue = DispatchQueue(label: "backup", qos: .utility)
    @ObservationIgnored private var anchor: UUID?

    init() {
        let fm = FileManager.default
        let root = ProcessInfo.processInfo.environment["ALBA_HOME"].map { URL(fileURLWithPath: $0) }
        let support = (root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]).appendingPathComponent("Alba Studio")
        library = root?.appendingPathComponent("Sessions") ?? fm.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Alba Studio")
        presetStore = PresetStore(folder: support.appendingPathComponent("Presets"))
        frameStore = FrameStore(folder: support.appendingPathComponent("Frames"))
        let d = UserDefaults.standard
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        panelOnLeft = d.bool(forKey: "panelOnLeft")
        if let data = d.data(forKey: "exportOptions"), let o = try? JSONDecoder().decode(ExportOptions.self, from: data) { exportOptions = o }
        let last = root == nil ? d.string(forKey: "lastSession") : nil
        if let last, let s = try? Session.load(URL(fileURLWithPath: last)) { session = s } else {
            session = Self.makeSession(named: Self.defaultName, in: library)
        }
        presets = presetStore.all
        frames = frameStore.templates
        focus = session.photos.last?.id
        selection = focus.map { [$0] } ?? []
        save()
    }

    static var defaultName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "Phiên " + f.string(from: Date())
    }

    static func makeSession(named name: String, in library: URL) -> Session {
        let safe = FileNaming.safe(name)
        var folder = library.appendingPathComponent(safe)
        var i = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = library.appendingPathComponent("\(safe) (\(i))")
            i += 1
        }
        return Session(name: folder.lastPathComponent, folder: folder)
    }

    func start() {
        NSApp.appearance = theme.appearance
        camera.onFile = { [weak self] name, data in self?.receive(name, .camera) { try data.write(to: $0, options: .atomic) } }
        camera.onDownloaded = { [weak self] name, url in
            self?.receive(name, .camera) { try FileManager.default.moveItem(at: url, to: $0) }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        camera.onError = { [weak self] in self?.say($0) }
        camera.start()
        output.start(model: self)
        session.photos.forEach { refreshThumbnail($0.id) }
        session.photos.filter { $0.analysis == nil }.forEach { inspect($0.id) }
        refresh()
    }

    var photo: Photo? { focus.flatMap { id in session.photos.first { $0.id == id } } }
    func index(_ id: UUID) -> Int? { session.photos.firstIndex { $0.id == id } }
    var targets: [UUID] { selection.isEmpty ? (focus.map { [$0] } ?? []) : session.photos.map(\.id).filter(selection.contains) }
    var usesDefaults: Bool { editingDefaults || photo == nil }
    var settings: EditSettings { usesDefaults ? session.defaults : photo!.settings }

    private func store<T: Encodable>(_ value: T, _ key: String) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) }
    }

    func say(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    func save() {
        do {
            try session.save()
            if ProcessInfo.processInfo.environment["ALBA_HOME"] == nil { UserDefaults.standard.set(session.folder, forKey: "lastSession") }
        } catch { say("Không lưu được phiên chụp: \(error.localizedDescription)") }
    }

    func saveSoon() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { save() }
        }
    }

    func request(_ settings: EditSettings, _ analysis: PhotoAnalysis?) -> RenderRequest {
        let preset = presets.first { $0.id == settings.presetID }
        let template = settings.frame.kind == .png ? frames.first { $0.id == settings.frame.templateID } : nil
        var overlay: CIImage?
        if let template {
            overlay = frameImages[template.id] ?? CIImage(contentsOf: frameStore.url(template))
            frameImages[template.id] = overlay
        }
        return RenderRequest(settings: settings, analysis: analysis ?? PhotoAnalysis(), preset: preset, lut: presetStore.lut(for: preset),
                             template: template, frameImage: overlay)
    }

    var previewSize: CGFloat { max(2200, output.pixelSize) }

    func refresh() {
        guard let p = photo else {
            preview = nil
            histogram = Histogram()
            return
        }
        rendering = true
        pipeline.preview("main", p.url, request(p.settings, p.analysis), size: previewSize, original: showOriginal, clipping: showClipping) { [weak self] result in
            guard let self, focus == p.id else { return }
            rendering = false
            switch result {
            case let .success(r):
                preview = r.display
                histogram = r.histogram
                broken.remove(p.id)
                output.offer(r.clean, photo: p.id, latest: session.photos.last?.id)
            case .failure:
                preview = nil
                broken.insert(p.id)
            }
        }
        refreshOutput()
        loadFull()
    }

    func refreshOutput() {
        guard output.isOn, output.mode == .latest, let last = session.photos.last, last.id != focus else { return }
        pipeline.preview("output", last.url, request(last.settings, last.analysis), size: previewSize, original: false, clipping: false) { [weak self] result in
            if case let .success(r) = result { self?.output.offer(r.clean, photo: last.id, latest: last.id) }
        }
    }

    private func loadFull() {
        fullTask?.cancel()
        guard actualSize, let p = photo else { fullImage = nil; return }
        fullTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            pipeline.full(p.url, request(p.settings, p.analysis)) { [weak self] image in
                guard let self, focus == p.id, actualSize else { return }
                fullImage = image
            }
        }
    }

    func refreshThumbnail(_ id: UUID, delay: UInt64 = 0) {
        thumbTasks[id]?.cancel()
        thumbTasks[id] = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled, let i = index(id) else { return }
            let p = session.photos[i]
            pipeline.thumbnail(p.url, request(p.settings, p.analysis)) { [weak self] image in
                if let image { self?.thumbnails[id] = image } else { self?.broken.insert(id) }
            }
        }
    }

    private func inspect(_ id: UUID) {
        guard let i = index(id) else { return }
        let folder = session.folder
        pipeline.inspect(session.photos[i].url) { [weak self] info, analysis in
            guard let self, session.folder == folder, let i = index(id) else { return }
            session.photos[i].info = info
            session.photos[i].analysis = analysis
            if analysis == nil { broken.insert(id) }
            refreshThumbnail(id)
            if focus == id { refresh() } else { refreshOutput() }
            saveSoon()
        }
    }

    func receive(_ name: String, _ source: PhotoSource, place: (URL) throws -> Void) {
        let original = name as NSString
        let ext = original.pathExtension.lowercased()
        let raw = ImageLoader.rawExtensions.contains(ext)
        let pair = source == .library ? nil : session.photos.lastIndex {
            ($0.originalName as NSString).deletingPathExtension.lowercased() == original.deletingPathExtension.lowercased()
                && $0.isRAW != raw && $0.source == source && Date().timeIntervalSince($0.added) < 120
        }
        do {
            try FileManager.default.createDirectory(at: session.originals, withIntermediateDirectories: true)
            let stem: String
            if let pair { stem = session.photos[pair].url.deletingPathExtension().lastPathComponent } else {
                session.counter += 1
                stem = FileNaming.expand(session.namePattern, session: session.name, original: name, date: Date(), number: session.counter)
            }
            let url = FileNaming.unique(session.originals, stem, ext.isEmpty ? "jpg" : ext)
            try place(url)
            if let pair {
                let id = session.photos[pair].id
                if raw {
                    session.photos[pair].path = url.path
                    session.photos[pair].originalName = name
                    inspect(id)
                }
                backup(url, id)
            } else {
                if source != .library { session.shots += 1 }
                add([Photo(url: url, originalName: name, source: source, settings: session.defaults)], select: followNew || photo == nil)
                backup(url, session.photos.last!.id)
            }
        } catch { say("Không lưu được \(name): \(error.localizedDescription)") }
    }

    private func backup(_ url: URL, _ id: UUID) {
        guard let path = session.backupFolder, let i = index(id) else { return }
        session.photos[i].backup = .pending
        let name = session.name
        backupQueue.async {
            let result = Result { try Backup.copy(url, to: URL(fileURLWithPath: path), session: name) }
            DispatchQueue.main.async { [weak self] in
                guard let self, let i = index(id) else { return }
                switch result {
                case .success: session.photos[i].backup = .done
                case let .failure(e):
                    session.photos[i].backup = .failed
                    say("Sao lưu lỗi: \(e.localizedDescription)")
                }
                saveSoon()
            }
        }
    }

    func setBackup(_ url: URL?) {
        session.backupFolder = url?.path
        if url != nil { retryBackup() }
        saveSoon()
    }

    func retryBackup() {
        for p in session.photos where p.backup != .done && p.path.hasPrefix(session.folder) { backup(p.url, p.id) }
    }

    private func add(_ photos: [Photo], select: Bool) {
        session.photos += photos
        photos.forEach { inspect($0.id) }
        if select, let last = photos.last {
            focus = last.id
            selection = photos.count > 1 ? Set(photos.map(\.id)) : [last.id]
            anchor = last.id
        }
        refresh()
        saveSoon()
    }

    func importFiles(_ urls: [URL]) {
        var files: [URL] = []
        for u in urls {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if dir.boolValue {
                let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                files += (all?.allObjects as? [URL] ?? []).filter(ImageLoader.isImage).sorted { $0.path < $1.path }
            } else if ImageLoader.isImage(u) { files.append(u) }
        }
        let existing = Set(session.photos.map(\.path))
        let fresh = files.filter { !existing.contains($0.path) }
        guard !fresh.isEmpty else { return say(files.isEmpty ? "Không có ảnh nào đọc được" : "Các ảnh này đã có trong phiên") }
        add(fresh.map { Photo(url: $0, originalName: $0.lastPathComponent, source: .folder, settings: session.defaults) }, select: true)
        if fresh.count > 1 { grid = true }
        say("Đã thêm \(fresh.count) ảnh")
    }

    func chooseFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.prompt = "Thêm ảnh"
        if p.runModal() == .OK { importFiles(p.urls) }
    }

    func chooseFolder(_ prompt: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = prompt
        return p.runModal() == .OK ? p.url : nil
    }

    func watch(_ url: URL?) {
        watcher?.stop()
        watcher = nil
        watching = url
        guard let url else { return }
        if url.standardizedFileURL.path.hasPrefix(session.folderURL.standardizedFileURL.path) {
            watching = nil
            return say("Hãy chọn thư mục nằm ngoài phiên chụp")
        }
        let w = FolderWatcher(folder: url)
        w.start { files in
            DispatchQueue.main.async { [weak self] in
                files.forEach { f in self?.receive(f.lastPathComponent, .folder) { try FileManager.default.copyItem(at: f, to: $0) } }
            }
        }
        watcher = w
    }

    func select(_ id: UUID, command: Bool = false, shift: Bool = false) {
        if shift, let a = anchor.flatMap(index), let b = index(id) {
            selection = Set(session.photos[min(a, b)...max(a, b)].map(\.id))
        } else if command {
            if selection.contains(id) && selection.count > 1 {
                selection.remove(id)
                if focus == id { focus = session.photos.last { selection.contains($0.id) }?.id }
                refresh()
                return
            }
            selection.insert(id)
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
        focus = id
        fullImage = nil
        refresh()
    }

    func step(_ delta: Int) {
        guard let i = focus.flatMap(index), session.photos.indices.contains(i + delta) else { return }
        select(session.photos[i + delta].id)
    }

    func selectAll() { selection = Set(session.photos.map(\.id)) }

    private func snapshot(_ key: String) {
        let now = Date()
        if let last = undoStack.last, last.key == key, now.timeIntervalSince(last.time) < 0.8 {
            undoStack[undoStack.count - 1].time = now
            return
        }
        undoStack.append((key, now, Dictionary(uniqueKeysWithValues: targets.compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
    }

    private func restore(_ photos: [UUID: EditSettings], _ defaults: EditSettings) {
        for (id, s) in photos {
            guard let i = index(id) else { continue }
            session.photos[i].settings = s
            refreshThumbnail(id)
        }
        session.defaults = defaults
        refresh()
        saveSoon()
    }

    func undo() {
        guard let u = undoStack.popLast() else { return }
        redoStack.append((Dictionary(uniqueKeysWithValues: u.photos.keys.compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
        restore(u.photos, u.defaults)
    }

    func redo() {
        guard let r = redoStack.popLast() else { return }
        undoStack.append(("redo", .distantPast, Dictionary(uniqueKeysWithValues: r.photos.keys.compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
        restore(r.photos, r.defaults)
    }

    func edit(_ key: String, _ change: (inout EditSettings) -> Void) {
        snapshot(key)
        if usesDefaults { change(&session.defaults) } else {
            for id in targets {
                guard let i = index(id) else { continue }
                change(&session.photos[i].settings)
                session.photos[i].edited = true
                refreshThumbnail(id, delay: 250_000_000)
            }
            refresh()
        }
        saveSoon()
    }

    func binding<T>(_ path: WritableKeyPath<EditSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { v in self.edit("\(path)") { $0[keyPath: path] = v } })
    }

    func copyEdits() {
        clipboard = photo?.settings
        say("Đã chép chỉnh sửa. Chọn ảnh khác rồi bấm Dán.")
    }

    func pasteEdits(confirmed: Bool = false) {
        guard let c = clipboard else { return }
        if !confirmed && targets.contains(where: { id in index(id).map { session.photos[$0].edited } ?? false }) {
            pasteWarning = true
            return
        }
        edit("paste\(Date())") { s in
            let angle = s.manualAngle, mode = s.levelMode
            s = c
            if c.levelMode == .manual { s.levelMode = mode; s.manualAngle = angle }
        }
    }

    func resetEdits() { edit("reset\(Date())") { $0 = EditSettings() } }

    func useForNew() {
        guard let p = photo else { return }
        snapshot("defaults")
        var s = p.settings
        if s.levelMode == .manual { s.levelMode = .auto; s.manualAngle = 0 }
        s.crop.offsetX = 0
        s.crop.offsetY = 0
        session.defaults = s
        saveSoon()
        say("Ảnh mới sẽ tự dùng chỉnh sửa này")
    }

    func removeSelected() {
        let ids = Set(targets)
        let next = focus.flatMap(index).flatMap { i in session.photos[(i + 1)...].first { !ids.contains($0.id) }?.id }
        session.photos.removeAll { ids.contains($0.id) }
        ids.forEach { thumbnails[$0] = nil }
        focus = next ?? session.photos.last?.id
        selection = focus.map { [$0] } ?? []
        refresh()
        saveSoon()
        say("Đã bỏ \(ids.count) ảnh khỏi phiên. File gốc vẫn còn trên máy.")
    }

    func importPresets() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.message = "Chọn preset .xmp, .dng hoặc LUT .cube"
        p.prompt = "Nhập"
        if p.runModal() == .OK { importPresets(p.urls) }
    }

    func importPresets(_ urls: [URL]) {
        var ok = 0
        var last: Preset?
        for u in urls {
            do {
                last = try presetStore.importFile(u)
                ok += 1
            } catch { say("\(u.lastPathComponent): \(error.localizedDescription)") }
        }
        presets = presetStore.all
        if ok > 0 { say(last?.ignored.isEmpty == false && ok == 1 ? "Đã nhập \(last!.name). Bỏ qua: \(last!.ignored.joined(separator: ", "))" : "Đã nhập \(ok) preset") }
    }

    func savePreset(named name: String) {
        guard let p = photo, !name.isEmpty else { return }
        let base = presets.first { $0.id == p.settings.presetID }
        let r = Adjustments.resolve(auto: nil, preset: base?.adjustments.scaled(p.settings.presetAmount), presetReplacesAuto: false, manual: p.settings.manual)
        var new = Preset(name: name, adjustments: r)
        do {
            if let f = base?.lutFile {
                let file = UUID().uuidString + ".cube"
                try FileManager.default.copyItem(at: presetStore.folder.appendingPathComponent(f), to: presetStore.folder.appendingPathComponent(file))
                new.lutFile = file
            }
            try presetStore.save(new)
            presets = presetStore.all
            say("Đã lưu preset \(name)")
        } catch { say(error.localizedDescription) }
    }

    func rename(_ preset: Preset, to name: String) {
        guard !name.isEmpty else { return }
        var p = preset
        p.name = name
        try? presetStore.save(p)
        presets = presetStore.all
    }

    func delete(_ preset: Preset) {
        try? presetStore.delete(preset.id)
        presets = presetStore.all
        if session.defaults.presetID == preset.id { session.defaults.presetID = nil }
        for i in session.photos.indices where session.photos[i].settings.presetID == preset.id {
            session.photos[i].settings.presetID = nil
            refreshThumbnail(session.photos[i].id)
        }
        refresh()
        saveSoon()
    }

    func importFrame() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png]
        p.prompt = "Thêm khung"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            let t = try frameStore.importPNG(u)
            frames = frameStore.templates
            edit("frame") { $0.frame.kind = .png; $0.frame.templateID = t.id }
        } catch { say(error.localizedDescription) }
    }

    func delete(_ frame: FrameTemplate) {
        try? frameStore.delete(frame.id)
        frames = frameStore.templates
        frameImages[frame.id] = nil
        func clear(_ s: inout EditSettings) { if s.frame.templateID == frame.id { s.frame = FrameSettings() } }
        clear(&session.defaults)
        for i in session.photos.indices where session.photos[i].settings.frame.templateID == frame.id {
            clear(&session.photos[i].settings)
            refreshThumbnail(session.photos[i].id)
        }
        refresh()
        saveSoon()
    }

    var savedSessions: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return all.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("session.json").path) && $0.path != session.folder }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func open(_ s: Session) {
        saveTask?.cancel()
        save()
        watch(nil)
        session = s
        thumbnails = [:]
        broken = []
        undoStack = []
        redoStack = []
        editingDefaults = false
        preview = nil
        fullImage = nil
        focus = s.photos.last?.id
        selection = focus.map { [$0] } ?? []
        save()
        s.photos.forEach { refreshThumbnail($0.id) }
        s.photos.filter { $0.analysis == nil }.forEach { inspect($0.id) }
        refresh()
    }

    func newSession(_ name: String) {
        var s = Self.makeSession(named: name.isEmpty ? Self.defaultName : name, in: library)
        s.defaults = session.defaults
        s.backupFolder = session.backupFolder
        s.namePattern = session.namePattern
        open(s)
    }

    func openSession(_ url: URL) {
        do { open(try Session.load(url)) } catch { say("Không mở được phiên: \(error.localizedDescription)") }
    }

    func runExport(_ ids: [UUID], to folder: URL) {
        let photos = session.photos.filter { ids.contains($0.id) }
        guard !photos.isEmpty, !export.running else { return }
        let jobs = photos.enumerated().map { ($0.offset + 1, $0.element, request($0.element.settings, $0.element.analysis)) }
        let options = exportOptions, renderer = pipeline.renderer, name = session.name
        exportCancelled = false
        export = ExportProgress(total: jobs.count, running: true, folder: folder)
        Task {
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
                export.running = false
                export.problems = [error.localizedDescription]
                return
            }
            for (number, p, r) in jobs {
                if exportCancelled { break }
                let outcome = await Task.detached(priority: .userInitiated) { () -> (String?, String?) in
                    autoreleasepool {
                        do {
                            let stem = FileNaming.expand(options.pattern, session: name, original: p.name, date: p.info.captured ?? p.added, number: number)
                            let url = FileNaming.unique(folder, stem, options.format.ext)
                            try Exporter.export(p.url, request: r, options: options, to: url, renderer: renderer)
                            if options.writeSidecar && p.isRAW {
                                let written = try Sidecar.write(for: p.url, request: r, replace: options.replaceSidecar)
                                if !written { return (nil, "\(p.name): giữ file .xmp đã có") }
                            }
                            return (nil, nil)
                        } catch { return ("\(p.name): \(error.localizedDescription)", nil) }
                    }
                }.value
                if let e = outcome.0 { export.problems.append(e) }
                if let n = outcome.1 { export.notes.append(n) }
                export.done += 1
            }
            export.running = false
            say(exportCancelled ? "Đã dừng xuất, xong \(export.done)/\(export.total)" : "Đã xuất \(export.total - export.problems.count)/\(export.total) ảnh")
        }
    }

    func cancelExport() { exportCancelled = true }
}
