import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One press, drag and release of the brush. Positions are shares of the photo, from the lower left corner.
public struct BrushStroke: Codable, Equatable, Sendable {
    public var erase: Bool
    /// Share of the long edge.
    public var radius: Double
    /// 0 is a hard edge, 1 fades from the center.
    public var softness: Double
    /// Only colors like those under the center of the brush are covered.
    public var snap: Bool
    /// Pairs of 16 bit numbers, because a photo can hold thousands of points.
    private(set) var path = Data()

    public init(erase: Bool = false, radius: Double, softness: Double = 0.5, snap: Bool = false) {
        self.erase = erase
        self.radius = radius
        self.softness = softness
        self.snap = snap
    }

    public var count: Int { path.count / 4 }

    public subscript(_ i: Int) -> CGPoint {
        let s = path.startIndex + i * 4
        func value(_ k: Int) -> Double { Double(UInt16(path[s + k]) | UInt16(path[s + k + 1]) << 8) / 65535 * 2 - 0.5 }
        return CGPoint(x: value(0), y: value(2))
    }

    public mutating func append(_ p: CGPoint) {
        for v in [p.x, p.y] {
            let n = UInt16((min(max((Double(v) + 0.5) / 2, 0), 1) * 65535).rounded())
            path.append(UInt8(n & 255))
            path.append(UInt8(n >> 8))
        }
    }

    /// The same stroke, drawn further.
    func continues(_ o: BrushStroke) -> Bool {
        erase == o.erase && radius == o.radius && softness == o.softness && snap == o.snap && path.count >= o.path.count && path.prefix(o.path.count) == o.path
    }
}

/// A painted part of one photo with its own adjustments.
public struct BrushArea: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var strokes: [BrushStroke] = []
    /// Stops.
    public var exposure = 0.0
    public var contrast = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var saturation = 0.0
    /// Below zero blurs, above zero sharpens.
    public var detail = 0.0
    public init() {}
    public static let limit = 8

    public static let keys: [WritableKeyPath<BrushArea, Double>] = [\.exposure, \.contrast, \.temperature, \.tint, \.saturation, \.detail]
    public var adjusted: Bool { Self.keys.contains { self[keyPath: $0] != 0 } }
    var changesColor: Bool { Self.keys.contains { $0 != \BrushArea.detail && self[keyPath: $0] != 0 } }
}

extension Analyzer {
    /// A small brightened copy of the photo. It is kept with the photo so that the same colors decide
    /// what the brush covers in the preview, the thumbnail, a zoomed part and the exported file.
    public static func brushGuide(_ base: CIImage, _ auto: Adjustments, context: CIContext) -> Data? {
        let k = min(1, 1024 / max(base.extent.width, base.extent.height)), small = k < 1 ? ImageLoader.scale(base, k) : base
        guard let cg = context.createCGImage(Renderer.toned(small, auto), from: small.extent.integral, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
}

struct BrushGuide {
    let width: Int
    let height: Int
    /// Brightness and two color differences, spaced so that equal distances look about equally different.
    let colors: [SIMD3<Float>]

    init?(_ data: Data) {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        width = w
        height = h
        colors = (0..<(w * h)).map { i in
            let r = Float(px[i * 4]) / 255, g = Float(px[i * 4 + 1]) / 255, b = Float(px[i * 4 + 2]) / 255, y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            return SIMD3(y * 0.7, (r - y) * 1.5, (b - y) * 1.2)
        }
    }

    func color(_ x: Float, _ y: Float) -> SIMD3<Float> {
        let cx = min(max(Int(x), 1), width - 2), cy = min(max(Int(y), 1), height - 2)
        var sum = SIMD3<Float>.zero
        for v in cy - 1...cy + 1 { for u in cx - 1...cx + 1 { sum += colors[v * width + u] } }
        return sum / 9
    }
}

/// Turns strokes into gray masks. Drawing on continues from the mask that is already there.
final class BrushPainter {
    static let edge = 2048
    private struct Entry {
        var strokes: [BrushStroke]
        var guide: Data?
        var width, height: Int
        var bytes: [UInt8]
        var image: CIImage
    }
    private var entries: [Entry] = []
    private var guides: [(data: Data, guide: BrushGuide)] = []
    private let lock = NSLock()

    func mask(_ area: BrushArea, guide: Data?, size: CGSize) -> CIImage? {
        guard area.strokes.contains(where: { !$0.erase }), size.width > 0, size.height > 0 else { return nil }
        // Steps of 16 so that a preview and the full photo, rounded differently, share one mask.
        let long = max(size.width, size.height)
        func side(_ v: CGFloat) -> Int { max(Int((v / long * CGFloat(Self.edge) / 16).rounded()) * 16, 16) }
        let w = side(size.width), h = side(size.height), strokes = area.strokes
        let guide = strokes.contains { $0.snap } ? guide : nil
        lock.lock()
        defer { lock.unlock() }
        if let i = entries.firstIndex(where: { $0.width == w && $0.height == h && $0.strokes == strokes && $0.guide == guide }) {
            let hit = entries.remove(at: i)
            entries.append(hit)
            return hit.image
        }
        // The longest beginning that is already drawn.
        var best: (index: Int, full: Int)?
        for (i, e) in entries.enumerated() where e.width == w && e.height == h && e.guide == guide && !e.strokes.isEmpty && e.strokes.count <= strokes.count {
            let n = e.strokes.count - 1
            if strokes[n].continues(e.strokes[n]), Array(strokes.prefix(n)) == Array(e.strokes.prefix(n)), n >= best?.full ?? 0 { best = (i, n) }
        }
        var bytes: [UInt8], first = 0, from = 0
        if let best {
            let done = entries[best.index].strokes[best.full].count
            first = best.full
            from = max(done - 1, 0)
            // A stroke in progress replaces its shorter self. A finished one stays for undo.
            if best.full == strokes.count - 1 { bytes = entries.remove(at: best.index).bytes } else { bytes = entries[best.index].bytes }
        } else { bytes = [UInt8](repeating: 0, count: w * h) }
        let colors = guide.flatMap(read)
        bytes.withUnsafeMutableBufferPointer { b in
            for i in first..<strokes.count { Self.draw(strokes[i], from: i == first ? from : 0, b.baseAddress!, w, h, colors) }
        }
        let image = CIImage(bitmapData: Data(bytes), bytesPerRow: w, size: CGSize(width: w, height: h), format: .R8, colorSpace: nil)
        entries.append(Entry(strokes: strokes, guide: guide, width: w, height: h, bytes: bytes, image: image))
        if entries.count > 12 { entries.removeFirst() }
        return image
    }

    private func read(_ data: Data) -> BrushGuide? {
        if let hit = guides.first(where: { $0.data == data }) { return hit.guide }
        guard let g = BrushGuide(data) else { return nil }
        guides.append((data, g))
        if guides.count > 3 { guides.removeFirst() }
        return g
    }

    /// Adding keeps the larger value and erasing the smaller one, so drawing a part twice changes nothing.
    private static func draw(_ s: BrushStroke, from: Int, _ out: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ guide: BrushGuide?) {
        guard s.count > 0 else { return }
        let r = max(Float(s.radius) * Float(max(w, h)), 1), hard = min(r * Float(1 - min(max(s.softness, 0), 1)), r - 1)
        func place(_ i: Int) -> SIMD2<Float> { let p = s[i]; return SIMD2(Float(p.x) * Float(w), Float(1 - p.y) * Float(h)) }
        let guide = s.snap ? guide : nil
        var a = place(min(from, s.count - 1))
        if s.count == 1 { return capsule(a, a, r, hard, s.erase, out, w, h, guide) }
        for i in (from + 1)..<max(s.count, from + 1) {
            let b = place(i), d = b - a, length = (d * d).sum().squareRoot()
            // Colors are read along the way, so a fast drag still sees all of them.
            let steps = guide == nil ? 1 : max(Int((length / max(r * 0.3, 2)).rounded(.up)), 1)
            for k in 0..<steps { capsule(a + d * (Float(k) / Float(steps)), a + d * (Float(k + 1) / Float(steps)), r, hard, s.erase, out, w, h, guide) }
            a = b
        }
    }

    private static func capsule(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float, _ hard: Float, _ erase: Bool, _ out: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ guide: BrushGuide?) {
        let x0 = max(Int(min(a.x, b.x) - r), 0), x1 = min(Int(max(a.x, b.x) + r) + 1, w), y0 = max(Int(min(a.y, b.y) - r), 0), y1 = min(Int(max(a.y, b.y) + r) + 1, h)
        guard x0 < x1, y0 < y1 else { return }
        let d = b - a, squared = max((d * d).sum(), 1e-6), fade = 1 / max(r - hard, 1e-3)
        var gx: Float = 0, gy: Float = 0, like = SIMD3<Float>.zero
        if let guide {
            gx = Float(guide.width) / Float(w)
            gy = Float(guide.height) / Float(h)
            guard b.x >= 0, b.y >= 0, b.x < Float(w), b.y < Float(h) else { return }
            like = guide.color(b.x * gx, b.y * gy)
        }
        func paint(_ colors: UnsafePointer<SIMD3<Float>>?) {
            func line(_ y: Int) {
                let py = Float(y) + 0.5 - a.y, row = out + y * w
                let near = colors.map { $0 + min(Int((Float(y) + 0.5) * gy), guide!.height - 1) * guide!.width }
                for x in x0..<x1 {
                    let px = Float(x) + 0.5 - a.x, t = min(max((px * d.x + py * d.y) / squared, 0), 1)
                    let ex = px - d.x * t, ey = py - d.y * t, far = ex * ex + ey * ey
                    if far >= r * r { continue }
                    var v: Float = 1
                    if far > hard * hard {
                        let k = 1 - (far.squareRoot() - hard) * fade
                        v = k * k * (3 - 2 * k)
                    }
                    if let near {
                        let c = near[min(Int((Float(x) + 0.5) * gx), guide!.width - 1)] - like
                        let off = min(max(((c * c).sum().squareRoot() - 0.07) / 0.08, 0), 1)
                        if off >= 1 { continue }
                        v *= 1 - off * off * (3 - 2 * off)
                    }
                    let n = UInt8(v * 255 + 0.5)
                    if erase { row[x] = min(row[x], 255 - n) } else { row[x] = max(row[x], n) }
                }
            }
            // Rows do not touch each other, so a big brush uses several cores.
            let rows = y1 - y0
            if rows * (x1 - x0) < 40_000 { for y in y0..<y1 { line(y) } } else {
                DispatchQueue.concurrentPerform(iterations: 6) { part in for y in (y0 + rows * part / 6)..<(y0 + rows * (part + 1) / 6) { line(y) } }
            }
        }
        if let guide { guide.colors.withUnsafeBufferPointer { paint($0.baseAddress) } } else { paint(nil) }
    }
}

/// Applies the painted areas to the picture.
final class BrushLight {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    static float brushLuma(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
    static float brushGuide(float3 c) { return pow(clamp(brushLuma(c), 0.0f, 2.0f), 1.0f / 2.2f); }
    [[stitchable]] float4 brushPair(coreimage::sample_t s, coreimage::sample_t mask) { float i = brushGuide(s.rgb); return float4(i, mask.r, i * mask.r, i * i); }
    [[stitchable]] float4 brushFit(coreimage::sample_t m) {
        float a = (m.b - m.r * m.g) / (max(m.a - m.r * m.r, 0.0f) + 0.0008f);
        return float4(a, m.g - a * m.r, 0.0f, 1.0f);
    }
    [[stitchable]] float4 brushEdge(coreimage::sample_t s, coreimage::sample_t fit) { return float4(float3(clamp(fit.r * brushGuide(s.rgb) + fit.g, 0.0f, 1.0f)), 1.0f); }
    [[stitchable]] float4 brushTone(coreimage::sample_t s, coreimage::sample_t mask, float3 gain, float contrast, float saturation, float middle) {
        float m = clamp(mask.r, 0.0f, 1.0f);
        float3 c = max(s.rgb, 0.0f) * exp2(gain * m);
        float y = brushLuma(c);
        if (contrast != 0.0f && y > 1e-6f) {
            float t = y / middle, k = pow(t, contrast * m);
            // Very bright and very dark parts change less, so nothing burns out.
            c *= mix(1.0f, k, 1.0f / (1.0f + 0.12f * abs(log2(t))));
            y = brushLuma(c);
        }
        c = max(mix(float3(y), c, 1.0f + saturation * m), 0.0f);
        return float4(m > 0.0f ? c : s.rgb, s.a);
    }
    [[stitchable]] float4 brushDetail(coreimage::sample_t s, coreimage::sample_t soft, coreimage::sample_t mask, float amount) {
        return float4(max(s.rgb + (s.rgb - soft.rgb) * amount * clamp(mask.r, 0.0f, 1.0f), 0.0f), s.a);
    }
    [[stitchable]] float4 brushMark(coreimage::sample_t s, coreimage::sample_t mask) { return float4(mix(s.rgb, float3(1.0f, 0.15f, 0.04f), 0.55f * clamp(mask.r, 0.0f, 1.0f)), s.a); }
    """
    private static let kernels: [String: CIColorKernel] = {
        let all = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: all.compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } })
    }()
    static var ready: Bool { kernels.count == 6 }

    private let painter = BrushPainter()

    /// `image` is the untouched picture. An area painted with color matching gets its edge pulled onto the nearest one there.
    func mask(_ area: BrushArea, on image: CIImage, _ analysis: PhotoAnalysis, size: CGSize, transform: CGAffineTransform) -> CIImage? {
        guard Self.ready, let m = painter.mask(area, guide: analysis.guide, size: size) else { return nil }
        let e = image.extent, k = Self.kernels
        let place = CGAffineTransform(scaleX: size.width / m.extent.width, y: size.height / m.extent.height).concatenating(transform)
        let shape = m.clampedToExtent().samplingLinear().transformed(by: place).cropped(to: e)
        guard analysis.guide != nil, area.strokes.contains(where: { $0.snap }) else { return shape }
        let reach = max(size.width, size.height) * 0.0014
        func soft(_ i: CIImage, _ s: Double) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: e) }
        guard let pair = k["brushPair"]?.apply(extent: e, arguments: [image, shape]), let fit = k["brushFit"]?.apply(extent: e, arguments: [soft(pair, reach)]) else { return shape }
        return k["brushEdge"]?.apply(extent: e, arguments: [image, soft(fit, reach * 0.5)]) ?? shape
    }

    /// Light and color, before the tone curve so that highlights still roll off. `exposure` is what the whole photo gets later.
    func tone(_ image: CIImage, _ area: BrushArea, _ mask: CIImage, exposure: Double) -> CIImage {
        guard area.changesColor else { return image }
        let t = area.temperature / 100, g = area.tint / 100
        var c = SIMD3<Float>(Float(0.28 * t + 0.06 * g), Float(-0.16 * g), Float(-0.28 * t + 0.06 * g))
        c -= logf(ColorBaker.luma(SIMD3(expf(c.x), expf(c.y), expf(c.z))))
        c = c / logf(2) + Float(area.exposure)
        return Self.kernels["brushTone"]?.apply(extent: image.extent, arguments: [image, mask, CIVector(x: CGFloat(c.x), y: CGFloat(c.y), z: CGFloat(c.z)),
            area.contrast / 100 * 0.6, area.saturation / 100, 0.18 / pow(2, exposure)]) ?? image
    }

    func detail(_ image: CIImage, _ area: BrushArea, _ mask: CIImage, long: CGFloat) -> CIImage {
        guard area.detail != 0 else { return image }
        let v = area.detail / 100, sigma = v > 0 ? max(long * 0.0008, 0.6) : long * 0.006 * -v
        let soft = image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent)
        return Self.kernels["brushDetail"]?.apply(extent: image.extent, arguments: [image, soft, mask, v > 0 ? v * 1.6 : -1]) ?? image
    }

    func marked(_ image: CIImage, _ mask: CIImage) -> CIImage { Self.kernels["brushMark"]?.apply(extent: image.extent, arguments: [image, mask]) ?? image }
}
