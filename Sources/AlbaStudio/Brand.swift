import AppKit
import SwiftUI

enum Brand {
    static let primary = Color(nsColor: color(0xFF6B3D))
    static let text = adaptive(light: 0xC43E12, dark: 0xFF6B3D)
    static let selected = adaptive(light: 0x2E2E33, dark: 0xECECF0)
    static let onSelected = adaptive(light: 0xFFFFFF, dark: 0x1E1E22)

    static let fill = dynamic(light: 0x55555C, dark: 0xB4B4BC)
    static let track = dynamic(light: 0xCDCDD2, dark: 0x55555A)
    static let switchOn = dynamic(light: 0x55555C, dark: 0x94949D)
    static let segment = dynamic(light: 0x55555C, dark: 0x7A7A83)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color { Color(nsColor: dynamic(light: light, dark: dark)) }

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
    }

    fileprivate static func color(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
}

struct ControlTint: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.tint(Color(nsColor: Brand.color(scheme == .dark ? 0xE6E6EC : 0xB4B4BC)))
    }
}

struct BrandMark: View {
    var size: CGFloat
    var body: some View {
        Canvas { c, area in
            let k = area.width / 824
            func y(_ v: CGFloat) -> CGFloat { (924 - v) * k }
            func x(_ v: CGFloat) -> CGFloat { (v - 100) * k }
            let all = CGRect(origin: .zero, size: area)
            c.clip(to: Path(roundedRect: all, cornerRadius: 186 * k))
            c.fill(Path(all), with: .linearGradient(Gradient(colors: [Color(nsColor: Brand.color(0xFA5A2C)), Color(nsColor: Brand.color(0xFF8A57))]), startPoint: .zero, endPoint: CGPoint(x: 0, y: y(330))))
            c.fill(Path(ellipseIn: CGRect(x: x(390), y: y(452), width: 244 * k, height: 244 * k)), with: .color(Color(nsColor: Brand.color(0xFFE08A))))
            c.fill(Path(CGRect(x: 0, y: y(330), width: area.width, height: 230 * k)), with: .color(Color(nsColor: Brand.color(0x1C1A22))))
            var a = Path()
            a.move(to: CGPoint(x: x(272), y: y(272)))
            a.addLine(to: CGPoint(x: x(512), y: y(748)))
            a.addLine(to: CGPoint(x: x(752), y: y(272)))
            c.stroke(a, with: .color(Color(nsColor: Brand.color(0xFFF8F1))), style: StrokeStyle(lineWidth: 100 * k, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
