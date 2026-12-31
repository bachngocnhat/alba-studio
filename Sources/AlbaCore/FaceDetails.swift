import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

public struct TeethMark: Codable, Equatable, Sendable {
    public var box: CGRect
    public var width: Int
    public var height: Int
    public var cells: Data
    public var lip: Double
    public var tooth: Double
    /// How the teeth were found. Marks made in an older way are found again.
    private var way: Int?
    private static let current = 2
    public var outdated: Bool { way != Self.current }
    public static let none = TeethMark(box: .zero, width: 0, height: 0, cells: Data(), lip: 0, tooth: 0)

    init(box: CGRect, width: Int, height: Int, cells: Data, lip: Double, tooth: Double) {
        self.box = box
        self.width = width
        self.height = height
        self.cells = cells
        self.lip = lip
        self.tooth = tooth
        way = Self.current
    }
}

public struct FaceParts: Codable, Equatable, Sendable {
    public var eyes: [[CGPoint]]
    public var pupils: [CGPoint]
    public var lips: [CGPoint]
    public var mouth: [CGPoint]
    public var teeth: TeethMark?
    public init(eyes: [[CGPoint]] = [], pupils: [CGPoint] = [], lips: [CGPoint] = [], mouth: [CGPoint] = []) {
        self.eyes = eyes
        self.pupils = pupils
        self.lips = lips
        self.mouth = mouth
    }
}

extension Analyzer {
    static func parts(_ l: VNFaceLandmarks2D, _ base: CIImage, _ skin: [Float], _ context: CIContext) -> FaceParts {
        let size = base.extent.size
        func points(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] { r?.pointsInImage(imageSize: size) ?? [] }
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x / size.width * 1e5).rounded() / 1e5, y: (p.y / size.height * 1e5).rounded() / 1e5) }
        let lips = points(l.outerLips), found = [(l.leftEye, l.leftPupil), (l.rightEye, l.rightPupil)].compactMap { eye, pupil in
            points(pupil).first.map { (eye: points(eye), pupil: $0) }
        }.filter { $0.eye.count > 3 }
        var p = FaceParts(lips: lips.map(unit), mouth: points(l.innerLips).map(unit))
        p.teeth = teeth(lips, points(l.innerLips), base, skin, context)
        let wide = found.map { FaceDetailer.length($0.eye) }.max() ?? 0
        let b = found.map { FaceDetailer.bounds($0.eye) }, m = FaceDetailer.bounds(lips), n = CGFloat(max(found.count, 1))
        let up = lips.isEmpty || found.count < 2 ? CGVector(dx: 0, dy: 1) : CGVector(dx: b.map(\.midX).reduce(0, +) / n - m.midX, dy: b.map(\.midY).reduce(0, +) / n - m.midY)
        for f in found {
            p.eyes.append(opening(f.eye, f.pupil, wide * 0.21, up, base, skin, context).map(unit))
            p.pupils.append(unit(f.pupil))
        }
        return p
    }

    static func teeth(_ lips: [CGPoint], _ mouth: [CGPoint], _ base: CIImage, _ skin: [Float], _ context: CIContext) -> TeethMark {
        let e = base.extent, w = FaceDetailer.length(lips)
        guard lips.count > 4, mouth.count > 2, w > 16 else { return .none }
        let area = FaceDetailer.bounds(lips).integral.intersection(CGRect(origin: .zero, size: e.size))
        guard area.width > 8, area.height > 4 else { return .none }
        let px = pixels(base.cropped(to: area.offsetBy(dx: e.minX, dy: e.minY)), longEdge: 200, context: context)
        let k = min(1, 200 / max(area.width, area.height)), n = Int((area.width * k).rounded(.up)), cols = px.count % max(n, 1) == 0 ? n : Int(area.width * k)
        guard cols > 4, px.count % cols == 0 else { return .none }
        let rows = px.count / cols, unit = w * Double(cols) / area.width
        func path(_ p: [CGPoint]) -> CGPath {
            let out = CGMutablePath()
            out.addLines(between: p.map { CGPoint(x: ($0.x - area.minX) / area.width * Double(cols), y: (area.maxY - $0.y) / area.height * Double(rows)) })
            out.closeSubpath()
            return out
        }
        // The inner outline only covers the middle of the mouth. The opening goes on to both corners of the lips.
        let spots = { (p: [CGPoint]) in p.map { CGPoint(x: ($0.x - area.minX) / area.width * Double(cols), y: (area.maxY - $0.y) / area.height * Double(rows)) } }
        let rim = spots(lips), middle = spots(mouth)
        guard let (left, right) = corners(rim), polygonArea(middle) > unit * unit * 0.02 else { return .none }
        let opening = hull(middle + [left, right]), outer = path(lips), axis = CGVector(dx: (right.x - left.x) / unit, dy: (right.y - left.y) / unit)
        let sum = skin[0] + skin[1] + skin[2], total = cols * rows
        // Green against red tells teeth from lips and gums, also when the teeth are yellow or in the shade.
        var tone = [Double](repeating: 0, count: total), light = tone, place = [UInt8](repeating: 0, count: total)
        for y in 0..<rows { for x in 0..<cols {
            let i = y * cols + x, v = px[i], p = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
            tone[i] = Double(min(max(v.y, 0) / max(v.x, 1e-4), 1.2))
            light[i] = Double((v.x + v.y + v.z) / sum)
            guard outer.contains(p) else { continue }
            // The outline may be off by a little in the middle, and hardly at the corners.
            // The edge of the lips itself is never a tooth.
            if edge(p, rim) < unit * 0.02 { place[i] = 1; continue }
            let along = ((p.x - left.x) * axis.dx + (p.y - left.y) * axis.dy) / unit * 2 - 1, far = distance(p, opening)
            place[i] = far == 0 ? 3 : far < unit * (0.015 + 0.075 * max(1 - along * along, 0)) ? 2 : 1
        } }
        guard let (lip, tooth, middleTone) = split((0..<total).filter { place[$0] > 0 && light[$0] > 0.1 }.map { tone[$0] }) else { return .none }
        let bright = (0..<total).filter { place[$0] == 3 && light[$0] > 0.1 && tone[$0] > middleTone }.map { light[$0] }.sorted()
        guard !bright.isEmpty else { return .none }
        // Skin gets into the outline at the corners. In the same light, teeth are clearly less red than it.
        let own = Double(skin[1] / max(skin[0], 1e-4)), shaded = tooth < own * 1.03
        let dark = max(bright[bright.count / 2] * 0.12, 0.04), least = shaded ? middleTone : max(middleTone - (tooth - lip) * 0.05, own + (tooth - own) * 0.25)
        var kept = [Bool](repeating: false, count: total), seen = kept
        func good(_ i: Int) -> Bool { place[i] > 1 && light[i] > dark && tone[i] > least }
        for start in 0..<total where good(start) && !seen[start] {
            var stack = [start], group = [start], deep = 0
            seen[start] = true
            while let i = stack.popLast() {
                if place[i] == 3 { deep += 1 }
                let x = i % cols, y = i / cols
                for (a, b) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where a >= 0 && b >= 0 && a < cols && b < rows {
                    let q = b * cols + a
                    if good(q) && !seen[q] { seen[q] = true; stack.append(q); group.append(q) }
                }
            }
            if Double(group.count) > unit * unit * 0.0006 && Double(deep) >= max(Double(group.count) * 0.3, 2) { group.forEach { kept[$0] = true } }
        }
        guard kept.contains(true) else { return .none }
        let round = { (v: Double) in (v * 1e5).rounded() / 1e5 }
        return TeethMark(box: CGRect(x: round(area.minX / e.width), y: round(area.minY / e.height), width: round(area.width / e.width), height: round(area.height / e.height)),
                         width: cols, height: rows, cells: Data(kept.map { $0 ? 1 : 0 }), lip: round(lip), tooth: round(tooth))
    }

    /// The two points of an outline that are farthest apart, from left to right.
    private static func corners(_ p: [CGPoint]) -> (CGPoint, CGPoint)? {
        var best = 0.0, out: (CGPoint, CGPoint)?
        for (i, a) in p.enumerated() { for b in p[(i + 1)...] where hypot(a.x - b.x, a.y - b.y) > best {
            best = hypot(a.x - b.x, a.y - b.y)
            out = a.x < b.x ? (a, b) : (b, a)
        } }
        return out
    }

    private static func polygonArea(_ p: [CGPoint]) -> Double {
        abs(p.indices.reduce(0) { s, i in let a = p[i], b = p[(i + 1) % p.count]; return s + a.x * b.y - b.x * a.y }) / 2
    }

    private static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ p: [CGPoint]) -> [CGPoint] {
            var out: [CGPoint] = []
            for c in p {
                while out.count > 1 {
                    let a = out[out.count - 2], b = out[out.count - 1]
                    if (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) > 0 { break }
                    out.removeLast()
                }
                out.append(c)
            }
            return Array(out.dropLast())
        }
        return half(p) + half(p.reversed())
    }

    private static func edge(_ p: CGPoint, _ outline: [CGPoint]) -> Double {
        outline.indices.reduce(Double.infinity) { min($0, distance(p, outline[$1], outline[($1 + 1) % outline.count])) }
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let d = CGVector(dx: b.x - a.x, dy: b.y - a.y), q = CGVector(dx: p.x - a.x, dy: p.y - a.y)
        let t = min(max((q.dx * d.dx + q.dy * d.dy) / max(d.dx * d.dx + d.dy * d.dy, 1e-9), 0), 1)
        return hypot(q.dx - d.dx * t, q.dy - d.dy * t)
    }

    /// Zero inside of a hull.
    private static func distance(_ p: CGPoint, _ hull: [CGPoint]) -> Double {
        var inside = true, near = Double.infinity
        for (i, a) in hull.enumerated() {
            let b = hull[(i + 1) % hull.count]
            if (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) < 0 { inside = false }
            near = min(near, distance(p, a, b))
        }
        return inside ? 0 : near
    }

    /// The two tones the mouth is made of and the value between them. Nil when there is only one.
    private static func split(_ v: [Double]) -> (low: Double, high: Double, between: Double)? {
        let bins = 120
        var count = [Double](repeating: 0, count: bins)
        for x in v { count[min(Int(x * 100), bins - 1)] += 1 }
        let n = Double(v.count), all = count.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element }
        var below = 0.0, part = 0.0, best = 0.0, out: (Double, Double, Double)?
        for i in 0..<bins - 1 {
            below += count[i]
            part += Double(i) * count[i]
            guard below > n * 0.03, n - below > n * 0.01 else { continue }
            let a = part / below, b = (all - part) / (n - below), score = below * (n - below) * (b - a) * (b - a)
            if score > best { (best, out) = (score, ((a + 0.5) / 100, (b + 0.5) / 100, (Double(i) + 1) / 100)) }
        }
        guard let out, out.1 - out.0 > 0.1, out.1 > out.0 * 1.25 else { return nil }
        return out
    }

    private static func opening(_ eye: [CGPoint], _ c: CGPoint, _ iris: CGFloat, _ up: CGVector, _ base: CIImage, _ skin: [Float], _ context: CIContext) -> [CGPoint] {
        let e = base.extent, w = FaceDetailer.length(eye)
        let area = FaceDetailer.bounds(eye).insetBy(dx: -w * 0.3 - 2, dy: -w * 0.3 - 2).integral.intersection(CGRect(origin: .zero, size: e.size))
        guard w > 6, area.width > 4, area.height > 4, area.contains(c) else { return eye }
        let px = pixels(base.cropped(to: area.offsetBy(dx: e.minX, dy: e.minY)), longEdge: .infinity, context: context)
        let cols = Int(area.width), rows = Int(area.height)
        guard px.count == cols * rows else { return eye }
        func color(_ p: CGPoint) -> SIMD4<Float>? {
            let x = p.x - area.minX - 0.5, y = area.maxY - p.y - 0.5
            guard x >= 0, y >= 0, x < CGFloat(cols - 1), y < CGFloat(rows - 1) else { return nil }
            let i = Int(y) * cols + Int(x), u = Float(x - x.rounded(.down)), v = Float(y - y.rounded(.down))
            return (px[i] * (1 - u) + px[i + 1] * u) * (1 - v) + (px[i + cols] * (1 - u) + px[i + cols + 1] * u) * v
        }
        let sum = skin[0] + skin[1] + skin[2]
        func white(_ p: CGPoint, _ gap: Float) -> Bool {
            guard let v = color(p) else { return false }
            let s = v.x + v.y + v.z
            return s > sum * 0.13 && skin[0] / sum - v.x / max(s, 1e-4) > gap
        }
        let count = 32, tall = max(hypot(up.dx, up.dy), 1e-6)
        var reach: [CGFloat] = []
        for i in 0..<count {
            let t = Double(i) / Double(count) * 2 * .pi, d = CGVector(dx: cos(t), dy: sin(t)), rise = (d.dx * up.dx + d.dy * up.dy) / tall
            var edge: CGFloat = 0
            for (n, a) in eye.enumerated() {
                let b = eye[(n + 1) % eye.count], q = CGVector(dx: b.x - a.x, dy: b.y - a.y), k = d.dx * q.dy - d.dy * q.dx
                guard abs(k) > 1e-6 else { continue }
                let far = ((a.x - c.x) * q.dy - (a.y - c.y) * q.dx) / k, along = ((a.x - c.x) * d.dy - (a.y - c.y) * d.dx) / k
                if far > 0 && along >= 0 && along <= 1 { edge = max(edge, far) }
            }
            let limit = rise > 0.5 ? min(edge * 0.8, iris * 0.85) : edge * (rise > 0 ? 1 : 1.25)
            var far = iris * 0.8, seen: CGFloat?
            while far < limit {
                if white(CGPoint(x: c.x + d.dx * far, y: c.y + d.dy * far), rise > 0 ? 0.05 : 0.03) { seen = far } else if seen != nil || far > iris * 1.25 { break }
                far += 0.25
            }
            reach.append(seen.map { max($0 - w * 0.015, 0) } ?? min(limit, iris))
        }
        return (0..<count).map { i in
            let near = [reach[(i + count - 1) % count], reach[i], reach[(i + 1) % count]].sorted()[1], t = Double(i) / Double(count) * 2 * .pi
            return CGPoint(x: c.x + cos(t) * near, y: c.y + sin(t) * near)
        }
    }
}

final class FaceDetailer {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    static float redder(float3 c, float3 skin) { return skin.r / (skin.r + skin.g + skin.b) - c.r / max(c.r + c.g + c.b, 0.0001f); }
    static float brightness(float3 c, float3 skin) { return (c.r + c.g + c.b) / (skin.r + skin.g + skin.b); }
    [[stitchable]] float4 partFace(coreimage::sample_t image, coreimage::sample_t mask, coreimage::sample_t before, float3 skin, float2 tones, float eyes, float teeth) {
        float lit = brightness(before.rgb, skin), less = redder(before.rgb, skin);
        float gray = dot(image.rgb, float3(0.3f, 0.59f, 0.11f));
        float room = 1.0f - smoothstep(0.4f, 0.95f, gray);
        float white = mask.r * smoothstep(0.02f, 0.06f, less) * smoothstep(0.1f, 0.26f, lit);
        float iris = eyes * mask.g * smoothstep(0.012f, 0.06f, lit) * (1.0f - smoothstep(0.3f, 0.5f, lit)) * (1.0f - white);
        float share = before.g / max(before.r, 0.0001f);
        float tooth = teeth * mask.b * smoothstep(0.2f, 0.55f, (share - tones.x) / max(tones.y - tones.x, 0.05f)) * smoothstep(0.02f, 0.08f, lit);
        white *= eyes;
        float3 c = mix(image.rgb, float3(gray), clamp(0.5f * white + 0.7f * tooth, 0.0f, 1.0f));
        return float4(c * (1.0f + (0.5f * white + 0.5f * tooth + 0.75f * iris) * room), image.a);
    }
    """
    private static let kernels: [String: CIColorKernel] = {
        let all = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: all.compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } })
    }()
    static var ready: Bool { kernels["partFace"] != nil }

    private static let side: CGFloat = 1024
    private static let space = CGColorSpace(name: CGColorSpace.linearSRGB)!
    private struct Key: Equatable {
        let parts: FaceParts
        let size: CGSize
    }
    private var masks: [(key: Key, image: CIImage, box: CGRect)] = []
    private let lock = NSLock()

    static func bounds(_ p: [CGPoint]) -> CGRect { p.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }

    static func length(_ p: [CGPoint]) -> CGFloat {
        var out: CGFloat = 0
        for (i, a) in p.enumerated() { for b in p[(i + 1)...] { out = max(out, hypot(a.x - b.x, a.y - b.y)) } }
        return out
    }

    private static func area(_ p: [CGPoint]) -> CGFloat {
        abs(p.indices.reduce(0) { s, i in let a = p[i], b = p[(i + 1) % p.count]; return s + a.x * b.y - b.x * a.y }) / 2
    }

    private static func draw(_ box: CGRect, blur: CGFloat, _ paint: (CGContext) -> Void) -> CIImage? {
        let n = Int(side), info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        c.setFillColor(CGColor(colorSpace: space, components: [0, 0, 0, 1])!)
        c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        c.scaleBy(x: side / box.width, y: side / box.height)
        c.translateBy(x: -box.minX, y: -box.minY)
        c.setBlendMode(.plusLighter)
        c.setLineJoin(.round)
        paint(c)
        guard let cg = c.makeImage() else { return nil }
        return CIImage(cgImage: cg).clampedToExtent().applyingGaussianBlur(sigma: blur / box.width * side).cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
    }

    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }

    private static func picture(_ t: TeethMark) -> CGImage? {
        guard t.cells.count == t.width * t.height else { return nil }
        var px = [UInt8](repeating: 0, count: t.cells.count * 4)
        for (i, v) in t.cells.enumerated() where v > 0 { px[i * 4 + 2] = 255 }
        return CGDataProvider(data: Data(px) as CFData).flatMap {
            CGImage(width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: t.width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private static func build(_ k: Key) -> (image: CIImage, box: CGRect)? {
        func real(_ p: [CGPoint]) -> [CGPoint] { p.map { CGPoint(x: $0.x * k.size.width, y: $0.y * k.size.height) } }
        func path(_ p: [CGPoint]) -> CGPath {
            let out = CGMutablePath()
            out.addLines(between: p)
            out.closeSubpath()
            return out
        }
        let all = k.parts.eyes.map(real), wide = all.map(length).max() ?? 0, r = wide * 0.25
        let eyes = zip(all, real(k.parts.pupils)).filter { let w = length($0.0); return w > 6 && area($0.0) / (w * w) > 0.1 }
        let teeth = k.parts.teeth.flatMap { $0.width > 0 ? $0 : nil }
        let teethBox = teeth.map { CGRect(x: $0.box.minX * k.size.width, y: $0.box.minY * k.size.height, width: $0.box.width * k.size.width, height: $0.box.height * k.size.height) } ?? .null
        let whole = eyes.reduce(teethBox) { $0.union(bounds($1.0)) }
        guard !whole.isNull, !whole.isEmpty else { return nil }
        let unit = max(wide, teeth == nil ? 0 : teethBox.width * 0.6), s = max(whole.width, whole.height) + unit * 0.4
        let box = CGRect(x: whole.midX - s / 2, y: whole.midY - s / 2, width: s, height: s)
        return draw(box, blur: unit * 0.02) { c in
            for (eye, pupil) in eyes {
                c.setBlendMode(.normal)
                c.setFillColor(color(1, 0, 0))
                c.addPath(path(eye))
                c.fillPath()
                c.setFillColor(color(0, 0, 0))
                c.fillEllipse(in: CGRect(x: pupil.x - r * 0.8, y: pupil.y - r * 0.8, width: r * 1.6, height: r * 1.6))
                c.saveGState()
                c.setBlendMode(.plusLighter)
                c.addPath(path(eye))
                c.clip()
                c.setFillColor(color(0, 1, 0))
                c.fillEllipse(in: CGRect(x: pupil.x - r, y: pupil.y - r, width: r * 2, height: r * 2))
                c.restoreGState()
            }
            guard let teeth, let map = picture(teeth) else { return }
            c.setBlendMode(.plusLighter)
            c.interpolationQuality = .medium
            c.draw(map, in: teethBox)
        }.map { ($0, box) }
    }

    private func mask(_ key: Key) -> (image: CIImage, box: CGRect)? {
        lock.lock()
        let hit = masks.first { $0.key == key }
        lock.unlock()
        if let hit { return (hit.image, hit.box) }
        guard let made = Self.build(key) else { return nil }
        lock.lock()
        masks.append((key, made.image, made.box))
        if masks.count > 24 { masks.removeFirst() }
        lock.unlock()
        return made
    }

    func apply(_ image: CIImage, before: CIImage, faces: [FaceMark], eyes: Double, teeth: Double, size: CGSize, transform: CGAffineTransform) -> CIImage {
        guard let kernel = Self.kernels["partFace"] else { return image }
        var out = image
        for f in faces {
            let height = f.height * max(size.width, size.height)
            guard height > 40, f.skin.count == 3, let parts = f.parts, let m = mask(Key(parts: parts, size: size)) else { continue }
            let place = CGAffineTransform(scaleX: m.box.width / Self.side, y: m.box.height / Self.side)
                .concatenating(CGAffineTransform(translationX: m.box.minX, y: m.box.minY)).concatenating(transform)
            let shape = m.image.transformed(by: place), area = shape.extent.integral.intersection(image.extent)
            guard !area.isEmpty else { continue }
            let pad = height * 0.02 + 8, near = before.cropped(to: area.insetBy(dx: -pad, dy: -pad)).clampedToExtent()
            func soft(_ sigma: Double) -> CIImage { near.applyingGaussianBlur(sigma: sigma).cropped(to: area) }
            guard let done = kernel.apply(extent: area, arguments: [out.cropped(to: area), shape, soft(max(height * 0.002, 0.5)),
                                                                    CIVector(x: f.skin[0], y: f.skin[1], z: f.skin[2]), CIVector(x: parts.teeth?.lip ?? 0, y: parts.teeth?.tooth ?? 0), eyes, teeth]) else { continue }
            out = done.insertingIntermediate().composited(over: out).cropped(to: image.extent)
        }
        return out
    }
}
