import CoreGraphics
import Foundation

public struct CropGeometry: Equatable, Sendable {
    public var center: CGPoint
    public var size: CGSize
    public var angle: Double
    public var slack: CGSize = .zero

    public static func solve(image: CGSize, angleDegrees: Double, crop: CropSettings, ratioOverride: Double? = nil) -> CropGeometry {
        let a = abs(angleDegrees) * .pi / 180
        let c = cos(a), s = sin(a)
        let r = ratioOverride ?? crop.ratio ?? Double(image.width / image.height)
        var h = min(Double(image.width) / (r * c + s), Double(image.height) / (r * s + c))
        h /= max(crop.zoom, 1)
        let w = h * r
        let slackX = max((Double(image.width) - (w * c + h * s)) / 2, 0)
        let slackY = max((Double(image.height) - (w * s + h * c)) / 2, 0)
        let ox = min(max(crop.offsetX, -1), 1) * slackX
        let oy = min(max(crop.offsetY, -1), 1) * slackY
        return CropGeometry(center: CGPoint(x: image.width / 2 + ox, y: image.height / 2 + oy),
                            size: CGSize(width: w, height: h), angle: angleDegrees, slack: CGSize(width: slackX, height: slackY))
    }

    public var transform: CGAffineTransform {
        CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
            .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
    }

    public var corners: [CGPoint] {
        let inverse = transform.inverted()
        return [CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height),
                CGPoint(x: size.width, y: 0), .zero].map { $0.applying(inverse) }
    }
}
