import SwiftUI
import AlbaCore

struct SessionMark: Equatable {
    var folder: String
    var photos: [UUID: EditSettings]
    var defaults: EditSettings

    init(_ s: Session) {
        folder = s.folder
        photos = Dictionary(s.photos.map { ($0.id, $0.settings) }, uniquingKeysWith: { $1 })
        defaults = s.defaults
    }
}

struct QuitQuestion: Equatable {
    var text: String
    var urgent: Bool
}

#if os(macOS)
enum QuitGuard {
    @MainActor static func mayQuit(_ model: AppModel) -> Bool {
        guard let q = model.quitQuestion(), q.urgent || !systemIsClosing else { return true }
        let a = NSAlert()
        a.alertStyle = q.urgent ? .warning : .informational
        a.messageText = tr("Đóng Alba Studio?", "Quit Alba Studio?")
        a.informativeText = q.text
        a.addButton(withTitle: tr("Đóng app", "Quit"))
        a.addButton(withTitle: tr("Hủy", "Cancel")).keyEquivalent = "\u{1b}"
        return a.runModal() == .alertFirstButtonReturn
    }

    private static var systemIsClosing: Bool {
        guard let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown].map { OSType($0) }.contains(reason)
    }
}

struct CloseButtonGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        private var relay: Relay?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, !(window.delegate is Relay) else { return }
                relay = Relay(window.delegate)
                window.delegate = relay
            }
        }
    }

    private final class Relay: NSObject, NSWindowDelegate {
        private let next: NSWindowDelegate?
        init(_ next: NSWindowDelegate?) { self.next = next }
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            NSApp.terminate(nil)
            return false
        }
        override func responds(to s: Selector!) -> Bool { super.responds(to: s) || next?.responds(to: s) == true }
        override func forwardingTarget(for s: Selector!) -> Any? { next?.responds(to: s) == true ? next : super.forwardingTarget(for: s) }
    }
}
#endif
