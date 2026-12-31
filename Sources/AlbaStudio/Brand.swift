import SwiftUI

enum Brand {
    /// Sea blue, as the water in the logo. Lighter in dark mode, so a frame around a dark photo stays visible.
    static let primary = adaptive(light: 0x1E8A93, dark: 0x35B4BE)
    static let text = adaptive(light: 0x14717A, dark: 0x4CC3CC)
    static let selected = adaptive(light: 0x2E2E33, dark: 0xECECF0)
    static let onSelected = adaptive(light: 0xFFFFFF, dark: 0x1E1E22)

    static let fill = dynamic(light: 0x55555C, dark: 0xB4B4BC)
    static let track = dynamic(light: 0xCDCDD2, dark: 0x55555A)
    static let switchOn = dynamic(light: 0x55555C, dark: 0x94949D)
    static let segment = dynamic(light: 0x55555C, dark: 0x7A7A83)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color { Color(platform: dynamic(light: light, dark: dark)) }

    private static func dynamic(light: UInt32, dark: UInt32) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
        #else
        UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) }
        #endif
    }

    fileprivate static func color(_ h: UInt32) -> PlatformColor {
        PlatformColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
}

struct ControlTint: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        // The Mac only fills controls with the tint. The iPad also writes with it, so it must be readable there.
        content.tint(Device.isPad ? Brand.selected : Color(platform: Brand.color(scheme == .dark ? 0xE6E6EC : 0xB4B4BC)))
    }
}

struct BrandMark: View {
    var size: CGFloat

    private static let art: [(Color, Path)] = BrandArt.shapes.map { shape in
        let n = shape.points.split(separator: " ").compactMap { Double($0) }
        var p = Path()
        p.addLines(stride(from: 0, to: n.count - 1, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) })
        p.closeSubpath()
        return (Color(platform: Brand.color(shape.color)), p)
    }

    var body: some View {
        Canvas { c, area in
            let k = area.width / 512
            c.clip(to: Path(roundedRect: CGRect(origin: .zero, size: area), cornerRadius: 115 * k))
            c.fill(Path(CGRect(origin: .zero, size: area)), with: .color(Color(platform: Brand.color(BrandArt.paper))))
            c.scaleBy(x: k, y: k)
            for (color, path) in Self.art { c.fill(path, with: .color(color)) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
