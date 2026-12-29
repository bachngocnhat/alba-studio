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
        let front = subjects(base, context: context)
        r.subject = front.mask
        r.parts = front.parts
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
        func stops(_ from: Double, to target: Double) -> Double { log2(Double(ColorBaker.toLinear(Float(target))) / max(from, 1e-4)) }

        // Exposure: only move photos that are really too dark or too bright, so a bright sky stays bright.
        let mean = lum.reduce(0.0) { $0 + gamma(Double($1)) } / Double(lum.count)
        let key = Double(ColorBaker.toLinear(Float(0.5 * gamma(pct(0.5)) + 0.5 * mean)))
        var ev = 0.0
        if stops(key, to: 0.46) > 0 {
            ev = min(stops(key, to: 0.46) * 0.6, 3)
            ev = min(ev, max(0, log2(1.5 / max(pct(0.97), 1e-4))))
        } else if stops(key, to: 0.7) < 0 { ev = max(stops(key, to: 0.7) * 0.65, -2) }
        // A photo with nothing bright in it is underexposed even when its middle looks fine.
        let depth = min(max((gamma(pct(0.99)) / max(gamma(pct(0.01)), 0.02) - 1) / 1.5, 0), 1)
        let empty = stops(pct(0.99), to: 0.84)
        if empty > 0 { ev = max(ev, min(empty * 0.85, stops(key, to: 0.6), 3) * depth) }
        if let face {
            // A face in the shade is worth some highlight room, which the highlights slider then recovers.
            let room = max(0, log2(3 / max(pct(0.95), 1e-4)))
            ev = max(ev, min(stops(face.middle, to: 0.52) * 0.5, room, 1.5))
            if ev > 0 { ev = min(ev, max(0, stops(face.bright, to: 0.7))) }
            if ev < 0 { ev = min(0, max(ev, stops(face.middle, to: 0.6))) }
        }
        if abs(ev) < 0.05 { ev = 0 }
        a.exposure = (ev * 100).rounded() / 100

        // The other sliders are solved against the app's own tone curve instead of guessed.
        let k = pow(2, a.exposure)
        func result(_ p: Double) -> Double {
            let params = ColorBaker.Params(a, nil, 1)
            return Double(ColorBaker.toneChannel(ColorBaker.toneLuma(Float(gamma(pct(p) * k)), params), params))
        }
        func solve(_ slider: WritableKeyPath<Adjustments, Double>, _ range: ClosedRange<Double>, _ percentile: Double, to target: Double) {
            var low = range.lowerBound, high = range.upperBound
            for _ in 0..<10 {
                a[keyPath: slider] = (low + high) / 2
                if result(percentile) < target { low = a[keyPath: slider] } else { high = a[keyPath: slider] }
            }
        }
        // Flat, empty frames have no range to stretch.
        let range = min(max((gamma(pct(0.99) * k) - gamma(pct(0.01) * k)) / 0.3, 0), 1)
        if gamma(pct(0.985) * k) > 0.95 { solve(\.highlights, -100...0, 0.985, to: 0.95) }
        if result(0.1) < 0.15 { solve(\.shadows, 0...50, 0.1, to: 0.15) }
        for _ in 0..<2 {
            solve(\.whites, 0...(65 * range), 0.995, to: 0.965)
            solve(\.blacks, (-55 * range)...0, 0.005, to: 0.02)
            a.contrast = min(max((0.66 - (result(0.9) - result(0.1))) / 0.3, 0), 1) * 28 * range
        }
        var chroma = 0.0
        for p in pixels { chroma += Double(ColorBaker.toGamma(max(p.max(), 0)) - ColorBaker.toGamma(max(p.min(), 0))) }
        chroma /= Double(pixels.count)
        a.vibrance = chroma < 0.01 ? 0 : min(max((0.3 - chroma) / 0.3, 0), 1) * 22
        for key in [\Adjustments.highlights, \.shadows, \.whites, \.blacks, \.contrast, \.vibrance] { a[keyPath: key] = a[keyPath: key].rounded() + 0 }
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
