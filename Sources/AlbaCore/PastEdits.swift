import Foundation

/// Finds how a photo was edited the last time, so adding it again continues where it was left.
public enum PastEdits {
    /// `named` tells the first name of files that were copied under another one.
    /// The latest edits of each file, taken from `current` first and then from the saved sessions, newest first.
    public static func find(_ files: [URL], named: [URL: String] = [:], in library: URL, current: Session? = nil) -> [URL: EditSettings] {
        var found: [URL: EditSettings] = [:], waiting = files
        func take(_ s: Session) {
            // Photos taken out of a session are older than the ones still in it.
            let edited = (s.photos.reversed() + (s.removed ?? []).reversed()).filter(\.edited)
            let paths = Dictionary(edited.map { ($0.path, [$0]) }, uniquingKeysWith: +)
            let names = Dictionary(edited.map { ($0.originalName.lowercased(), [$0]) }, uniquingKeysWith: +)
            waiting.removeAll { u in
                for p in (paths[u.path] ?? []) + (names[(named[u] ?? u.lastPathComponent).lowercased()] ?? []) {
                    guard same(p, u) else { continue }
                    found[u] = p.settings
                    return true
                }
                return false
            }
        }
        if let current { take(current) }
        guard !waiting.isEmpty else { return found }
        let fm = FileManager.default
        let saved = ((try? fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []).compactMap { folder -> (URL, Date)? in
            guard folder.lastPathComponent != current?.folderURL.lastPathComponent else { return nil }
            return (try? fm.attributesOfItem(atPath: folder.appendingPathComponent("session.json").path)[.modificationDate] as? Date).map { (folder, $0) }
        }.sorted { $0.1 > $1.1 }
        for (folder, _) in saved where !waiting.isEmpty {
            guard let s = try? Session.load(folder) else { continue }
            take(s)
        }
        return found
    }

    /// Cameras reuse file names, so the size and the time of the shot are compared too. The photo is not opened,
    /// because macOS can take seconds for that. Exported files differ in size, so they never count as the original.
    static func same(_ p: Photo, _ u: URL) -> Bool {
        guard let facts = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
        if p.info.fileSize > 0 { guard Int64(facts.fileSize ?? 0) == p.info.fileSize else { return false } } else if p.path != u.path { return false }
        if p.path == u.path, let changed = facts.contentModificationDate, changed <= p.added { return true }
        guard let captured = p.info.captured else { return true }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return contains(u, Array(f.string(from: captured).utf8))
    }

    private static func contains(_ u: URL, _ text: [UInt8]) -> Bool {
        guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return false }
        return d.withUnsafeBytes { memmem($0.baseAddress, $0.count, text, text.count) != nil }
    }
}
