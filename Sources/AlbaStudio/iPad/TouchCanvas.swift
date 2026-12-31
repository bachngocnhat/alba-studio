#if os(iOS)
import AlbaCore
import QuartzCore
import UIKit

/// The photo under the fingers. It answers to the same calls as the Mac's canvas: places are in pixels, with y going up.
final class PhotoCanvas: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    struct Mark: Equatable {
        var center: CGPoint
        var radius: CGFloat
    }
    enum Paint { case began, moved, ended }
    /// What one finger does from the moment it moves until it leaves.
    private enum Stroke { case waiting, painting, split, pan, crop, swipe, done }

    private let engine: LiveEngine
    private let channel: LiveChannel
    private let inset: CGFloat
    private let grid = CAShapeLayer(), divider = CAShapeLayer(), circles = CAShapeLayer(), ring = CAShapeLayer()

    var marks: [Mark] = [] { didSet { if marks != oldValue { updateCircles() } } }
    /// Radius in points of the painting brush. Zero when nothing is being painted.
    var paintRadius: CGFloat = 0 { didSet { if paintRadius != oldValue { updateRing() } } }
    var erasing = false { didSet { if erasing != oldValue { updateRing() } } }
    var brush: CGFloat = 0 { didSet { if brush != oldValue { updateRing() } } }
    var showGrid = false { didSet { updateGrid() } }
    var panning = false { didSet { if panning != oldValue { updateGrid() } } }
    /// Space is held on a keyboard: dragging moves the photo, whatever tool is on.
    var hand = false
    var compare = CompareMode.off { didSet { if compare != oldValue { updateDivider() } } }
    var split: CGFloat = 0.5 { didSet { if split != oldValue { updateDivider() } } }
    var picking = false { didSet { if picking != oldValue { updateRing() } } }

    var onPaint: ((CGPoint, Paint, Bool) -> Void)?
    var onPick: ((CGPoint) -> Void)?
    var onSplit: ((CGFloat, Bool) -> Void)?
    var onPan: ((CGSize, Bool) -> Void)?
    var onDrag: ((CGSize, Bool) -> Void)?
    var onZoom: ((CGFloat, CGPoint, Bool) -> Void)?
    var onDoubleTap: ((CGPoint) -> Void)?
    var onSwipe: ((Int) -> Void)?
    var onEraser: (() -> Void)?
    var onResize: (() -> Void)?
    var onAttach: (() -> Void)?

    private(set) var imageRect = CGRect.zero { didSet { if brush > 0, imageRect.width != oldValue.width { updateRing() } } }

    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private var scale: CGFloat { window?.screen.scale ?? max(traitCollection.displayScale, 1) }

    init(engine: LiveEngine, channel: LiveChannel, inset: CGFloat) {
        self.engine = engine
        self.channel = channel
        self.inset = inset
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        engine.configure(metal)
        for (l, alpha, width) in [(grid, 0.55, 0.7), (divider, 1, 1.5), (circles, 0.85, 1.2), (ring, 0.95, 1.5)] {
            l.fillColor = l === divider ? UIColor.white.cgColor : nil
            l.strokeColor = UIColor.white.withAlphaComponent(alpha).cgColor
            l.lineWidth = width
            l.shadowOpacity = 0.7
            l.shadowRadius = 1
            l.shadowOffset = .zero
            layer.addSublayer(l)
        }
        divider.isHidden = true
        ring.isHidden = true
        guard channel == .main else {
            isUserInteractionEnabled = false
            return
        }
        isMultipleTouchEnabled = true
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        let two = UIPanGestureRecognizer(target: self, action: #selector(moved))
        two.minimumNumberOfTouches = 2
        two.maximumNumberOfTouches = 2
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered))
        for g in [pinch, two, scroll, hover] as [UIGestureRecognizer] {
            g.delegate = self
            addGestureRecognizer(g)
        }
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityIdentifier = "canvas"
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Size

    var pixelSize: CGFloat { max(metal.drawableSize.width, metal.drawableSize.height) }
    var insetPixels: CGFloat { inset * scale }
    var viewPixels: CGSize { compare == .side ? CompareLayout.pane(metal.drawableSize) : metal.drawableSize }
    var shownWidth: CGFloat { imageRect.width / scale }
    /// Where the photo is right now, in pixels of its own pane.
    var place: CGRect { engine.place ?? imageRect.offsetBy(dx: viewPixels.width - metal.drawableSize.width, dy: 0) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        glide.stop()
        engine.attach(window == nil ? nil : metal, to: channel, inset: inset * scale)
        if window != nil && channel == .main { engine.follow(self) }
        resize()
        if window != nil { onAttach?() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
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

    func apply(_ r: LiveReport) {
        guard r.imageRect != imageRect else { return }
        imageRect = r.imageRect
        updateGrid()
        updateDivider()
        updateCircles()
    }

    // MARK: Lines over the photo

    /// From pixels going up to points going down.
    private func shown(_ r: CGRect) -> CGRect { CGRect(x: r.minX / scale, y: bounds.height - r.maxY / scale, width: r.width / scale, height: r.height / scale) }
    private func pixels(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale, y: (bounds.height - p.y) * scale) }

    private func quietly(_ work: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        work()
        CATransaction.commit()
    }

    private func updateGrid() {
        quietly {
            grid.isHidden = !showGrid || panning
            guard !grid.isHidden else { return }
            let r = shown(imageRect), p = CGMutablePath()
            for i in 1..<3 {
                let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
            }
            grid.contentsScale = scale
            grid.path = p
        }
    }

    private var dividerX: CGFloat { CompareLayout.line(imageRect, in: metal.drawableSize, at: split) / scale }

    private func updateDivider() {
        let hidden = compare != .split || imageRect.isEmpty
        if hidden && divider.isHidden { return }
        quietly {
            divider.isHidden = hidden
            let v = CompareLayout.visible(imageRect, in: metal.drawableSize)
            guard !hidden, !v.isNull else { return }
            let s = shown(v), x = dividerX, p = CGMutablePath()
            p.move(to: CGPoint(x: x, y: s.minY))
            p.addLine(to: CGPoint(x: x, y: s.maxY))
            p.addEllipse(in: CGRect(x: x - 11, y: s.midY - 11, width: 22, height: 22))
            divider.contentsScale = scale
            divider.path = p
        }
    }

    private func updateCircles() {
        quietly {
            let all = shown(imageRect), p = CGMutablePath()
            for m in marks {
                let r = max(m.radius * all.width, 4)
                p.addEllipse(in: CGRect(x: all.minX + m.center.x * all.width - r, y: all.maxY - m.center.y * all.height - r, width: r * 2, height: r * 2))
            }
            circles.contentsScale = scale
            circles.path = p
        }
    }

    /// The size of the brush, shown under the finger, the pencil tip or the pointer.
    private var ringAt: CGPoint? { didSet { updateRing() } }

    private func updateRing() {
        quietly {
            guard let at = ringAt, picking, paintRadius > 0 || brush > 0 else { return ring.isHidden = true }
            let r = max(paintRadius > 0 ? paintRadius : brush * shownWidth, 4), p = CGMutablePath()
            p.addEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
            if paintRadius > 0 {
                p.move(to: CGPoint(x: at.x - 4, y: at.y)); p.addLine(to: CGPoint(x: at.x + 4, y: at.y))
                if !erasing { p.move(to: CGPoint(x: at.x, y: at.y - 4)); p.addLine(to: CGPoint(x: at.x, y: at.y + 4)) }
            }
            ring.isHidden = false
            ring.contentsScale = scale
            ring.path = p
        }
    }

    // MARK: One finger, or the pencil

    private var finger: UITouch?
    private var stroke = Stroke.done
    private var start = CGPoint.zero, last = CGPoint.zero
    private var held: [CGPoint] = []
    private var speed = CGPoint.zero, lastTime = 0.0
    private var tapped: (at: CGPoint, time: Double)?

    private func fraction(_ p: CGPoint) -> CGPoint? {
        guard imageRect.width > 1, imageRect.height > 1 else { return nil }
        let q = pixels(p)
        return CGPoint(x: (q.x - imageRect.minX) / imageRect.width, y: (q.y - imageRect.minY) / imageRect.height)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        glide.stop()
        guard let t = touches.first else { return }
        // A second finger means zooming, so nothing is painted or moved by the first one.
        if finger != nil {
            if stroke != .painting { stroke = .done; ringAt = nil }
            return
        }
        if touches.count > 1 || (event?.touches(for: self)?.count ?? 1) > 1 { return }
        finger = t
        start = t.location(in: self)
        last = start
        held = [start]
        speed = .zero
        lastTime = t.timestamp
        stroke = .waiting
        guard picking else { return }
        if paintRadius > 0 || brush > 0 { ringAt = start }
        // The pencil never zooms, so its line starts at once.
        if t.type == .pencil && paintRadius > 0 && !hand { begin(t, event) }
    }

    private func begin(_ t: UITouch, _ event: UIEvent?) {
        let p = t.location(in: self), across = abs(p.x - start.x) > abs(p.y - start.y)
        if hand { stroke = .pan } else if picking && paintRadius > 0 {
            // Who set the pencil as the only drawing tool moves the photo with a finger.
            if t.type != .pencil && UIPencilInteraction.prefersPencilOnlyDrawing { stroke = panning ? .pan : .done } else {
                stroke = .painting
                let erase = event?.modifierFlags.contains(.alternate) == true
                for (i, q) in held.enumerated() { fraction(q).map { onPaint?($0, i == 0 ? .began : .moved, erase) } }
            }
        } else if compare == .split && abs(start.x - dividerX) < 26 { stroke = .split } else if panning { stroke = .pan } else if picking { stroke = .done } else if showGrid {
            stroke = .crop
        } else { stroke = across ? .swipe : .done }
        held = []
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        let p = t.location(in: self), all = event?.coalescedTouches(for: t) ?? [t]
        if stroke == .waiting {
            held += all.map { $0.preciseLocation(in: self) }
            if hypot(p.x - start.x, p.y - start.y) < 7 { return }
            begin(t, event)
            last = start
            if stroke == .painting { return ringAt = p }
        }
        switch stroke {
        case .painting:
            all.forEach { c in fraction(c.preciseLocation(in: self)).map { onPaint?($0, .moved, false) } }
            ringAt = p
        case .split: moveSplit(p, ended: false)
        case .pan:
            let time = t.timestamp, dt = max(time - lastTime, 0.001), v = CGPoint(x: (p.x - last.x) / dt, y: (p.y - last.y) / dt)
            speed = CGPoint(x: speed.x * 0.4 + v.x * 0.6, y: speed.y * 0.4 + v.y * 0.6)
            lastTime = time
            pan(p.x - last.x, p.y - last.y)
        case .crop: onDrag?(CGSize(width: p.x - start.x, height: start.y - p.y), false)
        default: break
        }
        last = p
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        let p = t.location(in: self), was = stroke
        finger = nil
        stroke = .done
        if t.type != .pencil { ringAt = nil }
        switch was {
        case .waiting: tap(p, t.timestamp, event)
        case .painting: fraction(p).map { onPaint?($0, .ended, false) }
        case .split: moveSplit(p, ended: true)
        case .crop: onDrag?(.zero, true)
        case .pan: if t.timestamp - lastTime < 0.06 { glide.start(speed) }
        case .swipe:
            let dx = p.x - start.x
            if abs(dx) > 50 && abs(dx) > abs(p.y - start.y) * 1.5 { onSwipe?(dx < 0 ? 1 : -1) }
        case .done: break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        if stroke == .painting { fraction(last).map { onPaint?($0, .ended, false) } }
        if stroke == .crop { onDrag?(.zero, true) }
        if stroke == .split { onSplit?(split, true) }
        finger = nil
        stroke = .done
        ringAt = nil
    }

    private func tap(_ p: CGPoint, _ time: Double, _ event: UIEvent?) {
        if picking {
            if paintRadius > 0 {
                let erase = event?.modifierFlags.contains(.alternate) == true
                fraction(p).map { onPaint?($0, .began, erase); onPaint?($0, .ended, erase) }
            } else { fraction(p).map { onPick?($0) } }
            return
        }
        if let first = tapped, time - first.time < 0.35, hypot(p.x - first.at.x, p.y - first.at.y) < 40 {
            tapped = nil
            if compare == .split && abs(p.x - dividerX) < 26 { onSplit?(0.5, true) } else { onDoubleTap?(inPane(p)) }
        } else { tapped = (p, time) }
    }

    private func moveSplit(_ p: CGPoint, ended: Bool) {
        let v = CompareLayout.visible(imageRect, in: metal.drawableSize)
        guard !v.isNull, v.width > 1 else { return }
        onSplit?(min(max((p.x * scale - v.minX) / v.width, 0), 1), ended)
    }

    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        if dx != 0 || dy != 0 { onPan?(CGSize(width: dx * scale, height: -dy * scale), false) }
    }

    /// Lets the photo roll on after the finger has left, like every scrolling list on the iPad.
    private lazy var glide = Momentum { [weak self] in self?.pan($0, $1) }

    // MARK: Two fingers, trackpad and mouse

    private func inPane(_ p: CGPoint) -> CGPoint {
        let q = pixels(p), shift = metal.drawableSize.width - viewPixels.width
        return CGPoint(x: shift > 0 && q.x >= shift ? q.x - shift : q.x, y: q.y)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { g.view === self && other.view === self }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { stroke != .painting || g is UIHoverGestureRecognizer }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        glide.stop()
        if g.scale != 1 { onZoom?(min(max(g.scale, 0.2), 5), inPane(g.location(in: self)), true) }
        g.scale = 1
    }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began, .changed:
            glide.stop()
            let d = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            // While framing, the photo stays where the crop is judged.
            if panning || !showGrid { pan(d.x, d.y) }
        case .ended: if panning { glide.start(g.velocity(in: self)) }
        default: break
        }
    }

    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        if g.modifierFlags.contains(.command) {
            if d.y != 0 { onZoom?(exp(min(max(d.y * 0.006, -0.5), 0.5)), inPane(g.location(in: self)), true) }
        } else if panning || !showGrid { pan(d.x, d.y) }
    }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard finger == nil else { return }
        ringAt = g.state == .began || g.state == .changed ? g.location(in: self) : nil
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if paintRadius > 0, UIPencilInteraction.preferredTapAction != .ignore { onEraser?() }
    }
}

/// Slows down evenly, at the rate scroll views use.
@MainActor
private final class Momentum: NSObject {
    private let move: (CGFloat, CGFloat) -> Void
    private var speed = CGPoint.zero, time = 0.0
    private var link: CADisplayLink?

    init(_ move: @escaping (CGFloat, CGFloat) -> Void) { self.move = move }

    func start(_ v: CGPoint) {
        guard hypot(v.x, v.y) > 120 else { return }
        speed = v
        time = CACurrentMediaTime()
        link?.invalidate()
        link = CADisplayLink(target: self, selector: #selector(step))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step() {
        let now = CACurrentMediaTime(), dt = min(now - time, 0.05)
        time = now
        move(speed.x * dt, speed.y * dt)
        let k = pow(0.997, dt * 1000)
        speed = CGPoint(x: speed.x * k, y: speed.y * k)
        if hypot(speed.x, speed.y) < 20 { stop() }
    }
}
#endif
