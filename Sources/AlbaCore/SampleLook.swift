import CoreImage
import Foundation

/// What the colors of one or more finished photos look like, without knowing the originals.
struct LookStats {
    struct Band { var share = 0.0, hue = 0.0, chroma = 0.0 }
    static let marks = [0.01, 0.1, 0.25, 0.5, 0.75, 0.9, 0.99]
    static let zones: [Float] = [0.2, 0.5, 0.8]

    var tones: [Double]
    var casts: [SIMD3<Double>]
    var bands: [Band]
    var chroma: Double

    /// Pixels are display values from 0 to 1.
    init(_ pixels: [SIMD3<Float>]) {
        let lum = pixels.map { Double(ColorBaker.luma($0)) }.sorted()
        tones = Self.marks.map { lum[min(Int(Double(lum.count) * $0), lum.count - 1)] }
        var sums = [SIMD3<Double>](repeating: .zero, count: 3), weights = [0.0, 0, 0]
        var found = [Band](repeating: Band(), count: 8), turns = [SIMD2<Double>](repeating: .zero, count: 8)
        var total = 0.0
        for p in pixels {
            let c = p.max() - p.min(), l = ColorBaker.luma(p)
            total += Double(c)
            if c < 0.22 {
                let cast = SIMD3<Double>(p - l)
                for i in 0..<3 {
                    let w = Double(max(0, 1 - abs(l - Self.zones[i]) / 0.2))
                    sums[i] += cast * w
                    weights[i] += w
                }
            }
            guard c > 0.08 else { continue }
            let h = ColorBaker.toHSL(p).h
            let i = (0..<8).min { Self.apart(h, ColorBaker.bandCenters[$0]) < Self.apart(h, ColorBaker.bandCenters[$1]) }!
            found[i].share += 1
            found[i].chroma += Double(c)
            turns[i] += SIMD2(cos(Double(h) * .pi / 180), sin(Double(h) * .pi / 180)) * Double(c)
        }
        let enough = Double(pixels.count) * 0.01
        casts = (0..<3).map { weights[$0] > enough ? sums[$0] / weights[$0] : .zero }
        bands = (0..<8).map { i in
            var b = found[i]
            guard b.share > 0 else { return b }
            b.chroma /= b.share
            b.share /= Double(pixels.count)
            b.hue = atan2(turns[i].y, turns[i].x) * 180 / .pi
            return b
        }
        chroma = total / Double(max(pixels.count, 1))
    }

    static func apart(_ a: Float, _ b: Float) -> Float {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
}

public enum SampleLook {
    // Typical values of ordinary, evenly corrected photos. A sample is described by how it differs from these.
    static let tones = [0.01, 0.15, 0.245, 0.37, 0.60, 0.785, 0.965]
    /// Real scenes are slightly warm on average.
    static let warmth = SIMD3<Double>(0.014, -0.002, -0.022)
    static let bandHue: [Double] = [8, 30, 52, 100, 185, 222, 268, 325]
    static let bandChroma: [Double] = [0.24, 0.25, 0.23, 0.18, 0.15, 0.16, 0.14, 0.24]

    public static func pixels(_ image: CIImage, context: CIContext) -> [SIMD3<Float>] {
        Analyzer.pixels(image, longEdge: 200, context: context).map { p in
            SIMD3(ColorBaker.toGamma(p.x), ColorBaker.toGamma(p.y), ColorBaker.toGamma(p.z)).clamped(lowerBound: .zero, upperBound: .one)
        }
    }

    /// Every sample counts the same, whatever its size.
    public static func adjustments(from samples: [[SIMD3<Float>]]) -> Adjustments? {
        let good = samples.filter { $0.count > 400 }
        guard let count = good.map(\.count).min() else { return nil }
        let even = good.flatMap { s in (0..<count).map { s[$0 * s.count / count] } }
        return fit(LookStats(even))
    }

    static func fit(_ s: LookStats) -> Adjustments {
        var a = Adjustments()
        func limit(_ v: Double, _ m: Double) -> Double { min(max(v, -m), m).rounded() + 0 }

        // Tone: the ends of the range belong to the look, the middle mostly belongs to the scene.
        let trust = [0.9, 0.6, 0.55, 0.55, 0.55, 0.6, 0.9]
        var points = [CurvePoint(0, min(max((s.tones[0] - tones[0]) * 0.8, 0), 0.12) * 255)]
        for i in tones.indices {
            let y = (tones[i] + min(max((s.tones[i] - tones[i]) * trust[i], -0.15), 0.15)) * 255
            if let last = points.last, tones[i] * 255 - last.x > 12 { points.append(CurvePoint((tones[i] * 255).rounded(), max(y, last.y + (tones[i] * 255 - last.x) * 0.45))) }
        }
        let top = min(255 - min(max((tones[6] - s.tones[6]) * 0.8, 0), 0.14) * 255, 255)
        points[points.count - 1].y = min(points[points.count - 1].y, top - 3)
        points.append(CurvePoint(255, top))
        a.curve = points.map { CurvePoint($0.x, $0.y.rounded()) }

        if s.chroma < 0.012 {
            a.grayscale = true
            return a
        }

        // Tint of near gray areas, solved for the three grading zones together.
        let weights = LookStats.zones.map { l -> [Double] in let l = Double(l); return [(1 - l) * (1 - l), 4 * l * (1 - l), l * l] }
        var zone = [SIMD3<Double>](repeating: .zero, count: 3)
        for _ in 0..<60 {
            for k in 0..<3 {
                var push = SIMD3<Double>.zero, size = 0.05
                for r in 0..<3 {
                    let left = (s.casts[r] == .zero ? .zero : s.casts[r] - warmth) * 0.85 - (0..<3).filter { $0 != k }.reduce(SIMD3<Double>.zero) { $0 + zone[$1] * weights[r][$1] * 0.22 }
                    push += left * weights[r][k] * 0.22
                    size += pow(weights[r][k] * 0.22, 2)
                }
                zone[k] = push / size
            }
        }
        func grade(_ v: SIMD3<Double>) -> GradeZone {
            var best = (hue: 0.0, amount: 0.0)
            for h in stride(from: 0.0, to: 360, by: 4) {
                let c = ColorBaker.hueColor(Float(h)), t = SIMD3<Double>(c - ColorBaker.luma(c))
                let length = (t * t).sum(), along = (v * t).sum() / length.squareRoot()
                if along > best.amount { best = (h, along) }
            }
            let c = ColorBaker.hueColor(Float(best.hue)), t = SIMD3<Double>(c - ColorBaker.luma(c))
            let amount = min(best.amount / (t * t).sum().squareRoot() * 100, 45).rounded()
            return amount < 2 ? GradeZone() : GradeZone(hue: best.hue, saturation: amount)
        }
        a.gradeShadow = grade(zone[0])
        a.gradeMidtone = grade(zone[1])
        a.gradeHighlight = grade(zone[2])

        for i in 0..<8 where s.bands[i].share > 0.004 {
            let b = s.bands[i], sure = min(b.share / 0.03, 1), skin = i < 2
            var turn = b.hue - bandHue[i]
            if turn > 180 { turn -= 360 }
            if turn < -180 { turn += 360 }
            a.hue[i] = limit(turn / 30 * 100 * 0.6 * sure, skin ? 18 : 55)
            a.bandSaturation[i] = limit((b.chroma / bandChroma[i] - 1) * 100 * 0.6 * sure, skin ? 30 : 50)
        }
        return a
    }
}
