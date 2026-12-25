import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.addPath(body)
    c.setFillColor(CGColor(red: 0.13, green: 0.15, blue: 0.17, alpha: 1))
    c.fillPath()
    let center = CGPoint(x: 512, y: 512)
    let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.95, 0.72, 0.29), (0.91, 0.45, 0.32), (0.72, 0.33, 0.45), (0.29, 0.42, 0.62), (0.24, 0.62, 0.66), (0.55, 0.74, 0.47)]
    func at(_ r: CGFloat, _ deg: CGFloat) -> CGPoint { CGPoint(x: center.x + r * cos(deg * .pi / 180), y: center.y + r * sin(deg * .pi / 180)) }
    c.saveGState()
    c.addEllipse(in: CGRect(x: 212, y: 212, width: 600, height: 600))
    c.clip()
    for i in 0..<6 {
        let a = CGFloat(i) * 60
        c.move(to: at(130, a))
        c.addLine(to: at(130, a + 60))
        c.addLine(to: at(620, a + 118))
        c.addLine(to: at(620, a + 58))
        c.closePath()
        c.setFillColor(CGColor(red: colors[i].0, green: colors[i].1, blue: colors[i].2, alpha: 1))
        c.fillPath()
    }
    c.setStrokeColor(CGColor(red: 0.13, green: 0.15, blue: 0.17, alpha: 1))
    c.setLineWidth(12)
    for i in 0..<6 {
        c.move(to: at(130, CGFloat(i) * 60))
        c.addLine(to: at(620, CGFloat(i) * 60 + 58))
        c.strokePath()
    }
    c.restoreGState()
    c.move(to: at(130, 0))
    for i in 1..<6 { c.addLine(to: at(130, CGFloat(i) * 60)) }
    c.closePath()
    c.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.95, alpha: 1))
    c.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
