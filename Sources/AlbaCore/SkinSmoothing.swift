import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

public struct FaceMark: Codable, Equatable, Sendable {
    public var outline: [CGPoint]
    public var holes: [[CGPoint]]
    public var height: Double
    public var skin: [Double]
    public var parts: FaceParts?

    public var center: CGPoint {
        let xs = outline.map(\.x), ys = outline.map(\.y)
        return CGPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2, y: ((ys.min() ?? 0) + (ys.max() ?? 0)) / 2)
    }
}

extension Analyzer {
    public static func faces(_ base: CIImage, context: CIContext) -> [FaceMark] {
        let e = base.extent, long = max(e.width, e.height)
        guard let cg = context.createCGImage(base, from: e) else { return [] }
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        let found = (request.results ?? []).filter { $0.landmarks != nil && $0.boundingBox.height * e.height > long * 0.03 }
            .sorted { $0.boundingBox.height > $1.boundingBox.height }.prefix(8)
        return found.compactMap { mark($0, base, context) }
    }

    private static func mark(_ face: VNFaceObservation, _ base: CIImage, _ context: CIContext) -> FaceMark? {
        let e = base.extent, size = e.size
        guard let l = face.landmarks, let contour = l.faceContour?.pointsInImage(imageSize: size), contour.count > 4,
              let first = contour.first, let last = contour.last else { return nil }
        let box = CGRect(x: face.boundingBox.minX * size.width, y: face.boundingBox.minY * size.height, width: face.boundingBox.width * size.width, height: face.boundingBox.height * size.height)
        let middle = CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2)
        let chin = contour.max { hypot($0.x - middle.x, $0.y - middle.y) < hypot($1.x - middle.x, $1.y - middle.y) }!
        let up = CGVector(dx: (middle.x - chin.x) * 0.75, dy: (middle.y - chin.y) * 0.75)
        let side = CGVector(dx: (last.x - first.x) / 2, dy: (last.y - first.y) / 2)
        let forehead = (1..<12).map { i -> CGPoint in
            let t = Double(i) / 12 * .pi
            return CGPoint(x: middle.x + side.dx * cos(t) + up.dx * sin(t), y: middle.y + side.dy * cos(t) + up.dy * sin(t))
        }
        func grown(_ r: VNFaceLandmarkRegion2D?, _ pad: CGFloat) -> [CGPoint]? {
            guard let p = r?.pointsInImage(imageSize: size), p.count > 2 else { return nil }
            let c = CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
            return p.map { q in
                let d = max(hypot(q.x - c.x, q.y - c.y), 0.01), k = (d + box.height * pad) / d
                return CGPoint(x: c.x + (q.x - c.x) * k, y: c.y + (q.y - c.y) * k)
            }
        }
        let holes = [grown(l.leftEye, 0.035), grown(l.rightEye, 0.035), grown(l.leftEyebrow, 0.025), grown(l.rightEyebrow, 0.025), grown(l.outerLips, 0.015)].compactMap { $0 }
        let area = box.insetBy(dx: box.width * 0.2, dy: box.height * 0.2).offsetBy(dx: e.minX, dy: e.minY).integral.intersection(e)
        guard area.width > 4, area.height > 4 else { return nil }
        let colors = pixels(base.cropped(to: area), longEdge: 48, context: context).map { SIMD3($0.x, $0.y, $0.z) }.sorted { ColorBaker.luma($0) < ColorBaker.luma($1) }
        let mids = colors[(colors.count * 4 / 10)..<max(colors.count * 8 / 10, colors.count * 4 / 10 + 1)]
        let mean = mids.reduce(SIMD3<Float>.zero, +) / Float(mids.count)
        guard mean.min() > 0 else { return nil }
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x / size.width * 10000).rounded() / 10000, y: (p.y / size.height * 10000).rounded() / 10000) }
        return FaceMark(outline: (contour + forehead).map(unit), holes: holes.map { $0.map(unit) }, height: box.height / max(size.width, size.height),
                        skin: [Double(mean.x), Double(mean.y), Double(mean.z)], parts: parts(l, base, [mean.x, mean.y, mean.z], context))
    }
}

final class SkinSmoother {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    [[stitchable]] float4 skinEncode(coreimage::sample_t s) { return float4(pow(clamp(s.rgb, 0.0f, 4.0f), float3(1.0f / 2.2f)), 1.0f); }
    [[stitchable]] float4 skinSquare(coreimage::sample_t s) { return float4(s.rgb * s.rgb, 1.0f); }
    [[stitchable]] float4 skinSlope(coreimage::sample_t mean, coreimage::sample_t square, float eps) {
        float3 w = float3(0.3f, 0.59f, 0.11f);
        float v = dot(max(square.rgb - mean.rgb * mean.rgb, 0.0f), w);
        float a = v / (v + eps);
        return float4(a, a, a, 1.0f);
    }
    [[stitchable]] float4 skinOffset(coreimage::sample_t mean, coreimage::sample_t slope) { return float4(mean.rgb * (1.0f - slope.r), 1.0f); }
    [[stitchable]] float4 skinBlend(coreimage::sample_t image, coreimage::sample_t encoded, coreimage::sample_t soft, coreimage::sample_t slope,
                                    coreimage::sample_t offset, coreimage::sample_t mask, coreimage::sample_t before, float3 skin, float amount) {
        float3 even = slope.r * soft.rgb + offset.rgb;
        float3 pores = encoded.rgb - soft.rgb;
        float sum = max(before.r + before.g + before.b, 0.0001f), base = skin.r + skin.g + skin.b;
        float2 shift = before.rg / sum - skin.rg / base;
        float same = 1.0f - smoothstep(0.05f, 0.11f, length(shift));
        float lit = smoothstep(0.10f, 0.25f, sum / base);
        float k = amount * mask.r * same * lit;
        float3 smooth = even + pores * (1.0f - 0.35f * amount);
        return float4(mix(image.rgb, pow(max(smooth, 0.0f), float3(2.2f)), k), image.a);
    }
    """
    private static let kernels: [String: CIColorKernel] = {
        let all = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: all.compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } })
    }()
    static var ready: Bool { kernels.count == 5 }

    private var masks: [(FaceMark, CIImage)] = []
    private let lock = NSLock()
    static let maskSize: CGFloat = 512

    private func mask(_ f: FaceMark) -> (image: CIImage, box: CGRect)? {
        let xs = f.outline.map(\.x), ys = f.outline.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), x1 > x0, y1 > y0 else { return nil }
        let box = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).insetBy(dx: -(x1 - x0) * 0.15, dy: -(y1 - y0) * 0.15)
        lock.lock()
        let hit = masks.first { $0.0 == f }?.1
        lock.unlock()
        if let hit { return (hit, box) }
        let n = Int(Self.maskSize)
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        func fill(_ points: [CGPoint], _ gray: CGFloat) {
            c.setFillColor(gray: gray, alpha: 1)
            c.addLines(between: points.map { CGPoint(x: ($0.x - box.minX) / box.width * Self.maskSize, y: ($0.y - box.minY) / box.height * Self.maskSize) })
            c.closePath()
            c.fillPath()
        }
        fill(f.outline, 1)
        f.holes.forEach { fill($0, 0) }
        guard let cg = c.makeImage() else { return nil }
        let image = CIImage(cgImage: cg).clampedToExtent().applyingGaussianBlur(sigma: Double(Self.maskSize) * 0.014).cropped(to: CGRect(x: 0, y: 0, width: n, height: n))
        lock.lock()
        masks.append((f, image))
        if masks.count > 24 { masks.removeFirst() }
        lock.unlock()
        return (image, box)
    }

    func apply(_ image: CIImage, before: CIImage, faces: [FaceMark], amount: Double, size: CGSize, transform: CGAffineTransform) -> CIImage {
        let k = Self.kernels
        guard amount > 0, Self.ready, let encode = k["skinEncode"], let square = k["skinSquare"], let slope = k["skinSlope"], let offset = k["skinOffset"], let blend = k["skinBlend"] else { return image }
        var out = image
        for f in faces {
            let height = f.height * max(size.width, size.height)
            guard height > 24, f.skin.count == 3, let m = mask(f) else { continue }
            let place = CGAffineTransform(scaleX: m.box.width * size.width / Self.maskSize, y: m.box.height * size.height / Self.maskSize)
                .concatenating(CGAffineTransform(translationX: m.box.minX * size.width, y: m.box.minY * size.height)).concatenating(transform)
            let shape = m.image.transformed(by: place)
            let area = shape.extent.integral.intersection(image.extent)
            guard !area.isEmpty else { continue }
            func soft(_ i: CIImage, _ sigma: Double) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: area) }
            let wide = height * 0.022, fine = max(height * 0.0022, 0.5)
            let near = area.insetBy(dx: -wide * 3, dy: -wide * 3).intersection(image.extent)
            let patch = image.cropped(to: near)
            guard let encoded = encode.apply(extent: near, arguments: [patch]) else { continue }
            let low = encoded.clampedToExtent().applyingGaussianBlur(sigma: fine).cropped(to: near)
            guard let squared = square.apply(extent: near, arguments: [low]) else { continue }
            func spread(_ i: CIImage) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: wide).cropped(to: near) }
            let mean = spread(low)
            guard let a = slope.apply(extent: near, arguments: [mean, spread(squared), 0.0035]), let b = offset.apply(extent: near, arguments: [mean, a]),
                  let done = blend.apply(extent: area, arguments: [out.cropped(to: area), encoded, low, soft(a, wide * 0.6), soft(b, wide * 0.6), shape,
                                                                  soft(before.cropped(to: near), fine * 2), CIVector(x: f.skin[0], y: f.skin[1], z: f.skin[2]), amount]) else { continue }
            out = done.insertingIntermediate().composited(over: out).cropped(to: image.extent)
        }
        return out
    }
}
