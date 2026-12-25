import CoreImage
import Foundation
import Vision

public enum Analyzer {
    public static let maxAutoAngle = 8.0

    public static func analyze(_ base: CIImage, context: CIContext) -> PhotoAnalysis {
        var r = PhotoAnalysis()
        r.auto = autoTone(base, context: context)
        let level = horizon(base, context: context)
        r.detectedAngle = level.angle
        r.levelConfident = level.confident
        r.faces = faces(base, context: context)
        return r
    }

    static func pixels(_ image: CIImage, longEdge: CGFloat, context: CIContext) -> [SIMD4<Float>] {
        let k = min(1, longEdge / max(image.extent.width, image.extent.height))
        let small = k < 1 ? ImageLoader.scale(image, k) : image
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 0, h > 0 else { return [] }
        var out = [SIMD4<Float>](repeating: .zero, count: w * h)
        out.withUnsafeMutableBytes {
            context.render(small, toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: small.extent, format: .RGBAf, colorSpace: ImageLoader.linearSpace)
        }
        return out
    }

    public static func autoTone(_ base: CIImage, context: CIContext) -> Adjustments {
        autoTone(pixels: pixels(base, longEdge: 256, context: context).map { SIMD3($0.x, $0.y, $0.z) }, face: face(base, context: context))
    }

    public struct FaceTone: Equatable, Sendable {
        public var middle: Double
        public var bright: Double
        public init(middle: Double, bright: Double) {
            self.middle = middle
            self.bright = bright
        }
    }

    public static func face(_ base: CIImage, context: CIContext) -> FaceTone? {
        let k = min(1, 800 / max(base.extent.width, base.extent.height))
        let image = k < 1 ? ImageLoader.scale(base, k) : base
        let e = image.extent
        guard let cg = context.createCGImage(image, from: e) else { return nil }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        let boxes = (request.results ?? []).map(\.boundingBox).filter { $0.height * e.height > max(e.width, e.height) * 0.07 }
        guard let largest = boxes.map(\.height).max() else { return nil }
        var lum: [Float] = []
        for b in boxes where b.height > largest * 0.6 {
            let area = CGRect(x: e.minX + b.minX * e.width, y: e.minY + b.minY * e.height, width: b.width * e.width, height: b.height * e.height)
            let skin = area.insetBy(dx: area.width * 0.18, dy: area.height * 0.18).integral.intersection(e)
            if skin.width > 4 && skin.height > 4 { lum += pixels(image.cropped(to: skin), longEdge: 64, context: context).map { max(ColorBaker.luma(SIMD3($0.x, $0.y, $0.z)), 0) } }
        }
        guard lum.count > 16 else { return nil }
        lum.sort()
        return FaceTone(middle: Double(lum[lum.count / 2]), bright: Double(lum[lum.count * 85 / 100]))
    }

    public static func autoTone(pixels: [SIMD3<Float>], face: FaceTone? = nil) -> Adjustments {
        var a = Adjustments()
        guard pixels.count > 16 else { return a }
        let lum = pixels.map { max(ColorBaker.luma($0), 0) }.sorted()
        func pct(_ p: Double) -> Double { Double(lum[min(Int(Double(lum.count) * p), lum.count - 1)]) }
        func gamma(_ v: Double) -> Double { Double(ColorBaker.toGamma(Float(v))) }
        let mean = lum.reduce(0.0) { $0 + gamma(Double($1)) } / Double(lum.count)
        let key = 0.5 * gamma(pct(0.5)) + 0.5 * mean
        let target = 0.46
        let wanted = log2(Double(ColorBaker.toLinear(Float(target))) / max(Double(ColorBaker.toLinear(Float(key))), 1e-4))
        var ev = min(max(wanted * 0.65, -2), 3)
        if ev > 0 { ev = min(ev, max(0, log2(1.7 / max(pct(0.97), 1e-4)))) }
        if let face {
            if ev > 0 { ev = min(ev, max(0, log2(Double(ColorBaker.toLinear(0.66)) / max(face.bright, 1e-4)))) }
            if ev < 0 { ev = min(0, max(ev, log2(Double(ColorBaker.toLinear(0.6)) / max(face.middle, 1e-4)))) }
        }
        if abs(ev) < 0.05 { ev = 0 }
        let k = pow(2, ev)
        let p1 = gamma(pct(0.01) * k), p10 = gamma(pct(0.1) * k), p99 = gamma(pct(0.99) * k), p995 = gamma(pct(0.995) * k)
        let spread = gamma(pct(0.9) * k) - p10
        a.exposure = (ev * 100).rounded() / 100
        if p99 > 0.92 { a.highlights = -min((p99 - 0.92) / 0.35, 1) * 80 }
        if p10 < 0.22 { a.shadows = (0.22 - p10) / 0.22 * 75 }
        if p995 < 0.94 { a.whites = min((0.94 - p995) / 0.25, 1) * 35 }
        if p1 > 0.05 { a.blacks = -min((p1 - 0.05) / 0.12, 1) * 40 }
        if spread < 0.45 { a.contrast = (0.45 - spread) / 0.45 * 30 }
        var chroma = 0.0
        for p in pixels { chroma += Double(ColorBaker.toGamma(max(p.max(), 0)) - ColorBaker.toGamma(max(p.min(), 0))) }
        chroma /= Double(pixels.count)
        a.vibrance = chroma < 0.01 ? 0 : min(max((0.3 - chroma) / 0.3, 0), 1) * 22
        for key in [\Adjustments.highlights, \.shadows, \.whites, \.blacks, \.contrast, \.vibrance] { a[keyPath: key] = a[keyPath: key].rounded() }
        return a
    }

    public static func horizon(_ base: CIImage, context: CIContext) -> (angle: Double?, confident: Bool) {
        let k = min(1, 1200 / max(base.extent.width, base.extent.height))
        let image = k < 1 ? ImageLoader.scale(base, k) : base
        guard let full = detect(image, context) else { return (nil, false) }
        let e = image.extent
        let checks = [e.insetBy(dx: e.width * 0.1, dy: e.height * 0.1),
                      CGRect(x: 0, y: e.height * 0.05, width: e.width * 0.75, height: e.height * 0.9),
                      CGRect(x: e.width * 0.25, y: e.height * 0.05, width: e.width * 0.75, height: e.height * 0.9)]
        let angles = checks.compactMap { detect(image.cropped(to: $0.integral), context) }
        let agree = angles.filter { abs($0 - full) < 0.8 }.count
        let confident = agree >= 2 && abs(full) <= maxAutoAngle
        return ((full * 100).rounded() / 100, confident)
    }

    static func detect(_ image: CIImage, _ context: CIContext) -> Double? {
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        let request = VNDetectHorizonRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let o = request.results?.first else { return nil }
        return Double(o.angle) * 180 / .pi
    }
}
