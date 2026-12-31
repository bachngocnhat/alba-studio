import QuartzCore
import SwiftUI

/// The photo lies on a free surface: any point of it can be brought to the middle of the view, whatever the zoom.
enum ZoomLayout {
    /// Smallest and largest zoom, as part of the fitting size and as screen pixels per photo pixel.
    static let smallest: CGFloat = 0.25, largest: CGFloat = 16

    /// Where the photo is in the view, in pixels. `center` is the point of the photo in the middle of the view, from 0 to 1.
    static func rect(_ content: CGSize, _ view: CGSize, _ z: CGFloat, _ center: CGPoint) -> CGRect {
        let c = limited(center)
        return CGRect(x: (view.width / 2 - content.width * z * c.x).rounded(), y: (view.height / 2 - content.height * z * c.y).rounded(), width: content.width * z, height: content.height * z)
    }

    static func limited(_ c: CGPoint) -> CGPoint { CGPoint(x: min(max(c.x, 0), 1), y: min(max(c.y, 0), 1)) }

    /// The center that keeps the spot at `p` in place while the photo, now at `seen`, gets the size `new`.
    static func center(keeping p: CGPoint, of seen: CGRect, at new: CGSize, in view: CGSize) -> CGPoint {
        limited(CGPoint(x: (view.width / 2 - p.x) / new.width + (p.x - seen.minX) / seen.width, y: (view.height / 2 - p.y) / new.height + (p.y - seen.minY) / seen.height))
    }

    /// Zooming out ends in the middle of the view. The photo drifts there over the last part of the way.
    static func homing(_ c: CGPoint, from now: CGFloat, to next: CGFloat, fit: CGFloat) -> CGPoint {
        let far = min(now, fit * 1.6)
        guard next < far, next >= fit, far > fit else { return c }
        let part = log(far / next) / log(far / fit)
        return CGPoint(x: c.x + (0.5 - c.x) * part, y: c.y + (0.5 - c.y) * part)
    }

    /// The next step for the keyboard. Fitting the view is one of the steps.
    static func step(_ direction: Int, from now: CGFloat, fit: CGFloat) -> CGFloat {
        let all = ([0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16] + [fit]).filter { $0 >= fit * smallest }.sorted()
        return (direction > 0 ? all.first { $0 > now * 1.01 } : all.last { $0 < now * 0.99 }) ?? now
    }
}

/// Moves the photo from where it is to where it should be, one step per screen refresh.
/// Size changes evenly to the eye, and the spot that is in the same place at both ends stays there all the way.
struct Glide {
    private(set) var now: CGRect
    var target: CGRect
    /// Seconds until about two thirds of the way is done.
    var pace: Double

    init(from: CGRect, to: CGRect, pace: Double) {
        now = from
        target = to
        self.pace = pace
    }

    var done: Bool { now == target }

    mutating func step(_ seconds: Double) {
        let part = CGFloat(1 - exp(-max(seconds, 0) / pace))
        let width = now.width * pow(target.width / now.width, part), whole = target.width - now.width
        let f = abs(whole) < 0.5 ? part : (width - now.width) / whole
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * f }
        now = CGRect(x: mix(now.minX, target.minX), y: mix(now.minY, target.minY), width: mix(now.width, target.width), height: mix(now.height, target.height))
        if max(abs(now.minX - target.minX), abs(now.minY - target.minY), abs(now.maxX - target.maxX), abs(now.maxY - target.maxY)) < 0.6 { now = target }
    }
}

/// Calls back on every screen refresh.
@MainActor
final class ScreenClock: NSObject {
    private let tick: () -> Void
    private var link: CADisplayLink?

    init(_ tick: @escaping () -> Void) { self.tick = tick }

    func follow(_ view: PlatformView) {
        guard link == nil else { return }
        #if os(macOS)
        link = view.displayLink(target: self, selector: #selector(refreshed))
        #else
        link = CADisplayLink(target: self, selector: #selector(refreshed))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        #endif
        link?.isPaused = true
        link?.add(to: .main, forMode: .common)
    }

    var running: Bool {
        get { link?.isPaused == false }
        set { link?.isPaused = !newValue }
    }

    @objc private func refreshed() { tick() }
}
