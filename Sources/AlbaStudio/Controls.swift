import SwiftUI

#if os(macOS)
struct AlbaSlider: NSViewRepresentable {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let set: (Double) -> Void

    final class Coordinator: NSObject {
        var set: (Double) -> Void = { _ in }
        @objc func changed(_ slider: NSSlider) { set(slider.doubleValue) }
    }

    final class Cell: NSSliderCell {
        override func drawBar(inside rect: NSRect, flipped: Bool) {
            let bar = NSRect(x: rect.minX, y: rect.midY - 1.5, width: rect.width, height: 3)
            Brand.track.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            var done = bar
            done.size.width = max(0, knobRect(flipped: flipped).midX - bar.minX)
            Brand.fill.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            NSBezierPath(roundedRect: done, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    final class Control: NSSlider {
        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Control {
        let s = Control()
        s.controlSize = .small
        s.isContinuous = true
        s.target = context.coordinator
        s.action = #selector(Coordinator.changed)
        s.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return s
    }

    func updateNSView(_ s: Control, context: Context) {
        context.coordinator.set = set
        s.minValue = range.lowerBound
        s.maxValue = range.upperBound
        s.isEnabled = context.environment.isEnabled
        s.setAccessibilityLabel(title)
        if s.doubleValue != value { s.doubleValue = value }
        s.needsDisplay = true
    }
}
#endif

struct AlbaSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 8)
            Button { configuration.isOn.toggle() } label: {
                Capsule()
                    .fill(Color(platform: configuration.isOn ? Brand.switchOn : Brand.track))
                    .frame(width: Device.height(34, pad: 38), height: Device.height(20, pad: 22))
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct Segments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let items: [(String, Value)]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.1) { item in
                let on = item.1 == selection
                Button { selection = item.1 } label: {
                    Text(item.0).font(.callout.weight(on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.white : .primary)
                        .frame(maxWidth: .infinity, minHeight: Device.height(20, pad: 25))
                        .background(on ? Color(platform: Brand.segment) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(platform: Brand.track).opacity(0.7), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

extension View {
    func evenLines() -> some View { typesettingLanguage(Locale.Language(identifier: "en")) }
}
