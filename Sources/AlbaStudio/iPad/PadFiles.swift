#if os(iOS)
import AlbaCore
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Folders outside the app stay open to it only through a bookmark, which is kept under the folder's path.
enum FolderAccess {
    private static let key = "folderBookmarks"
    @MainActor private static var open: [String: URL] = [:]

    @MainActor static func keep(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        open[url.path] = url
        guard let data = try? url.bookmarkData(options: .minimalBookmark) else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        all[url.path] = data
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The folder that was at `path`, wherever it is now.
    @MainActor static func reopen(_ path: String) -> URL? {
        if let u = open[path] { return u }
        guard let data = (UserDefaults.standard.dictionary(forKey: key) as? [String: Data])?[path] else { return nil }
        var old = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &old) else { return URL(fileURLWithPath: path) }
        guard url.startAccessingSecurityScopedResource() else { return url }
        open[url.path] = url
        if old || url.path != path { keep(url) }
        return url
    }

    @MainActor static func restore(_ session: inout Session) {
        if let path = session.backupFolder, let u = reopen(path) { session.backupFolder = u.path }
    }
}

/// iPadOS allows no drawing in the background. This tells when the app is there and lets work wait until it is back.
@MainActor
final class Background {
    static let shared = Background()
    private(set) var away = false
    /// How often the app went to the background.
    private(set) var trips = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func left() {
        away = true
        trips += 1
    }

    func back() {
        away = false
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }

    func returned() async { if away { await withCheckedContinuation { waiting.append($0) } } }
}

enum PhotoLibrary {
    /// Adds pictures to the photo library. Returns what went wrong, if anything did.
    static func save(_ files: [URL]) async -> String? {
        guard !files.isEmpty else { return nil }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return tr("App chưa được phép lưu vào thư viện Ảnh. Hãy bật trong Cài đặt của iPad.", "The app may not add to your photo library. Allow it in the iPad's Settings.")
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for f in files { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: f, options: nil) }
            }
            return nil
        } catch { return tr("Không lưu được vào thư viện Ảnh: \(error.localizedDescription)", "Could not save to the photo library: \(error.localizedDescription)") }
    }
}

/// The system's window for files and folders.
@MainActor
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    private static var current: FilePicker?
    private let done: ([URL]) -> Void

    private init(_ done: @escaping ([URL]) -> Void) { self.done = done }

    static func show(_ types: [UTType], many: Bool, _ done: @escaping ([URL]) -> Void) {
        guard let top = UIApplication.shared.topController else { return }
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types), d = FilePicker(done)
        p.allowsMultipleSelection = many
        p.delegate = d
        current = d
        top.present(p, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Self.current = nil
        done(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }
}

extension UIApplication {
    var mainWindow: UIWindow? {
        connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.session.role == .windowApplication }.flatMap(\.windows).first { $0.isKeyWindow || $0.rootViewController != nil }
    }

    var topController: UIViewController? {
        var c = mainWindow?.rootViewController
        while let next = c?.presentedViewController, !next.isBeingDismissed { c = next }
        return c
    }
}

/// A photo from the library, as the original file. RAW files are asked for first.
struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .rawImage) { try PickedPhoto($0) }
        FileRepresentation(importedContentType: .image) { try PickedPhoto($0) }
    }

    private init(_ file: ReceivedTransferredFile) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent(file.file.lastPathComponent)
        try FileManager.default.copyItem(at: file.file, to: url)
    }
}

/// Copies photos into the session. The iPad may take away access to the chosen files at any time, so the app works on its own copies.
private enum CopyIn {
    struct Result: Sendable {
        var added: [(url: URL, name: String)] = []
        var found = 0
        var failed = 0
    }

    static func run(_ urls: [URL], into folder: URL, known: [String: [URL]], progress: @escaping @Sendable (Int) -> Void) -> Result {
        var r = Result()
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for picked in urls {
            let scoped = picked.startAccessingSecurityScopedResource()
            defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
            for file in ImageLoader.images(in: [picked]) {
                r.found += 1
                progress(r.found)
                var problem: NSError?, ok = false
                // Files in iCloud Drive are downloaded first.
                NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges, error: &problem) { place in
                    let real = place.resolvingSymlinksInPath()
                    let name = file.lastPathComponent
                    if known[name.lowercased()]?.contains(where: { fm.contentsEqual(atPath: $0.path, andPath: real.path) }) == true || r.added.contains(where: { $0.name == name && fm.contentsEqual(atPath: $0.url.path, andPath: real.path) }) {
                        ok = true
                        return
                    }
                    let same = folder.appendingPathComponent(name)
                    // Taken out of the session before, but its file is still there.
                    if fm.contentsEqual(atPath: same.path, andPath: real.path) {
                        r.added.append((same, name))
                        ok = true
                        return
                    }
                    let to = FileNaming.unique(folder, (name as NSString).deletingPathExtension, (name as NSString).pathExtension)
                    guard (try? fm.copyItem(at: real, to: to)) != nil else { return }
                    r.added.append((to, name))
                    ok = true
                }
                if !ok { r.failed += 1 }
            }
        }
        return r
    }
}

extension AppModel {
    func applyTheme() {
        let style: UIUserInterfaceStyle = theme == .system ? .unspecified : theme == .dark ? .dark : .light
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.session.role == .windowApplication }.flatMap(\.windows).forEach { $0.overrideUserInterfaceStyle = style }
    }

    /// What only the iPad needs when the app starts.
    func startPad() {
        canvas.onEraser = { [weak self] in self?.brush.erasing.toggle() }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.save() }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Background.shared.left()
                self.engine.stopGlide()
                self.engine.paused = true
                self.pipeline.paused = true
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.engine.paused = false
                self.pipeline.paused = false
                Background.shared.back()
                self.returned()
            }
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engine.trim() }
        }
    }

    func importFiles(_ urls: [URL]) { copyIn(urls) {} }

    private func copyIn(_ urls: [URL], then clean: @escaping @Sendable () -> Void) {
        guard !urls.isEmpty else { return }
        let folder = session.originals, home = session.folder
        let known = Dictionary(session.photos.map { ($0.originalName.lowercased(), [$0.url]) }, uniquingKeysWith: +)
        importing = max(importing, 1)
        Task {
            let told: @Sendable (Int) -> Void = { [weak self] n in Task { @MainActor [weak self] in if let self, self.importing > 0 { self.importing = n } } }
            let r = await Task.detached(priority: .userInitiated) { CopyIn.run(urls, into: folder, known: known, progress: told) }.value
            importing = 0
            clean()
            guard session.folder == home else {
                // Another session was opened meanwhile. Nothing of this may stay behind unseen.
                r.added.forEach { try? FileManager.default.removeItem(at: $0.url) }
                return
            }
            if r.failed > 0 { say(tr("Không chép được \(r.failed) ảnh", "Photos that could not be copied: \(r.failed)")) }
            if r.added.isEmpty { if r.failed == 0 { nothingAdded(found: r.found > 0) } } else { addFiles(r.added) }
        }
    }

    /// Photos chosen in the photo library.
    func addPicked(_ items: [PhotosPickerItem]) async {
        let (files, failed) = await fetch(items)
        importing = 0
        if !files.isEmpty { copyIn(files) { files.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) } } }
        if failed > 0 { say(tr("Không lấy được \(failed) ảnh từ thư viện", "Photos that could not be imported from the library: \(failed)")) }
    }

    func learnPicked(_ items: [PhotosPickerItem]) async {
        let (files, _) = await fetch(items)
        importing = 0
        if files.isEmpty { say(tr("Không đọc được ảnh mẫu nào", "None of the sample photos could be read")) } else { learnPreset(from: files) }
    }

    private func fetch(_ items: [PhotosPickerItem]) async -> ([URL], Int) {
        importing = items.count
        var files: [URL] = [], failed = 0
        for item in items {
            if let p = try? await item.loadTransferable(type: PickedPhoto.self) { files.append(p.url) } else { failed += 1 }
            importing = max(importing - 1, 1)
        }
        return (files, failed)
    }

    func chooseFiles() { FilePicker.show([.image, .rawImage, .folder], many: true) { [weak self] in self?.importFiles($0) } }

    func chooseFolder(_ prompt: String, then use: @escaping (URL) -> Void) {
        FilePicker.show([.folder], many: false) { urls in
            guard let u = urls.first else { return }
            FolderAccess.keep(u)
            use(u)
        }
    }

    /// Reads files outside the app while access to them lasts.
    private func reading(_ urls: [URL], _ use: ([URL]) -> Void) {
        let open = urls.filter { $0.startAccessingSecurityScopedResource() }
        use(urls)
        open.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    func importPresets() {
        // iPadOS has no types of its own for .xmp and .cube, so every file can be chosen and the others are refused.
        FilePicker.show([.item], many: true) { [weak self] urls in self?.openPresets(urls) }
    }

    func openPresets(_ urls: [URL]) {
        let good = urls.filter { ["xmp", "dng", "cube"].contains($0.pathExtension.lowercased()) }
        guard !good.isEmpty else { return say(tr("Hãy chọn file .xmp, .dng hoặc .cube", "Choose .xmp, .dng or .cube files")) }
        reading(good) { importPresets($0) }
    }

    func learnPreset() {
        FilePicker.show([.image, .rawImage], many: true) { [weak self] urls in
            guard let self else { return }
            // Reading goes on after this call, so the samples are copied first.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("samples-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var copies: [URL] = []
            reading(urls) { all in
                for u in all {
                    let to = FileNaming.unique(folder, u.deletingPathExtension().lastPathComponent, u.pathExtension)
                    if (try? FileManager.default.copyItem(at: u, to: to)) != nil { copies.append(to) }
                }
            }
            learnPreset(from: copies)
        }
    }

    func importFrame() {
        FilePicker.show([.png], many: false) { [weak self] urls in self?.reading(urls) { $0.first.map { self?.importFrame($0) } } }
    }

    /// Files dropped on the app or sent to it from another one.
    func open(_ urls: [URL]) {
        let presets = urls.filter { ["xmp", "cube"].contains($0.pathExtension.lowercased()) }
        if !presets.isEmpty { openPresets(presets) }
        importFiles(urls.filter { !presets.contains($0) })
    }
}
#endif
