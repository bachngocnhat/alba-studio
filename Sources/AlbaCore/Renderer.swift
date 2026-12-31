import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public struct Histogram: Equatable, Sendable {
    public var red = [Float](repeating: 0, count: 128)
    public var green = [Float](repeating: 0, count: 128)
    public var blue = [Float](repeating: 0, count: 128)
    public var clippedHighlights = 0.0
    public var clippedShadows = 0.0
    public init() {}
}

public struct RenderRequest {
    public var settings: EditSettings
    public var analysis: PhotoAnalysis
    public var preset: Preset?
    public var lut: CubeLUT?
    public var template: FrameTemplate?
    public var frameImage: CIImage?
    public var info: PhotoInfo?

    public init(settings: EditSettings, analysis: PhotoAnalysis, preset: Preset? = nil, lut: CubeLUT? = nil,
                template: FrameTemplate? = nil, frameImage: CIImage? = nil, info: PhotoInfo? = nil) {
        self.settings = settings
        self.analysis = analysis
        self.preset = preset
        self.lut = lut
        self.template = template
        self.frameImage = frameImage
        self.info = info
    }

    public var adjustments: Adjustments {
        Adjustments.resolve(auto: settings.autoEnabled ? analysis.auto : nil,
                            preset: preset?.adjustments.scaled(settings.presetAmount),
                            presetReplacesAuto: settings.presetReplacesAuto, manual: settings.manual)
    }

    public var ratioOverride: Double? {
        settings.frame.kind == .png && frameImage != nil ? template?.slotRatio : nil
    }

    public func geometry(for size: CGSize) -> CropGeometry {
        CropGeometry.solve(image: size, angleDegrees: analysis.angle(for: settings), crop: settings.crop, ratioOverride: ratioOverride)
    }
}

public final class Renderer {
    public let context: CIContext
    /// Keeps colors that sRGB cannot show, as phones take and show them. Set before the first renderer is made.
    public nonisolated(unsafe) static var wide = false
    /// What pictures on screen are drawn in.
    public static var screen: CGColorSpace { wide ? CGColorSpace(name: CGColorSpace.displayP3)! : sRGB }
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let sRGB = Renderer.sRGB
    private lazy var clipCube = ColorBaker.clippingCube()
    private var cubes: [(Adjustments, String?, Double, Int, Data)] = []
    private var films: [(FilmFrame.Key, CIImage)] = []
    private var captions: [(ShotCaption.Key, CIImage)] = []
    private let lock = NSLock()
    private let skin = SkinSmoother()
    private let details = FaceDetailer()
    private let subject = SubjectLight()
    private let brush = BrushLight()

    public init() {
        context = CIContext(options: [.workingColorSpace: ImageLoader.linearSpace, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
    }

    public func materialize(_ image: CIImage) -> CIImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height), row = w * 8
        var data = Data(count: row * h)
        data.withUnsafeMutableBytes {
            context.render(image.clampedToExtent(), toBitmap: $0.baseAddress!, rowBytes: row, bounds: e, format: .RGBAh, colorSpace: ImageLoader.linearSpace)
        }
        return CIImage(bitmapData: data, bytesPerRow: row, size: CGSize(width: w, height: h), format: .RGBAh, colorSpace: ImageLoader.linearSpace)
    }

    private func cube(_ a: Adjustments, _ r: RenderRequest, _ n: Int) -> Data {
        let key = r.preset?.lutFile
        lock.lock()
        if let hit = cubes.first(where: { $0.0 == a && $0.1 == key && $0.2 == r.settings.presetAmount && $0.3 == n }) {
            lock.unlock()
            return hit.4
        }
        lock.unlock()
        let data = ColorBaker.bake(a, lut: r.lut, lutAmount: min(r.settings.presetAmount, 1), dimension: n)
        lock.lock()
        cubes.append((a, key, r.settings.presetAmount, n, data))
        if cubes.count > 6 { cubes.removeFirst() }
        lock.unlock()
        return data
    }

    private static func applyCube(_ image: CIImage, _ data: Data, _ n: Int = ColorBaker.dimension) -> CIImage {
        let f = CIFilter.colorCubeWithColorSpace()
        f.inputImage = image
        f.cubeDimension = Float(n)
        f.cubeData = data
        f.colorSpace = sRGB
        return f.outputImage ?? image
    }

    /// Light and color only, for looking at a photo rather than showing it.
    static func toned(_ image: CIImage, _ a: Adjustments) -> CIImage {
        let n = ColorBaker.fastDimension
        return applyCube(gain(image, 1 / CGFloat(ColorBaker.headroom)), ColorBaker.bake(a, lut: nil, lutAmount: 0, dimension: n), n).cropped(to: image.extent)
    }

    /// The color table knows only sRGB. What a color had beyond it is added again, in step with how much color the edits left.
    private static let widen: CIColorKernel? = (try? CIKernel.kernels(withMetalString: """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    extern "C" { namespace coreimage {
        [[stitchable]] float4 widen(sample_t now, sample_t was) {
            float3 inside = clamp(was.rgb, 0.0, 1.0);
            float low = min(was.r, min(was.g, was.b));
            if (low >= 0.0) { return now; }
            float before = max(inside.r, max(inside.g, inside.b)) - min(inside.r, min(inside.g, inside.b));
            float after = max(now.r, max(now.g, now.b)) - min(now.r, min(now.g, now.b));
            float k = clamp(after / max(before, 0.0001), 0.0, 1.0);
            return float4(now.rgb + (was.rgb - inside) * k, now.a);
        }
    } }
    """))?.first as? CIColorKernel

    private static func gain(_ image: CIImage, _ k: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
    }

    private func blurred(_ image: CIImage, _ radius: CGFloat) -> CIImage {
        image.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: image.extent)
    }

    private func detail(_ image: CIImage, _ radius: CGFloat, _ amount: Double) -> CIImage {
        if amount == 0 { return image }
        if amount < 0 {
            return image.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: blurred(image, radius), kCIInputTimeKey: min(-amount, 1)]).cropped(to: image.extent)
        }
        return image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: radius, kCIInputIntensityKey: amount]).cropped(to: image.extent)
    }

    public func develop(_ base: CIImage, _ r: RenderRequest, size: CGSize? = nil, fast: Bool = false) -> CIImage {
        let size = size ?? base.extent.size
        let long = max(size.width, size.height)
        let base = NoiseReducer.apply(baked(base, r.settings.spots, size: size), amount: r.settings.noise / 100, long: long)
        let n = fast ? ColorBaker.fastDimension : ColorBaker.dimension
        let a = r.adjustments
        let g = r.geometry(for: size)
        let rect = CGRect(x: 0, y: 0, width: max(g.size.width.rounded(.down), 1), height: max(g.size.height.rounded(.down), 1))
        var image = base.clampedToExtent().transformed(by: g.transform).cropped(to: rect)
        let before = image
        image = subject.apply(image, r.analysis, skipped: r.settings.skipped, subject: r.settings.subjectLight, background: r.settings.backgroundLight, size: size, transform: g.transform)
        let areas = r.settings.areas.compactMap { area in area.adjusted ? brush.mask(area, on: before, r.analysis, size: size, transform: g.transform).map { (area, $0) } : nil }
        for (area, mask) in areas { image = brush.tone(image, area, mask, exposure: a.exposure) }
        let whole = image
        image = Self.applyCube(Self.gain(image, 1 / CGFloat(ColorBaker.headroom)), cube(a, r, n), n).cropped(to: rect)
        if Self.wide, let k = Self.widen { image = k.apply(extent: rect, arguments: [image, whole])?.cropped(to: rect) ?? image }
        if r.settings.skin > 0, let faces = r.analysis.faces {
            image = skin.apply(image, before: before, faces: faces, amount: r.settings.skin / 100, size: size, transform: g.transform)
        }
        if r.settings.eyes > 0 || r.settings.teeth > 0, let faces = r.analysis.faces {
            image = details.apply(image, before: before, faces: faces, eyes: r.settings.eyes / 100, teeth: r.settings.teeth / 100, size: size, transform: g.transform)
        }
        image = detail(image, long * 0.012, a.clarity / 100 * 0.55)
        image = detail(image, long * 0.0018, a.texture / 100 * 0.8)
        image = detail(image, max(long * 0.0004, 0.6), a.sharpness / 100 * 1.6)
        for (area, mask) in areas { image = brush.detail(image, area, mask, long: long) }
        if r.settings.blur > 0 { image = blurred(image, long * 0.015 * r.settings.blur / 100) }
        if a.vignette != 0 {
            let diagonal = hypot(rect.width, rect.height) / 2
            let edge = CGFloat(max(1 + a.vignette / 100 * 0.85, 0.05))
            let f = CIFilter.radialGradient()
            f.center = CGPoint(x: rect.midX, y: rect.midY)
            f.radius0 = Float(diagonal * 0.35)
            f.radius1 = Float(diagonal * 1.05)
            f.color0 = CIColor(red: 1, green: 1, blue: 1, colorSpace: ImageLoader.linearSpace)!
            f.color1 = CIColor(red: edge, green: edge, blue: edge, colorSpace: ImageLoader.linearSpace)!
            if let m = f.outputImage { image = image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: m]).cropped(to: rect) }
        }
        if a.grain > 0, let noise = CIFilter.randomGenerator().outputImage {
            let k = max(long / 3600 * (0.6 + a.grainSize / 50), 0.35)
            let s = CGFloat(a.grain / 100 * 0.95)
            let gray = noise.transformed(by: CGAffineTransform(scaleX: k, y: k)).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: s), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: s),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: s), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - s / 2, y: 0.5 - s / 2, z: 0.5 - s / 2, w: 1)])
            image = gray.cropped(to: rect).applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image]).cropped(to: rect)
        }
        return image
    }

    /// Expects a developed photo, so the crop is already done.
    public func subjectsMarked(_ image: CIImage, _ r: RenderRequest, size: CGSize) -> CIImage {
        subject.marked(image, r.analysis, skipped: r.settings.skipped, size: size, transform: r.geometry(for: size).transform)
    }

    /// Shows a painted area in orange. `base` is the picture that `image` was developed from.
    public func areaMarked(_ image: CIImage, _ base: CIImage, _ r: RenderRequest, _ id: UUID, size: CGSize) -> CIImage {
        guard let area = r.settings.areas.first(where: { $0.id == id }) else { return image }
        let t = r.geometry(for: size).transform, plain = base.clampedToExtent().transformed(by: t).cropped(to: image.extent)
        return brush.mask(area, on: plain, r.analysis, size: size, transform: t).map { brush.marked(image, $0) } ?? image
    }

    /// The noise step alone, for callers that keep its result.
    public func denoised(_ image: CIImage, _ amount: Double, size: CGSize) -> CIImage { NoiseReducer.apply(image, amount: amount / 100, long: max(size.width, size.height)) }

    public func clipping(_ image: CIImage) -> CIImage { Self.applyCube(image, clipCube).cropped(to: image.extent) }

    public static func color(_ hex: String) -> CIColor {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF
        return CIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? .white
    }

    public func placement(_ size: CGSize, _ r: RenderRequest) -> (canvas: CGSize, origin: CGPoint) {
        switch r.settings.frame.kind {
        case .none: return (size, .zero)
        case .border, .polaroid:
            let side = (max(size.width, size.height) * r.settings.frame.width / 100).rounded()
            let bottom = r.settings.frame.kind == .polaroid ? (side * 3.2).rounded() : side
            return (CGSize(width: size.width + side * 2, height: size.height + side + bottom), CGPoint(x: side, y: bottom))
        case .shot:
            let long = max(size.width, size.height), side = (long * r.settings.frame.width / 100).rounded()
            let bottom = side + (long * 0.102).rounded()
            return (CGSize(width: size.width + side * 2, height: size.height + side + bottom), CGPoint(x: side, y: bottom))
        case .film:
            let m = FilmFrame.margins(r.settings.frame.film, size, r.settings.frame.width)
            return (CGSize(width: size.width + m.x * 2, height: size.height + m.y * 2), CGPoint(x: m.x, y: m.y))
        case .png:
            guard let t = r.template, r.frameImage != nil, let slot = t.slots.first else { return (size, .zero) }
            let k = size.width / (slot.width * t.pixelWidth)
            let canvas = CGSize(width: (t.pixelWidth * k).rounded(), height: (t.pixelHeight * k).rounded())
            return (canvas, CGPoint(x: canvas.width * slot.minX, y: canvas.height * (1 - slot.maxY)))
        }
    }

    private func film(_ f: FrameSettings, _ canvas: CGSize, _ photo: CGRect, _ fast: Bool) -> CIImage? {
        let long = max(canvas.width, canvas.height)
        let resolution = long <= 700 ? 800 : long <= 1600 ? 1400 : long <= 4300 ? 2600 : 5200
        func part(_ v: CGFloat) -> Int { Int((v / long * 2000).rounded()) }
        var key = FilmFrame.Key(style: f.film, width: part(canvas.width), height: part(canvas.height), resolution: resolution, seed: f.seed,
                                photo: [part(photo.minX), part(photo.minY), part(photo.width), part(photo.height)], wear: f.wear, stain: f.stain)
        lock.lock()
        var hit = films.first { $0.0 == key }?.1
        if hit == nil && fast {
            key.resolution = min(resolution, 900)
            hit = films.first { $0.0 == key }?.1
        }
        lock.unlock()
        if let hit { return hit }
        guard let image = FilmFrame.draw(key, canvas: canvas, photo: photo).map({ CIImage(cgImage: $0) }) else { return nil }
        lock.lock()
        films.append((key, image))
        if films.count > 6 { films.removeFirst() }
        lock.unlock()
        return image
    }

    private func caption(_ r: RenderRequest, _ size: CGSize, _ canvas: CGSize) -> CIImage? {
        let words = ShotCaption(r.settings.frame, r.info)
        guard !words.isEmpty else { return nil }
        let paper = Self.color(r.settings.frame.colorHex)
        let key = ShotCaption.Key(caption: words, unit: Int(max(size.width, size.height).rounded()), limit: Int(canvas.width * 0.9),
                                  light: 0.2126 * paper.red + 0.7152 * paper.green + 0.0722 * paper.blue > 0.5)
        lock.lock()
        let hit = captions.first { $0.0 == key }?.1
        lock.unlock()
        if let hit { return hit }
        guard let image = ShotCaption.draw(key).map({ CIImage(cgImage: $0) }) else { return nil }
        lock.lock()
        captions.append((key, image))
        if captions.count > 12 { captions.removeFirst() }
        lock.unlock()
        return image
    }

    public func framed(_ image: CIImage, _ r: RenderRequest, fast: Bool = false) -> CIImage {
        let p = placement(image.extent.size, r)
        let canvas = CGRect(origin: .zero, size: p.canvas)
        switch r.settings.frame.kind {
        case .none: return image
        case .border, .polaroid:
            return image.transformed(by: CGAffineTransform(translationX: p.origin.x, y: p.origin.y))
                .composited(over: CIImage(color: Self.color(r.settings.frame.colorHex)).cropped(to: canvas)).cropped(to: canvas)
        case .shot:
            let placed = image.transformed(by: CGAffineTransform(translationX: p.origin.x, y: p.origin.y))
                .composited(over: CIImage(color: Self.color(r.settings.frame.colorHex)).cropped(to: canvas)).cropped(to: canvas)
            guard let words = caption(r, image.extent.size, p.canvas) else { return placed }
            return words.transformed(by: CGAffineTransform(translationX: ((canvas.width - words.extent.width) / 2).rounded(), y: ((p.origin.y - words.extent.height) / 2).rounded()))
                .composited(over: placed).cropped(to: canvas)
        case .film:
            let photo = CGRect(origin: p.origin, size: image.extent.size)
            let placed = image.transformed(by: CGAffineTransform(translationX: p.origin.x, y: p.origin.y)).composited(over: CIImage(color: .black).cropped(to: canvas))
            guard let overlay = film(r.settings.frame, p.canvas, photo, fast) else { return placed }
            return overlay.transformed(by: CGAffineTransform(scaleX: canvas.width / overlay.extent.width, y: canvas.height / overlay.extent.height))
                .composited(over: placed).cropped(to: canvas)
        case .png:
            guard let overlay = r.frameImage, p.canvas != image.extent.size else { return image }
            let sized = overlay.transformed(by: CGAffineTransform(scaleX: canvas.width / overlay.extent.width, y: canvas.height / overlay.extent.height))
            return sized.composited(over: image.transformed(by: CGAffineTransform(translationX: p.origin.x, y: p.origin.y))).cropped(to: canvas)
        }
    }

    public func render(_ base: CIImage, _ r: RenderRequest, showClipping: Bool = false) -> CIImage {
        let d = develop(base, r)
        return framed(showClipping ? clipping(d) : d, r)
    }

    public func cgImage(_ image: CIImage, deep: Bool = false, colorSpace: CGColorSpace? = nil) -> CGImage? {
        context.createCGImage(image, from: image.extent.integral, format: deep ? .RGBA16 : .RGBA8, colorSpace: colorSpace ?? Self.screen)
    }

    public func histogram(_ image: CIImage) -> Histogram {
        let k = min(1, 320 / max(image.extent.width, image.extent.height))
        let small = k < 1 ? ImageLoader.scale(image, k) : image
        let w = Int(small.extent.width), h = Int(small.extent.height)
        var out = Histogram()
        guard w > 0, h > 0 else { return out }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { context.render(small, toBitmap: $0.baseAddress!, rowBytes: w * 4, bounds: small.extent, format: .RGBA8, colorSpace: sRGB) }
        var hi = 0, lo = 0
        for i in 0..<(w * h) {
            let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2]
            out.red[Int(r) / 2] += 1
            out.green[Int(g) / 2] += 1
            out.blue[Int(b) / 2] += 1
            if max(r, g, b) >= 254 { hi += 1 }
            if max(r, g, b) <= 1 { lo += 1 }
        }
        let peak = max((out.red[1..<127] + out.green[1..<127] + out.blue[1..<127]).max() ?? 1, 1)
        out.red = out.red.map { min($0 / peak, 1) }
        out.green = out.green.map { min($0 / peak, 1) }
        out.blue = out.blue.map { min($0 / peak, 1) }
        out.clippedHighlights = Double(hi) / Double(w * h)
        out.clippedShadows = Double(lo) / Double(w * h)
        return out
    }
}
