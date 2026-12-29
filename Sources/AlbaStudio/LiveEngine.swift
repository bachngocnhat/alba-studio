import AlbaCore
import AppKit
import CoreImage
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
    var born = CACurrentMediaTime()
}

struct LiveReport {
    var photo: UUID
    var failed = false
    /// False when there was no view to draw into, as in the grid. The histogram is still right.
    var drawn = true
    var histogram: Histogram?
    var imageRect = CGRect.zero
    var contentSize = CGSize.zero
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
    private var histogramTime = Date.distantPast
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
        if layer == nil { last[channel] = nil; pending[channel] = nil }
        lock.unlock()
    }

    func submit(_ frame: LiveFrame, to channel: LiveChannel, mirror: Bool = false) {
        lock.lock()
        pending[channel] = frame
        if channel == .main { mirrored = mirror }
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { [self] in drain() } }
    }

    func redraw(_ channel: LiveChannel) {
        lock.lock()
        let frame = pending[channel] ?? last[channel]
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
        guard let channel = LiveChannel.allCases.first(where: { pending[$0] != nil }) else {
            running = false
            lock.unlock()
            return false
        }
        let layer = layers[channel]
        lock.unlock()
        let ready = layer.flatMap(drawable)
        lock.lock()
        guard let frame = pending.removeValue(forKey: channel) else {
            lock.unlock()
            return true
        }
        var targets = [channel]
        if channel == .main && mirrored { targets.append(.output) }
        for t in targets { last[t] = frame }
        lock.unlock()
        draw(frame, channel, targets, ready)
        return true
    }

    private func drawable(_ layer: CAMetalLayer) -> CAMetalDrawable? {
        layer.drawableSize.width > 1 && layer.drawableSize.height > 1 ? layer.nextDrawable() : nil
    }

    private func draw(_ frame: LiveFrame, _ channel: LiveChannel, _ targets: [LiveChannel], _ ready: CAMetalDrawable?) {
        guard let base = try? base(frame) else {
            onReport?(channel, LiveReport(photo: frame.photo, failed: true))
            return
        }
        let developed = develop(base, frame.request, fast: frame.fast)
        for target in targets {
            lock.lock()
            let layer = layers[target], inset = insets[target] ?? 0
            lock.unlock()
            guard let drawable = target == channel ? ready : layer.flatMap(drawable) else {
                if target == .main && layer == nil && !frame.fast {
                    onReport?(target, LiveReport(photo: frame.photo, drawn: false, histogram: renderer.histogram(frame.original ? base : developed)))
                }
                continue
            }
            let size = CGSize(width: drawable.texture.width, height: drawable.texture.height)
            var report = LiveReport(photo: frame.photo)
            let image = compose(frame, base, developed, size, inset, target, &report)
            let whole = CGRect(origin: .zero, size: size)
            let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: nil)
            destination.colorSpace = sRGB
            destination.isFlipped = true
            destination.alphaMode = .premultiplied
            let task = try? context.startTask(toRender: image.composited(over: CIImage(color: .clear)).cropped(to: whole), from: whole, to: destination, at: .zero)
            _ = try? task?.waitUntilCompleted()
            #if DEBUG
            if capturing { captured[target] = read(drawable.texture) }
            if target == .main {
                drawable.addPresentedHandler { [weak self] d in
                    guard let self, d.presentedTime > 0 else { return }
                    lock.lock()
                    displayed += 1
                    times.append((frame.born, d.presentedTime))
                    lock.unlock()
                }
            }
            #endif
            drawable.present()
            if target == .main && (!frame.fast || Date().timeIntervalSince(histogramTime) > 0.12) {
                report.histogram = renderer.histogram(frame.original ? base : developed)
                histogramTime = Date()
            }
            onReport?(target, report)
        }
    }

    #if DEBUG
    var capturing = false
    private var displayed = 0
    private var times: [(born: Double, shown: Double)] = []
    func takeTimes() -> [(born: Double, shown: Double)] { lock.lock(); defer { times = []; lock.unlock() }; return times }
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

    private func single(_ frame: LiveFrame, _ base: CIImage, _ developed: CIImage, _ size: CGSize, _ inset: CGFloat, _ target: LiveChannel, _ report: inout LiveReport) -> CIImage {
        if frame.actualSize && target == .main { return zoomed(frame, base, developed, size, &report) }
        let image = finish(frame, base, developed, target)
        let k = max(min((size.width - inset * 2) / image.extent.width, (size.height - inset * 2) / image.extent.height), 0.01)
        let w = image.extent.width * k, h = image.extent.height * k
        let x = ((size.width - w) / 2).rounded(), y = ((size.height - h) / 2).rounded()
        report.imageRect = CGRect(x: x, y: y, width: w, height: h)
        report.contentSize = image.extent.size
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
        func start(_ content: CGFloat, _ view: CGFloat, _ c: CGFloat) -> CGFloat {
            (content <= view ? ((content - view) / 2 * z).rounded() : min(max(content * c - view / 2, 0), content - view) * z).rounded() / z
        }
        let view = CGRect(x: start(place.canvas.width, size.width / z, frame.center.x), y: start(place.canvas.height, size.height / z, frame.center.y), width: size.width / z, height: size.height / z)
        report.contentSize = CGSize(width: place.canvas.width * z, height: place.canvas.height * z)
        report.imageRect = CGRect(x: -view.minX * z, y: -view.minY * z, width: place.canvas.width * z, height: place.canvas.height * z)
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
            if image != nil { redraw(.main) }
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
        if bases.count > (baseSize > 3000 ? 4 : 8) { bases.removeFirst() }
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
    private(set) var contentSize = CGSize.zero
    private var center = CGPoint(x: 0.5, y: 0.5)
    private var dragStart: NSPoint?
    var showGrid = false { didSet { updateGrid() } }
    var panning = false { didSet { if !panning { center = CGPoint(x: 0.5, y: 0.5) } } }
    var compare = CompareMode.off { didSet { if compare != oldValue { updateDivider() } } }
    var split: CGFloat = 0.5 { didSet { if split != oldValue { updateDivider() } } }
    var picking = false { didSet { if picking != oldValue { window?.invalidateCursorRects(for: self) } } }
    var onPick: ((CGPoint) -> Void)?
    var onSplit: ((CGFloat, Bool) -> Void)?
    var onPan: ((CGPoint) -> Void)?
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
        guard picking, brush > 0 || paintRadius > 0, window.isKeyWindow, let content = window.contentView else { return }
        let p = window.mouseLocationOutsideOfEventStream
        if content.hitTest(content.superview?.convert(p, from: nil) ?? p) === self { brushCursor.set() }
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
        contentSize = r.contentSize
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
        divider.isHidden = compare != .split || imageRect.isEmpty
        window?.invalidateCursorRects(for: self)
        guard !divider.isHidden else { return }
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

    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        guard contentSize.width > 0, contentSize.height > 0 else { return }
        func move(_ c: CGFloat, _ d: CGFloat, _ content: CGFloat, _ view: CGFloat) -> CGFloat {
            guard content > view else { return 0.5 }
            let edge = view / 2 / content
            return min(max(c - d * scale / content, edge), 1 - edge)
        }
        let width = compare == .side ? CompareLayout.pane(metal.drawableSize).width : metal.drawableSize.width
        center = CGPoint(x: move(center.x, dx, contentSize.width, width), y: move(center.y, dy, contentSize.height, metal.drawableSize.height))
        onPan?(center)
    }

    var onZoom: ((CGFloat, CGPoint) -> Void)?
    var onSmartZoom: (() -> Void)?
    var insetPixels: CGFloat { inset * scale }
    var viewPixels: CGSize { compare == .side ? CompareLayout.pane(metal.drawableSize) : metal.drawableSize }
    func setCenter(_ c: CGPoint) { center = c }

    private func zoom(_ factor: CGFloat, _ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil), shift = metal.drawableSize.width - viewPixels.width
        let x = p.x * scale
        onZoom?(factor, CGPoint(x: shift > 0 && x >= shift ? x - shift : x, y: p.y * scale))
    }

    override func magnify(with event: NSEvent) { zoom(max(1 + event.magnification, 0.2), event) }

    override func smartMagnify(with event: NSEvent) { onSmartZoom?() }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let precise = event.hasPreciseScrollingDeltas
            let d = event.scrollingDeltaY * (!precise && event.isDirectionInvertedFromDevice ? -1 : 1)
            if d != 0 { zoom(exp(min(max(d * (precise ? 0.006 : 0.12), -0.5), 0.5)), event) }
            return
        }
        guard panning else { return super.scrollWheel(with: event) }
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        pan(event.scrollingDeltaX * k, -event.scrollingDeltaY * k)
    }

    override func mouseDown(with event: NSEvent) {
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
        if panning { return pan(event.deltaX, -event.deltaY) }
        guard let s = dragStart else { return }
        onDrag?(CGSize(width: event.locationInWindow.x - s.x, height: event.locationInWindow.y - s.y), false)
    }

    override func mouseUp(with event: NSEvent) {
        if painting {
            painting = false
            NSEvent.isMouseCoalescingEnabled = true
            return paint(event, .ended)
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
