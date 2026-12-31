import CoreImage
import XCTest
@testable import AlbaCore

final class WideColorTests: XCTestCase {
    private let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    override func tearDown() { Renderer.wide = false }

    private func developed(_ color: [CGFloat], _ change: (inout EditSettings) -> Void = { _ in }) -> [Double] {
        var s = EditSettings()
        s.autoEnabled = false
        change(&s)
        let renderer = Renderer(), rect = CGRect(x: 0, y: 0, width: 32, height: 32)
        let base = CIImage(color: CIColor(red: color[0], green: color[1], blue: color[2], colorSpace: p3)!).cropped(to: rect)
        var px = [UInt8](repeating: 0, count: 4)
        renderer.context.render(renderer.render(base, RenderRequest(settings: s, analysis: PhotoAnalysis())), toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 16, y: 16, width: 1, height: 1), format: .RGBA8, colorSpace: p3)
        return px.prefix(3).map { Double($0) / 255 }
    }

    func testColorsBeyondSRGBStay() {
        Renderer.wide = true
        for c: [CGFloat] in [[0.85, 0.05, 0.55], [1, 0.1, 0.1], [0.1, 0.9, 0.2], [0.5, 0.5, 0.5], [0.8, 0.6, 0.5]] {
            for (a, b) in zip(developed(c), c) { XCTAssertEqual(a, Double(b), accuracy: 0.02, "\(c)") }
        }
    }

    func testEditsStillHold() {
        Renderer.wide = true
        let gray = developed([1, 0.05, 0.4]) { $0.manual.saturation = -100 }
        XCTAssertLessThan(gray.max()! - gray.min()!, 0.02)
        let brighter = developed([0.7, 0.05, 0.4]) { $0.manual.exposure = 0.7 }
        XCTAssertGreaterThan(brighter[0], 0.75)
    }

    func testOtherVersionsKeepTheirLook() {
        XCTAssertGreaterThan(developed([0.85, 0.05, 0.55])[1], 0.1)
    }
}
