#if os(iOS)
import SwiftUI
import UIKit

/// A slider that can be dragged from anywhere on its row. It only answers to sideways movement, so the panel still scrolls,
/// and it moves from where it is instead of jumping to the finger.
struct AlbaSlider: UIViewRepresentable {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let set: (Double) -> Void

    func makeUIView(context: Context) -> Control { Control() }

    func updateUIView(_ s: Control, context: Context) {
        s.set = set
        s.range = range
        s.value = value
        s.isEnabled = context.environment.isEnabled
        s.accessibilityLabel = title
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: 160, height: 26)).width, height: 26)
    }

    final class Control: UIControl, UIGestureRecognizerDelegate {
        var set: (Double) -> Void = { _ in }
        var range = 0.0...1.0
        var value = 0.0 { didSet { if value != oldValue { setNeedsDisplay() } } }
        override var isEnabled: Bool { didSet { if isEnabled != oldValue { setNeedsDisplay() } } }
        private var from = 0.0
        private let knob: CGFloat = 18

        init() {
            super.init(frame: .zero)
            isOpaque = false
            backgroundColor = .clear
            contentMode = .redraw
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
            isAccessibilityElement = true
            accessibilityTraits = .adjustable
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: Control, _) in v.setNeedsDisplay() }
        }

        required init?(coder: NSCoder) { nil }

        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard isEnabled, let v = (g as? UIPanGestureRecognizer)?.velocity(in: self) else { return false }
            return abs(v.x) > abs(v.y)
        }

        @objc private func dragged(_ g: UIPanGestureRecognizer) {
            if g.state == .began {
                from = value
                g.setTranslation(.zero, in: self)
            }
            guard g.state == .began || g.state == .changed, bounds.width > knob else { return }
            let size = range.upperBound - range.lowerBound
            let next = min(max(from + Double(g.translation(in: self).x / (bounds.width - knob)) * size, range.lowerBound), range.upperBound)
            guard next != value else { return }
            value = next
            set(next)
        }

        override func draw(_ rect: CGRect) {
            let size = range.upperBound - range.lowerBound, part = size > 0 ? CGFloat((min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / size) : 0
            let bar = CGRect(x: 2, y: bounds.midY - 1.5, width: bounds.width - 4, height: 3), x = knob / 2 + (bounds.width - knob) * part
            Brand.track.setFill()
            UIBezierPath(roundedRect: bar, cornerRadius: 1.5).fill()
            Brand.fill.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            UIBezierPath(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: max(x - bar.minX, 0), height: 3), cornerRadius: 1.5).fill()
            let c = UIGraphicsGetCurrentContext()
            c?.setShadow(offset: CGSize(width: 0, height: 0.5), blur: 2.5, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            (isEnabled ? UIColor.white : UIColor(white: 0.75, alpha: 1)).setFill()
            UIBezierPath(ovalIn: CGRect(x: x - knob / 2 + 1.5, y: bounds.midY - knob / 2 + 1.5, width: knob - 3, height: knob - 3)).fill()
        }

        override var accessibilityValue: String? {
            get { String(format: "%g", (value * 100).rounded() / 100) }
            set {}
        }
        override func accessibilityIncrement() { nudge(1) }
        override func accessibilityDecrement() { nudge(-1) }
        private func nudge(_ d: Double) {
            guard isEnabled else { return }
            value = min(max(value + d * (range.upperBound - range.lowerBound) / 20, range.lowerBound), range.upperBound)
            set(value)
        }
    }
}
#endif
