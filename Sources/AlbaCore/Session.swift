import Foundation

public enum PhotoSource: String, Codable, Sendable { case camera, folder, library }
public enum BackupState: String, Codable, Sendable { case none, pending, done, failed }

public struct Photo: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var path: String
    public var originalName: String
    public var source: PhotoSource
    public var added = Date()
    public var settings: EditSettings
    public var analysis: PhotoAnalysis?
    public var info = PhotoInfo()
    public var backup: BackupState = .none
    public var edited = false

    public init(url: URL, originalName: String, source: PhotoSource, settings: EditSettings) {
        path = url.path
        self.originalName = originalName
        self.source = source
        self.settings = settings
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.lastPathComponent }
    public var isRAW: Bool { ImageLoader.isRAW(url) }
    public var needsLevelReview: Bool {
        guard settings.levelMode == .auto, let a = analysis, !a.levelConfident, let d = a.detectedAngle else { return false }
        return abs(d) >= 0.5
    }
}

public struct Session: Codable, Equatable, Sendable {
    public var name: String
    public var folder: String
    public var created = Date()
    public var backupFolder: String?
    public var namePattern = "{phien}_{so}"
    public var shots = 0
    public var counter = 0
    public var photos: [Photo] = []
    public var defaults = EditSettings()
    /// Edited photos that were taken out, so adding one again brings its edits back.
    public private(set) var removed: [Photo]?

    public init(name: String, folder: URL) {
        self.name = name
        self.folder = folder.path
    }

    public var folderURL: URL { URL(fileURLWithPath: folder) }
    public var originals: URL { folderURL.appendingPathComponent("Originals") }
    public var exports: URL { folderURL.appendingPathComponent("Exports") }
    public var file: URL { folderURL.appendingPathComponent("session.json") }

    public mutating func remove(_ ids: Set<UUID>) {
        let gone = photos.filter { ids.contains($0.id) }
        photos.removeAll { ids.contains($0.id) }
        let kept = (removed ?? []).filter { old in !gone.contains { $0.path == old.path } } + gone.filter(\.edited).map {
            var p = $0
            p.analysis = nil
            return p
        }
        removed = kept.isEmpty ? nil : kept
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    public static func load(_ folder: URL) throws -> Session {
        var s = try JSONDecoder().decode(Session.self, from: Data(contentsOf: folder.appendingPathComponent("session.json")))
        let old = s.folder
        if old != folder.path {
            for i in s.photos.indices where s.photos[i].path.hasPrefix(old + "/") {
                s.photos[i].path = folder.path + s.photos[i].path.dropFirst(old.count)
            }
            s.folder = folder.path
        }
        return s
    }
}

public enum FileNaming {
    public static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.controlCharacters).union(.newlines)
        let r = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return r.isEmpty ? "photo" : String(r.prefix(180))
    }

    static let tokens = [("{phien}", "{session}"), ("{ngay}", "{date}"), ("{gio}", "{time}"), ("{so}", "{number}"), ("{goc}", "{original}")]

    public static func localized(_ pattern: String, english: Bool = Lang.english) -> String {
        tokens.reduce(pattern) { $0.replacingOccurrences(of: english ? $1.0 : $1.1, with: english ? $1.1 : $1.0) }
    }

    public static func expand(_ pattern: String, session: String, original: String, date: Date, number: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        let day = f.string(from: date)
        f.dateFormat = "HHmmss"
        let time = f.string(from: date)
        let stem = (original as NSString).deletingPathExtension
        let r = localized(pattern, english: false).replacingOccurrences(of: "{phien}", with: session)
            .replacingOccurrences(of: "{ngay}", with: day)
            .replacingOccurrences(of: "{gio}", with: time)
            .replacingOccurrences(of: "{so}", with: String(format: "%04d", number))
            .replacingOccurrences(of: "{goc}", with: stem)
        return safe(r)
    }

    public static func unique(_ folder: URL, _ stem: String, _ ext: String, reserved: Set<String> = []) -> URL {
        var url = folder.appendingPathComponent("\(stem).\(ext)")
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) || reserved.contains(url.path) {
            url = folder.appendingPathComponent("\(stem)-\(i).\(ext)")
            i += 1
        }
        return url
    }
}

public enum Backup {
    public enum BackupError: LocalizedError {
        case mismatch, missing
        public var errorDescription: String? {
            self == .missing ? tr("Không thấy ổ hoặc thư mục sao lưu", "The backup drive or folder is missing") : tr("Bản sao lưu không khớp với file gốc", "The backup does not match the original")
        }
    }

    public static func copy(_ file: URL, to folder: URL, session: String) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw BackupError.missing }
        let target = folder.appendingPathComponent(FileNaming.safe(session))
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let dest = target.appendingPathComponent(file.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            if FileManager.default.contentsEqual(atPath: file.path, andPath: dest.path) { return }
            throw BackupError.mismatch
        }
        try FileManager.default.copyItem(at: file, to: dest)
        guard FileManager.default.contentsEqual(atPath: file.path, andPath: dest.path) else { throw BackupError.mismatch }
    }
}

public final class FolderWatcher {
    public let folder: URL
    private var known: Set<String>
    private var pending: [String: Int] = [:]
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "folder.watch")

    public init(folder: URL) {
        self.folder = folder
        known = Set(Self.list(folder).keys)
    }

    static func list(_ folder: URL) -> [String: Int] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles)) ?? []
        var r: [String: Int] = [:]
        for u in urls where ImageLoader.isImage(u) {
            r[u.lastPathComponent] = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        }
        return r
    }

    public func scan() -> [URL] {
        var ready: [URL] = []
        for (name, size) in Self.list(folder).sorted(by: { $0.key < $1.key }) where !known.contains(name) {
            if size > 0 && pending[name] == size {
                known.insert(name)
                pending[name] = nil
                ready.append(folder.appendingPathComponent(name))
            } else { pending[name] = size }
        }
        return ready
    }

    public func start(_ handler: @escaping ([URL]) -> Void) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.7, repeating: 0.7)
        t.setEventHandler { [weak self] in
            guard let found = self?.scan(), !found.isEmpty else { return }
            handler(found)
        }
        t.resume()
        timer = t
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }
    deinit { timer?.cancel() }
}
