import CoreImage
import Foundation

public struct WhiteBalance: Equatable, Sendable {
    public enum Problem: Error, Equatable { case tooBright, tooDark, unsure }

    public static let temperatureLimit = 250.0
    public static let tintLimit = 150.0

    public var temperature: Double
    public var tint: Double
    public var limited: Bool

    init(red: Float, blue: Float) {
        let t = Double((blue - red) / 0.56 * 100).rounded(), g = Double(-(red + blue) / 2 / 0.22 * 100).rounded()
        temperature = min(max(t, -Self.temperatureLimit), Self.temperatureLimit)
        tint = min(max(g, -Self.tintLimit), Self.tintLimit)
        limited = temperature != t || tint != g
    }

    public static func neutral(_ c: SIMD3<Float>, isRAW: Bool = false) -> Result<WhiteBalance, Problem> {
        if !isRAW && c.max() > 0.97 { return .failure(.tooBright) }
        guard c.min() > 0.0015, ColorBaker.luma(c) > 0.004 else { return .failure(.tooDark) }
        return .success(WhiteBalance(red: logf(c.x / c.y), blue: logf(c.z / c.y)))
    }

    public static func automatic(_ pixels: [SIMD3<Float>], isRAW: Bool = false) -> Result<WhiteBalance, Problem> {
        let top: Float = isRAW ? 3 : 0.95
        let points: [SIMD2<Float>] = pixels.compactMap {
            guard $0.min() > 0.003, $0.max() < top, ColorBaker.luma($0) > 0.02 else { return nil }
            return SIMD2(logf($0.x / $0.y), logf($0.z / $0.y))
        }
        guard points.count > 64, points.count * 20 > pixels.count else { return .failure(.unsure) }
        var center = SIMD2<Float>.zero
        var share: Float = 0
        for step in 0..<40 {
            let width = max(0.45 * powf(0.9, Float(step)), 0.14)
            var sum = SIMD2<Float>.zero, total: Float = 0
            for p in points {
                let d = p - center
                let w = expf(-(d * d).sum() / (2 * width * width))
                sum += p * w
                total += w
            }
            guard total > 1 else { return .failure(.unsure) }
            let next = sum / total
            let moved = next - center
            center = next
            share = total / Float(points.count)
            if width <= 0.14 && (moved * moved).sum() < 1e-7 { break }
        }
        guard share > 0.08 else { return .failure(.unsure) }
        var found = WhiteBalance(red: center.x, blue: center.y)
        guard abs(found.tint) <= 70 else { return .failure(.unsure) }
        if abs(found.tint) > 25 { found.tint = (found.tint < 0 ? -1 : 1) * (25 + (abs(found.tint) - 25) / 2).rounded() }
        return .success(found)
    }

    public static func automatic(_ base: CIImage, context: CIContext, isRAW: Bool) -> Result<WhiteBalance, Problem> {
        automatic(Analyzer.pixels(base, longEdge: 200, context: context).map { SIMD3($0.x, $0.y, $0.z) }, isRAW: isRAW)
    }

    public static func sample(_ base: CIImage, at p: CGPoint, radius: CGFloat, context: CIContext) -> SIMD3<Float>? {
        let r = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2 + 1, height: radius * 2 + 1).integral.intersection(base.extent)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let moved = base.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
        let all = Analyzer.pixels(moved, longEdge: 4096, context: context)
        guard !all.isEmpty else { return nil }
        let sum = all.reduce(SIMD4<Float>.zero, +) / Float(all.count)
        return SIMD3(sum.x, sum.y, sum.z)
    }
}

extension RenderRequest {
    /// Nil outside the picture, unless `anywhere` is set.
    public func sourcePoint(_ fraction: CGPoint, base: CGSize, renderer: Renderer, anywhere: Bool = false) -> CGPoint? {
        let g = geometry(for: base)
        let size = CGSize(width: max(g.size.width.rounded(.down), 1), height: max(g.size.height.rounded(.down), 1))
        let place = renderer.placement(size, self)
        let p = CGPoint(x: fraction.x * place.canvas.width - place.origin.x, y: fraction.y * place.canvas.height - place.origin.y)
        guard anywhere || CGRect(origin: .zero, size: size).contains(p) else { return nil }
        return p.applying(g.transform.inverted())
    }
}
