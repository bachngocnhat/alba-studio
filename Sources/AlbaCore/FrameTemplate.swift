import CoreGraphics
import Foundation
import ImageIO

public struct FrameTemplate: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var file: String
    public var pixelWidth: Double
    public var pixelHeight: Double
    public var slots: [CGRect]

    public var slotRatio: Double? {
        guard let s = slots.first, s.height > 0 else { return nil }
        return s.width * pixelWidth / (s.height * pixelHeight)
    }

    public enum FrameError: LocalizedError {
        case unreadable, opaque
        public var errorDescription: String? {
            switch self {
            case .unreadable: return tr("Không đọc được file khung", "Could not read the frame file")
            case .opaque: return tr("Khung cần có vùng trong suốt để đặt ảnh vào", "The frame needs a transparent area for the photo")
            }
        }
    }

    public static func detectSlot(_ image: CGImage) -> CGRect? {
        let scale = min(1, 800 / Double(max(image.width, image.height)))
        let w = max(Int(Double(image.width) * scale), 1), h = max(Int(Double(image.height) * scale), 1)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok = pixels.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var seen = [Bool](repeating: false, count: w * h)
        var best: (count: Int, x0: Int, y0: Int, x1: Int, y1: Int)?
        for start in 0..<(w * h) where !seen[start] && pixels[start * 4 + 3] < 64 {
            var stack = [start]
            seen[start] = true
            var r = (count: 0, x0: w, y0: h, x1: 0, y1: 0)
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                r.count += 1
                r.x0 = min(r.x0, x); r.x1 = max(r.x1, x); r.y0 = min(r.y0, y); r.y1 = max(r.y1, y)
                if x > 0 { push(i - 1) }
                if x < w - 1 { push(i + 1) }
                if y > 0 { push(i - w) }
                if y < h - 1 { push(i + w) }
            }
            if r.count > (best?.count ?? 0) { best = r }

            func push(_ j: Int) {
                if !seen[j] && pixels[j * 4 + 3] < 64 { seen[j] = true; stack.append(j) }
            }
        }
        guard let b = best, b.count > w * h / 50 else { return nil }
        let x0 = Double(max(b.x0 - 1, 0)), y0 = Double(max(b.y0 - 1, 0))
        let x1 = Double(min(b.x1 + 2, w)), y1 = Double(min(b.y1 + 2, h))
        return CGRect(x: x0 / Double(w), y: y0 / Double(h), width: (x1 - x0) / Double(w), height: (y1 - y0) / Double(h))
    }
}

public final class FrameStore {
    public let folder: URL
    public private(set) var templates: [FrameTemplate] = []
    private var index: URL { folder.appendingPathComponent("frames.json") }

    public init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: index), let t = try? JSONDecoder().decode([FrameTemplate].self, from: d) { templates = t }
    }

    public func template(_ id: String?) -> FrameTemplate? { templates.first { $0.id == id } }
    public func url(_ t: FrameTemplate) -> URL { folder.appendingPathComponent(t.file) }

    @discardableResult
    public func importPNG(_ url: URL) throws -> FrameTemplate {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw FrameTemplate.FrameError.unreadable
        }
        guard let slot = FrameTemplate.detectSlot(image) else { throw FrameTemplate.FrameError.opaque }
        let id = UUID().uuidString
        let t = FrameTemplate(id: id, name: url.deletingPathExtension().lastPathComponent, file: id + ".png",
                              pixelWidth: Double(image.width), pixelHeight: Double(image.height), slots: [slot])
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(t.file))
        templates.insert(t, at: 0)
        try JSONEncoder().encode(templates).write(to: index, options: .atomic)
        return t
    }

    public func delete(_ id: String) throws {
        guard let i = templates.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: url(templates[i]))
        templates.remove(at: i)
        try JSONEncoder().encode(templates).write(to: index, options: .atomic)
    }
}
