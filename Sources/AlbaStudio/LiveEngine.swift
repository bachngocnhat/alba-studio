import AlbaCore
import CoreImage
import SwiftUI
import Metal
import QuartzCore

struct LiveFrame {
    var photo: UUID
    var url: URL
    var request: RenderRequest
    var baseSize: CGFloat
    var original = false
    var compare = CompareMode.off
    var split: CGFloat = 0.5
    var clipping = false
    var choosing = false
    var marked: UUID?
    var fast = false
    var actualSize = false
    var zoom: CGFloat = 1
    var center = CGPoint(x: 0.5, y: 0.5)
    /// Set while the photo is moving: its place in the view, in pixels.
    var moving: CGRect?
    /// The same look as the frame before, only the place in the view is different.
    var sameLook = false
    /// The colors changed since the last histogram.
    var recount = true
    var born = CACurrentMediaTime()
}

struct LiveReport {
    var photo: UUID
    var failed = false
    /// False when there was no view to draw into, as in the grid. The histogram is still right.
    var drawn = true
    var histogram: Histogram?
    var imageRect = CGRect.zero
    var sharp = true
}

enum LiveChannel: Int, CaseIterable { case main, output }

final class LiveEngine {
    let renderer: Renderer
    private let device: MTLDevice
    private let commands: MTLCommandQueue
    private let context: CIContext
    private let queue = DispatchQueue(label: "live.render", qos: .userInteractive)
    private let regionQueue = DispatchQueue(label: "live.region", qos: .userInitiated)
    private let lock = NSLock()
    private var layers: [LiveChannel: CAMetalLayer] = [:]
    private var insets: [LiveChannel: CGFloat] = [:]
    private var pending: [LiveChannel: LiveFrame] = [:]
    private var mirrored = false
    private var last: [LiveChannel: LiveFrame] = [:]
    private var running = false
    private var bases: [(key: String, image: CIImage)] = []
    private var region: (url: URL, rect: CGRect, image: CIImage)?
    private var regionBusy = false
    private var healed: [(base: CIImage, spots: [Spot], image: CIImage)] = []
    private var calm: [(base: CIImage, amount: Double, image: CIImage)] = []
    private let aheadQueue = DispatchQueue(label: "live.ahead", qos: .utility)
    private var ahead: [URL] = []
    private var full: (url: URL, image: CIImage)?
    /// Finished pictures that only need to be placed while the photo moves. A new look makes them outdated.
    private var stills: [(look: Int, base: CIImage, before: Bool, image: CIImage)] = []
    private var look = 0
    private var glide: Glide?
    private var glideTime = 0.0
    private var stepDue = false
    @MainActor private lazy var clock = ScreenClock { [weak self] in self?.nextStep() }
    var onGlideEnd: (() -> Void)?
    /// The last sharp picture on screen and where the photo was in it.
    private var sharpView: (look: Int, texture: MTLTexture, rect: CGRect)?
    private var histogramTime = Date.distantPast
    /// A new look was only shown moving so far, so its histogram is still to come.
    private var recountDue = false
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    var onReport: ((LiveChannel, LiveReport) -> Void)?

    init(renderer: Renderer) {
        self.renderer = renderer
        device = MTLCreateSystemDefaultDevice()!
        commands = device.makeCommandQueue()!
        context = CIContext(mtlCommandQueue: commands, options: [
            .workingColorSpace: ImageLoader.linearSpace, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
    }

    func configure(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.colorspace = sRGB
        layer.isOpaque = false
        layer.contentsGravity = .resizeAspect
        layer.allowsNextDrawableTimeout = true
        layer.maximumDrawableCount = 2
    }

    func attach(_ layer: CAMetalLayer?, to channel: LiveChannel, inset: CGFloat = 0) {
        lock.lock()
        layers[channel] = layer
        insets[channel] = inset
        if layer == nil {
            last[channel] = nil
            pending[channel] = nil
            if channel == .main { glide = nil }
        }
        lock.unlock()
    }

    func submit(_ frame: LiveFrame, to channel: LiveChannel, mirror: Bool = false) {
        var frame = frame
        lock.lock()
        if pending[channel]?.recount == true { frame.recount = true }
        pending[channel] = frame
        if channel == .main {
            mirrored = mirror
            if frame.moving == nil && !frame.sameLook { look += 1 }
        }
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { [self] in drain() } }
    }

    /// Moves the photo to another place in the view without calculating its colors again.
    @MainActor func glide(from: CGRect, to rect: CGRect, pace: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard layers[.main] != nil, last[.main] != nil || pending[.main] != nil else { return }
        if glide == nil {
            glide = Glide(from: from, to: rect, pace: pace)
            glideTime = CACurrentMediaTime() - 0.01
        } else {
            glide?.target = rect
            glide?.pace = pace
            return
        }
        // The clock is still on shortly after a movement, and its next beat takes the first step.
        if clock.running { return }
        clock.running = true
        // The first step is drawn at once, the others follow the screen.
        stepDue = true
        if !running {
            running = true
            queue.async { [self] in drain() }
        }
    }

    @MainActor func follow(_ view: PlatformView) { clock.follow(view) }

    func nextStep() {
        lock.lock()
        let start = glide != nil && !running
        stepDue = glide != nil
        if start { running = true }
        lock.unlock()
        if start { queue.async { [self] in drain() } }
    }

    @MainActor func stopGlide() {
        lock.lock()
        glide = nil
        lock.unlock()
        clock.running = false
    }

    var gliding: Bool { lock.lock(); defer { lock.unlock() }; return glide != nil }
    /// Where the photo is while it moves and until it is drawn at rest again.
    var place: CGRect? { lock.lock(); defer { lock.unlock() }; return glide?.now ?? (pending[.main] ?? last[.main])?.moving }

    /// Gets the picture for `glide` ready, so the first step is not late.
    func prepareToMove() {
        queue.async { [self] in
            lock.lock()
            let frame = pending[.main] == nil ? last[.main] : nil, look = look
            lock.unlock()
            guard let frame else { return }
            autoreleasepool {
                guard let base = try? base(frame) else { return }
                _ = still(frame, base, look, before: frame.original)
                if frame.compare != .off && !frame.original { _ = still(frame, base, look, before: true) }
            }
        }
    }

    func redraw(_ channel: LiveChannel) {
        lock.lock()
        var frame = pending[channel] ?? last[channel]
        if channel == .main { frame?.sameLook = true }
        let mirror = mirrored
        lock.unlock()
        if let frame { submit(frame, to: channel, mirror: mirror) }
    }

    private func drain() {
        var more = true
        while more { autoreleasepool { more = step() } }
    }

    private func step() -> Bool {
        lock.lock()
        guard let channel = LiveChannel.allCases.first(where: { pending[$0] != nil }) ?? (glide != nil && stepDue && last[.main] != nil ? .main : nil) else {
            running = false
            lock.unlock()
            return false
        }
        let layer = layers[channel]
        lock.unlock()
        let ready = layer.flatMap(drawable)
        lock.lock()
        var next = pending.removeValue(forKey: channel)
        var arrived = false
        if channel == .main, var g = glide {
            let time = CACurrentMediaTime()
            // After a hiccup the photo goes on from where it was seen, without a leap.
            g.step(min(time - glideTime, 0.025))
            glideTime = time
            stepDue = false
            arrived = g.done
            if next?.recount == true { recountDue = true }
            glide = arrived ? nil : g
            next = next ?? last[.main]
            next?.moving = g.now
            next?.born = time
        }
        guard let frame = next else {
            lock.unlock()
            return true
        }
        var targets = [channel]
        if channel == .main && mirrored && frame.moving == nil { targets.append(.output) }
        for t in targets { last[t] = frame }
        let look = look
        lock.unlock()
        draw(frame, channel, targets, ready, look)
        if arrived { onGlideEnd?() }
        return true
    }

    private func drawable(_ layer: CAMetalLayer) -> CAMetalDrawable? {
        layer.drawableSize.width > 1 && layer.drawableSize.height > 1 ? layer.nextDrawable() : nil
    }

    /// The app is in the background, where iPadOS allows no drawing.
    var paused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return resting }
        set { lock.lock(); resting = newValue; lock.unlock() }
    }
    private var resting = false

    /// Frees the photos that are only kept to come back to them faster.
    func trim() {
        lock.lock()
        if bases.count > 1 { bases.removeFirst(bases.count - 1) }
        ahead = []
        lock.unlock()
        queue.async { [self] in
            if healed.count > 1 { healed.removeFirst(healed.count - 1) }
            if calm.count > 1 { calm.removeFirst(calm.count - 1) }
        }
    }

    private func draw(_ frame: LiveFrame, _ channel: LiveChannel, _ targets: [LiveChannel], _ ready: CAMetalDrawable?, _ look: Int) {
        if paused { return }
        guard let base = try? base(frame) else {
            onReport?(channel, LiveReport(photo: frame.photo, failed: true))
            return
        }
        let moving = channel == .main ? frame.moving : nil
        if channel == .main && moving == nil { stills.removeAll { $0.look != look } }
        let developed = moving == nil ? develop(base, frame.request, fast: frame.fast) : base
        if channel == .main && frame.recount && moving == nil { recountDue = true }
        for target in targets {
            lock.lock()
            let layer = layers[target], inset = insets[target] ?? 0
            lock.unlock()
            guard let drawable = target == channel ? ready : layer.flatMap(drawable) else {
                if target == .main && layer == nil && !frame.fast && moving == nil {
                    onReport?(target, LiveReport(photo: frame.photo, drawn: false, histogram: renderer.histogram(frame.original ? base : developed)))
                }
                continue
            }
            let size = CGSize(width: drawable.texture.width, height: drawable.texture.height)
            var report = LiveReport(photo: frame.photo)
            // A photo at rest that needs no more detail than the base is the finished picture too. The next movement starts with it ready.
            let resting = target == .main && moving == nil ? restingPlace(frame, base, size) : nil
            var image = (moving ?? resting).map { glided(frame, base, $0, size, look, &report) } ?? compose(frame, base, developed, size, inset, target, &report)
            // Until the full detail is ready, what was already sharp stays sharp.
            if target == .main, moving != nil || (frame.actualSize && !report.sharp), let sharp = sharpPart(frame, report.imageRect, size, look) { image = sharp.composited(over: image) }
            let whole = CGRect(origin: .zero, size: size)
            let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: nil)
            destination.colorSpace = sRGB
            destination.isFlipped = true
            destination.alphaMode = .premultiplied
            let task = try? context.startTask(toRender: image.composited(over: CIImage(color: .clear)).cropped(to: whole), from: whole, to: destination, at: .zero)
            _ = try? task?.waitUntilCompleted()
            if target == .main && moving == nil && frame.actualSize && report.sharp && frame.compare == .off { keepSharp(drawable.texture, report.imageRect, look) }
            #if DEBUG
            if capturing { captured[target] = read(drawable.texture) }
            #if os(macOS)
            if target == .main {
                let width = report.imageRect.width
                drawable.addPresentedHandler { [weak self] d in
                    guard let self, d.presentedTime > 0 else { return }
                    lock.lock()
                    displayed += 1
                    times.append((frame.born, d.presentedTime))
                    widths.append((d.presentedTime, width))
                    lock.unlock()
                }
            }
            #endif
            #endif
            drawable.present()
            if target == .main && moving == nil && recountDue && (!frame.fast || Date().timeIntervalSince(histogramTime) > 0.12) {
                report.histogram = renderer.histogram(frame.original ? base : developed)
                histogramTime = Date()
                recountDue = frame.fast
            }
            onReport?(target, report)
        }
    }

    #if DEBUG
    var capturing = false
    private var displayed = 0
    private var times: [(born: Double, shown: Double)] = []
    func takeTimes() -> [(born: Double, shown: Double)] { lock.lock(); defer { times = []; lock.unlock() }; return times }
    /// Width of the photo in every frame that reached the screen.
    private var widths: [(shown: Double, width: CGFloat)] = []
    func takeWidths() -> [(shown: Double, width: CGFloat)] { lock.lock(); defer { widths = []; lock.unlock() }; return widths }
    var displayedCount: Int { lock.lock(); defer { lock.unlock() }; return displayed }
    private(set) var captured: [LiveChannel: CGImage] = [:]

    func sync() { queue.sync {} }

    private func read(_ t: MTLTexture) -> CGImage? {
        let row = (t.width * 4 + 255) / 256 * 256
        guard let buffer = device.makeBuffer(length: row * t.height, options: .storageModeShared),
              let c = commands.makeCommandBuffer(), let blit = c.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * t.height)
        blit.endEncoding()
        c.commit()
        c.waitUntilCompleted()
        let data = Data(bytes: buffer.contents(), count: row * t.height)
        return CGDataProvider(data: data as CFData).flatMap {
            CGImage(width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: sRGB,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }
    #endif

    func probe<T>(_ url: URL, baseSize: CGFloat, _ work: @escaping (CIImage, CIContext) -> T, done: @escaping @MainActor (T?) -> Void) {
        queue.async { [self] in
            let result = autoreleasepool { (try? base(url, baseSize)).map { work($0, context) } }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// Spots and noise do not depend on the other sliders, so their result is kept while those move.
    private func develop(_ base: CIImage, _ request: RenderRequest, size: CGSize? = nil, fast: Bool = false) -> CIImage {
        let spots = request.settings.spots
        guard !spots.isEmpty else { return quiet(base, request, size: size, fast: fast) }
        var clean = request
        clean.settings.spots = []
        if let hit = healed.first(where: { $0.base === base && $0.spots == spots }) { return quiet(hit.image, clean, size: size, fast: fast) }
        let near = healed.filter { $0.base === base && $0.spots.count < spots.count && Array(spots.prefix($0.spots.count)) == $0.spots }.max { $0.spots.count < $1.spots.count }
        var image = near?.image ?? base
        for start in stride(from: near?.spots.count ?? 0, to: spots.count, by: 4) {
            let part = Array(spots[start..<min(start + 4, spots.count)])
            guard let next = texture(renderer.healed(base, part, size: size, onto: image), base.extent.integral) else { return renderer.develop(base, request, size: size, fast: fast) }
            image = next
        }
        healed.append((base, spots, image))
        if healed.count > 3 { healed.removeFirst() }
        return quiet(image, clean, size: size, fast: fast)
    }

    private func quiet(_ base: CIImage, _ request: RenderRequest, size: CGSize?, fast: Bool) -> CIImage {
        let amount = request.settings.noise
        guard amount > 0 else { return renderer.develop(base, request, size: size, fast: fast) }
        var clean = request
        clean.settings.noise = 0
        if let hit = calm.first(where: { $0.base === base && $0.amount == amount }) { return renderer.develop(hit.image, clean, size: size, fast: fast) }
        guard let image = texture(renderer.denoised(base, amount, size: size ?? base.extent.size), base.extent.integral) else { return renderer.develop(base, request, size: size, fast: fast) }
        calm.append((base, amount, image))
        if calm.count > 2 { calm.removeFirst() }
        return renderer.develop(image, clean, size: size, fast: fast)
    }

    private func compose(_ frame: LiveFrame, _ base: CIImage, _ developed: CIImage, _ size: CGSize, _ inset: CGFloat, _ target: LiveChannel, _ report: inout LiveReport) -> CIImage {
        if target == .main && frame.original && frame.actualSize {
            var before = frame
            before.request = frame.request.untouched
            before.original = false
            before.clipping = false
            return single(before, base, develop(base, before.request, fast: frame.fast), size, inset, target, &report)
        }
        guard target == .main, frame.compare != .off, !frame.original else { return single(frame, base, developed, size, inset, target, &report) }
        var before = frame
        before.request = frame.request.untouched
        before.clipping = false
        var other = report
        if frame.compare == .split {
            let plain = develop(base, before.request, fast: frame.fast)
            let old = single(before, base, plain, size, inset, target, &other)
            let new = single(frame, base, developed, size, inset, target, &report)
            report.sharp = report.sharp && other.sharp
            let x = CompareLayout.line(report.imageRect, in: size, at: frame.split)
            return old.cropped(to: CGRect(x: 0, y: 0, width: x, height: size.height))
                .composited(over: new.cropped(to: CGRect(x: x, y: 0, width: size.width - x, height: size.height)))
        }
        let pane = CompareLayout.pane(size), shift = size.width - pane.width
        before.original = !frame.actualSize
        let plain = before.original ? base : develop(base, before.request, fast: frame.fast)
        let area = CGRect(origin: .zero, size: pane)
        let old = single(before, base, plain, pane, inset, target, &other).cropped(to: area)
        let new = single(frame, base, developed, pane, inset, target, &report).cropped(to: area)
        report.sharp = report.sharp && other.sharp
        report.imageRect = report.imageRect.offsetBy(dx: shift, dy: 0)
        return old.composited(over: new.transformed(by: CGAffineTransform(translationX: shift, y: 0)))
    }

    private func still(_ frame: LiveFrame, _ base: CIImage, _ look: Int, before: Bool) -> CIImage {
        if let hit = stills.first(where: { $0.look == look && $0.base === base && $0.before == before }) { return hit.image }
        stills.removeAll { $0.look != look || $0.base !== base }
        var f = frame
        f.fast = false
        f.original = false
        if before {
            f.request = frame.request.untouched
            f.clipping = false
        }
        let picture = finish(f, base, develop(base, f.request), .main)
        let image = texture(picture, picture.extent.integral) ?? picture
        stills.append((look, base, before, image))
        return image
    }

    private func restingPlace(_ frame: LiveFrame, _ base: CIImage, _ size: CGSize) -> CGRect? {
        guard frame.actualSize, !frame.fast, !frame.original, frame.compare == .off, let full = fullImage(frame.url)?.extent.size,
              base.extent.width >= full.width * min(frame.zoom, 1) * 0.98 else { return nil }
        let g = frame.request.geometry(for: full)
        let canvas = renderer.placement(CGSize(width: g.size.width.rounded(.down), height: g.size.height.rounded(.down)), frame.request).canvas
        return ZoomLayout.rect(canvas, size, frame.zoom, frame.center)
    }

    private func glided(_ frame: LiveFrame, _ base: CIImage, _ rect: CGRect, _ size: CGSize, _ look: Int, _ report: inout LiveReport) -> CIImage {
        func placed(_ before: Bool) -> CIImage {
            let image = still(frame, base, look, before: before), k = CGSize(width: rect.width / image.extent.width, height: rect.height / image.extent.height)
            return image.transformed(by: CGAffineTransform(scaleX: k.width, y: k.height).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)), highQualityDownsample: k.width < 1)
        }
        report.imageRect = rect
        let new = placed(frame.original)
        guard frame.compare != .off, !frame.original else { return new }
        let old = placed(true)
        if frame.compare == .split {
            let x = CompareLayout.line(rect, in: size, at: frame.split)
            return old.cropped(to: CGRect(x: 0, y: 0, width: x, height: size.height))
                .composited(over: new.cropped(to: CGRect(x: x, y: 0, width: size.width - x, height: size.height)))
        }
        let pane = CompareLayout.pane(size), shift = size.width - pane.width, area = CGRect(origin: .zero, size: pane)
        report.imageRect = rect.offsetBy(dx: shift, dy: 0)
        return old.cropped(to: area).composited(over: new.cropped(to: area).transformed(by: CGAffineTransform(translationX: shift, y: 0)))
    }

    private func keepSharp(_ texture: MTLTexture, _ rect: CGRect, _ look: Int) {
        var copy = sharpView?.texture
        if copy?.width != texture.width || copy?.height != texture.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: texture.pixelFormat, width: texture.width, height: texture.height, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .private
            copy = device.makeTexture(descriptor: d)
        }
        guard let copy, let c = commands.makeCommandBuffer(), let blit = c.makeBlitCommandEncoder() else { return }
        blit.copy(from: texture, to: copy)
        blit.endEncoding()
        c.commit()
        sharpView = (look, copy, rect)
    }

    private func sharpPart(_ frame: LiveFrame, _ rect: CGRect, _ size: CGSize, _ look: Int) -> CIImage? {
        guard frame.compare == .off, let kept = sharpView, kept.look == look, kept.texture.width == Int(size.width), kept.texture.height == Int(size.height),
              let image = CIImage(mtlTexture: kept.texture, options: [.colorSpace: sRGB]) else { return nil }
        let k = rect.width / kept.rect.width, whole = CGRect(origin: .zero, size: size)
        // The texture is stored from the top down.
        return image.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)).cropped(to: kept.rect.intersection(whole))
            .transformed(by: CGAffineTransform(translationX: -kept.rect.minX, y: -kept.rect.minY).concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)), highQualityDownsample: k < 1)
    }

    private func single(_ frame: LiveFrame, _ base: CIImage, _ developed: CIImage, _ size: CGSize, _ inset: CGFloat, _ target: LiveChannel, _ report: inout LiveReport) -> CIImage {
        if frame.actualSize && target == .main { return zoomed(frame, base, developed, size, &report) }
        let image = finish(frame, base, developed, target)
        let k = max(min((size.width - inset * 2) / image.extent.width, (size.height - inset * 2) / image.extent.height), 0.01)
        let w = image.extent.width * k, h = image.extent.height * k
        let x = ((size.width - w) / 2).rounded(), y = ((size.height - h) / 2).rounded()
        report.imageRect = CGRect(x: x, y: y, width: w, height: h)
        let t = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: x, y: y))
        return image.transformed(by: t, highQualityDownsample: true)
    }

    private func finish(_ frame: LiveFrame, _ base: CIImage, _ developed: CIImage, _ target: LiveChannel, size: CGSize? = nil) -> CIImage {
        if target == .main && frame.original { return base }
        var marked = target == .main && frame.clipping ? renderer.clipping(developed) : developed
        if target == .main && frame.choosing { marked = renderer.subjectsMarked(marked, frame.request, size: size ?? base.extent.size) }
        if target == .main, let area = frame.marked { marked = renderer.areaMarked(marked, base, frame.request, area, size: size ?? base.extent.size) }
        return renderer.framed(marked, frame.request, fast: frame.fast)
    }

    private func zoomed(_ frame: LiveFrame, _ base: CIImage, _ developed: CIImage, _ size: CGSize, _ report: inout LiveReport) -> CIImage {
        guard let source = fullImage(frame.url) else { return finish(frame, base, developed, .main) }
        let fullSize = source.extent.size, z = frame.zoom
        let g = frame.request.geometry(for: fullSize)
        let picture = frame.original ? fullSize : CGSize(width: g.size.width.rounded(.down), height: g.size.height.rounded(.down))
        let place = frame.original ? (canvas: fullSize, origin: CGPoint.zero) : renderer.placement(picture, frame.request)
        report.imageRect = ZoomLayout.rect(place.canvas, size, z, frame.center)
        let view = CGRect(x: -report.imageRect.minX / z, y: -report.imageRect.minY / z, width: size.width / z, height: size.height / z)
        let seen = view.offsetBy(dx: -place.origin.x, dy: -place.origin.y).intersection(CGRect(origin: .zero, size: picture))
        let bounds = CGRect(origin: .zero, size: fullSize)
        let moved = CGAffineTransform(translationX: -view.minX, y: -view.minY).concatenating(CGAffineTransform(scaleX: z, y: z))
        let enough = base.extent.width >= fullSize.width * min(z, 1) * 0.98
        if !seen.isNull && !enough {
            let margin = max(fullSize.width, fullSize.height) * max(0.012, frame.request.settings.spots.map(\.reach).max() ?? 0)
            let need = (frame.original ? seen : seen.applying(g.transform.inverted())).insetBy(dx: -margin, dy: -margin).intersection(bounds)
            lock.lock()
            let ready = region.flatMap { $0.url == frame.url && $0.rect.contains(need) ? $0.image : nil }
            lock.unlock()
            if let ready {
                let sharp = frame.original ? ready : develop(ready, frame.request, size: fullSize, fast: frame.fast)
                return finish(frame, ready, sharp, .main, size: fullSize).transformed(by: moved, highQualityDownsample: z < 1)
            }
            loadRegion(source, frame.url, need.insetBy(dx: -size.width * 0.35, dy: -size.height * 0.35).intersection(bounds).integral)
        }
        report.sharp = enough || seen.isNull
        let soft = finish(frame, base, developed, .main)
        return soft.transformed(by: CGAffineTransform(scaleX: place.canvas.width / soft.extent.width, y: place.canvas.height / soft.extent.height).concatenating(moved), highQualityDownsample: z < 1)
    }

    private func loadRegion(_ source: CIImage, _ url: URL, _ rect: CGRect) {
        lock.lock()
        let busy = regionBusy
        regionBusy = true
        lock.unlock()
        if busy { return }
        regionQueue.async { [self] in
            let image = autoreleasepool { texture(source, rect) }
            lock.lock()
            if let image { region = (url, rect, image) }
            regionBusy = false
            lock.unlock()
            if image != nil && !gliding { redraw(.main) }
        }
    }

    private func fullImage(_ url: URL) -> CIImage? {
        if let full, full.url == url { return full.image }
        guard let image = try? ImageLoader.load(url) else { return nil }
        full = (url, image)
        return image
    }

    private func texture(_ image: CIImage, _ rect: CGRect) -> CIImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Int(rect.width), height: Int(rect.height), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        d.storageMode = .private
        guard rect.width >= 1, rect.height >= 1, let t = device.makeTexture(descriptor: d) else { return nil }
        let destination = CIRenderDestination(mtlTexture: t, commandBuffer: nil)
        destination.colorSpace = ImageLoader.linearSpace
        guard let task = try? context.startTask(toRender: image.clampedToExtent(), from: rect, to: destination, at: .zero), (try? task.waitUntilCompleted()) != nil else { return nil }
        return CIImage(mtlTexture: t, options: [.colorSpace: ImageLoader.linearSpace])?
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    private func base(_ frame: LiveFrame) throws -> CIImage { try base(frame.url, frame.baseSize) }

    private func base(_ url: URL, _ baseSize: CGFloat) throws -> CIImage {
        let key = "\(url.path)|\(baseSize)"
        if let hit = kept(key) { return hit }
        let loaded = try ImageLoader.load(url, maxPixel: baseSize)
        guard let image = texture(loaded, loaded.extent.integral) else { throw ImageLoader.LoadError.unreadable }
        return keep(image, key, baseSize)
    }

    /// How many opened photos stay in memory. An iPad with little memory keeps fewer.
    private static let keeps = Device.isPad ? (ProcessInfo.processInfo.physicalMemory > 7_000_000_000 ? 6 : 3) : 8

    private func kept(_ key: String) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let i = bases.firstIndex(where: { $0.key == key }) else { return nil }
        let hit = bases.remove(at: i)
        bases.append(hit)
        return hit.image
    }

    private func keep(_ image: CIImage, _ key: String, _ baseSize: CGFloat) -> CIImage {
        lock.lock()
        defer { lock.unlock() }
        // Two loads of one photo must end with one image, because later steps are cached by identity.
        if let i = bases.firstIndex(where: { $0.key == key }) { return bases[i].image }
        bases.append((key, image))
        if bases.count > (baseSize > 3000 ? Self.keeps / 2 : Self.keeps) { bases.removeFirst() }
        return image
    }

    /// Opens the photos the user is likely to look at next. A newer call replaces what is still waiting.
    func prepare(_ urls: [URL], baseSize: CGFloat) {
        lock.lock()
        ahead = urls
        lock.unlock()
        aheadQueue.async { [self] in
            while true {
                lock.lock()
                let next = ahead.isEmpty ? nil : ahead.removeFirst()
                let known = next.map { u in bases.contains { $0.key == "\(u.path)|\(baseSize)" } } ?? false
                lock.unlock()
                guard let next else { return }
                if !known { autoreleasepool { _ = try? base(next, baseSize) } }
            }
        }
    }
}

#if os(macOS)
final class PhotoCanvas: NSView {
    private let engine: LiveEngine
    private let channel: LiveChannel
    private let inset: CGFloat
    private let grid = CAShapeLayer()
    private let divider = CAShapeLayer()
    private var movingSplit = false
    struct Mark: Equatable {
        var center: CGPoint
        var radius: CGFloat
    }
    private let circles = CAShapeLayer()
    var marks: [Mark] = [] { didSet { if marks != oldValue { updateCircles() } } }
    enum Paint { case began, moved, ended }
    /// Radius in points of the painting brush. Zero when nothing is being painted.
    var paintRadius: CGFloat = 0 { didSet { if paintRadius != oldValue { showBrush() } } }
    var erasing = false { didSet { if erasing != oldValue { showBrush() } } }
    var onPaint: ((CGPoint, Paint, Bool) -> Void)?
    private var painting = false
    var brush: CGFloat = 0 { didSet { if brush != oldValue { showBrush() } } }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private(set) var imageRect = CGRect.zero { didSet { if brush > 0, imageRect.width != oldValue.width { showBrush() } } }
    private var dragStart: NSPoint?
    var showGrid = false { didSet { updateGrid() } }
    var panning = false { didSet { if panning != oldValue { updateGrid() } } }
    /// Space is held: dragging moves the photo, whatever tool is on.
    var hand = false { didSet { if hand != oldValue { showHand() } } }
    private var dragging = false
    var compare = CompareMode.off { didSet { if compare != oldValue { updateDivider() } } }
    var split: CGFloat = 0.5 { didSet { if split != oldValue { updateDivider() } } }
    var picking = false { didSet { if picking != oldValue { window?.invalidateCursorRects(for: self) } } }
    var onPick: ((CGPoint) -> Void)?
    var onSplit: ((CGFloat, Bool) -> Void)?
    /// How far to move, in pixels, and whether it came in steps from a wheel.
    var onPan: ((CGSize, Bool) -> Void)?
    var onDrag: ((CGSize, Bool) -> Void)?

    init(engine: LiveEngine, channel: LiveChannel, inset: CGFloat) {
        self.engine = engine
        self.channel = channel
        self.inset = inset
        super.init(frame: .zero)
        wantsLayer = true
        grid.fillColor = nil
        grid.strokeColor = NSColor.white.withAlphaComponent(0.55).cgColor
        grid.lineWidth = 0.7
        grid.shadowOpacity = 0.6
        grid.shadowRadius = 0.5
        grid.shadowOffset = .zero
        layer?.addSublayer(grid)
        divider.fillColor = NSColor.white.cgColor
        divider.strokeColor = NSColor.white.cgColor
        divider.lineWidth = 1.5
        divider.shadowOpacity = 0.5
        divider.shadowRadius = 2
        divider.shadowOffset = .zero
        divider.isHidden = true
        layer?.addSublayer(divider)
        circles.fillColor = nil
        circles.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
        circles.lineWidth = 1
        circles.shadowOpacity = 0.7
        circles.shadowRadius = 0.8
        circles.shadowOffset = .zero
        layer?.addSublayer(circles)
    }

    private func updateCircles() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let p = CGMutablePath()
        for m in marks {
            let r = max(m.radius * imageRect.width / scale, 3)
            p.addEllipse(in: CGRect(x: (imageRect.minX + m.center.x * imageRect.width) / scale - r, y: (imageRect.minY + m.center.y * imageRect.height) / scale - r, width: r * 2, height: r * 2))
        }
        circles.contentsScale = scale
        circles.path = p
    }

    private func showBrush() {
        guard let window else { return }
        window.invalidateCursorRects(for: self)
        guard picking, !hand, !dragging, brush > 0 || paintRadius > 0, window.isKeyWindow, let content = window.contentView else { return }
        let p = window.mouseLocationOutsideOfEventStream
        if content.hitTest(content.superview?.convert(p, from: nil) ?? p) === self { brushCursor.set() }
    }

    private var underPointer: Bool {
        guard let window, let content = window.contentView else { return false }
        let p = window.mouseLocationOutsideOfEventStream
        return content.hitTest(content.superview?.convert(p, from: nil) ?? p) === self
    }

    /// Space belongs to the photo only while the pointer is over it, so it still presses buttons elsewhere.
    func takesSpace() -> Bool { hand || painting || underPointer }

    private func showHand() {
        window?.invalidateCursorRects(for: self)
        guard !dragging else { return }
        if hand { NSCursor.openHand.set() } else if underPointer {
            NSCursor.arrow.set()
            showBrush()
        }
    }

    private var brushCursor: NSCursor {
        let paints = paintRadius > 0, erases = paints && (erasing || NSEvent.modifierFlags.contains(.option))
        let r = min(max(paints ? paintRadius : brush * imageRect.width / scale, 3), 256), side = ceil(r * 2 + 4)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            if paints {
                // A plus or minus tells painting from erasing.
                path.move(to: NSPoint(x: rect.midX - 3, y: rect.midY))
                path.line(to: NSPoint(x: rect.midX + 3, y: rect.midY))
                if !erases {
                    path.move(to: NSPoint(x: rect.midX, y: rect.midY - 3))
                    path.line(to: NSPoint(x: rect.midX, y: rect.midY + 3))
                }
            }
            NSColor.black.withAlphaComponent(0.6).setStroke()
            path.lineWidth = 2.5
            path.stroke()
            NSColor.white.setStroke()
            path.lineWidth = 1.2
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        engine.configure(l)
        return l
    }

    var pixelSize: CGFloat { max(metal.drawableSize.width, metal.drawableSize.height) }
    private var scale: CGFloat { window?.backingScaleFactor ?? 1 }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        engine.attach(window == nil ? nil : metal, to: channel, inset: inset * scale)
        if window != nil && channel == .main { engine.follow(self) }
        resize()
        if window != nil { onAttach?() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if window != nil { engine.attach(metal, to: channel, inset: inset * scale) }
        resize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resize()
    }

    private func resize() {
        guard window != nil else { return }
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size.width > 1, size.height > 1, size != metal.drawableSize || metal.contentsScale != scale else { return }
        metal.contentsScale = scale
        metal.drawableSize = size
        onResize?()
        engine.redraw(channel)
    }

    var onResize: (() -> Void)?
    var onAttach: (() -> Void)?

    func apply(_ r: LiveReport) {
        guard r.imageRect != imageRect else { return }
        imageRect = r.imageRect
        updateGrid()
        updateDivider()
        updateCircles()
    }

    private var dividerX: CGFloat { CompareLayout.line(imageRect, in: metal.drawableSize, at: split) / scale }

    private func nearDivider(_ event: NSEvent) -> Bool {
        compare == .split && abs(convert(event.locationInWindow, from: nil).x - dividerX) < 14
    }

    private func updateDivider() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let hidden = compare != .split || imageRect.isEmpty
        // Asked for on every step of a movement, so nothing is done while there is no divider.
        if hidden && divider.isHidden { return }
        divider.isHidden = hidden
        window?.invalidateCursorRects(for: self)
        guard !hidden else { return }
        let v = CompareLayout.visible(imageRect, in: metal.drawableSize)
        guard !v.isNull else { return }
        let x = dividerX, y = v.midY / scale
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x, y: v.minY / scale))
        p.addLine(to: CGPoint(x: x, y: v.maxY / scale))
        p.addEllipse(in: CGRect(x: x - 7, y: y - 7, width: 14, height: 14))
        divider.contentsScale = scale
        divider.path = p
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if hand || dragging { return addCursorRect(bounds, cursor: dragging ? .closedHand : .openHand) }
        if picking { return addCursorRect(bounds, cursor: brush > 0 || paintRadius > 0 ? brushCursor : .crosshair) }
        if compare == .split { addCursorRect(NSRect(x: dividerX - 14, y: 0, width: 28, height: bounds.height), cursor: .resizeLeftRight) }
    }

    private func moveSplit(_ event: NSEvent, ended: Bool) {
        let v = CompareLayout.visible(imageRect, in: metal.drawableSize)
        guard !v.isNull, v.width > 1 else { return }
        onSplit?(min(max((convert(event.locationInWindow, from: nil).x * scale - v.minX) / v.width, 0), 1), ended)
    }

    private func updateGrid() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        grid.isHidden = !showGrid || panning
        guard !grid.isHidden else { return }
        let r = CGRect(x: imageRect.minX / scale, y: imageRect.minY / scale, width: imageRect.width / scale, height: imageRect.height / scale)
        let p = CGMutablePath()
        for i in 1..<3 {
            let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        grid.contentsScale = scale
        grid.path = p
    }

    /// Where the photo is right now, in pixels of its own pane.
    var place: CGRect { engine.place ?? imageRect.offsetBy(dx: viewPixels.width - metal.drawableSize.width, dy: 0) }

    /// How much to zoom, where, and whether the movement is already smooth by itself.
    var onZoom: ((CGFloat, CGPoint, Bool) -> Void)?
    var onSmartZoom: (() -> Void)?
    var insetPixels: CGFloat { inset * scale }
    var viewPixels: CGSize { compare == .side ? CompareLayout.pane(metal.drawableSize) : metal.drawableSize }

    private func zoom(_ factor: CGFloat, _ event: NSEvent, smooth: Bool) {
        let p = convert(event.locationInWindow, from: nil), shift = metal.drawableSize.width - viewPixels.width
        let x = p.x * scale
        onZoom?(factor, CGPoint(x: shift > 0 && x >= shift ? x - shift : x, y: p.y * scale), smooth)
    }

    override func magnify(with event: NSEvent) { zoom(max(1 + event.magnification, 0.2), event, smooth: true) }

    override func smartMagnify(with event: NSEvent) { onSmartZoom?() }

    private var scrollZooms = false

    override func scrollWheel(with event: NSEvent) {
        // What rolls on after the fingers left keeps doing what it started as.
        if event.momentumPhase.isEmpty { scrollZooms = event.modifierFlags.contains(.command) }
        if scrollZooms {
            let precise = event.hasPreciseScrollingDeltas
            var d = event.scrollingDeltaY * (!precise && event.isDirectionInvertedFromDevice ? -1 : 1)
            // A slow wheel reports a tenth of a step. Every notch must be seen.
            if !precise && d != 0 { d = d < 0 ? min(d, -1) : max(d, 1) }
            if d != 0 { zoom(exp(min(max(d * (precise ? 0.006 : 0.12), -0.5), 0.5)), event, smooth: precise) }
            return
        }
        // While framing, the photo stays where the crop is judged.
        guard panning || !showGrid else { return super.scrollWheel(with: event) }
        let precise = event.hasPreciseScrollingDeltas
        func amount(_ d: CGFloat) -> CGFloat { (precise || d == 0 ? d : (d < 0 ? min(d, -1) : max(d, 1)) * 24) * scale }
        let move = CGSize(width: amount(event.scrollingDeltaX), height: -amount(event.scrollingDeltaY))
        if move != .zero { onPan?(move, !precise) }
    }

    override func mouseDown(with event: NSEvent) {
        if hand {
            dragging = true
            NSCursor.closedHand.set()
            return
        }
        if picking && paintRadius > 0 {
            painting = true
            // Every position counts for a smooth stroke, not one per frame.
            NSEvent.isMouseCoalescingEnabled = false
            return paint(event, .began)
        }
        if picking {
            if brush > 0 { dragStart = event.locationInWindow } else { pick(event) }
            return
        }
        movingSplit = nearDivider(event)
        if movingSplit {
            if event.clickCount == 2 { onSplit?(0.5, true) }
            return
        }
        dragStart = event.locationInWindow
    }

    private func fraction(_ event: NSEvent) -> CGPoint? {
        guard imageRect.width > 1, imageRect.height > 1 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: (p.x * scale - imageRect.minX) / imageRect.width, y: (p.y * scale - imageRect.minY) / imageRect.height)
    }

    private func pick(_ event: NSEvent) { fraction(event).map { onPick?($0) } }

    private func paint(_ event: NSEvent, _ phase: Paint) { fraction(event).map { onPaint?($0, phase, event.modifierFlags.contains(.option)) } }

    /// The ⌥ key switches between painting and erasing, and the cursor shows which.
    func modifiersChanged() { if paintRadius > 0 { showBrush() } }

    override func mouseDragged(with event: NSEvent) {
        if painting { return paint(event, .moved) }
        if movingSplit { return moveSplit(event, ended: false) }
        if dragging || (panning && !picking) {
            onPan?(CGSize(width: event.deltaX * scale, height: -event.deltaY * scale), false)
            return
        }
        guard let s = dragStart else { return }
        onDrag?(CGSize(width: event.locationInWindow.x - s.x, height: event.locationInWindow.y - s.y), false)
    }

    override func mouseUp(with event: NSEvent) {
        if painting {
            painting = false
            NSEvent.isMouseCoalescingEnabled = true
            return paint(event, .ended)
        }
        if dragging {
            dragging = false
            return showHand()
        }
        if movingSplit {
            movingSplit = false
            if event.clickCount < 2 { onSplit?(split, true) }
            return
        }
        if picking && brush > 0 {
            if let s = dragStart, hypot(event.locationInWindow.x - s.x, event.locationInWindow.y - s.y) < 4 { pick(event) }
            dragStart = nil
            return
        }
        dragStart = nil
        if !panning { onDrag?(.zero, true) }
    }

    var shownWidth: CGFloat { imageRect.width / scale }
}
#endif
