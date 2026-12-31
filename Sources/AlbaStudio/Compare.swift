import AlbaCore
import SwiftUI

enum CompareMode: String { case off, split, side }

enum CompareLayout {
    static let gap: CGFloat = 12

    static func visible(_ image: CGRect, in size: CGSize) -> CGRect { image.intersection(CGRect(origin: .zero, size: size)) }

    static func line(_ image: CGRect, in size: CGSize, at split: CGFloat) -> CGFloat {
        let v = visible(image, in: size)
        return v.isNull ? size.width / 2 : (v.minX + v.width * split).rounded()
    }

    static func pane(_ size: CGSize) -> CGSize { CGSize(width: max(((size.width - gap) / 2).rounded(.down), 1), height: size.height) }
}

extension RenderRequest {
    var untouched: RenderRequest {
        var r = self
        r.settings.autoEnabled = false
        r.settings.presetID = nil
        r.settings.manual = Adjustments()
        r.settings.blur = 0
        r.settings.skin = 0
        r.settings.eyes = 0
        r.settings.teeth = 0
        r.settings.spots = []
        r.settings.subjectLight = 0
        r.settings.backgroundLight = 0
        r.settings.noise = 0
        r.settings.skipped = []
        r.settings.areas = []
        r.preset = nil
        r.lut = nil
        return r
    }
}

#if os(macOS)
@MainActor
final class HoldKey {
    private var monitor: Any?
    private var flags: Any?
    private var observer: NSObjectProtocol?

    func start(modifiers: @escaping @MainActor (NSEvent.ModifierFlags) -> Void, _ change: @escaping @MainActor (Bool) -> Void, hand: @escaping @MainActor (Bool) -> Bool, press: @escaping @MainActor (UInt16, Bool, Bool, Bool) -> Bool) {
        guard monitor == nil else { return }
        var down = false, space = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            if e.keyCode == 49 {
                if e.type == .keyUp {
                    guard space else { return e }
                    space = false
                    _ = MainActor.assumeIsolated { hand(false) }
                    return nil
                }
                if space { return nil }
                guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), e.window?.canBecomeMain == true, e.window?.attachedSheet == nil, !(e.window?.firstResponder is NSTextView) else { return e }
                space = MainActor.assumeIsolated { hand(true) }
                return space ? nil : e
            }
            if e.type == .keyDown, e.keyCode == 0, e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
               e.window?.canBecomeMain == true, e.window?.attachedSheet == nil, !(e.window?.firstResponder is NSTextView) {
                return MainActor.assumeIsolated { press(0, false, false, e.isARepeat) } ? nil : e
            }
            if e.type == .keyDown, ((123...126).contains(e.keyCode) || [53, 33, 30, 51, 117].contains(e.keyCode) || Shortcut(e.keyCode, shift: e.modifierFlags.contains(.shift)) != nil) {
                let first = e.window?.firstResponder
                guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), e.window?.canBecomeMain == true, e.window?.attachedSheet == nil, !(first is NSTextView) else { return e }
                return MainActor.assumeIsolated { press(e.keyCode, first is NSSlider, e.modifierFlags.contains(.shift), e.isARepeat) } ? nil : e
            }
            guard e.charactersIgnoringModifiers == "\\" else { return e }
            if e.type == .keyUp {
                guard down else { return e }
                down = false
                MainActor.assumeIsolated { change(false) }
                return nil
            }
            guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), !(e.window?.firstResponder is NSTextView), e.window?.attachedSheet == nil, e.window?.isSheet != true else { return e }
            if !down {
                down = true
                MainActor.assumeIsolated { change(true) }
            }
            return nil
        }
        flags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
            MainActor.assumeIsolated { modifiers(e.modifierFlags) }
            return e
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            down = false
            space = false
            MainActor.assumeIsolated {
                change(false)
                _ = hand(false)
            }
        }
    }
}
#endif

struct CompareBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 2) {
            if model.actualSize {
                Button { model.actualSize = false } label: {
                    Text("\(Int((model.zoomScale * 100).rounded()))%").monospacedDigit().modifier(CompareCell(on: false))
                }
                .buttonStyle(.plain)
                .help(tr("Đang phóng to. Bấm để về vừa khung (⌘0)", "Zoomed in. Click to fit the photo (⌘0)"))
                .accessibilityIdentifier("zoomed")
                Divider().frame(height: 16)
            }
            Image(systemName: model.holdOriginal ? "eye.fill" : "eye")
            .modifier(CompareCell(on: model.holdOriginal))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in model.holdOriginal = true }
                .onEnded { _ in model.holdOriginal = false })
            .help(tr("Giữ chuột hoặc giữ phím \\ để xem ảnh gốc, thả ra để trở lại", "Hold the mouse or the \\ key to see the original, release to return"))
            .accessibilityElement()
            .accessibilityLabel(tr("Giữ xem ảnh gốc", "Hold for original"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.showOriginal.toggle() }
            Divider().frame(height: 16)
            mode(.split, "square.lefthalf.filled", tr("Chia đôi trước/sau, kéo vạch để so (⌘\\)", "Split before/after, drag the line to compare (⌘\\)"))
            // Upright, two photos side by side would be too small to judge.
            if !Device.isPhone { mode(.side, "rectangle.split.2x1", tr("Hai ảnh cạnh nhau (⇧⌘\\)", "Side by side (⇧⌘\\)")) }
        }
        .font(.callout)
        .padding(3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
    }

    private func mode(_ m: CompareMode, _ icon: String, _ help: String) -> some View {
        let on = model.compare == m
        return Button { model.toggleCompare(m) } label: { Image(systemName: icon).modifier(CompareCell(on: on)) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct CompareCell: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.padding(.horizontal, 8).frame(height: 24)
            .foregroundStyle(on ? Color.white : .primary)
            .background(on ? Color(platform: Brand.segment) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }
}

struct CompareLabels: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let original = model.holdOriginal || model.showOriginal
        HStack {
            if original || model.compare != .off { tag(tr("Ảnh gốc", "Original")) }
            Spacer()
            if !original && model.compare != .off { tag(tr("Đã chỉnh", "Edited")) }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
    private func tag(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
    }
}
