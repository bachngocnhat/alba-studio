import SwiftUI

struct AlbaButton: ButtonStyle {
    enum Kind { case normal, main, tile }
    var kind = Kind.normal
    var on = false
    var height: CGFloat?

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: AlbaButton
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(style.kind == .main ? .callout.weight(.semibold) : .callout)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .evenLines()
                .foregroundStyle(text)
                .padding(.horizontal, style.kind == .tile ? 4 : size == .small ? 10 : 12)
                .frame(maxWidth: style.kind == .tile ? .infinity : nil)
                .frame(height: Device.height(style.height ?? (size == .small ? 25 : size == .large ? 35 : 29)))
                .background(fill, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).fill(shade))
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .opacity(enabled ? 1 : 0.4)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
        }

        private var active: Bool { hover && enabled }
        private var text: Color { style.kind == .main ? Brand.onSelected : style.on ? .white : .primary }
        private var fill: Color {
            if style.kind == .main { return Brand.selected }
            if style.on { return Color(platform: Brand.segment) }
            return .primary.opacity(active ? 0.15 : 0.08)
        }
        private var shade: Color {
            if configuration.isPressed { return .black.opacity(0.18) }
            return active && (style.kind == .main || style.on) ? .black.opacity(0.08) : .clear
        }
    }
}

struct SoftFill: ViewModifier {
    let on: Bool
    var radius: CGFloat = 7
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(on ? 0.15 : hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

extension EnvironmentValues {
    /// Whether a button is in the iPad's top bar, where it shows only its icon.
    @Entry var inBar = false
}

struct BarLabel: View {
    let title: String, icon: String
    @Environment(\.inBar) private var inBar
    var body: some View {
        if inBar {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Color.primary)
                .frame(width: 34, height: 32).contentShape(Rectangle())
                .accessibilityLabel(title)
        } else { Label(title, systemImage: icon) }
    }
}
