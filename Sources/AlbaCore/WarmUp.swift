import CoreImage
import Foundation

/// The first RAW photo of each Sony model makes macOS wait about five seconds, once per launch, and filters
/// and Vision models are compiled on first use. Doing that early keeps it out of the user's way.
public enum WarmUp {
    public struct Camera: Hashable, Sendable {
        public var make: String
        public var model: String
        public init(make: String, model: String) {
            self.make = make
            self.model = model
        }
        /// "SONY" and "ILCE-7M4" are known to macOS as "Sony ILCE-7M4".
        var fullName: String { (make.uppercased().hasPrefix("SONY") ? "Sony " : make + " ") + model }
    }

    /// Sony cameras of the latest sessions, most recent first. Other makes open without the wait.
    public static func cameras(in library: URL, sessions: Int = 5, limit: Int = 4) -> [Camera] {
        let fm = FileManager.default
        func changed(_ u: URL) -> Date { (try? fm.attributesOfItem(atPath: u.appendingPathComponent("session.json").path)[.modificationDate] as? Date) ?? .distantPast }
        let all = (try? fm.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []
        var found: [Camera] = []
        for folder in all.map({ ($0, changed($0)) }).filter({ $0.1 > .distantPast }).sorted(by: { $0.1 > $1.1 }).prefix(sessions * 3).map(\.0) {
            guard let s = try? Session.load(folder) else { continue }
            for p in s.photos.reversed() where p.isRAW {
                guard let make = p.info.make, make.uppercased().hasPrefix("SONY"), let model = p.info.camera, !found.contains(Camera(make: make, model: model)) else { continue }
                found.append(Camera(make: make, model: model))
            }
            if found.count >= limit { break }
        }
        return Array(found.prefix(limit))
    }

    /// Opens a tiny gray DNG that names the camera, which is enough for macOS to look that camera up.
    @discardableResult public static func raw(_ camera: Camera) -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString).dng")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? tinyRAW(camera).write(to: url)) != nil, let image = CIRAWFilter(imageURL: url)?.outputImage else { return false }
        return image.extent.width > 0 && !image.extent.isInfinite
    }

    static func tinyRAW(_ camera: Camera) -> Data {
        // macOS refuses much smaller ones.
        let side = 512
        var entries: [(tag: UInt16, type: UInt16, count: Int, bytes: [UInt8])] = []
        func little<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func short(_ tag: UInt16, _ v: UInt16...) { entries.append((tag, 3, v.count, v.flatMap { little($0) })) }
        func long(_ tag: UInt16, _ v: Int) { entries.append((tag, 4, 1, little(UInt32(v)))) }
        func bytes(_ tag: UInt16, _ v: UInt8...) { entries.append((tag, 1, v.count, v)) }
        func text(_ tag: UInt16, _ v: String) { let b = Array(v.utf8) + [0]; entries.append((tag, 2, b.count, b)) }
        long(254, 0); long(256, side); long(257, side); short(258, 16); short(259, 1); short(262, 32803)
        text(271, camera.make); text(272, camera.model)
        long(273, 0); short(274, 1); short(277, 1); long(278, side); long(279, side * side * 2); short(284, 1)
        short(33421, 2, 2); bytes(33422, 0, 1, 1, 2)
        bytes(50706, 1, 4, 0, 0); bytes(50707, 1, 1, 0, 0); text(50708, camera.fullName); long(50717, 65535)
        let table = 8 + 2 + entries.count * 12 + 4
        var extra: [UInt8] = [], head: [UInt8] = [0x49, 0x49, 42, 0] + little(UInt32(8)) + little(UInt16(entries.count))
        let pixels = table + entries.reduce(0) { $0 + ($1.bytes.count > 4 ? ($1.bytes.count + 1) / 2 * 2 : 0) }
        for e in entries {
            head += little(e.tag) + little(e.type) + little(UInt32(e.count))
            if e.tag == 273 { head += little(UInt32(pixels)) } else if e.bytes.count > 4 {
                head += little(UInt32(table + extra.count))
                extra += e.bytes + (e.bytes.count % 2 == 0 ? [] : [0])
            } else { head += (e.bytes + [0, 0, 0, 0]).prefix(4) }
        }
        return Data(head + little(UInt32(0)) + extra) + Data(repeating: 62, count: side * side * 2)
    }

    /// Compiles the app's own filters and loads the Vision models.
    public static func filters(_ renderer: Renderer) {
        _ = (SkinSmoother.ready, FaceDetailer.ready, SubjectLight.ready, NoiseReducer.ready, BrushLight.ready)
        let base = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        _ = Analyzer.analyze(base, context: renderer.context)
    }
}
