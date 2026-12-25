import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}

func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: color(0, 0.3))
    c.addPath(body)
    c.setFillColor(color(0xFF6B3D))
    c.fillPath()
    c.restoreGState()
    c.addPath(body)
    c.clip()
    func shade(_ from: UInt32, _ to: UInt32, _ top: CGFloat, _ bottom: CGFloat) {
        let g = CGGradient(colorsSpace: space, colors: [color(from), color(to)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 512, y: top), end: CGPoint(x: 512, y: bottom), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    shade(0xFA5A2C, 0xFF8A57, 924, 330)
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFFD08A, 0.85), color(0xFFD08A, 0)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 330), startRadius: 0, endCenter: CGPoint(x: 512, y: 330), endRadius: 400, options: [])
    c.addEllipse(in: CGRect(x: 390, y: 208, width: 244, height: 244))
    c.setFillColor(color(0xFFE08A))
    c.fillPath()
    c.saveGState()
    c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 330))
    shade(0x2B2430, 0x1C1A22, 330, 100)
    c.restoreGState()
    c.addLines(between: [CGPoint(x: 272, y: 272), CGPoint(x: 512, y: 748), CGPoint(x: 752, y: 272)])
    c.setStrokeColor(color(0xFFF8F1))
    c.setLineWidth(100)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.strokePath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
