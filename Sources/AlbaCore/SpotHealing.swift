import CoreImage
import Foundation

public struct Spot: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var radius: Double
    public var dx: Double
    public var dy: Double

    public init(x: Double, y: Double, radius: Double, dx: Double, dy: Double) {
        self.x = x
        self.y = y
        self.radius = radius
        self.dx = dx
        self.dy = dy
    }

    public var reach: Double { hypot(dx, dy) + radius * 2.5 }
    public func center(in size: CGSize) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }

    public func contains(_ p: CGPoint, in size: CGSize) -> Bool {
        let c = center(in: size)
        return hypot(p.x - c.x, p.y - c.y) <= radius * max(size.width, size.height)
    }

    public static func find(_ base: CIImage, at p: CGPoint, radius: Double, avoiding others: [Spot], context: CIContext) -> Spot? {
        let e = base.extent, long = max(e.width, e.height), r = radius * long
        guard e.contains(p), r > 0 else { return nil }
        let area = CGRect(x: p.x - r * 7, y: p.y - r * 7, width: r * 14, height: r * 14).integral.intersection(e)
        let moved = base.cropped(to: area).transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))
        let k = min(1, 14 / r), px = Analyzer.pixels(moved, longEdge: max(area.width, area.height) * k, context: context).map(SpotHealer.even)
        let w = Int(k < 1 ? (area.width * k).rounded() : area.width), h = Int(k < 1 ? (area.height * k).rounded() : area.height)
        guard px.count == w * h, w > 8, h > 8 else { return nil }
        let rr = r * k, cx = (p.x - area.minX) * k, cy = Double(h) - (p.y - area.minY) * k
        let soft = SpotHealer.blur(px, w, h, rr * 0.25), fine = SpotHealer.blur(px, w, h, max(rr * 0.1, 0.5))
        let weights = SIMD4<Float>(0.3, 0.59, 0.11, 0)
        let pores = zip(px, soft).map { (($0 - $1) * weights).sum() }, lumps = zip(fine, soft).map { (($0 - $1) * weights).sum() }
        func ring(_ x: Double, _ y: Double, _ from: Double, _ to: Double) -> [Int] {
            var out: [Int] = []
            let reach = Int((to * rr).rounded(.up)), stepBy = max(Int(rr / 7), 1)
            for j in stride(from: -reach, through: reach, by: stepBy) {
                for i in stride(from: -reach, through: reach, by: stepBy) {
                    let d = hypot(Double(i), Double(j)) / rr, a = Int(x) + i, b = Int(y) + j
                    if d >= from && d <= to && a >= 0 && b >= 0 && a < w && b < h { out.append(b * w + a) }
                }
            }
            return out
        }
        func middle(_ v: [Float]) -> Float { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        let around = ring(cx, cy, 1.05, 1.9)
        guard around.count > 6 else { return nil }
        let usual = SIMD4<Float>(middle(around.map { soft[$0].x }), middle(around.map { soft[$0].y }), middle(around.map { soft[$0].z }), 0)
        func off(_ v: SIMD4<Float>) -> Float { let d = SIMD4(v.x, v.y, v.z, 0) - usual; return (d * d).sum().squareRoot() }
        let same = around.filter { off(soft[$0]) < 0.12 }
        let grit = max(middle((same.count > 6 ? same : around).map { abs(pores[$0]) }), 0.0008)
        var best: (score: Double, dx: Double, dy: Double)?
        for distance in [2.2, 2.8, 3.5, 4.3, 5.2] {
            for step in 0..<24 {
                let angle = Double(step) / 24 * 2 * .pi, ox = cos(angle) * distance * r, oy = sin(angle) * distance * r
                let from = CGPoint(x: p.x + ox, y: p.y + oy)
                if from.x - r * 1.3 < e.minX || from.y - r * 1.3 < e.minY || from.x + r * 1.3 > e.maxX || from.y + r * 1.3 > e.maxY { continue }
                if others.contains(where: { let c = $0.center(in: e.size); return hypot(c.x - from.x, c.y - from.y) < $0.radius * long + r }) { continue }
                let disk = ring(cx + ox * k, cy - oy * k, 0, 1.1)
                guard disk.count > 6 else { continue }
                let rough = max(middle(disk.map { abs(pores[$0]) }), 0.0004), bump = disk.map { abs(lumps[$0]) }.max() ?? 0, color = disk.map { off(soft[$0]) }.max() ?? 0
                let score = Double(abs(log(rough / grit))) + Double(bump / grit) * 0.12 + Double(max(color - 0.05, 0)) * 8 + distance * 0.03
                if score < (best?.score ?? .infinity) { best = (score, ox / long, oy / long) }
            }
        }
        return best.map { Spot(x: (p.x - e.minX) / e.width, y: (p.y - e.minY) / e.height, radius: radius, dx: $0.dx, dy: $0.dy) }
    }
}

enum SpotHealer {
    typealias Pixel = SIMD4<Float>

    static func even(_ v: Pixel) -> Pixel { let c = v.clamped(lowerBound: .zero, upperBound: Pixel(repeating: 64)).squareRoot(); return Pixel(c.x, c.y, c.z, 1) }

    private static func box(_ px: [Pixel], _ w: Int, _ h: Int, _ r: Int) -> [Pixel] {
        let k = 1 / Float(r * 2 + 1)
        var mid = px, out = px, sums = [Pixel](repeating: .zero, count: w)
        px.withUnsafeBufferPointer { a in
            mid.withUnsafeMutableBufferPointer { b in
                for y in 0..<h {
                    let row = y * w
                    var v = Pixel.zero
                    for i in -r...r { v += a[row + min(max(i, 0), w - 1)] }
                    for x in 0..<w {
                        b[row + x] = v * k
                        v += a[row + min(x + r + 1, w - 1)] - a[row + max(x - r, 0)]
                    }
                }
            }
        }
        mid.withUnsafeBufferPointer { a in
            out.withUnsafeMutableBufferPointer { b in
                sums.withUnsafeMutableBufferPointer { v in
                    for i in -r...r { let row = min(max(i, 0), h - 1) * w; for x in 0..<w { v[x] += a[row + x] } }
                    for y in 0..<h {
                        let row = y * w, add = min(y + r + 1, h - 1) * w, drop = max(y - r, 0) * w
                        for x in 0..<w {
                            b[row + x] = v[x] * k
                            v[x] += a[add + x] - a[drop + x]
                        }
                    }
                }
            }
        }
        return out
    }

    static func blur(_ px: [Pixel], _ w: Int, _ h: Int, _ sigma: Double) -> [Pixel] {
        guard sigma > 0.3 else { return px }
        if sigma >= 4 {
            let side = max(Int(((4 * sigma * sigma + 1).squareRoot() / 2 - 0.5).rounded()), 1)
            return (0..<3).reduce(px) { v, _ in box(v, w, h, side) }
        }
        let reach = max(Int((sigma * 2.6).rounded(.up)), 1)
        var kernel = (0...reach).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let sum = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
        kernel = kernel.map { $0 / sum }
        var mid = px, out = px
        px.withUnsafeBufferPointer { a in
            mid.withUnsafeMutableBufferPointer { b in
                for y in 0..<h { for x in 0..<w {
                    var v = a[y * w + x] * kernel[0]
                    for i in 1...reach { v += (a[y * w + max(x - i, 0)] + a[y * w + min(x + i, w - 1)]) * kernel[i] }
                    b[y * w + x] = v
                } }
            }
        }
        mid.withUnsafeBufferPointer { a in
            out.withUnsafeMutableBufferPointer { b in
                for y in 0..<h { for x in 0..<w {
                    var v = a[y * w + x] * kernel[0]
                    for i in 1...reach { v += (a[max(y - i, 0) * w + x] + a[min(y + i, h - 1) * w + x]) * kernel[i] }
                    b[y * w + x] = v
                } }
            }
        }
        return out
    }

    private static func surface(_ data: [Pixel], _ n: Int, _ c: CGPoint, _ r: Double) -> [Pixel]? {
        var spots: [(at: Int, basis: [Float])] = []
        let stepBy = max(Int(r / 10), 1)
        func basis(_ x: Int, _ y: Int) -> [Float] {
            let u = Float((Double(x) + 0.5 - c.x) / r), v = Float((Double(y) + 0.5 - c.y) / r)
            return [1, u, v, u * u, u * v, v * v]
        }
        for y in stride(from: 0, to: n, by: stepBy) { for x in stride(from: 0, to: n, by: stepBy) {
            let d = hypot(Double(x) + 0.5 - c.x, Double(y) + 0.5 - c.y) / r
            if d >= 1.0 && d <= 1.9 { spots.append((y * n + x, basis(x, y))) }
        } }
        guard spots.count > 12 else { return nil }
        func middle(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        let usual = Pixel(middle(spots.map { data[$0.at].x }), middle(spots.map { data[$0.at].y }), middle(spots.map { data[$0.at].z }), 1)
        var errors = spots.map { s -> Float in let d = data[s.at] - usual; return (d * d).sum().squareRoot() }
        var weightScale = max(middle(errors) * 2.5, 0.05), found = [Pixel](repeating: .zero, count: 6)
        for _ in 0..<5 {
            var m = [[Float]](repeating: [Float](repeating: 0, count: 6), count: 6), b = [Pixel](repeating: .zero, count: 6)
            for (i, s) in spots.enumerated() {
                let q = errors[i] / weightScale, w = 1 / ((1 + q * q) * (1 + q * q))
                for a in 0..<6 {
                    for z in 0..<6 { m[a][z] += w * s.basis[a] * s.basis[z] }
                    b[a] += data[s.at] * (w * s.basis[a])
                }
            }
            for a in 3..<6 { m[a][a] += Float(spots.count) * 0.02 }
            for a in 0..<6 {
                m[a][a] += 1e-5
                let d = m[a][a]
                for z in (a + 1)..<6 {
                    let f = m[z][a] / d
                    for t in a..<6 { m[z][t] -= f * m[a][t] }
                    b[z] -= b[a] * f
                }
            }
            for a in stride(from: 5, through: 0, by: -1) {
                var v = b[a]
                for z in (a + 1)..<6 { v -= found[z] * m[a][z] }
                found[a] = v / m[a][a]
            }
            errors = spots.map { s in
                var v = data[s.at]
                for a in 0..<6 { v -= found[a] * s.basis[a] }
                return (v * v).sum().squareRoot()
            }
            weightScale = max(middle(errors) * 2.5, 0.01)
        }
        var out = [Pixel](repeating: .zero, count: n * n)
        for y in 0..<n { for x in 0..<n {
            let q = basis(x, y)
            var v = Pixel.zero
            for a in 0..<6 { v += found[a] * q[a] }
            out[y * n + x] = v
        } }
        return out
    }

    static func heal(_ target: [Pixel], _ source: [Pixel], _ n: Int, _ c: CGPoint, _ r: Double) -> [Pixel] {
        let t = target.map(even), s = source.map(even), wide = max(r * 0.25, 0.7)
        let low = blur(t, n, n, max(r * 0.07, 0.5))
        guard let expected = surface(low, n, c, r) else { return target }
        func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let v = min(max((x - a) / (b - a), 0), 1); return v * v * (3 - 2 * v) }
        let broad = blur(t, n, n, max(r * 0.5, 1))
        var far = [Float](repeating: 0, count: n * n), odd = far, calm: [Float] = [], seed = -1, best: Float = 0
        for y in 0..<n { for x in 0..<n {
            let i = y * n + x, d = Float(hypot(Double(x) + 0.5 - c.x, Double(y) + 0.5 - c.y) / r)
            var v = low[i] - expected[i], u = low[i] - broad[i]
            v.w = 0
            u.w = 0
            far[i] = d
            odd[i] = min((v * v).sum().squareRoot(), (u * u).sum().squareRoot() * 1.7)
            if d >= 1 && d <= 1.6 { calm.append(odd[i]) }
            let pull = odd[i] * (1 - 0.6 * d * d)
            if d < 0.7 && pull > best { best = pull; seed = i }
        } }
        guard seed >= 0, !calm.isEmpty else { return target }
        calm.sort()
        let peak = odd[seed]
        var limit = min(max(calm[calm.count / 2] * 2, 0.005), peak * 0.3)
        let first = limit
        var inside = [Bool](repeating: false, count: n * n), closed = false
        while limit < peak * 0.9 {
            inside = [Bool](repeating: false, count: n * n)
            inside[seed] = true
            var stack = [seed]
            closed = true
            while let i = stack.popLast() {
                if far[i] > 0.92 { closed = false; break }
                let x = i % n, y = i / n
                for (a, b) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where a >= 0 && b >= 0 && a < n && b < n {
                    let q = b * n + a
                    if !inside[q] && odd[q] > limit { inside[q] = true; stack.append(q) }
                }
            }
            if closed { break }
            limit *= 1.15
        }
        if !closed { inside = far.map { $0 < 0.55 } }
        let spill = closed ? 0.13 + 0.15 * min(Double(log(limit / first)) / 1.2, 1) : 0.15
        let grown = blur(inside.map { Pixel(repeating: $0 ? 1 : 0) }, n, n, max(r * spill, 0.7))
        let cover = (0..<(n * n)).map { i in smooth(0.04, 0.35, grown[i].x) * (1 - smooth(0.9, 1.1, far[i])) }
        let clean = blur((0..<(n * n)).map { i -> Pixel in
            var v = t[i] - expected[i]
            let w = 1 - smooth(0, 0.25, cover[i])
            v *= w
            v.w = w
            return v
        }, n, n, wide)
        let base = blur(s, n, n, wide)
        var out = target
        for i in 0..<(n * n) where cover[i] > 0 {
            let w = clean[i].w, lift = clean[i] / max(w, 0.002) * smooth(0, 0.02, w)
            var v = expected[i] + lift + (s[i] - base[i])
            v = v.clamped(lowerBound: .zero, upperBound: Pixel(repeating: 8))
            var done = target[i] + (v * v - target[i]) * cover[i]
            done.w = target[i].w
            out[i] = done
        }
        return out
    }
}

extension Renderer {
    private func grid(_ image: CIImage, _ r: CGRect) -> [SIMD4<Float>] {
        let w = Int(r.width), h = Int(r.height)
        var px = [SIMD4<Float>](repeating: .zero, count: w * h)
        px.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: r, format: .RGBAf, colorSpace: ImageLoader.linearSpace)
        }
        return px
    }

    private func patch(_ s: Spot, _ clean: CIImage, _ current: CIImage, _ size: CGSize) -> (pixels: [SIMD4<Float>], area: CGRect)? {
        let long = max(size.width, size.height), r = s.radius * long, c = s.center(in: size), half = Int((r * 2).rounded(.up)) + 2, n = half * 2 + 1
        guard r >= 0.6 else { return nil }
        let area = CGRect(x: Int(c.x.rounded(.down)) - half, y: Int(c.y.rounded(.down)) - half, width: n, height: n)
        guard area.intersects(clean.extent) else { return nil }
        let from = area.offsetBy(dx: (s.dx * long).rounded(), dy: (s.dy * long).rounded())
        let done = SpotHealer.heal(grid(current.clampedToExtent(), area), grid(clean.clampedToExtent(), from), n, CGPoint(x: c.x - area.minX, y: area.maxY - c.y), r)
        return (done, area)
    }

    public func healed(_ base: CIImage, _ spots: [Spot], size: CGSize? = nil, onto start: CIImage? = nil) -> CIImage {
        var out = start ?? base
        for s in spots {
            guard let p = patch(s, base, out, size ?? base.extent.size) else { continue }
            let data = p.pixels.withUnsafeBytes { Data($0) }
            let image = CIImage(bitmapData: data, bytesPerRow: Int(p.area.width) * 16, size: p.area.size, format: .RGBAf, colorSpace: ImageLoader.linearSpace)
                .transformed(by: CGAffineTransform(translationX: p.area.minX, y: p.area.minY))
            out = image.composited(over: out).cropped(to: base.extent)
        }
        return out
    }

    func baked(_ base: CIImage, _ spots: [Spot], size: CGSize) -> CIImage {
        spots.isEmpty ? base : healed(materialize(base).transformed(by: CGAffineTransform(translationX: base.extent.integral.minX, y: base.extent.integral.minY)), spots, size: size)
    }
}

extension RenderRequest {
    public func viewPoint(_ p: CGPoint, base: CGSize, renderer: Renderer) -> CGPoint {
        let g = geometry(for: base)
        let place = renderer.placement(CGSize(width: max(g.size.width.rounded(.down), 1), height: max(g.size.height.rounded(.down), 1)), self)
        let q = p.applying(g.transform)
        return CGPoint(x: (q.x + place.origin.x) / place.canvas.width, y: (q.y + place.origin.y) / place.canvas.height)
    }
}
