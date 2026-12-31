import AlbaCore
import SwiftUI

enum OutputMode: String, CaseIterable, Identifiable {
    case selected, latest, hold
    var id: String { rawValue }
    var title: String { ["selected": tr("Theo ảnh đang chọn", "Follow the selected photo"), "latest": tr("Luôn là ảnh mới nhất", "Always the newest photo"), "hold": tr("Giữ nguyên ảnh hiện tại", "Hold the current photo")][rawValue]! }
}

#if os(macOS)
struct DisplayInfo: Identifiable, Equatable {
    var id: String
    var name: String
    var isMainWindow: Bool
}

@MainActor
@Observable
final class OutputController {
    private(set) var displays: [DisplayInfo] = []
    private(set) var activeID: String?
    private(set) var shown: UUID?
    @ObservationIgnored private(set) var drawn = 0
    var mode: OutputMode = .selected { didSet { if mode != .hold { model?.refresh() } } }
    var strip = StripPlace.stored("outputStrip", .off) {
        didSet {
            UserDefaults.standard.set(strip.rawValue, forKey: "outputStrip")
            (window?.contentView as? OutputView)?.place = strip
        }
    }
    var isOn: Bool { window != nil }

    private var window: NSWindow?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var wanted: String?
    @ObservationIgnored private var activity: NSObjectProtocol?

    var pixelSize: CGFloat {
        guard let s = window?.screen else { return 0 }
        return min(max(s.frame.width, s.frame.height) * s.backingScaleFactor, 4096)
    }

    func start(model: AppModel) {
        self.model = model
        reload()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let moved = note.object as? NSWindow, moved !== self.window, moved.canBecomeMain else { return }
                self.reload()
            }
        }
    }

    private var appScreenID: String? {
        (NSApp.windows.first { $0.isVisible && $0 !== window && $0.canBecomeMain }?.screen ?? NSScreen.main).map(Self.identifier)
    }

    static func identifier(_ s: NSScreen) -> String {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return s.localizedName }
        return CFUUIDCreateString(nil, u) as String
    }

    func reload() {
        let main = appScreenID
        displays = NSScreen.screens.enumerated().map { i, s in
            DisplayInfo(id: Self.identifier(s), name: "\(s.localizedName) (\(i + 1))", isMainWindow: Self.identifier(s) == main)
        }
        guard let wanted else { return }
        if wanted == main {
            stop()
            model?.say(tr("Đã tắt trình chiếu vì app đang nằm trên màn hình đó.", "Stopped showing because the app is on that display."))
            return
        }
        if let s = NSScreen.screens.first(where: { Self.identifier($0) == wanted }) {
            if window == nil { show(on: s) } else { window?.setFrame(s.frame, display: true) }
        } else if window != nil {
            close()
            model?.say(tr("Màn hình ngoài đã ngắt. Cắm lại sẽ tự hiện.", "The external display was disconnected. It will resume when you reconnect it."))
        }
    }

    func toggle(_ id: String) {
        if activeID == id { stop() } else {
            close()
            wanted = id
            reload()
        }
    }

    func stop() {
        wanted = nil
        close()
    }

    private func close() {
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        activeID = nil
        shown = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func show(on screen: NSScreen) {
        let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.title = "Alba Studio Output"
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.backgroundColor = .black
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        w.contentView = model.map { OutputView(model: $0, place: strip) }
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
        activeID = Self.identifier(screen)
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: tr("Đang trình chiếu ảnh", "Showing photos"))
        model?.refresh()
    }

    func follows(_ photo: UUID, latest: UUID?) -> Bool {
        guard isOn else { return false }
        switch mode {
        case .selected: return true
        case .latest: return photo == latest
        case .hold: return shown == nil
        }
    }

    func drew(_ photo: UUID) {
        if shown != photo { shown = photo }
        drawn += 1
    }
}
#endif
