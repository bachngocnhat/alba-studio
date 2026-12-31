import CoreImage
import SwiftUI
import AlbaCore

enum Tool: String, CaseIterable, Identifiable {
    case camera, light, preset, effects, crop, frame, info
    var id: String { rawValue }
    var title: String {
        switch self {
        case .camera: tr("Máy ảnh", "Camera")
        case .light: tr("Ánh sáng", "Light")
        case .preset: "Preset"
        case .effects: tr("Hiệu ứng", "Effects")
        case .crop: tr("Cắt, cân", "Crop")
        case .frame: tr("Khung", "Frame")
        case .info: tr("Thông tin", "Info")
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
    var key: String { String(Self.allCases.firstIndex(of: self)! + 1) }
}

enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { ["system": tr("Theo hệ thống", "System"), "light": tr("Sáng", "Light"), "dark": tr("Tối", "Dark")][rawValue]! }
    var icon: String { ["system": "circle.lefthalf.filled", "light": "sun.max", "dark": "moon"][rawValue]! }
    #if os(macOS)
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
    #endif
}

enum Language: String, CaseIterable, Identifiable {
    case system, vietnamese, english
    var id: String { rawValue }
    var title: String { self == .system ? tr("Theo hệ thống", "System") : self == .vietnamese ? "Tiếng Việt" : "English" }

    var isEnglish: Bool {
        guard self == .system else { return self == .english }
        let list = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? Locale.preferredLanguages
        return !(list.first { $0.hasPrefix("vi") || $0.hasPrefix("en") }?.hasPrefix("vi") ?? false)
    }

    func apply() {
        Lang.english = isEnglish
        if self == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([isEnglish ? "en" : "vi"], forKey: "AppleLanguages") }
    }
}

struct ExportProgress {
    var total = 0
    var done = 0
    var running = false
    var folder: URL?
    var problems: [String] = []
    var notes: [String] = []
    /// The pictures written so far.
    var files: [URL] = []
}

@MainActor
@Observable
final class LiveEdit {
    var settings = EditSettings()
}

@MainActor
@Observable
final class AppModel {
    var session: Session
    var selection: Set<UUID> = []
    var focus: UUID?
    var editingDefaults = false { didSet { flush(); syncLive(); updateMarks() } }
    var tool: Tool = .camera { didSet { if tool != .light { stopPicking(); stopChoosing(); stopBrushing() }; if tool != .effects { stopSpotting() }; if tool == .preset { arrowsOnPhotos = false }; previews.update(self) } }
    let previews = PresetPreviews()
    /// Subjects are being chosen by clicking the photo.
    var choosing = false { didSet { if choosing != oldValue { updateMarks(); draw(fast: false) } } }
    @ObservationIgnored var partsCache: (data: Data, parts: SubjectParts)?
    var picking = false { didSet { updateMarks() } }
    let brush = BrushTool()
    var brushing = false { didSet { if brushing != oldValue { updateMarks(); draw(fast: false) } } }
    func redrawBrush() { draw(fast: false) }
    var spotting = false { didSet { updateMarks() } }
    var spotSize = 50.0 { didSet { updateMarks() } }
    var grid = false
    /// With the presets open, ↑ and ↓ belong to what was clicked last: the photos or the presets.
    @ObservationIgnored var arrowsOnPhotos = true
    @ObservationIgnored var gridColumns = 1
    /// Photos that are taken out of the session once the user agrees.
    private(set) var removing: Set<UUID> = []
    var removeWarning = false
    /// iPad: a tap adds a photo to the selection, or takes it out.
    var selecting = false
    /// iPhone: the photos whose cells are on screen.
    @ObservationIgnored var shownCells: Set<UUID> = []
    /// iPad: the panel is folded away to leave more room for the photo.
    var panelHidden = false
    /// iPad: the photo library is open to add photos.
    var pickPhotos = false
    /// iPad: the photo library is open to choose sample photos for a preset.
    var pickSamples = false
    /// iPad: exported pictures also go to the photo library.
    var exportToPhotos = UserDefaults.standard.bool(forKey: "exportToPhotos") { didSet { UserDefaults.standard.set(exportToPhotos, forKey: "exportToPhotos") } }
    var showOriginal = false {
        didSet {
            canvas.compare = showOriginal ? .off : compare
            refresh()
        }
    }
    var holdOriginal = false {
        didSet {
            guard holdOriginal != oldValue else { return }
            canvas.compare = holdOriginal || showOriginal ? .off : compare
            draw(fast: false)
        }
    }
    var compare = CompareMode.off {
        didSet {
            canvas.compare = showOriginal ? .off : compare
            refresh()
        }
    }
    #if os(macOS)
    @ObservationIgnored private let holdKey = HoldKey()
    #endif
    var showClipping = false { didSet { refresh() } }
    private(set) var zoomScale: CGFloat = 1
    @ObservationIgnored private var zoomed = false
    /// The rest of the window learns about a changed `zoomed` when the photo stands still.
    @ObservationIgnored private var zoomedUnseen = false
    @ObservationIgnored private var zoomTask: Task<Void, Never>?
    private(set) var presetSteps = 0
    var closedPresets: Set<String> = []
    /// A suggested preset is in the list twice. Tells which of the two rows was used last.
    @ObservationIgnored private var onSuggestion = true
    var actualSize: Bool {
        get {
            access(keyPath: \.actualSize)
            return zoomed
        }
        set {
            withMutation(keyPath: \.actualSize) { zoomed = newValue }
            zoomedUnseen = false
            zoomTask?.cancel()
            zoomScale = 1
            viewCenter = CGPoint(x: 0.5, y: 0.5)
            canvas.panning = newValue
            refresh()
        }
    }
    var followNew = true
    var hasFrame = false
    var sharpening = false
    var histogram = Histogram()
    var savedSessions: [URL] = []
    let thumbnails = ThumbStore()
    var broken: Set<UUID> = []
    var toast: String?
    var watching: URL?
    var export = ExportProgress()
    var exportOptions = ExportOptions() { didSet { store(exportOptions, "exportOptions") } }
    var exportFolder: URL? { didSet { UserDefaults.standard.set(exportFolder?.path, forKey: "exportFolder") } }
    var exportTarget: URL { exportFolder ?? session.exports }
    var exportFolderMissing: Bool {
        guard let exportFolder else { return false }
        var isDirectory: ObjCBool = false
        return !(FileManager.default.fileExists(atPath: exportFolder.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    }
    var showExport = false { didSet { if showExport && !oldValue && !export.running { export = ExportProgress() } } }
    var showSession = false
    var collage: CollageEditor?
    var importing = 0
    var clipboard: EditSettings?
    var pasteWarning = false
    var presets: [Preset] = []
    private(set) var favorites: Set<String> = []
    private(set) var matching = false
    private(set) var learning = false
    var frames: [FrameTemplate] = []
    var theme: Theme { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme"); applyTheme() } }
    var language: Language {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            language.apply()
            presets = presetStore.all
            localizePatterns()
            toast = nil
        }
    }
    var filmstrip = StripPlace.stored("filmstrip", .left) { didSet { UserDefaults.standard.set(filmstrip.rawValue, forKey: "filmstrip") } }
    var panelOnLeft: Bool { didSet { UserDefaults.standard.set(panelOnLeft, forKey: "panelOnLeft") } }

    let camera = CameraService()
    let output = OutputController()
    let live = LiveEdit()
    @ObservationIgnored let pipeline: RenderPipeline
    @ObservationIgnored let engine: LiveEngine
    @ObservationIgnored let canvas: PhotoCanvas
    @ObservationIgnored private(set) var frameCount = 0
    @ObservationIgnored var viewCenter = CGPoint(x: 0.5, y: 0.5)
    @ObservationIgnored private var pending: [UUID: EditSettings] = [:]
    @ObservationIgnored private var pendingDefaults: EditSettings?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "session.save", qos: .utility)
    @ObservationIgnored let presetStore: PresetStore
    @ObservationIgnored let frameStore: FrameStore
    @ObservationIgnored let library: URL
    @ObservationIgnored private var frameImages: [String: CIImage] = [:]
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var thumbTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var exportCancelled = false
    @ObservationIgnored private var undoStack: [(key: String, time: Date, photos: [UUID: EditSettings], defaults: EditSettings)] = []
    @ObservationIgnored private var redoStack: [(photos: [UUID: EditSettings], defaults: EditSettings)] = []
    @ObservationIgnored private let backupQueue = DispatchQueue(label: "backup", qos: .utility)
    @ObservationIgnored private var anchor: UUID?

    init() {
        let chosen = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .system
        chosen.apply()
        language = chosen
        Renderer.wide = Device.isPhone
        let pipeline = RenderPipeline()
        let engine = LiveEngine(renderer: pipeline.renderer)
        self.pipeline = pipeline
        self.engine = engine
        canvas = PhotoCanvas(engine: engine, channel: .main, inset: Device.isPhone ? 8 : 16)
        let fm = FileManager.default
        let root = ProcessInfo.processInfo.environment["ALBA_HOME"].map { URL(fileURLWithPath: $0) }
        let support = (root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]).appendingPathComponent("Alba Studio")
        #if os(macOS)
        library = root?.appendingPathComponent("Sessions") ?? fm.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Alba Studio")
        #else
        // Shown as "Alba Studio" in the Files app.
        library = root?.appendingPathComponent("Sessions") ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        presetStore = PresetStore(folder: support.appendingPathComponent("Presets"))
        frameStore = FrameStore(folder: support.appendingPathComponent("Frames"))
        let d = UserDefaults.standard
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        panelOnLeft = d.bool(forKey: "panelOnLeft")
        if let data = d.data(forKey: "exportOptions"), let o = try? JSONDecoder().decode(ExportOptions.self, from: data) { exportOptions = o }
        let last = root == nil || Device.isPad ? d.string(forKey: "lastSession") : nil
        #if os(macOS)
        if let path = d.string(forKey: "exportFolder") { exportFolder = URL(fileURLWithPath: path) }
        session = Self.startingSession(after: last.flatMap { try? Session.load(URL(fileURLWithPath: $0)) }, in: library)
        #else
        // The system closes apps whenever it needs memory, so the iPad goes on where it was left.
        // Only the name of the session is kept, because an update moves the app's own folder.
        exportFolder = d.string(forKey: "exportFolder").flatMap(FolderAccess.reopen)
        let library = library
        session = last.flatMap { try? Session.load(library.appendingPathComponent($0)) } ?? Self.makeSession(named: Device.isPhone ? "Photos" : Self.defaultName, in: library)
        FolderAccess.restore(&session)
        #endif
        presets = presetStore.all
        favorites = presetStore.favorites
        frames = frameStore.templates
        if Device.isPhone {
            // Screens and photos of phones show more colors than sRGB.
            if d.data(forKey: "exportOptions") == nil { exportOptions.displayP3 = true }
            (pipeline.smallSize, pipeline.smallCount) = (480, 80)
            (grid, tool) = (true, .preset)
        }
        localizePatterns()
        focus = session.photos.last?.id
        selection = focus.map { [$0] } ?? []
        save()
        mark = SessionMark(session)
    }

    private func localizePatterns() {
        session.namePattern = FileNaming.localized(session.namePattern)
        exportOptions.pattern = FileNaming.localized(exportOptions.pattern)
    }

    static var defaultName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "Session " + f.string(from: Date())
    }

    static func startingSession(after last: Session?, in library: URL) -> Session {
        var s = last.flatMap { $0.photos.isEmpty && $0.shots == 0 && $0.name.hasPrefix(defaultName) ? $0 : nil } ?? makeSession(named: defaultName, in: library)
        s.defaults = EditSettings()
        if let last {
            s.backupFolder = last.backupFolder
            s.namePattern = last.namePattern
        }
        return s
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

    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        applyTheme()
        camera.onFile = { [weak self] name, data in self?.receive(name, .camera) { try data.write(to: $0, options: .atomic) } }
        camera.onDownloaded = { [weak self] name, url in
            self?.receive(name, .camera) { try FileManager.default.moveItem(at: url, to: $0) }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        camera.onError = { [weak self] in self?.say($0) }
        camera.onFound = { [pipeline] make, model in
            DispatchQueue.global(qos: .utility).async { pipeline.warmUp(WarmUp.Camera(make: make, model: model)) }
        }
        if !Device.isPhone {
            camera.start()
            output.start(model: self)
        }
        connectCanvas()
        #if os(macOS)
        holdKey.start(modifiers: { [weak self] flags in
            guard let self else { return }
            canvas.modifiersChanged()
            if flags.contains(.command), hasFrame, !grid { engine.prepareToMove() }
        }) { [weak self] on in
            guard let self, !on || (!grid && hasFrame) else { return }
            holdOriginal = on
        } hand: { [weak self] on in
            guard let self else { return false }
            guard on else {
                canvas.hand = false
                return true
            }
            guard !grid, hasFrame, !showExport, !showSession, canvas.takesSpace() else { return false }
            canvas.hand = true
            return true
        } press: { [weak self] key, onSlider, shift, again in self?.press(key, onSlider: onSlider, shift: shift, again: again) ?? false }
        #else
        startPad()
        #endif
        pipeline.warmUp(library)
        reloadSavedSessions()
        // The iPhone keeps all its photos in one place, so it draws the pictures only as they are scrolled into view.
        if !Device.isPhone { session.photos.forEach { refreshThumbnail($0.id) } }
        session.photos.filter { $0.analysis?.needsUpdate != false }.forEach { inspect($0.id) }
        refresh()
    }

    func connectCanvas() {
        engine.onReport = { [weak self] channel, report in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(report, channel) } }
        }
        canvas.onPan = { [weak self] in
            self?.pan(by: $0, stepped: $1)
        }
        canvas.onSplit = { [weak self] v, ended in
            self?.canvas.split = v
            self?.draw(fast: !ended)
        }
        canvas.onPick = { [weak self] p in
            guard let self else { return }
            if choosing { choose(at: p) } else if spotting { mark(at: p) } else { pick(at: p) }
        }
        brush.changed = { [weak self] in self?.updateMarks() }
        canvas.onPaint = { [weak self] in self?.paint($0, $1, erase: $2) }
        canvas.onZoom = { [weak self] in self?.zoom(by: $0, at: $1, smooth: $2) }
        engine.onGlideEnd = { [weak self] in DispatchQueue.main.async { self?.restSoon() } }
        #if os(macOS)
        canvas.onSmartZoom = { [weak self] in self?.actualSize.toggle() }
        #else
        canvas.onDoubleTap = { [weak self] in self?.toggleZoom(at: $0) }
        canvas.onSwipe = { [weak self] in self?.movePhoto($0 > 0 ? 124 : 123) } // The same order as the arrow keys and the list.
        #endif
        canvas.onResize = { [weak self] in self?.resized() }
        canvas.onAttach = { [weak self] in self?.draw(fast: false) }
    }

    /// A key pressed in the main window, outside of text fields. Returns whether it did something.
    func press(_ key: UInt16, onSlider: Bool = false, shift: Bool = false, again: Bool = false) -> Bool {
        guard !showExport, !showSession else { return false }
        if let shortcut = Shortcut(key, shift: shift) {
            if !again { open(shortcut) }
            return true
        }
        if shift {
            guard (123...126).contains(key), !onSlider, photo != nil else { return false }
            movePhoto(key, extend: true)
            return true
        }
        switch key {
        case 53:
            guard picking || spotting || choosing || brushing else { return false }
            stopPicking()
            stopChoosing()
            stopBrushing()
            stopSpotting()
        case 0:
            guard !session.photos.isEmpty else { return false }
            selectAll()
        case 33, 30:
            if brushing {
                brush.size = min(max(brush.size + (key == 30 ? 5 : -5), 0), 100)
                return true
            }
            guard spotting else { return false }
            spotSize = min(max(spotSize + (key == 30 ? 5 : -5), 0), 100)
        case 126, 125:
            if tool == .preset && (!arrowsOnPhotos || photo == nil) {
                stepPreset(key == 125 ? 1 : -1)
                return true
            }
            guard !onSlider, photo != nil else { return false }
            movePhoto(key)
        case 123, 124:
            guard !onSlider, photo != nil else { return false }
            movePhoto(key)
        case 51, 117:
            guard photo != nil, !picking, !spotting, !choosing, !brushing else { return false }
            if !again { askToRemove() }
        default: return false
        }
        return true
    }

    var photo: Photo? { focus.flatMap(index).map { session.photos[$0] } }
    @ObservationIgnored private var places: [UUID: Int] = [:]

    /// Asked many times per redraw, so positions are remembered and only searched again when they moved.
    func index(_ id: UUID) -> Int? {
        if let i = places[id], session.photos.indices.contains(i), session.photos[i].id == id { return i }
        places = Dictionary(session.photos.indices.map { (session.photos[$0].id, $0) }) { a, _ in a }
        return places[id]
    }
    var targets: [UUID] { selection.isEmpty ? (focus.map { [$0] } ?? []) : session.photos.map(\.id).filter(selection.contains) }
    var usesDefaults: Bool { editingDefaults || photo == nil }
    var settings: EditSettings { live.settings }

    private func syncLive() {
        let current = usesDefaults ? session.defaults : photo!.settings
        if live.settings != current { live.settings = current }
    }

    private func flush() {
        if !pending.isEmpty {
            let changes = pending
            pending = [:]
            var photos = session.photos
            for (id, s) in changes {
                guard let i = index(id) else { continue }
                photos[i].settings = s
                photos[i].edited = true
            }
            session.photos = photos
            changes.keys.forEach { refreshThumbnail($0) }
        }
        if let d = pendingDefaults {
            pendingDefaults = nil
            session.defaults = d
        }
    }

    private func settle() {
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            flush()
            draw(fast: false)
            refreshOutput()
            previews.update(self)
            saveSoon()
        }
    }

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

    @discardableResult func save() -> Bool {
        flush()
        do {
            try saveQueue.sync { try session.save() }
            if Device.isPad || ProcessInfo.processInfo.environment["ALBA_HOME"] == nil { UserDefaults.standard.set(Device.isPad ? session.folderURL.lastPathComponent : session.folder, forKey: "lastSession") }
            return true
        } catch {
            say(tr("Không lưu được phiên chụp: \(error.localizedDescription)", "Could not save the session: \(error.localizedDescription)"))
            return false
        }
    }

    @ObservationIgnored private lazy var mark = SessionMark(session)

    var hasChanges: Bool {
        flush()
        return SessionMark(session) != mark
    }

    func quitQuestion() -> QuitQuestion? {
        let changed = hasChanges, saved = save()
        if !saved && changed {
            return QuitQuestion(text: tr("Không lưu được phiên này. Đóng app bây giờ sẽ mất các thay đổi.", "This session could not be saved. Quitting now loses your changes."), urgent: true)
        }
        if export.running {
            return QuitQuestion(text: tr("Đang xuất ảnh, đã xong \(export.done)/\(export.total). Đóng app sẽ dừng việc xuất.", "Exporting photos, \(export.done) of \(export.total) done. Quitting stops the export."), urgent: true)
        }
        if session.photos.contains(where: { $0.backup == .pending }) {
            return QuitQuestion(text: tr("Đang chép ảnh sang thư mục sao lưu. Đóng app bây giờ thì có ảnh chưa được sao lưu.", "Photos are still being copied to the backup folder. If you quit now, some will not be backed up."), urgent: true)
        }
        guard changed else { return nil }
        return QuitQuestion(text: tr("Các thay đổi trong “\(session.name)” đã được lưu. Lần mở sau, app bắt đầu bằng phiên trống. Muốn làm tiếp, hãy thêm lại ảnh hoặc chọn phiên này trong mục “Mở lại phiên trước”. Các chỉnh sửa vẫn còn nguyên.",
                                     "Your changes in “\(session.name)” are saved. Next time the app starts with an empty session. To continue, add the photos again or choose this session under “Reopen a Previous Session”. Your edits will still be there."), urgent: false)
    }

    private func saveInBackground() {
        flush()
        let copy = session
        saveQueue.async {
            do { try copy.save() } catch {
                DispatchQueue.main.async { [weak self] in self?.say(tr("Không lưu được phiên chụp: \(error.localizedDescription)", "Could not save the session: \(error.localizedDescription)")) }
            }
        }
    }

    func saveSoon() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { saveInBackground() }
        }
    }

    func request(_ settings: EditSettings, _ analysis: PhotoAnalysis?, _ info: PhotoInfo?) -> RenderRequest {
        let preset = presets.first { $0.id == settings.presetID }
        let template = settings.frame.kind == .png ? frames.first { $0.id == settings.frame.templateID } : nil
        var overlay: CIImage?
        if let template {
            overlay = frameImages[template.id] ?? decoded(frameStore.url(template))
            frameImages[template.id] = overlay
        }
        return RenderRequest(settings: settings, analysis: analysis ?? PhotoAnalysis(), preset: preset, lut: presetStore.lut(for: preset),
                             template: template, frameImage: overlay, info: info)
    }

    private func decoded(_ url: URL) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    var previewSize: CGFloat {
        let wanted = max(canvas.pixelSize, output.pixelSize)
        return [2200, 3000].first { $0 >= wanted } ?? 4096
    }

    @ObservationIgnored private var drawnSize: CGFloat = 0

    private func resized() { if photo != nil, drawnSize != previewSize { draw(fast: false) } }

    private func frame(_ p: Photo, fast: Bool) -> LiveFrame {
        LiveFrame(photo: p.id, url: p.url, request: request(pending[p.id] ?? p.settings, p.analysis, p.info), baseSize: previewSize,
                  original: showOriginal || holdOriginal, compare: compare, split: canvas.split, clipping: showClipping, choosing: choosing, marked: markedArea, fast: fast, actualSize: actualSize, zoom: zoomScale, center: viewCenter)
    }

    private func draw(fast: Bool, sameLook: Bool = false) {
        guard let p = photo else { return }
        engine.stopGlide()
        drawnSize = previewSize
        updateMarks()
        var f = frame(p, fast: fast)
        f.sameLook = sameLook
        f.recount = !sameLook
        engine.submit(f, to: .main, mirror: output.follows(p.id, latest: session.photos.last?.id))
    }

    private func received(_ r: LiveReport, _ channel: LiveChannel) {
        if channel == .output {
            if !r.failed { output.drew(r.photo) }
            return
        }
        guard focus == r.photo else { return }
        if r.failed {
            if !engine.paused { broken.insert(r.photo) }
            return
        }
        guard r.drawn else {
            if let h = r.histogram { histogram = h }
            return
        }
        frameCount += 1
        if broken.contains(r.photo) { broken.remove(r.photo) }
        if !hasFrame { hasFrame = true }
        if sharpening == r.sharp { sharpening = !r.sharp }
        if let h = r.histogram { histogram = h }
        canvas.apply(r)
    }

    func refresh() {
        flush()
        syncLive()
        guard photo != nil else {
            hasFrame = false
            histogram = Histogram()
            return
        }
        if choosing && subjectParts == nil { choosing = false }
        draw(fast: false)
        refreshOutput()
        previews.update(self)
        prepareNeighbors()
    }

    @ObservationIgnored private var neighborTask: Task<Void, Never>?
    @ObservationIgnored private var preparedFor: UUID?

    /// Opens the photos next to this one in the background, so stepping to them is instant.
    private func prepareNeighbors() {
        guard !grid, let focus, preparedFor != focus, let i = index(focus) else { return }
        neighborTask?.cancel()
        neighborTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            preparedFor = focus
            let from = lastStep < 0 ? [-1, 1, -2] : [1, -1, 2]
            engine.prepare(from.compactMap { session.photos.indices.contains(i + $0) ? session.photos[i + $0].url : nil }, baseSize: previewSize)
        }
    }

    @ObservationIgnored private var lastStep = 1

    func refreshOutput() {
        guard output.isOn, output.mode == .latest, let last = session.photos.last, last.id != focus else { return }
        var f = frame(last, fast: false)
        f.original = false
        f.compare = .off
        f.clipping = false
        f.choosing = false
        f.marked = nil
        f.actualSize = false
        engine.submit(f, to: .output)
    }

    func refreshThumbnail(_ id: UUID, delay: UInt64 = 0) {
        thumbTasks[id]?.cancel()
        thumbTasks[id] = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled, let i = index(id) else { return }
            let p = session.photos[i]
            pipeline.thumbnail(p.url, request(p.settings, p.analysis, p.info)) { [weak self] image in
                if let image { self?.thumbnails[id] = image } else { self?.broken.insert(id) }
            }
        }
    }

    private func inspect(_ id: UUID) {
        guard let i = index(id) else { return }
        let folder = session.folder
        pipeline.inspect(session.photos[i].url) { [weak self] info, analysis in
            guard let self, session.folder == folder else { return }
            arrived.append((id, info, analysis))
            if arrived.count == 1 {
                Task {
                    // Photos come in bursts. Taking them together keeps the window responsive.
                    if self.focus != id { try? await Task.sleep(nanoseconds: 90_000_000) }
                    self.takeArrived()
                }
            }
        }
    }

    @ObservationIgnored private var arrived: [(id: UUID, info: PhotoInfo, analysis: PhotoAnalysis?)] = []

    private func takeArrived() {
        let new = arrived
        arrived = []
        guard !new.isEmpty else { return }
        var photos = session.photos, shown = false
        for (id, info, analysis) in new {
            guard let i = index(id) else { continue }
            photos[i].info = info
            if var old = photos[i].analysis {
                old.faces = analysis?.faces ?? []
                old.subject = analysis?.subject ?? Data()
                old.parts = analysis?.parts ?? Data()
                photos[i].analysis = old
            } else { photos[i].analysis = analysis }
            if analysis == nil { broken.insert(id) }
            if focus == id { shown = true }
        }
        session.photos = photos
        new.forEach { refreshThumbnail($0.id) }
        if shown { refresh() } else { refreshOutput() }
        saveSoon()
    }

    func receive(_ name: String, _ source: PhotoSource, place: (URL) throws -> Void) {
        flush()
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
        } catch { say(tr("Không lưu được \(name): \(error.localizedDescription)", "Could not save \(name): \(error.localizedDescription)")) }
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
                    say(tr("Sao lưu lỗi: \(e.localizedDescription)", "Backup failed: \(e.localizedDescription)"))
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
        flush()
        session.photos += photos
        for p in photos {
            pipeline.placeholder(p.url) { [weak self] image in
                guard let self, index(p.id) != nil, thumbnails[p.id] == nil else { return }
                thumbnails[p.id] = image
            }
            inspect(p.id)
        }
        if select, let last = photos.last {
            focus = last.id
            selection = photos.count > 1 ? Set(photos.map(\.id)) : [last.id]
            anchor = last.id
        }
        refresh()
        saveSoon()
    }

    #if os(macOS)
    func importFiles(_ urls: [URL]) {
        let files = ImageLoader.images(in: urls)
        let existing = Set(session.photos.map(\.path))
        let fresh = files.filter { !existing.contains($0.path) }
        guard !fresh.isEmpty else { return nothingAdded(found: !files.isEmpty) }
        addFiles(fresh.map { ($0, $0.lastPathComponent) })
    }
    #endif

    func nothingAdded(found: Bool) { say(found && Device.isPhone ? tr("Ảnh này đã có trong app", "Already in the app") : found ? tr("Các ảnh này đã có trong phiên", "These photos are already in the session") : tr("Không có ảnh nào đọc được", "No readable photos")) }

    /// Adds files with the names they had when they were chosen, and gives back the edits they had before.
    func addFiles(_ fresh: [(url: URL, name: String)]) {
        flush()
        let past = PastEdits.find(fresh.map(\.url), named: Dictionary(fresh.map { ($0.url, $0.name) }) { a, _ in a }, in: library, current: session)
        add(fresh.map {
            var p = Photo(url: $0.url, originalName: $0.name, source: .folder, settings: past[$0.url] ?? (Device.isPhone ? Self.untouched($0.url) : session.defaults))
            p.edited = past[$0.url] != nil
            return p
        }, select: true)
        #if os(iOS)
        if session.backupFolder != nil { retryBackup() }
        #endif
        if fresh.count > 1 { grid = true } else if Device.isPhone { grid = false }
        let back = past.values.filter { $0 != EditSettings() }.count
        if back == 0 { say(tr("Đã thêm \(fresh.count) ảnh", "Photos added: \(fresh.count)")) } else {
            say(tr("Đã thêm \(fresh.count) ảnh, lấy lại chỉnh sửa lần trước của \(back) ảnh", "Photos added: \(fresh.count). Earlier edits restored: \(back)"))
        }
    }

    func watch(_ url: URL?) {
        watcher?.stop()
        watcher = nil
        watching = url
        guard let url else { return }
        if url.standardizedFileURL.path.hasPrefix(session.folderURL.standardizedFileURL.path) {
            watching = nil
            return say(tr("Hãy chọn thư mục nằm ngoài phiên chụp", "Choose a folder outside the session"))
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
        flush()
        if shift && selection.count <= 1 { anchor = focus }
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
        refresh()
    }

    /// A click in the list of photos. The arrow keys follow it there.
    func click(_ id: UUID, command: Bool = false, shift: Bool = false) {
        arrowsOnPhotos = true
        #if os(macOS)
        canvas.window?.makeFirstResponder(nil)
        #endif
        select(id, command: command, shift: shift)
    }

    static let suggestions = "suggestions"
    var suggestedPresets: [(preset: Preset, reason: String)] {
        usesDefaults ? [] : previews.suggestions.compactMap { s in presets.first { $0.id == s.id }.map { ($0, s.reason) } }
    }

    var presetGroups: [(String, [Preset])] {
        var out: [(String, [Preset])] = []
        let pinned = presets.filter { favorites.contains($0.id) }
        if !pinned.isEmpty { out.append((tr("Yêu thích", "Favorites"), pinned)) }
        for p in presets where !favorites.contains(p.id) {
            if let i = out.firstIndex(where: { $0.0 == p.groupTitle }) { out[i].1.append(p) } else { out.append((p.groupTitle, [p])) }
        }
        return out
    }

    func toggleFavorite(_ id: String) {
        do {
            try presetStore.setFavorite(id, !favorites.contains(id))
            favorites = presetStore.favorites
        } catch { say(error.localizedDescription) }
    }

    func choosePreset(_ id: String?, suggested: Bool = false) {
        onSuggestion = suggested
        let strength = usualStrength
        edit("preset") { $0.presetID = id; $0.presetAmount = strength }
    }

    func chooseLevel(_ path: WritableKeyPath<EditSettings, Double>, _ level: Double) { edit("\(path) level \(Date())") { $0[keyPath: path] = $0[keyPath: path] == level ? 0 : level } }
    func chooseSkin(_ level: Double) { chooseLevel(\.skin, level) }

    func stepPreset(_ delta: Int) {
        // The rows as they are listed, so the step always goes to the neighbor on screen.
        var rows: [(id: String?, suggested: Bool)] = [(nil, false)]
        if !closedPresets.contains(Self.suggestions) { rows += suggestedPresets.map { ($0.preset.id, true) } }
        rows += presetGroups.flatMap(\.1).map { ($0.id, false) }
        let now = settings.presetID
        let i = (rows.firstIndex { $0.id == now && $0.suggested == onSuggestion } ?? rows.firstIndex { $0.id == now } ?? 0) + delta
        guard rows.indices.contains(i) else { return }
        choosePreset(rows[i].id, suggested: rows[i].suggested)
        if !rows[i].suggested, let g = presetGroups.first(where: { $0.1.contains { $0.id == rows[i].id } }) { closedPresets.remove(g.0) }
        presetSteps += 1
    }

    var presetRow: String { Self.presetRow(settings.presetID, suggested: onSuggestion) }
    static func presetRow(_ id: String?, suggested: Bool) -> String { (suggested ? "suggested-" : "preset-") + (id ?? "none") }

    private var fullCanvas: CGSize? {
        guard let p = photo, p.info.width > 0, p.info.height > 0 else { return nil }
        let r = request(live.settings, p.analysis, p.info)
        return pipeline.renderer.placement(r.geometry(for: CGSize(width: p.info.width, height: p.info.height)).size, r).canvas
    }

    private var fitScale: CGFloat? {
        guard let full = fullCanvas else { return nil }
        let v = canvas.viewPixels, i = canvas.insetPixels * 2
        return max(min((v.width - i) / full.width, (v.height - i) / full.height), 0.01)
    }

    @ObservationIgnored private var zoomedAt = 0.0
    @ObservationIgnored private var heldAtFit = false

    func zoom(by factor: CGFloat, at point: CGPoint? = nil, smooth: Bool = false) {
        guard let fit = fitScale else { return }
        // Zooming out in one go stops when the photo fits. After a short pause it goes on to smaller sizes.
        let time = CACurrentMediaTime(), sameGo = time - zoomedAt < 0.35
        zoomedAt = time
        if heldAtFit && sameGo && factor < 1 && !actualSize { return }
        zoom(to: (actualSize ? zoomScale : fit) * factor, at: point, smooth: smooth)
        heldAtFit = !actualSize
    }

    /// Goes to full size at `point`, or back to the whole photo.
    func toggleZoom(at point: CGPoint) {
        guard let fit = fitScale else { return }
        zoom(to: actualSize ? fit : max(1, fit * 2), at: point)
    }

    func zoomStep(_ direction: Int) {
        guard let fit = fitScale else { return }
        zoom(to: ZoomLayout.step(direction, from: actualSize ? zoomScale : fit, fit: fit))
    }

    private func zoom(to wanted: CGFloat, at point: CGPoint? = nil, smooth: Bool = false) {
        guard hasFrame, !grid, let full = fullCanvas, let fit = fitScale else { return }
        let now = actualSize ? zoomScale : fit
        let whole = abs(wanted / fit - 1) < 0.001 || (now > fit * 1.001 && wanted < fit)
        let next = whole ? fit : min(max(wanted, fit * ZoomLayout.smallest), max(ZoomLayout.largest, fit))
        guard next != now || whole == actualSize else { return }
        let view = canvas.viewPixels, seen = canvas.place
        guard seen.width > 1, seen.height > 1 else { return }
        // The spot under the pointer is taken from what is on screen at this moment, also in the middle of a movement.
        let kept = ZoomLayout.center(keeping: point ?? CGPoint(x: view.width / 2, y: view.height / 2), of: seen, at: CGSize(width: full.width * next, height: full.height * next), in: view)
        show(whole ? nil : (next, ZoomLayout.homing(kept, from: now, to: next, fit: fit)))
        carry(from: seen, to: ZoomLayout.rect(full, view, next, viewCenter), pace: smooth ? 0.018 : 0.05)
    }

    private func pan(by move: CGSize, stepped: Bool) {
        guard hasFrame, !grid, let full = fullCanvas, let fit = fitScale else { return }
        let z = actualSize ? zoomScale : fit, seen = canvas.place
        show((z, ZoomLayout.limited(CGPoint(x: viewCenter.x - move.width / (full.width * z), y: viewCenter.y - move.height / (full.height * z)))))
        // A hand moves the photo in step with the screen. Up close it is drawn again each time, so new parts arrive sharp.
        let detailed = min(z, 1) * CGFloat(max(photo?.info.width ?? 0, photo?.info.height ?? 0)) * 0.98 > previewSize
        if seen.width > 1 && (stepped || (!detailed && onScreen)) {
            carry(from: seen, to: ZoomLayout.rect(full, canvas.viewPixels, z, viewCenter), pace: stepped ? 0.04 : 0.008)
        } else {
            draw(fast: true, sameLook: true)
            restSoon()
        }
    }

    /// The screen does not call for new frames while the window is covered.
    private var onScreen: Bool {
        #if os(macOS)
        canvas.window?.occlusionState.contains(.visible) == true
        #else
        canvas.window != nil && !engine.paused
        #endif
    }

    private func carry(from: CGRect, to: CGRect, pace: Double) {
        if onScreen { engine.glide(from: from, to: to, pace: pace) } else { engine.stopGlide() }
        restSoon()
    }

    /// Changes the view without redrawing the window around it, which would hold up the first steps of the movement.
    private func show(_ place: (zoom: CGFloat, center: CGPoint)?) {
        if zoomed != (place != nil) {
            zoomed = place != nil
            canvas.panning = zoomed
            zoomedUnseen = true
        }
        viewCenter = place?.center ?? CGPoint(x: 0.5, y: 0.5)
        if zoomScale != place?.zoom ?? 1 { zoomScale = place?.zoom ?? 1 }
    }

    /// Full detail is calculated once the photo stands still, so it never holds up the movement.
    private func restSoon() {
        zoomTask?.cancel()
        let moving = engine.gliding
        zoomTask = Task {
            // The end of a movement calls this again. If it never comes, the photo is put in place anyway.
            try? await Task.sleep(nanoseconds: moving ? 1_000_000_000 : 130_000_000)
            guard !Task.isCancelled else { return }
            draw(fast: false, sameLook: true)
            if zoomedUnseen {
                zoomedUnseen = false
                withMutation(keyPath: \.actualSize) {}
            }
        }
    }

    func step(_ delta: Int) {
        guard let i = focus.flatMap(index), session.photos.indices.contains(i + delta) else { return }
        lastStep = delta
        select(session.photos[i + delta].id)
    }

    /// Goes to the photo that lies in the direction of the arrow key, as the photos are shown.
    func movePhoto(_ key: UInt16, extend: Bool = false) {
        guard let i = focus.flatMap(index) else { return }
        let last = session.photos.count - 1, onward = key == 124 || key == 125
        var next: Int
        if grid {
            let row = key == 125 || key == 126 ? max(gridColumns, 1) : 1
            next = i + (onward ? row : -row)
            // A short last row is still reached from above.
            if key == 125 && next > last && i / row < last / row { next = last }
        } else {
            // The lists at the side have the newest photo on top.
            next = i + (onward == (filmstrip == .left || filmstrip == .right) ? -1 : 1)
        }
        guard next != i, session.photos.indices.contains(next) else { return }
        lastStep = next > i ? 1 : -1
        select(session.photos[next].id, shift: extend)
    }

    func selectAll() { selection = Set(session.photos.map(\.id)) }

    private func snapshot(_ key: String, _ ids: [UUID]? = nil) {
        let now = Date()
        if let last = undoStack.last, last.key == key, now.timeIntervalSince(last.time) < 0.8 {
            undoStack[undoStack.count - 1].time = now
            return
        }
        flush()
        undoStack.append((key, now, Dictionary(uniqueKeysWithValues: (ids ?? targets).compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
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
        flush()
        guard let u = undoStack.popLast() else { return }
        redoStack.append((Dictionary(uniqueKeysWithValues: u.photos.keys.compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
        restore(u.photos, u.defaults)
    }

    func redo() {
        flush()
        guard let r = redoStack.popLast() else { return }
        undoStack.append(("redo", .distantPast, Dictionary(uniqueKeysWithValues: r.photos.keys.compactMap { id in index(id).map { (id, session.photos[$0].settings) } }), session.defaults))
        restore(r.photos, r.defaults)
    }

    func edit(_ key: String, only: UUID? = nil, joined: Bool = false, _ change: (inout EditSettings) -> Void) {
        // A joined edit is the rest of the one before it, however long it takes.
        if !joined { snapshot(key) }
        if usesDefaults {
            var d = pendingDefaults ?? session.defaults
            change(&d)
            pendingDefaults = d
            live.settings = d
        } else {
            let chosen = only.map { Set([$0]) } ?? (selection.isEmpty ? Set([focus].compactMap { $0 }) : selection)
            for id in chosen {
                guard let i = index(id) else { continue }
                var s = pending[id] ?? session.photos[i].settings
                change(&s)
                pending[id] = s
                if id == focus { live.settings = s }
            }
            draw(fast: true)
        }
        settle()
    }

    func autoValue(_ key: WritableKeyPath<Adjustments, Double>) -> Double {
        let s = live.settings
        guard !usesDefaults, s.autoEnabled, let auto = photo?.analysis?.auto else { return 0 }
        if s.presetReplacesAuto, let p = presets.first(where: { $0.id == s.presetID }), p.adjustments.scaled(s.presetAmount)[keyPath: key] != 0 { return 0 }
        return auto[keyPath: key]
    }

    func binding<T>(_ path: WritableKeyPath<EditSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { v in self.edit("\(path)") { $0[keyPath: path] = v } })
    }

    func dragCrop(_ move: CGSize, _ shownWidth: CGFloat, _ start: inout CGPoint?) {
        guard let p = photo, p.info.width > 0, shownWidth > 1 else { return }
        let r = request(settings, p.analysis, p.info)
        let g = r.geometry(for: CGSize(width: p.info.width, height: p.info.height))
        let k = pipeline.renderer.placement(g.size, r).canvas.width / shownWidth
        let from = start ?? CGPoint(x: settings.crop.offsetX, y: settings.crop.offsetY)
        start = from
        edit("cropDrag") { s in
            if g.slack.width > 1 { s.crop.offsetX = min(max(from.x - move.width * k / g.slack.width, -1), 1) }
            if g.slack.height > 1 { s.crop.offsetY = min(max(from.y - move.height * k / g.slack.height, -1), 1) }
        }
    }

    func copyEdits() {
        flush()
        clipboard = photo?.settings
        clipboard?.balance?.automatic = false
        clipboard?.spots = []
        clipboard?.skipped = []
        clipboard?.areas = []
        say(tr("Đã chép chỉnh sửa. Chọn ảnh khác rồi bấm Dán.", "Edits copied. Select other photos and choose Paste."))
    }

    func pasteEdits(confirmed: Bool = false) {
        flush()
        guard let c = clipboard else { return }
        if !confirmed && targets.contains(where: { id in index(id).map { session.photos[$0].edited } ?? false }) {
            pasteWarning = true
            return
        }
        edit("paste\(Date())") { s in
            let angle = s.manualAngle, mode = s.levelMode, spots = s.spots, skipped = s.skipped, areas = s.areas
            s = c
            s.spots = spots
            s.skipped = skipped
            s.areas = areas
            if c.levelMode == .manual { s.levelMode = mode; s.manualAngle = angle }
        }
        flush()
    }

    var canMatch: Bool { photo != nil && selection.count > 1 && !matching }

    /// Gives the other selected photos the light and color of the one being viewed.
    func matchSelected() {
        flush()
        guard canMatch, let model = photo else { return }
        let others = session.photos.filter { selection.contains($0.id) && $0.id != model.id }
        guard model.analysis != nil, others.allSatisfy({ $0.analysis != nil || broken.contains($0.id) }) else {
            return say(tr("Đang phân tích ảnh, hãy thử lại sau vài giây", "Still analyzing the photos. Try again in a few seconds"))
        }
        let goal = request(model.settings, model.analysis, model.info), goalSkin = LookMatcher.skin(model.analysis, model.settings)
        let jobs = others.filter { $0.analysis != nil }.map { p in
            let s = LookMatcher.look(of: model.settings, on: p.settings)
            return (photo: p, request: request(s, p.analysis, p.info), skin: goalSkin == nil ? nil : LookMatcher.skin(p.analysis, s))
        }
        let pipeline = pipeline, url = model.url, folder = session.folder
        matching = true
        Task {
            let done = await Task.detached(priority: .userInitiated) { () -> [(Photo, EditSettings, Bool)] in
                let context = pipeline.renderer.context
                let whole = jobs.contains { $0.skin == nil } ? (try? pipeline.small(url)).map { LookMatcher.whole($0, context: context) } : nil
                return jobs.compactMap { job in
                    autoreleasepool {
                        if let skin = job.skin, let goalSkin { return (job.photo, LookMatcher.match(job.request, skin, to: goal, goalSkin), true) }
                        guard let whole, let small = try? pipeline.small(job.photo.url) else { return nil }
                        return (job.photo, LookMatcher.match(job.request, LookMatcher.whole(small, context: context), to: goal, whole), false)
                    }
                }
            }.value
            matching = false
            flush()
            // Photos edited or removed while this was running are left alone.
            let fresh = done.filter { d in session.folder == folder && index(d.0.id).map { session.photos[$0].settings == d.0.settings } == true }
            guard !fresh.isEmpty else { return say(tr("Không khớp được ảnh nào", "No photos could be matched")) }
            snapshot("match\(Date())", fresh.map(\.0.id))
            for (p, s, _) in fresh {
                guard let i = index(p.id) else { continue }
                session.photos[i].settings = s
                session.photos[i].edited = true
                refreshThumbnail(p.id)
            }
            refresh()
            saveSoon()
            let plain = fresh.filter { !$0.2 }.count
            say(plain == 0 ? tr("Đã khớp \(fresh.count) ảnh theo ảnh đang xem", "Photos matched to this one: \(fresh.count)")
                : tr("Đã khớp \(fresh.count) ảnh. \(plain) ảnh không so được màu da nên chỉ khớp màu preset và độ sáng.", "Photos matched: \(fresh.count). \(plain) had no skin to compare, so only the look and brightness were matched."))
        }
    }

    func toggleCompare(_ mode: CompareMode) {
        if showOriginal { showOriginal = false }
        grid = false
        compare = compare == mode ? .off : mode
    }

    /// How a photo starts on the iPhone. Its pictures were finished by the camera already, so they stay as they are until something is chosen.
    static func untouched(_ url: URL) -> EditSettings {
        var s = EditSettings()
        s.autoEnabled = ImageLoader.isRAW(url)
        return s
    }

    /// The presets are made for RAW photos. On a picture that has its contrast and color already, full strength is too much.
    var usualStrength: Double { Device.isPhone && photo?.isRAW == false ? 0.75 : 1 }

    func resetEdits() {
        let start = Device.isPhone ? photo.map { Self.untouched($0.url) } ?? EditSettings() : EditSettings()
        edit("reset\(Date())") { $0 = start }
        flush()
    }

    var newPhotosMatch: Bool { photo != nil && forNew(settings) == (pendingDefaults ?? session.defaults) }

    private func forNew(_ settings: EditSettings) -> EditSettings {
        var s = settings
        if s.levelMode == .manual { s.levelMode = .off; s.manualAngle = 0 }
        s.crop.offsetX = 0
        s.crop.offsetY = 0
        s.balance?.automatic = false
        s.spots = []
        s.skipped = []
        s.areas = []
        return s
    }

    func useForNew() {
        flush()
        guard let p = photo else { return }
        snapshot("defaults")
        session.defaults = forNew(p.settings)
        syncLive()
        saveSoon()
        say(tr("Ảnh mới sẽ tự dùng chỉnh sửa này", "New photos will use these edits"))
    }

    func askToRemove() {
        removing = Set(targets)
        removeWarning = !removing.isEmpty
    }

    /// `chosen` keeps to the photos the user agreed to, also when a new shot has arrived since.
    func removeSelected(_ chosen: Set<UUID>? = nil, deleting: Bool = false) {
        flush()
        let ids = (chosen ?? Set(targets)).filter { index($0) != nil }
        guard !ids.isEmpty else { return }
        let next = focus.flatMap(index).flatMap { i in
            session.photos[i...].first { !ids.contains($0.id) }?.id ?? session.photos[..<i].last { !ids.contains($0.id) }?.id
        }
        let files = deleting ? session.photos.filter { ids.contains($0.id) && $0.path.hasPrefix(session.originals.path) }.map(\.url) : []
        session.remove(ids)
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        ids.forEach { thumbnails.remove($0) }
        focus = next ?? session.photos.last?.id
        selection = focus.map { [$0] } ?? []
        refresh()
        saveSoon()
        if Device.isPhone { return say(tr("Đã bỏ \(ids.count) ảnh", "Photos removed: \(ids.count)")) }
        if deleting { return say(tr("Đã bỏ \(ids.count) ảnh và xóa file trong app", "Photos removed and their files deleted: \(ids.count)")) }
        say(Device.words(tr("Đã bỏ \(ids.count) ảnh khỏi phiên. File gốc vẫn còn trên máy.", "Photos removed from the session: \(ids.count). The original files are still on your Mac."),
                         pad: tr("Đã bỏ \(ids.count) ảnh khỏi phiên. File vẫn còn trong app Tệp.", "Photos removed from the session: \(ids.count). The files are still in the Files app.")))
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
        if ok > 0 { say(last?.ignored.isEmpty == false && ok == 1 ? tr("Đã nhập \(last!.name). Bỏ qua: \(last!.ignoredTitles.joined(separator: ", "))", "Imported \(last!.name). Skipped: \(last!.ignoredTitles.joined(separator: ", "))") : tr("Đã nhập \(ok) preset", "Presets imported: \(ok)")) }
    }

    func learnPreset(from urls: [URL]) {
        guard !learning, let first = urls.first else { return }
        learning = true
        let context = pipeline.renderer.context
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (Adjustments?, Int) in
                let samples = urls.prefix(60).compactMap { u in autoreleasepool { (try? ImageLoader.load(u, maxPixel: 400)).map { SampleLook.pixels($0, context: context) } } }
                return (SampleLook.adjustments(from: samples), samples.count)
            }.value
            learning = false
            guard let a = result.0 else { return say(tr("Không đọc được ảnh mẫu nào", "None of the sample photos could be read")) }
            let new = Preset(name: tr("Theo mẫu \(first.deletingPathExtension().lastPathComponent)", "From \(first.deletingPathExtension().lastPathComponent)"), adjustments: a)
            do {
                try presetStore.save(new)
                presets = presetStore.all
                if photo != nil {
                    choosePreset(new.id)
                    closedPresets.remove(new.groupTitle)
                    presetSteps += 1
                }
                say(Device.words(tr("Đã tạo preset từ \(result.1) ảnh mẫu. Bấm chuột phải để đổi tên.", "Preset created from \(result.1) sample photos. Right-click it to rename."),
                                 pad: tr("Đã tạo preset từ \(result.1) ảnh mẫu. Chạm giữ để đổi tên.", "Preset created from \(result.1) sample photos. Touch and hold it to rename.")))
            } catch { say(error.localizedDescription) }
        }
    }

    func savePreset(named name: String) {
        flush()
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
            say(tr("Đã lưu preset \(name)", "Preset \(name) saved"))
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
        flush()
        try? presetStore.delete(preset.id)
        favorites = presetStore.favorites
        presets = presetStore.all
        if session.defaults.presetID == preset.id { session.defaults.presetID = nil }
        for i in session.photos.indices where session.photos[i].settings.presetID == preset.id {
            session.photos[i].settings.presetID = nil
            refreshThumbnail(session.photos[i].id)
        }
        refresh()
        saveSoon()
    }

    func importFrame(_ u: URL) {
        do {
            let t = try frameStore.importPNG(u)
            frames = frameStore.templates
            edit("frame") { $0.frame.kind = .png; $0.frame.templateID = t.id }
        } catch { say(error.localizedDescription) }
    }

    func delete(_ frame: FrameTemplate) {
        flush()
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

    func reloadSavedSessions() {
        let all = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        savedSessions = all.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("session.json").path) && $0.path != session.folder }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func open(_ s: Session) {
        saveTask?.cancel()
        save()
        watch(nil)
        session = s
        #if os(iOS)
        FolderAccess.restore(&session)
        selecting = false
        #endif
        mark = SessionMark(s)
        localizePatterns()
        reloadSavedSessions()
        thumbnails.removeAll()
        arrived = []
        broken = []
        undoStack = []
        redoStack = []
        editingDefaults = false
        hasFrame = false
        focus = s.photos.last?.id
        selection = focus.map { [$0] } ?? []
        save()
        if !Device.isPhone { s.photos.forEach { refreshThumbnail($0.id) } }
        s.photos.filter { $0.analysis?.needsUpdate != false }.forEach { inspect($0.id) }
        refresh()
    }

    #if os(iOS)
    /// Deletes a saved session with everything in it. The one that is open stays.
    func deleteSession(_ url: URL) {
        guard url.path != session.folder, url.deletingLastPathComponent().path == library.path || url.deletingLastPathComponent().standardizedFileURL == library.standardizedFileURL else { return }
        do { try FileManager.default.removeItem(at: url) } catch { say(error.localizedDescription) }
        reloadSavedSessions()
    }

    /// After a stay in the background, what was being drawn then is drawn again.
    func returned() {
        broken = []
        previews.restart()
        refresh()
        session.photos.filter { thumbnails[$0.id] == nil && (!Device.isPhone || broken.contains($0.id) || shownCells.contains($0.id)) }.forEach { refreshThumbnail($0.id) }
    }
    #endif

    func newSession(_ name: String) {
        flush()
        var s = Self.makeSession(named: name.isEmpty ? Self.defaultName : name, in: library)
        s.defaults = session.defaults
        s.backupFolder = session.backupFolder
        s.namePattern = session.namePattern
        open(s)
    }

    func openSession(_ url: URL) {
        do { open(try Session.load(url)) } catch { say(tr("Không mở được phiên: \(error.localizedDescription)", "Could not open the session: \(error.localizedDescription)")) }
    }

    func setExportFolder(_ url: URL) {
        exportFolder = url.standardizedFileURL.path == session.exports.standardizedFileURL.path ? nil : url
    }

    /// `then` takes the finished files. It is still part of the export, so the progress stays until it is done.
    func runExport(_ ids: [UUID], to folder: URL, options chosen: ExportOptions? = nil, then: (([URL]) async -> Void)? = nil) {
        flush()
        let photos = session.photos.filter { ids.contains($0.id) }
        guard !photos.isEmpty, !export.running else { return }
        let jobs = photos.enumerated().map { ($0.offset + 1, $0.element, request($0.element.settings, $0.element.analysis, $0.element.info)) }
        if folder == exportFolder && exportFolderMissing {
            export = ExportProgress(total: photos.count, problems: [tr("Không thấy thư mục lưu \"\(folder.lastPathComponent)\". Hãy cắm lại ổ hoặc chọn thư mục khác.", "The folder \"\(folder.lastPathComponent)\" is missing. Reconnect the drive or choose another folder.")])
            return
        }
        let options = chosen ?? exportOptions, renderer = pipeline.renderer, name = session.name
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
                let outcome = await whileActive { await Task.detached(priority: .userInitiated) { () -> (String?, String?, URL?) in
                    autoreleasepool {
                        do {
                            let stem = FileNaming.expand(options.pattern, session: name, original: p.name, date: p.info.captured ?? p.added, number: number)
                            let url = FileNaming.unique(folder, stem, options.format.ext)
                            try Exporter.export(p.url, request: r, options: options, to: url, renderer: renderer)
                            if options.writeSidecar && p.isRAW {
                                let written = try Sidecar.write(for: p.url, request: r, replace: options.replaceSidecar)
                                if !written { return (nil, tr("\(p.name): giữ file .xmp đã có", "\(p.name): kept the existing .xmp file"), url) }
                            }
                            return (nil, nil, url)
                        } catch { return ("\(p.name): \(error.localizedDescription)", nil, nil) }
                    }
                }.value } again: { $0.2.map { try? FileManager.default.removeItem(at: $0) } }
                if let e = outcome.0 { export.problems.append(e) }
                if let n = outcome.1 { export.notes.append(n) }
                if let u = outcome.2 { export.files.append(u) }
                export.done += 1
            }
            if let then {
                await then(export.files)
                export.running = false
                return
            }
            #if os(iOS)
            if exportToPhotos, let e = await PhotoLibrary.save(export.files) { export.problems.append(e) }
            #endif
            export.running = false
            say(exportCancelled ? tr("Đã dừng xuất, xong \(export.done)/\(export.total)", "Export stopped at \(export.done)/\(export.total)") : tr("Đã xuất \(export.total - export.problems.count)/\(export.total) ảnh", "Exported \(export.total - export.problems.count)/\(export.total) photos"))
        }
    }

    /// iPadOS stops all drawing while the app is in the background, so work it interrupted is done again.
    private func whileActive<T>(_ work: () async -> T, again: (T) -> Void) async -> T {
        #if os(iOS)
        while true {
            await Background.shared.returned()
            let before = Background.shared.trips, result = await work()
            if Background.shared.trips == before { return result }
            again(result)
        }
        #else
        await work()
        #endif
    }

    func cancelExport() { exportCancelled = true }

    var canCollage: Bool { Collage.counts.contains(targets.count) }

    func startCollage() {
        flush()
        let ids = targets
        guard Collage.counts.contains(ids.count) else {
            return say(Device.words(tr("Hãy chọn từ 2 đến 4 ảnh để ghép. Giữ ⌘ và bấm để chọn thêm.", "Select 2 to 4 photos for a collage. Hold ⌘ and click to add more."),
                                    pad: tr("Hãy chọn từ 2 đến 4 ảnh để ghép. Bấm Chọn rồi chạm vào từng ảnh.", "Select 2 to 4 photos for a collage. Tap Select, then tap each photo.")))
        }
        guard !ids.contains(where: broken.contains) else { return say(tr("Có ảnh không đọc được trong các ảnh đang chọn", "One of the selected photos can't be read")) }
        collage = CollageEditor(session.photos.filter { ids.contains($0.id) }.map { p in
            CollageEditor.Item(photo: p, request: Collage.plain(request(p.settings, p.analysis, p.info)))
        }, pipeline.renderer)
    }
}
