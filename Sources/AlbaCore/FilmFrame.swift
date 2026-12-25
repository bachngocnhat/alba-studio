import CoreGraphics
import CoreText
import Foundation

public enum FilmStyle: String, Codable, CaseIterable, Sendable { case scan, carrier, strip, print, burn }

public enum FilmFrame {
    struct Key: Equatable {
        var style: FilmStyle
        var width, height, resolution, seed: Int
        var photo: [Int]
        var wear, stain: Double
    }

    public static func margins(_ style: FilmStyle, _ size: CGSize, _ width: Double) -> (x: CGFloat, y: CGFloat) {
        let s = max(size.width, size.height) * width / 100
        switch style {
        case .scan: return (max((s * 0.09).rounded(), 2), max((s * 0.09).rounded(), 2))
        case .carrier: return ((s * 1.5).rounded(), (s * 1.5).rounded())
        case .print: return ((s * 1.4).rounded(), (s * 1.4).rounded())
        case .burn: return ((s * 0.9).rounded(), (s * 0.9).rounded())
        case .strip:
            let holes = (s * 2.7).rounded(), ends = (s * 0.8).rounded()
            return size.width >= size.height ? (ends, holes) : (holes, ends)
        }
    }

    private static let table: [Float] = {
        var state: UInt64 = 0x9E3779B97F4A7C15
        return (0..<65536).map { _ in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Float(state >> 40) / Float(1 << 24)
        }
    }()

    @inline(__always) private static func cell(_ t: UnsafePointer<Float>, _ x: Int, _ y: Int) -> Float { t[(y & 255) << 8 | (x & 255)] }

    @inline(__always) private static func noise(_ t: UnsafePointer<Float>, _ x: Float, _ y: Float) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let ix = Int(fx), iy = Int(fy)
        var u = x - fx, v = y - fy
        u = u * u * (3 - 2 * u); v = v * v * (3 - 2 * v)
        let a = cell(t, ix, iy), b = cell(t, ix + 1, iy), c = cell(t, ix, iy + 1), d = cell(t, ix + 1, iy + 1)
        return a + (b - a) * u + (c - a + (a - b - c + d) * u) * v
    }

    @inline(__always) private static func cloud(_ t: UnsafePointer<Float>, _ x: Float, _ y: Float) -> Float {
        noise(t, x, y) * 0.53 + noise(t, x * 2.03 + 17, y * 2.03 + 5) * 0.27 + noise(t, x * 4.1 + 3, y * 4.1 + 41) * 0.13 + noise(t, x * 8.3 + 71, y * 8.3 + 9) * 0.07
    }

    @inline(__always) private static func step(_ a: Float, _ b: Float, _ v: Float) -> Float {
        let t = min(max((v - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    @inline(__always) private static func rounded(_ x: Float, _ y: Float, _ halfW: Float, _ halfH: Float, _ r: Float) -> Float {
        let qx = abs(x) - halfW + r, qy = abs(y) - halfH + r
        let ox = max(qx, 0), oy = max(qy, 0)
        return (ox * ox + oy * oy).squareRoot() + min(max(qx, qy), 0) - r
    }

    static func draw(_ k: Key, canvas: CGSize, photo: CGRect) -> CGImage? {
        let scale = CGFloat(k.resolution) / max(canvas.width, canvas.height)
        let w = max(Int((canvas.width * scale).rounded()), 1), h = max(Int((canvas.height * scale).rounded()), 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let raw = ctx.data else { return nil }
        let u = Float(max(photo.width, photo.height) * scale) / 100
        let cx = Float(photo.midX * scale), cy = Float((canvas.height - photo.midY) * scale)
        let hw = Float(photo.width * scale) / 2 / u, hh = Float(photo.height * scale) / 2 / u
        let fullW = Float(w) / u, fullH = Float(h) / u
        let wear = Float(k.wear / 100), stain = Float(k.stain / 100)
        let style = k.style
        let s = Float((k.seed &* 37) % 199) * 1.37 + 11
        let marginX = fullW / 2 - hw, marginY = fullH / 2 - hh
        let thin = min(marginX, marginY)
        let horizontal = photo.width >= photo.height
        let band = horizontal ? marginY : marginX
        let run = horizontal ? fullW : fullH
        let holes = max((run / (band * 0.74)).rounded(), 4)
        let pitch = run / holes
        let radius: Float = style == .print ? 0.4 : style == .strip ? 1.3 : 1
        let soft = max(1.2 / u, 0.05)
        let leakSide = k.seed % 2 == 0
        let bytes = SendablePointer(raw.assumingMemoryBound(to: UInt8.self))

        table.withUnsafeBufferPointer { buffer in
            let t = SendableTable(buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: h) { row in
                let t = t.p
                var out = bytes.p + row * w * 4
                let y = (Float(row) + 0.5 - cy) / u
                for column in 0..<w {
                    let x = (Float(column) + 0.5 - cx) / u
                    if style == .scan {
                        let c = scan(t, x, y, hw, hh, s, wear, stain, soft)
                        out[0] = UInt8(c.x * 255 + 0.5); out[1] = UInt8(c.y * 255 + 0.5); out[2] = UInt8(c.z * 255 + 0.5); out[3] = UInt8(c.w * 255 + 0.5)
                        out += 4
                        continue
                    }
                    let d = rounded(x, y, hw, hh, radius)
                    var r: Float = 0, g: Float = 0, b: Float = 0, a: Float = 0

                    func over(_ cr: Float, _ cg: Float, _ cb: Float, _ alpha: Float) {
                        let k = min(max(alpha, 0), 1)
                        r = cr * k + r * (1 - k); g = cg * k + g * (1 - k); b = cb * k + b * (1 - k); a = k + a * (1 - k)
                    }

                    if style == .burn && stain > 0 {
                        let along = (leakSide ? x + hw : hw - x) / (hw * 2)
                        let wave = cloud(t, y / 26 + s, s * 0.7) * 0.5 + cloud(t, y / 9 + s, x / 40 + s) * 0.18
                        let heat = max(1 - along / (0.12 + wave * (0.35 + stain * 0.75)), 0) * min(stain * 1.7, 1)
                        if heat > 0 {
                            over(0.82, 0.13, 0.03, step(0, 0.7, heat) * 0.55)
                            over(0.98, 0.5, 0.08, step(0.3, 0.95, heat) * 0.6)
                            over(1, 0.93, 0.7, step(0.6, 1.1, heat) * 0.8)
                        }
                    }

                    if d > -16 {
                        let reach = step(-14, 0.5, d)
                        let blot = cloud(t, x / 9 + s, y / 9 + s * 1.3)
                        if stain > 0 && style != .burn {
                            over(0.6, 0.4, 0.17, reach * reach * step(0.25, 0.75, blot) * stain * 0.62)
                        }
                        let low = cloud(t, x / 11 + s * 2.1, y / 11 + s), fine = cloud(t, x / 1.5 + s, y / 1.5 + s * 3)
                        let bite = max(noise(t, x / 5.5 + s * 1.7, y / 5.5 + s * 0.9) - 0.6, 0) * 9
                        let edge = d + wear * (max(low - 0.28, 0) * 3.4 + fine * 0.9 + bite * (0.5 + fine))
                        let cover = step(-soft, soft, edge)
                        if edge < 0 && style != .print && wear > 0 { over(0.72, 0.27, 0.07, expf(edge / 0.35) * 0.55 * wear) }
                        if cover > 0 {
                            let grain = noise(t, x * 5.1 + s, y * 5.1) - 0.5
                            var pr: Float = 0.052, pg: Float = 0.043, pb: Float = 0.038
                            let toEdge = min(fullW / 2 - abs(x), fullH / 2 - abs(y))
                            func paper(_ light: Float) {
                                let tone = 1 - stain * (step(0.42, 0.8, blot) * 0.2 + step(3, 0, toEdge) * 0.16 * (0.5 + low))
                                let ringed = (cloud(t, x / 19 + s * 3, y / 19 + s * 0.4) - 0.56) / 0.016
                                let ring = expf(-ringed * ringed) * stain * 0.14
                                pr = (0.945 * (0.5 + tone * 0.5) - ring * 0.6) * light + grain * 0.025
                                pg = (0.905 * (0.12 + tone * 0.88) - ring) * light + grain * 0.025
                                pb = (0.82 * (tone * 1.5 - 0.5) - ring * 1.5) * light + grain * 0.025
                            }
                            switch style {
                            case .scan: break
                            case .print: paper(1 - expf(-max(edge, 0) / 0.5) * 0.12)
                            case .carrier:
                                let outer = toEdge - thin * 0.42 - (cloud(t, x / 6 + s * 5, y / 6 + s) - 0.5) * thin * 0.5 * (0.35 + wear) - (fine - 0.5) * 0.5 * wear
                                let ink = step(-soft * 2, soft * 2, outer)
                                if ink < 1 {
                                    let k = (pr + grain * 0.03, pg + grain * 0.03, pb + grain * 0.03)
                                    paper(1)
                                    pr += (k.0 - pr) * ink; pg += (k.1 - pg) * ink; pb += (k.2 - pb) * ink
                                } else { pr += grain * 0.03; pg += grain * 0.03; pb += grain * 0.03 }
                            case .strip, .burn:
                                let warm = stain * step(0.35, 0.8, blot)
                                pr = 0.075 + warm * 0.12 + grain * 0.03; pg = 0.055 + warm * 0.05 + grain * 0.03; pb = 0.042 + warm * 0.01 + grain * 0.03
                                if style == .strip {
                                    let across = band - (horizontal ? fullH / 2 - abs(y) : fullW / 2 - abs(x))
                                    let lane = (horizontal ? x : y) + run / 2
                                    let local = lane - ((lane / pitch).rounded(.down) + 0.5) * pitch
                                    let hole = rounded(local + (fine - 0.5) * 0.2 * wear, across - band * 0.45, pitch * 0.25, band * 0.24, band * 0.07)
                                    let open = 1 - step(-soft, soft, hole)
                                    if open > 0 {
                                        let k = (pr, pg, pb)
                                        paper(1)
                                        pr = k.0 + (pr - k.0) * open; pg = k.1 + (pg - k.1) * open; pb = k.2 + (pb - k.2) * open
                                    } else { pr += expf(-hole / 0.3) * 0.1 }
                                }
                            }
                            over(min(max(pr, 0), 1), min(max(pg, 0), 1), min(max(pb, 0), 1), cover)
                        }
                    }

                    if wear > 0 {
                        let gx = (x + 300) / 3.1, gy = (y + 300) / 3.1
                        let ix = Int(gx) + k.seed * 13, iy = Int(gy) + k.seed * 7
                        if cell(t, ix, iy) < wear * 0.05 {
                            let dx = gx - gx.rounded(.down) - 0.25 - cell(t, ix + 91, iy) * 0.5, dy = gy - gy.rounded(.down) - 0.25 - cell(t, ix, iy + 57) * 0.5
                            let size = 0.012 + cell(t, ix + 33, iy + 12) * 0.035
                            over(0.93, 0.9, 0.82, (1 - step(size * 0.6, size * 1.3, (dx * dx + dy * dy * 1.7).squareRoot())) * 0.75)
                        }
                        if style == .strip || style == .burn {
                            for i in 0..<3 {
                                let at = (cell(t, i * 7 + k.seed, 200) - 0.5) * fullW + (noise(t, y / 30, Float(i) * 9 + s) - 0.5) * 0.6
                                let line = 1 - step(0.02, 0.02 + soft, abs(x - at))
                                if line > 0 { over(0.9, 0.86, 0.75, line * step(0.5, 0.75, noise(t, y / 12 + s, Float(i) * 31)) * wear * 0.45) }
                            }
                        }
                    }
                    out[0] = UInt8(min(max(r, 0), 1) * 255 + 0.5); out[1] = UInt8(min(max(g, 0), 1) * 255 + 0.5)
                    out[2] = UInt8(min(max(b, 0), 1) * 255 + 0.5); out[3] = UInt8(min(a, 1) * 255 + 0.5)
                    out += 4
                }
            }
        }
        if style == .strip { label(ctx, w, h, CGFloat(band * u), horizontal, k.seed) }
        return ctx.makeImage()
    }

    private static func scan(_ t: UnsafePointer<Float>, _ x: Float, _ y: Float, _ hw: Float, _ hh: Float, _ s: Float, _ wear: Float, _ stain: Float, _ soft: Float) -> SIMD4<Float> {
        let gapX = hw - abs(x), gapY = hh - abs(y)
        if min(gapX, gapY) > 6 && wear == 0 { return .zero }
        let side = Int(s * 31)
        let rough = min(wear / 0.35, 2.4)
        var inset: Float = 0
        if wear > 0 && min(gapX, gapY) < 6 {
            func bite(_ i: Int, _ along: Float, _ half: Float) -> Float {
                let q = Float(i) * 23.7 + s
                let at = along / half
                let from = -0.55 + cell(t, side + i, 91) * 0.7, to = from + 0.3 + cell(t, side + i, 143) * 0.6
                let ledge = i < 2 || cell(t, side + i, 17) > 0.6 ? 1 - step(from, from + 0.012, at) * (1 - step(to, to + 0.012, at)) : 0.4
                return (noise(t, along / 21 + q, q) * 0.3 + noise(t, along / 3.3 + q, q * 2) * 0.13 + noise(t, along / 0.8 + q, q * 3) * 0.08 + noise(t, along / 0.24 + q, q * 5) * 0.08 + ledge * 0.26) * rough
            }
            let bx = bite(x < 0 ? 0 : 1, y, hh), by = bite(y < 0 ? 2 : 3, x, hw)
            let corner = (1.15 + cell(t, side + (x < 0 ? 0 : 1), y < 0 ? 5 : 9) * 0.9) * (0.6 + 0.4 * min(rough, 1.6))
            inset = rounded(x, y, hw - bx, hh - by, corner) - rounded(x, y, hw, hh, 0)
        }
        let edge = rounded(x, y, hw, hh, 0) + inset
        var c = SIMD4<Float>.zero
        func over(_ r: Float, _ g: Float, _ b: Float, _ alpha: Float) {
            let k = min(max(alpha, 0), 1)
            c = SIMD4(r, g, b, 1) * k + c * (1 - k)
        }
        if edge < 0 && edge > -4 && wear > 0 { over(0.03, 0.025, 0.02, expf(edge / 0.08) * 0.4 * min(rough, 1)) }
        let tint = noise(t, x / 5.5 + s * 3, y / 5.5 + s * 1.7)
        var fringe = SIMD3<Float>(0.93, 0.55, 0.2)
        fringe += (SIMD3(0.95, 0.83, 0.3) - fringe) * step(0.38, 0.52, tint)
        fringe += (SIMD3(0.1, 0.52, 0.36) - fringe) * step(0.56, 0.66, tint)
        fringe += (SIMD3(0.35, 0.72, 0.82) - fringe) * step(0.7, 0.8, tint)
        let speck = 0.3 + noise(t, x / 0.26 + s, y / 0.26 + s) * 0.95
        let cover = step(-soft, soft, edge)
        if cover > 0 {
            let patch = step(0.56, 0.78, noise(t, x / 15 + s * 1.3, y / 15 + s * 0.6)) * min(stain * 2.1, 1)
            let streak = 0.35 + cloud(t, x / 2.6 + s, y / 2.6 + s * 2) * 0.95
            let pink = patch * streak
            let halo = expf(-max(edge, 0) / 0.17) * min(stain * 1.8, 1)
            var paper = SIMD3<Float>(0.99, 0.978, 0.962)
            paper += (SIMD3(0.955, 0.79, 0.765) - paper) * pink * 0.85
            paper += (SIMD3(0.965, 0.72, 0.55) - paper) * halo * (0.22 + pink * 0.6)
            over(paper.x, paper.y, paper.z, cover)
        }
        if stain > 0 && abs(edge) < 1 {
            let line = expf(-(edge * edge) / 0.0075) * speck * min(stain * 1.7, 1) * step(0.25, 0.6, noise(t, x / 9 + s * 2, y / 9 + 7))
            over(fringe.x, fringe.y, fringe.z, line * 0.8)
        }
        if wear > 0 {
            let gx = (x + 300) / 3.1, gy = (y + 300) / 3.1
            let ix = Int(gx) + side, iy = Int(gy) + side * 3
            if cell(t, ix, iy) < wear * 0.02 {
                let dx = gx - gx.rounded(.down) - 0.5, dy = gy - gy.rounded(.down) - 0.5
                let size = 0.008 + cell(t, ix + 33, iy + 12) * 0.016
                over(0.93, 0.9, 0.84, (1 - step(size * 0.6, size * 1.4, (dx * dx + dy * dy).squareRoot())) * 0.6)
            }
        }
        return c.clamped(lowerBound: .zero, upperBound: .one)
    }

    private static func label(_ ctx: CGContext, _ w: Int, _ h: Int, _ band: CGFloat, _ horizontal: Bool, _ seed: Int) {
        let long = CGFloat(horizontal ? w : h), short = CGFloat(horizontal ? h : w)
        ctx.saveGState()
        if !horizontal {
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        let size = band * 0.15
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
        let color = CGColor(srgbRed: 0.93, green: 0.6, blue: 0.2, alpha: 0.85)
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTKernAttributeName as String): size * 0.12]))
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }
        let n = 2 + seed % 33
        text("ALBA 400", long * 0.08, short - band * 0.17)
        text("\(n)", long * 0.46, short - band * 0.17)
        text("SAFETY FILM", long * 0.7, short - band * 0.17)
        text("\u{25B7} \(n)", long * 0.2, band * 0.06)
        text("\u{25B7} \(n)A", long * 0.66, band * 0.06)
        ctx.restoreGState()
    }

    private struct SendablePointer: @unchecked Sendable {
        let p: UnsafeMutablePointer<UInt8>
        init(_ p: UnsafeMutablePointer<UInt8>) { self.p = p }
    }

    private struct SendableTable: @unchecked Sendable {
        let p: UnsafePointer<Float>
        init(_ p: UnsafePointer<Float>) { self.p = p }
    }
}
