import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Which subject each part of the photo belongs to: 0 is the background, then 1, 2, 3…
public struct SubjectParts {
    public let width: Int
    public let height: Int
    var labels: [UInt8]
    public var count: Int { Int(labels.max() ?? 0) }

    init(width: Int, height: Int, labels: [UInt8]) {
        self.width = width
        self.height = height
        self.labels = labels
    }

    public init?(_ data: Data?) {
        guard let data, !data.isEmpty, let g = GrayPNG.read(data) else { return nil }
        self.init(width: g.width, height: g.height, labels: g.bytes)
    }

    /// The subject at a point, measured from the lower left corner as a share of the photo. Near misses still count.
    public func part(at p: CGPoint, reach: Double = 0.012) -> Int? {
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
        let x = min(Int(p.x * Double(width)), width - 1), y = min(Int((1 - p.y) * Double(height)), height - 1), r = Int(Double(max(width, height)) * reach)
        var best: (Int, UInt8)?
        for v in max(y - r, 0)...min(y + r, height - 1) { for u in max(x - r, 0)...min(x + r, width - 1) {
            let l = labels[v * width + u], far = (u - x) * (u - x) + (v - y) * (v - y)
            if l > 0, far < best?.0 ?? .max { best = (far, l) }
        } }
        return best.map { Int($0.1) }
    }
}

enum GrayPNG {
    static func write(_ bytes: [UInt8], _ w: Int, _ h: Int) -> Data {
        let out = NSMutableData()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpace(name: CGColorSpace.linearGray)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(d, image, nil)
        return CGImageDestinationFinalize(d) ? out as Data : Data()
    }

    static func read(_ data: Data) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(s, 0, nil),
              cg.bitsPerPixel == 8, let raw = cg.dataProvider?.data as Data?, raw.count >= cg.bytesPerRow * (cg.height - 1) + cg.width else { return nil }
        let w = cg.width, h = cg.height, row = cg.bytesPerRow, all = [UInt8](raw)
        return (w, h, row == w ? Array(all.prefix(w * h)) : (0..<h).flatMap { all[($0 * row)..<($0 * row + w)] })
    }
}

extension Analyzer {
    static let maskEdge: CGFloat = 640

    /// `mask` is a small gray PNG, white on everything in front. `parts` tells the subjects in it apart
    /// and is empty when there is only one. Both are empty when the photo has no clear subject.
    public static func subjects(_ base: CIImage, context: CIContext) -> (mask: Data, parts: Data) {
        let nothing = (mask: Data(), parts: Data())
        guard let cg = context.createCGImage(base, from: base.extent) else { return nothing }
        let handler = VNImageRequestHandler(cgImage: cg), request = VNGenerateForegroundInstanceMaskRequest(), people = VNGeneratePersonInstanceMaskRequest(), kinds = VNClassifyImageRequest()
        try? handler.perform([request])
        guard let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nothing }
        let mask = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        let k = min(1, maskEdge / max(mask.extent.width, mask.extent.height))
        let w = Int(mask.extent.width * k), h = Int(mask.extent.height * k)
        guard w > 8, h > 8 else { return nothing }
        func gray(_ i: CIImage) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: w * h)
            let fit = i.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / i.extent.width, y: CGFloat(h) / i.extent.height), highQualityDownsample: true)
            context.render(fit, toBitmap: &out, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: nil)
            return out
        }
        var bytes = gray(mask)
        let share = Double(bytes.reduce(0) { $0 + ($1 > 127 ? 1 : 0) }) / Double(w * h)
        guard share > 0.005, share < 0.97 else { return nothing }

        try? handler.perform([people])
        let persons = people.results?.first.flatMap { labels($0.instanceMask, w, h) }
        if persons != nil { try? handler.perform([kinds]) }
        let animal = (kinds.results ?? []).contains { $0.identifier == "animal" && $0.confidence > 0.6 }
        var body: [UInt8]?
        if animal, persons?.contains(where: { $0 > 0 }) == true {
            // The model that knows people from animals misses dark clothes, so it gets a brightened copy.
            let bright = Renderer.toned(base, autoTone(base, context: context))
            let only = VNGeneratePersonSegmentationRequest()
            only.qualityLevel = .accurate
            only.outputPixelFormat = kCVPixelFormatType_OneComponent8
            if let light = context.createCGImage(bright, from: base.extent) {
                try? VNImageRequestHandler(cgImage: light).perform([only])
                body = only.results?.first.map { gray(CIImage(cvPixelBuffer: $0.pixelBuffer, options: [.colorSpace: NSNull()])) }
            }
        }
        let parts = split(bytes, things: labels(found.instanceMask, w, h) ?? [], people: persons ?? [], body: body, width: w, height: h)
        // Eight steps are plenty for an edge and keep the file small.
        bytes = bytes.map { UInt8(min((Int($0) + 18) / 36 * 36, 255)) }
        return (GrayPNG.write(bytes, w, h), parts.count > 1 ? GrayPNG.write(parts.labels, w, h) : Data())
    }

    private static func labels(_ b: CVPixelBuffer, _ w: Int, _ h: Int) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent8, let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let bw = CVPixelBufferGetWidth(b), bh = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { out[y * w + x] = p[y * bh / h * row + x * bw / w] } }
        return out
    }

    /// Cuts the mask into separate things, then things into people, then people from the animal they touch.
    static func split(_ mask: [UInt8], things: [UInt8], people: [UInt8], body: [UInt8]?, width w: Int, height h: Int) -> SubjectParts {
        let n = w * h, inside = mask.map { $0 > 40 }, area = inside.reduce(0) { $0 + ($1 ? 1 : 0) }
        var key = [Int](repeating: 0, count: n)
        for i in 0..<n where inside[i] { key[i] = (things.count == n ? Int(things[i]) : 1) * 1000 }
        if people.count == n {
            var sizes: [Int: [UInt8: Int]] = [:]
            for i in 0..<n where key[i] > 0 && people[i] > 0 { sizes[key[i], default: [:]][people[i], default: 0] += 1 }
            let shared = sizes.mapValues { $0.filter { $0.value > max(area / 40, n / 400) } }.filter { $0.value.count > 1 }
            for i in 0..<n where key[i] > 0 {
                guard let here = shared[key[i]] else { continue }
                // Pixels of no person are filled in from their neighbors below.
                key[i] = here[people[i]] == nil ? 0 : key[i] + Int(people[i])
            }
        }
        fill(&key, inside, w, h)
        if let body, body.count == n {
            var human = [Int](repeating: 0, count: n)
            for i in 0..<n where inside[i] { human[i] = body[i] > 50 ? 1 : 2 }
            tidy(&human, inside, w, h, smallest: area / 14)
            let both = [1, 2].allSatisfy { v in human.reduce(0) { $0 + ($1 == v ? 1 : 0) } > area / 10 }
            if both { for i in 0..<n where human[i] == 2 { key[i] += 500 } }
        }
        tidy(&key, inside, w, h, smallest: max(n / 500, 12))
        var sizes: [Int: Int] = [:]
        for v in key where v > 0 { sizes[v, default: 0] += 1 }
        // Too small to click on. Ties are broken by name so the numbering never changes.
        let order = sizes.filter { $0.value > n / 400 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(8).map(\.key)
        let names = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0 + 1) })
        for i in 0..<n where key[i] > 0 && names[key[i]] == nil { key[i] = 0 }
        fill(&key, inside, w, h)
        return SubjectParts(width: w, height: h, labels: key.map { UInt8(names[$0] ?? 0) })
    }

    /// Gives every unnamed pixel inside the mask the name of the nearest named one.
    private static func fill(_ key: inout [Int], _ inside: [Bool], _ w: Int, _ h: Int) {
        var edge = key.indices.filter { key[$0] > 0 }
        while !edge.isEmpty {
            var next: [Int] = []
            for i in edge {
                let x = i % w, y = i / w
                for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1] where j >= 0 && key[j] == 0 && inside[j] {
                    key[j] = key[i]
                    next.append(j)
                }
            }
            edge = next
        }
    }

    /// Islands smaller than `smallest` that touch something else are given to what surrounds them.
    private static func tidy(_ key: inout [Int], _ inside: [Bool], _ w: Int, _ h: Int, smallest: Int) {
        var seen = [Bool](repeating: false, count: key.count), cleared = false
        let old = key
        for start in key.indices where old[start] > 0 && !seen[start] {
            var island = [start], at = 0, touches = false
            seen[start] = true
            while at < island.count {
                let i = island[at], x = i % w, y = i / w
                at += 1
                for j in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1] where j >= 0 {
                    if old[j] == old[start] { if !seen[j] { seen[j] = true; island.append(j) } } else if old[j] > 0 { touches = true }
                }
            }
            if island.count < smallest && touches {
                island.forEach { key[$0] = 0 }
                cleared = true
            }
        }
        if cleared { fill(&key, inside, w, h) }
    }
}

final class SubjectLight {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    static float subjectGuide(float3 c) { return pow(clamp(dot(c, float3(0.2126f, 0.7152f, 0.0722f)), 0.0f, 2.0f), 1.0f / 2.2f); }
    [[stitchable]] float4 subjectPair(coreimage::sample_t s, coreimage::sample_t mask) {
        float i = subjectGuide(s.rgb);
        return float4(i, mask.r, i * mask.r, 1.0f);
    }
    [[stitchable]] float4 subjectSquare(coreimage::sample_t s) { float i = subjectGuide(s.rgb); return float4(i * i, 0.0f, 0.0f, 1.0f); }
    [[stitchable]] float4 subjectFit(coreimage::sample_t mean, coreimage::sample_t square) {
        float a = (mean.b - mean.r * mean.g) / (max(square.r - mean.r * mean.r, 0.0f) + 0.0008f);
        return float4(a, mean.g - a * mean.r, 0.0f, 1.0f);
    }
    [[stitchable]] float4 subjectGain(coreimage::sample_t s, coreimage::sample_t fit, float subject, float background) {
        float m = smoothstep(0.08f, 0.92f, fit.r * subjectGuide(s.rgb) + fit.g);
        return float4(s.rgb * exp2(mix(background, subject, m)), s.a);
    }
    [[stitchable]] float4 subjectMark(coreimage::sample_t s, coreimage::sample_t all, coreimage::sample_t chosen) {
        float on = smoothstep(0.3f, 0.7f, chosen.r), other = smoothstep(0.3f, 0.7f, all.r) * (1.0f - on);
        float3 c = mix(s.rgb, float3(1.0f, 0.15f, 0.04f), 0.45f * on);
        return float4(mix(c, float3(0.9f), 0.3f * other), s.a);
    }
    """
    private static let kernels: [String: CIColorKernel] = {
        let all = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: all.compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } })
    }()
    static var ready: Bool { kernels.count == 5 }

    private var masks: [(mask: Data, skipped: [Int], image: CIImage)] = []
    private let lock = NSLock()

    /// White on the chosen subjects. Skipped ones count as background.
    private func mask(_ r: PhotoAnalysis, _ skipped: [Int]) -> CIImage? {
        guard let data = r.subject, !data.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let hit = masks.first(where: { $0.mask == data && $0.skipped == skipped }) { return hit.image }
        guard var g = GrayPNG.read(data) else { return nil }
        if !skipped.isEmpty, let parts = SubjectParts(r.parts), parts.width == g.width, parts.height == g.height {
            for i in g.bytes.indices where g.bytes[i] > 0 && skipped.contains(Int(parts.labels[i])) { g.bytes[i] = 0 }
        }
        let image = CIImage(bitmapData: Data(g.bytes), bytesPerRow: g.width, size: CGSize(width: g.width, height: g.height), format: .R8, colorSpace: nil)
        let soft = image.clampedToExtent().applyingGaussianBlur(sigma: 0.8).cropped(to: image.extent)
        masks.append((data, skipped, soft))
        if masks.count > 12 { masks.removeFirst() }
        return soft
    }

    private func placed(_ m: CIImage, _ size: CGSize, _ transform: CGAffineTransform, _ area: CGRect) -> CIImage {
        let place = CGAffineTransform(scaleX: size.width / m.extent.width, y: size.height / m.extent.height).concatenating(transform)
        return m.clampedToExtent().samplingLinear().transformed(by: place).cropped(to: area)
    }

    /// Shows what is chosen in orange and what else can be chosen in white.
    func marked(_ image: CIImage, _ analysis: PhotoAnalysis, skipped: [Int], size: CGSize, transform: CGAffineTransform) -> CIImage {
        guard Self.ready, let all = mask(analysis, []), let chosen = mask(analysis, skipped) else { return image }
        let e = image.extent
        return Self.kernels["subjectMark"]?.apply(extent: e, arguments: [image, placed(all, size, transform, e), placed(chosen, size, transform, e)]) ?? image
    }

    /// Works on linear light before the tone curve, so highlights still roll off naturally.
    func apply(_ image: CIImage, _ analysis: PhotoAnalysis, skipped: [Int], subject: Double, background: Double, size: CGSize, transform: CGAffineTransform) -> CIImage {
        guard subject != 0 || background != 0, Self.ready, let m = mask(analysis, skipped) else { return image }
        let k = Self.kernels, e = image.extent
        let shape = placed(m, size, transform, e)
        // The mask is coarse, so its edge is pulled onto the nearest edge in the photo.
        let reach = max(size.width, size.height) * 0.0022
        func soft(_ i: CIImage, _ s: Double) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: e) }
        guard let pair = k["subjectPair"]?.apply(extent: e, arguments: [image, shape]), let square = k["subjectSquare"]?.apply(extent: e, arguments: [image]),
              let fit = k["subjectFit"]?.apply(extent: e, arguments: [soft(pair, reach), soft(square, reach)]) else { return image }
        return k["subjectGain"]?.apply(extent: e, arguments: [image, soft(fit, reach * 0.5), subject, background]) ?? image
    }
}
