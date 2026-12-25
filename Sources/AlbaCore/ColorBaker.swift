import Foundation

public enum ColorBaker {
    public static let dimension = 64
    public static let fastDimension = 32
    public static let headroom: Float = 4

    static func toLinear(_ v: Float) -> Float {
        v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    static func toGamma(_ v: Float) -> Float {
        v <= 0.0031308 ? max(v, 0) * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
    }

    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

    static func luma(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    static func hueColor(_ degrees: Float) -> SIMD3<Float> { fromHSL(degrees, 1, 0.5) }

    static func toHSL(_ c: SIMD3<Float>) -> (h: Float, s: Float, l: Float) {
        let hi = c.max(), lo = c.min()
        let l = (hi + lo) / 2
        let d = hi - lo
        if d < 1e-6 { return (0, 0, l) }
        let s = d / max(1 - abs(2 * l - 1), 1e-5)
        var h: Float
        if hi == c.x { h = (c.y - c.z) / d } else if hi == c.y { h = (c.z - c.x) / d + 2 } else { h = (c.x - c.y) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return (h, min(s, 1), l)
    }

    static func fromHSL(_ h: Float, _ s: Float, _ l: Float) -> SIMD3<Float> {
        let c = (1 - abs(2 * l - 1)) * s
        var hue = h.truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let k = hue / 60
        let x = c * (1 - abs(k.truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let rgb: SIMD3<Float>
        switch Int(k) {
        case 0: rgb = SIMD3(c, x, 0)
        case 1: rgb = SIMD3(x, c, 0)
        case 2: rgb = SIMD3(0, c, x)
        case 3: rgb = SIMD3(0, x, c)
        case 4: rgb = SIMD3(x, 0, c)
        default: rgb = SIMD3(c, 0, x)
        }
        return rgb + m
    }

    static let bandCenters: [Float] = [0, 30, 60, 120, 180, 240, 270, 300, 360]

    static func bandValue(_ h: Float, _ values: [Float]) -> Float {
        for i in 0..<8 where h <= bandCenters[i + 1] {
            let t = (h - bandCenters[i]) / (bandCenters[i + 1] - bandCenters[i])
            return mix(values[i], values[(i + 1) % 8], t)
        }
        return values[0]
    }

    public static func curveTable(_ points: [CurvePoint], amount: Double = 1, count: Int = 1024) -> [Float]? {
        let p = points.sorted { $0.x < $1.x }
        guard p.count >= 2, p.contains(where: { abs($0.x - $0.y) > 0.01 }) else { return nil }
        let n = p.count
        var slopes = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { slopes[i] = (p[i + 1].y - p[i].y) / max(p[i + 1].x - p[i].x, 1e-6) }
        var m = [Double](repeating: 0, count: n)
        m[0] = slopes[0]
        m[n - 1] = slopes[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                m[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : 2 * slopes[i - 1] * slopes[i] / (slopes[i - 1] + slopes[i])
            }
        }
        return (0..<count).map { index in
            let x = Double(index) / Double(count - 1) * 255
            var y: Double
            if x <= p[0].x { y = p[0].y } else if x >= p[n - 1].x { y = p[n - 1].y } else {
                var i = 0
                while i < n - 2 && x > p[i + 1].x { i += 1 }
                let h = p[i + 1].x - p[i].x
                let t = (x - p[i].x) / h
                let t2 = t * t, t3 = t2 * t
                y = (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * h * m[i]
                y += (-2 * t3 + 3 * t2) * p[i + 1].y + (t3 - t2) * h * m[i + 1]
            }
            return Float(min(max((x + (y - x) * amount) / 255, 0), 1))
        }
    }

    static func lookup(_ table: [Float], _ v: Float) -> Float {
        let p = min(max(v, 0), 1) * Float(table.count - 1)
        let i = Int(p)
        let j = min(i + 1, table.count - 1)
        return mix(table[i], table[j], p - Float(i))
    }

    struct Params {
        var gain: SIMD3<Float>
        var highlights, shadows, whites, blacks, contrast, dehaze, vibrance, saturation: Float
        var parametric: [Float]
        var hue, bandSaturation, bandLuminance, primaryHue, primarySaturation: [Float]
        var hasBands, hasPrimaries, hasParametric: Bool
        var zones: [(tint: SIMD3<Float>, amount: Float, lum: Float)]
        var balance: Float
        var master, red, green, blue: [Float]?
        var grayscale: Bool
        var lut: CubeLUT?
        var lutAmount: Float

        init(_ a: Adjustments, _ lut: CubeLUT?, _ lutAmount: Double) {
            func f(_ v: Double) -> Float { Float(v / 100) }
            func fs(_ v: [Double]) -> [Float] { v.map { Float($0 / 100) } }
            let t = f(a.temperature), g = f(a.tint)
            var wb = SIMD3<Float>(expf(0.28 * t + 0.06 * g), expf(-0.16 * g), expf(-0.28 * t + 0.06 * g))
            wb /= ColorBaker.luma(wb)
            gain = wb * powf(2, Float(a.exposure))
            highlights = f(a.highlights)
            shadows = f(a.shadows)
            whites = f(a.whites)
            blacks = f(a.blacks)
            contrast = f(a.contrast)
            dehaze = f(a.dehaze)
            vibrance = f(a.vibrance)
            saturation = f(a.saturation)
            parametric = fs(a.parametric)
            hue = fs(a.hue)
            bandSaturation = fs(a.bandSaturation)
            bandLuminance = fs(a.bandLuminance)
            primaryHue = fs(a.primaryHue)
            primarySaturation = fs(a.primarySaturation)
            hasBands = (hue + bandSaturation + bandLuminance).contains { $0 != 0 }
            hasPrimaries = (primaryHue + primarySaturation).contains { $0 != 0 }
            hasParametric = parametric.contains { $0 != 0 }
            zones = [a.gradeShadow, a.gradeMidtone, a.gradeHighlight, a.gradeGlobal].map {
                let c = ColorBaker.hueColor(Float($0.hue))
                return (c - ColorBaker.luma(c), f($0.saturation), f($0.luminance))
            }
            balance = f(a.gradeBalance)
            master = ColorBaker.curveTable(a.curve, amount: a.curveAmount)
            red = ColorBaker.curveTable(a.curveRed, amount: a.curveAmount)
            green = ColorBaker.curveTable(a.curveGreen, amount: a.curveAmount)
            blue = ColorBaker.curveTable(a.curveBlue, amount: a.curveAmount)
            grayscale = a.grayscale
            self.lut = lut
            self.lutAmount = Float(lutAmount)
        }
    }

    static func toneLuma(_ input: Float, _ p: Params) -> Float {
        var l = input
        if p.shadows != 0 && l < 0.6 {
            let k: Float = p.shadows > 0 ? 1.4 : 0.8
            let w = 1 - l / 0.6
            l += p.shadows * k * l * w * w
        }
        if p.highlights != 0 && l > 0.5 {
            let x = (l - 0.5) / 0.5
            if p.highlights < 0 {
                l = 0.5 + 0.5 * mix(x, 1 - expf(-x), -p.highlights)
            } else if x < 1 {
                l += p.highlights * 0.2 * x * (1 - x)
            }
        }
        return l
    }

    static func toneChannel(_ input: Float, _ p: Params) -> Float {
        var v = max(input, 0)
        if p.whites != 0 { v += p.whites * 0.2 * v * v * v }
        v = min(v, 1)
        if p.blacks != 0 {
            let w = (1 - v) * (1 - v)
            v += p.blacks * 0.12 * w * w
        }
        if p.dehaze != 0 {
            let k = p.dehaze * 0.14
            v = p.dehaze > 0 ? (v - k) / (1 - k) : v * (1 + k) - k
        }
        v = min(max(v, 0), 1)
        if p.contrast != 0 { v += p.contrast * 0.7 * (v * v * (3 - 2 * v) - v) }
        if p.hasParametric {
            let centers: [Float] = [0.12, 0.37, 0.62, 0.87]
            let edge = 4 * v * (1 - v)
            var d: Float = 0
            for i in 0..<4 {
                let x = (v - centers[i]) / 0.17
                d += p.parametric[i] * 0.12 * expf(-x * x / 2)
            }
            v += d * min(edge * 1.5, 1)
        }
        return min(max(v, 0), 1)
    }

    static func develop(_ linear: SIMD3<Float>, _ p: Params) -> SIMD3<Float> {
        var c = linear * p.gain
        let y = luma(c)
        if y > 1e-6 && (p.highlights != 0 || p.shadows != 0) {
            let l = toGamma(y)
            let ratio = c * (toLinear(toneLuma(l, p)) / y)
            if p.highlights < 0 && l > 0.7 {
                let t = min((l - 0.7) / 0.6, 1)
                let w = t * t * (3 - 2 * t)
                let each = SIMD3(toLinear(toneLuma(toGamma(c.x), p)), toLinear(toneLuma(toGamma(c.y), p)), toLinear(toneLuma(toGamma(c.z), p)))
                c = ratio + (each - ratio) * w
            } else { c = ratio }
        }
        var v = SIMD3(toneChannel(toGamma(c.x), p), toneChannel(toGamma(c.y), p), toneChannel(toGamma(c.z), p))
        if let t = p.master { v = SIMD3(lookup(t, v.x), lookup(t, v.y), lookup(t, v.z)) }
        if let t = p.red { v.x = lookup(t, v.x) }
        if let t = p.green { v.y = lookup(t, v.y) }
        if let t = p.blue { v.z = lookup(t, v.z) }

        if p.hasBands || p.hasPrimaries {
            var hsl = toHSL(v)
            if hsl.s > 1e-4 {
                let chroma = min(hsl.s * 2, 1)
                let pale = min((v.max() - v.min()) / 0.2, 1)
                var satFactor: Float = 1
                var lum: Float = 0
                var shift: Float = 0
                if p.hasBands {
                    shift += bandValue(hsl.h, p.hue) * 30
                    satFactor *= 1 + bandValue(hsl.h, p.bandSaturation)
                    lum = bandValue(hsl.h, p.bandLuminance) * chroma
                    if lum < 0 { lum *= mix(1, pale, min(max((hsl.l - 0.6) / 0.25, 0), 1)) }
                }
                if p.hasPrimaries {
                    for i in 0..<3 {
                        var d = abs(hsl.h - Float(i) * 120)
                        d = min(d, 360 - d)
                        let w = max(0, 1 - d / 90)
                        shift += p.primaryHue[i] * 25 * w
                        satFactor *= 1 + p.primarySaturation[i] * 0.6 * w
                    }
                }
                hsl.h += shift
                v = fromHSL(hsl.h, hsl.s, hsl.l)
                let g = luma(v)
                v = (v - g) * satFactor + g
                if lum != 0 { v *= 1 + lum * 0.45 }
                v = v.clamped(lowerBound: .zero, upperBound: .one)
            }
        }

        let dehazeSaturation = 1 + p.dehaze * 0.15
        if p.vibrance != 0 || p.saturation != 0 || p.dehaze != 0 {
            let g = luma(v)
            let s = v.max() - v.min()
            let k = max((1 + p.vibrance * 0.7 * (1 - s)) * (1 + p.saturation) * dehazeSaturation, 0)
            v = ((v - g) * k + g).clamped(lowerBound: .zero, upperBound: .one)
        }
        if p.grayscale { v = SIMD3(repeating: luma(v)) }

        let l = min(max(luma(v) + p.balance * 0.2, 0), 1)
        let weights = [(1 - l) * (1 - l), 4 * l * (1 - l), l * l, Float(1)]
        for i in 0..<4 where p.zones[i].amount != 0 || p.zones[i].lum != 0 {
            let z = p.zones[i]
            v += z.tint * z.amount * 0.22 * weights[i]
            v += SIMD3(repeating: z.lum * 0.15 * weights[i])
        }
        v = v.clamped(lowerBound: .zero, upperBound: .one)
        if let lut = p.lut { v += (lut.sample(v) - v) * p.lutAmount }
        return v.clamped(lowerBound: .zero, upperBound: .one)
    }

    public static func apply(_ linear: SIMD3<Float>, _ a: Adjustments, lut: CubeLUT? = nil, lutAmount: Double = 1) -> SIMD3<Float> {
        develop(linear, Params(a, lut, lutAmount))
    }

    public static func bake(_ a: Adjustments, lut: CubeLUT? = nil, lutAmount: Double = 1, dimension n: Int = dimension) -> Data {
        let p = Params(a, lut, lutAmount)
        let axis = (0..<n).map { toLinear(Float($0) / Float(n - 1)) * headroom }
        var data = Data(count: n * n * n * 16)
        data.withUnsafeMutableBytes { raw in
            let base = raw.bindMemory(to: SIMD4<Float>.self).baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n {
                    for r in 0..<n {
                        let c = develop(SIMD3(axis[r], axis[g], axis[b]), p)
                        base[r + g * n + b * n * n] = SIMD4(c, 1)
                    }
                }
            }
        }
        return data
    }

    public static func clippingCube() -> Data {
        let n = dimension
        var values = [SIMD4<Float>]()
        values.reserveCapacity(n * n * n)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            if max(r, g, b) == n - 1 { values.append(SIMD4(1, 0.1, 0.1, 1)) }
            else if max(r, g, b) == 0 { values.append(SIMD4(0.1, 0.35, 1, 1)) }
            else { values.append(SIMD4(Float(r), Float(g), Float(b), Float(n - 1)) / Float(n - 1)) }
        } } }
        return values.withUnsafeBytes { Data($0) }
    }
}
