import AppKit

// Turns scripts/logo.svg into the icon files: icon.swift <folder> [--ipad]
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("logo.svg")
guard let logo = NSImage(contentsOf: source) else { fatalError("Cannot read \(source.path)") }

/// `full` fills the whole square, for the iPad, which rounds the corners itself and allows no transparency.
func draw(_ px: Int, full: Bool = false) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: (full ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    var body = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    if !full {
        body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: CGColor(gray: 0, alpha: 0.3))
        c.addPath(shape)
        c.setFillColor(CGColor(srgbRed: 0xE4 / 255, green: 0xF0 / 255, blue: 0xEE / 255, alpha: 1))
        c.fillPath()
        c.restoreGState()
        c.addPath(shape)
        c.clip()
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    logo.draw(in: body)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

if CommandLine.arguments.contains("--ipad") {
    try draw(1024, full: true).write(to: out.appendingPathComponent("icon.png"))
    exit(0)
}

for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
