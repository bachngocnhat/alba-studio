import CoreGraphics
import Foundation
import ImageIO

/// The small picture the camera stored inside the file. It is there at once, before macOS has decoded anything.
public enum EmbeddedPreview {
    public static func image(_ url: URL, longEdge: Int = 360) -> CGImage? {
        guard ImageLoader.isRAW(url) else {
            return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { shrink($0, longEdge, embeddedOnly: true) }
        }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), let found = jpeg(in: data, atLeast: longEdge) else { return nil }
        guard let source = CGImageSourceCreateWithData(data.subdata(in: found.range) as CFData, nil), let small = shrink(source, longEdge, embeddedOnly: false) else { return nil }
        return turned(small, found.orientation)
    }

    private static func shrink(_ s: CGImageSource, _ edge: Int, embeddedOnly: Bool) -> CGImage? {
        var options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceCreateThumbnailWithTransform: embeddedOnly]
        options[embeddedOnly ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways] = !embeddedOnly
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary)
    }

    private static func turned(_ i: CGImage, _ orientation: Int) -> CGImage {
        guard [3, 6, 8].contains(orientation) else { return i }
        let side = orientation != 3, w = side ? i.height : i.width, h = side ? i.width : i.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return i }
        c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        c.rotate(by: orientation == 3 ? .pi : orientation == 6 ? -.pi / 2 : .pi / 2)
        c.draw(i, in: CGRect(x: -CGFloat(i.width) / 2, y: -CGFloat(i.height) / 2, width: CGFloat(i.width), height: CGFloat(i.height)))
        return c.makeImage() ?? i
    }

    /// Reads the TIFF directories that ARW, NEF, CR2 and DNG files start with.
    static func jpeg(in d: Data, atLeast edge: Int) -> (range: Range<Int>, orientation: Int)? {
        guard d.count > 16, let little = [[0x49, 0x49]: true, [0x4D, 0x4D]: false][[UInt8](d.prefix(2))] else { return nil }
        func number(_ at: Int, _ size: Int) -> Int {
            guard at >= 0, at + size <= d.count else { return 0 }
            return (0..<size).reduce(0) { $0 | Int(d[d.startIndex + at + $1]) << (8 * (little ? $1 : size - 1 - $1)) }
        }
        guard number(2, 2) == 42 else { return nil }
        var queue = [number(4, 4)], seen = Set<Int>(), found: [Range<Int>] = [], orientation = 1
        while let at = queue.popLast(), seen.count < 24 {
            guard at > 0, seen.insert(at).inserted else { continue }
            let first = seen.count == 1, count = min(number(at, 2), 400)
            var start = 0, length = 0, strip = 0, stripLength = 0, compression = 0
            for i in 0..<count {
                let e = at + 2 + i * 12, tag = number(e, 2), type = number(e + 2, 2), n = number(e + 4, 4)
                let value = type == 3 ? number(e + 8, 2) : number(e + 8, 4)
                switch tag {
                case 259: compression = value
                case 273 where n == 1: strip = value
                case 279 where n == 1: stripLength = value
                case 274 where first: orientation = value
                case 330: queue += n == 1 ? [value] : (0..<min(n, 8)).map { number(value + $0 * 4, 4) }
                case 513: start = value
                case 514: length = value
                default: break
                }
            }
            if start == 0 && (compression == 6 || compression == 7) { start = strip; length = stripLength }
            if start > 0, length > 1000, start + length <= d.count, number(start, 1) == 0xFF, number(start + 1, 1) == 0xD8 { found.append(start..<(start + length)) }
            queue.append(number(at + 2 + count * 12, 4))
        }
        func size(_ r: Range<Int>) -> Int {
            let p = CGImageSourceCreateWithData(d.subdata(in: r) as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            return max(p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }
        let sorted = found.sorted { $0.count < $1.count }
        return (sorted.first { size($0) >= edge } ?? sorted.last).map { ($0, orientation) }
    }
}
