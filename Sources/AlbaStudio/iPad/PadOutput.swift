#if os(iOS)
import AlbaCore
import SwiftUI
import UIKit

/// Shows the photo full screen on a display connected to the iPad, instead of a copy of the iPad's own screen.
@MainActor
@Observable
final class OutputController {
    private(set) var shown: UUID?
    @ObservationIgnored private(set) var drawn = 0
    var mode: OutputMode = .selected { didSet { if mode != .hold { model?.refresh() } } }
    var strip = StripPlace.stored("outputStrip", .off) {
        didSet {
            UserDefaults.standard.set(strip.rawValue, forKey: "outputStrip")
            view?.place = strip
        }
    }
    /// The user wants photos on the external display. It starts as soon as one is connected.
    private(set) var wanted = false
    var isOn: Bool { window != nil }

    private var window: UIWindow?
    @ObservationIgnored private var view: OutputView?
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var registration: AnyObject?

    @ObservationIgnored static weak var current: OutputController?

    var pixelSize: CGFloat {
        guard let window else { return 0 }
        return min(max(window.bounds.width, window.bounds.height) * window.screen.scale, 4096)
    }

    func start(model: AppModel) {
        self.model = model
        Self.current = self
    }

    func toggle() {
        wanted.toggle()
        register(wanted)
        if wanted { if let scene { show(on: scene) } } else { close() }
    }

    /// From iPadOS 27 on, an app gets the display only after asking for it.
    private func register(_ on: Bool) {
        guard #available(iOS 27.0, *), let root = UIApplication.shared.mainWindow?.rootViewController else { return }
        if on, registration == nil {
            registration = root.registerSceneAccessory(.externalNonInteractive(sceneConfiguration: OutputScene.configuration(.windowExternalDisplayNonInteractive)))
        } else if !on, let r = registration as? UISceneAccessoryRegistration {
            root.unregisterSceneAccessory(r)
            registration = nil
        }
    }

    fileprivate func connected(_ s: UIWindowScene) {
        scene = s
        if wanted { show(on: s) }
    }

    fileprivate func disconnected(_ s: UIScene) {
        guard s === scene else { return }
        scene = nil
        let was = isOn
        close()
        if was && wanted { model?.say(tr("Màn hình ngoài đã ngắt. Cắm lại sẽ tự hiện.", "The external display was disconnected. It will resume when you reconnect it.")) }
    }

    private func show(on scene: UIWindowScene) {
        guard window == nil, let model else { return }
        let w = UIWindow(windowScene: scene), c = UIViewController(), v = OutputView(model: model, place: strip)
        c.view = v
        w.backgroundColor = .black
        w.rootViewController = c
        w.isHidden = false
        window = w
        view = v
        model.refresh()
    }

    private func close() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        view = nil
        shown = nil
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

final class OutputScene: UIResponder, UIWindowSceneDelegate {
    static func configuration(_ role: UISceneSession.Role) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: role)
        c.delegateClass = OutputScene.self
        return c
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let s = scene as? UIWindowScene { OutputController.current?.connected(s) }
    }

    func sceneDidDisconnect(_ scene: UIScene) { OutputController.current?.disconnected(scene) }
}

final class OutputView: UIView {
    private let canvas: PhotoCanvas
    private let model: AppModel
    private var strip: UIHostingController<OutputStrip>?
    private var stripWidth: CGFloat = 0
    var place: StripPlace { didSet { if place != oldValue { setNeedsLayout() } } }

    init(model: AppModel, place: StripPlace) {
        self.model = model
        self.place = place
        canvas = PhotoCanvas(engine: model.engine, channel: .output, inset: 0)
        super.init(frame: .zero)
        backgroundColor = .black
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard place == .left || place == .right else {
            strip?.view.removeFromSuperview()
            strip = nil
            canvas.frame = bounds
            return
        }
        let w = min(max(bounds.width * 0.09, 110), 240).rounded()
        if strip == nil || stripWidth != w {
            strip?.view.removeFromSuperview()
            let s = UIHostingController(rootView: OutputStrip(model: model, width: w))
            s.view.backgroundColor = .black
            addSubview(s.view)
            strip = s
            stripWidth = w
        }
        let onLeft = place == .left
        strip?.view.frame = CGRect(x: onLeft ? 0 : bounds.width - w, y: 0, width: w, height: bounds.height)
        canvas.frame = CGRect(x: onLeft ? w : 0, y: 0, width: bounds.width - w, height: bounds.height)
    }
}

struct OutputMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var output = model.output
        Menu {
            Section(output.wanted && !output.isOn ? tr("Đang chờ màn hình ngoài", "Waiting for an external display") : "") {
                Toggle(isOn: Binding(get: { output.wanted }, set: { _ in output.toggle() })) { Label(tr("Chỉ hiện ảnh trên màn hình ngoài", "Show only the photo on it"), systemImage: "play.display") }
            }
            Picker(tr("Nội dung", "Content"), selection: $output.mode) { ForEach(OutputMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            Picker(tr("Dải ảnh đã chụp", "Strip of shots"), selection: $output.strip) { ForEach([StripPlace.off, .left, .right]) { Text($0.title).tag($0) } }.pickerStyle(.inline)
        } label: { BarLabel(title: tr("Màn hình ngoài", "External Display"), icon: output.isOn ? "play.display" : "display.2") }
    }
}
#endif
