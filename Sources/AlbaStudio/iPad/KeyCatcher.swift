#if os(iOS)
import SwiftUI
import UIKit

/// Receives the keys of a connected keyboard that belong to no text field and no menu.
struct KeyCatcher: UIViewRepresentable {
    let model: AppModel
    /// What is held right now, for ⌘ and ⇧ taps on the photos.
    @MainActor static var flags = UIKeyModifierFlags()

    func makeUIView(context: Context) -> Catcher { Catcher(model) }
    func updateUIView(_ view: Catcher, context: Context) {}

    /// The iPad's key codes, as the Mac codes the shared code knows.
    static let codes: [UIKeyboardHIDUsage: UInt16] = [
        .keyboard1: 18, .keyboard2: 19, .keyboard3: 20, .keyboard4: 21, .keyboard5: 23, .keyboard6: 22, .keyboard7: 26,
        .keyboardW: 13, .keyboardS: 1, .keyboardB: 11, .keyboardEscape: 53, .keyboardOpenBracket: 33, .keyboardCloseBracket: 30,
        .keyboardUpArrow: 126, .keyboardDownArrow: 125, .keyboardLeftArrow: 123, .keyboardRightArrow: 124,
        .keyboardDeleteOrBackspace: 51, .keyboardDeleteForward: 117
    ]

    final class Catcher: UIView {
        private let model: AppModel
        private var again: Timer?

        init(_ model: AppModel) {
            self.model = model
            super.init(frame: .zero)
            isAccessibilityElement = false
            for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification, UIApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(takeBack), name: name, object: nil)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(letGo), name: UIApplication.willResignActiveNotification, object: nil)
        }

        required init?(coder: NSCoder) { nil }

        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            takeBack()
        }

        @objc private func takeBack() {
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil, !(UIResponder.current is UITextInput) else { return }
                becomeFirstResponder()
            }
        }

        @objc private func letGo() {
            again?.invalidate()
            KeyCatcher.flags = []
            model.holdOriginal = false
            model.canvas.hand = false
        }

        private var covered: Bool { window?.rootViewController?.presentedViewController != nil }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var rest = presses
            for p in presses {
                guard let key = p.key else { continue }
                KeyCatcher.flags = key.modifierFlags
                if handle(key) { rest.remove(p) }
            }
            if !rest.isEmpty { super.pressesBegan(rest, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            again?.invalidate()
            for key in presses.compactMap(\.key) {
                KeyCatcher.flags = event?.modifierFlags ?? []
                if key.keyCode == .keyboardBackslash { model.holdOriginal = false }
                if key.keyCode == .keyboardSpacebar { model.canvas.hand = false }
            }
            super.pressesEnded(presses, with: event)
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            letGo()
            super.pressesCancelled(presses, with: event)
        }

        private func handle(_ key: UIKey) -> Bool {
            guard !covered else { return false }
            let special = key.modifierFlags.intersection([.command, .control, .alternate])
            if key.keyCode == .keyboardA, key.modifierFlags.intersection([.command, .control, .alternate, .shift]) == .command { return model.press(0) }
            guard special.isEmpty else { return false }
            if key.keyCode == .keyboardBackslash {
                guard !model.grid, model.hasFrame else { return false }
                model.holdOriginal = true
                return true
            }
            if key.keyCode == .keyboardSpacebar {
                guard !model.grid, model.hasFrame else { return false }
                model.canvas.hand = true
                return true
            }
            guard let code = KeyCatcher.codes[key.keyCode] else { return false }
            let shift = key.modifierFlags.contains(.shift)
            guard model.press(code, shift: shift) else { return false }
            // The iPad reports a held key once, so repeating is done here.
            if [30, 33, 123, 124, 125, 126].contains(code) {
                again?.invalidate()
                again = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.again = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in
                            MainActor.assumeIsolated { _ = self?.model.press(code, shift: shift, again: true) }
                        }
                    }
                }
            }
            return true
        }
    }
}

extension UIResponder {
    private weak static var found: UIResponder?
    /// Whoever gets the keys at this moment.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(answer), to: nil, from: nil, for: nil)
        return found
    }
    @objc private func answer() { UIResponder.found = self }
}
#endif
