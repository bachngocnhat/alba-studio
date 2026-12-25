import AppKit
import SwiftUI

enum OutputMode: String, CaseIterable, Identifiable {
    case selected, latest, hold
    var id: String { rawValue }
    var title: String { ["selected": "Theo ảnh đang chọn", "latest": "Luôn là ảnh mới nhất", "hold": "Giữ nguyên ảnh hiện tại"][rawValue]! }
}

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
    private(set) var image: CGImage?
    var mode: OutputMode = .selected { didSet { if mode != .hold { model?.refresh() } } }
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
            model?.say("Đã tắt trình chiếu vì app đang nằm trên màn hình đó.")
            return
        }
        if let s = NSScreen.screens.first(where: { Self.identifier($0) == wanted }) {
            if window == nil { show(on: s) } else { window?.setFrame(s.frame, display: true) }
        } else if window != nil {
            close()
            model?.say("Màn hình ngoài đã ngắt. Cắm lại sẽ tự hiện.")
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
        window = nil
        activeID = nil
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
        w.contentView = NSHostingView(rootView: OutputView(output: self))
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
        activeID = Self.identifier(screen)
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Đang trình chiếu ảnh")
        model?.refresh()
    }

    func offer(_ new: CGImage, photo: UUID, latest: UUID?) {
        switch mode {
        case .selected: image = new
        case .latest: if photo == latest { image = new }
        case .hold: if image == nil { image = new }
        }
    }
}

struct OutputView: View {
    let output: OutputController
    var body: some View {
        ZStack {
            Color.black
            if let i = output.image {
                Image(decorative: i, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            }
        }
        .ignoresSafeArea()
    }
}
