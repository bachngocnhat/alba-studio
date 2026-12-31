#if os(iOS)
import AlbaCore
import PhotosUI
import SwiftUI

/// The usual text of the iPad is made for reading (17 points) and is too big beside a photo. Every screen takes it
/// two steps down (14 to 15 points), so sheets and lists match the tool panel. Someone who chose bigger text in Settings still gets it bigger here.
struct WorkText: ViewModifier {
    @Environment(\.dynamicTypeSize) private var chosen
    func body(content: Content) -> some View {
        let sizes = DynamicTypeSize.allCases
        content.dynamicTypeSize(sizes[max((sizes.firstIndex(of: chosen) ?? 3) - 2, 0)])
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The app is laid out for the wide side of the iPad, and for the iPhone held upright.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Device.isPhone ? .portrait : .landscape }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive, !Device.isPhone { return OutputScene.configuration(session.role) }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

@main
struct AlbaStudioApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group { if Device.isPhone { PhoneMainView() } else { PadMainView() } }
                .id(model.language)
                .environment(model)
                .modifier(ControlTint())
                .modifier(WorkText())
                .onAppear {
                    model.start()
                    #if DEBUG
                    if let list = ProcessInfo.processInfo.environment["ALBA_OPEN"] { model.importFiles(list.split(separator: ":").map { URL(fileURLWithPath: String($0)) }) }
                    #endif
                }
                .onOpenURL { model.open([$0]) }
        }
        .commands { AlbaCommands(model: model) }
    }
}

struct PadMainView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var samples: [PhotosPickerItem] = []
    @State private var showSessions = false

    var body: some View {
        @Bindable var model = model
        Group {
            GeometryReader { g in
                // The app stays in landscape. Only a window made narrow by the user has no room for the panel at the side.
                let stacked = g.size.width < 700
                VStack(spacing: 0) {
                    TopBar(showSessions: $showSessions, compact: g.size.width < 900)
                    Divider()
                    if stacked {
                        VStack(spacing: 0) {
                            CenterView()
                            Divider()
                            ToolPanel(stacked: true).frame(height: model.panelHidden ? nil : max(g.size.height * 0.42, 300))
                        }
                    } else {
                        HStack(spacing: 0) {
                            if model.panelOnLeft { ToolPanel(); Divider() }
                            CenterView()
                            if !model.panelOnLeft { Divider(); ToolPanel() }
                        }
                    }
                }
            }
            .background(KeyCatcher(model: model))
            .background(GeometryReader { g in Color.clear.onChange(of: g.size, initial: true) { _, _ in DispatchQueue.main.async { Landscape.keep() } } })
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { _ in Landscape.keep() }
        }
        .photosPicker(isPresented: $model.pickPhotos, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await model.addPicked(items) }
        }
        .dropDestination(for: PickedPhoto.self) { photos, _ in
            model.importFiles(photos.map(\.url))
            return true
        }
        .sheet(isPresented: $model.showExport) { ExportSheet() }
        .sheet(isPresented: $model.showSession) { SessionSheet() }
        .sheet(isPresented: $showSessions) { SessionList() }
        .fullScreenCover(item: $model.collage) { CollageSheet(editor: $0) }
        .alert(tr("Có ảnh đã được sửa riêng", "Some photos have their own edits"), isPresented: $model.pasteWarning) {
            Button(tr("Ghi đè chỉnh sửa", "Overwrite Edits"), role: .destructive) { model.pasteEdits(confirmed: true) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(tr("Dán sẽ thay chỉnh sửa hiện có của các ảnh đang chọn. Bạn vẫn hoàn tác được.", "Pasting replaces the current edits on the selected photos. You can undo it.")) }
        .alert(RemoveText.title(model.removing.count), isPresented: $model.removeWarning) {
            Button(RemoveText.button(model.removing.count)) { model.removeSelected(model.removing) }
            Button(tr("Bỏ và xóa file", "Remove and Delete Files"), role: .destructive) { model.removeSelected(model.removing, deleting: true) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(RemoveText.note) }
        .background {
            // One view can hold only one photo picker.
            Color.clear.photosPicker(isPresented: $model.pickSamples, selection: $samples, matching: .images, preferredItemEncoding: .current)
                .onChange(of: samples) { _, items in
                    guard !items.isEmpty else { return }
                    samples = []
                    Task { await model.learnPicked(items) }
                }
        }
        .onChange(of: model.export.running || (model.camera.state == .ready && model.session.shots > 0) || model.output.isOn, initial: true) { _, busy in
            UIApplication.shared.isIdleTimerDisabled = busy
        }
    }
}

/// Every saved session, with how much room it takes.
struct SessionList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var details: [URL: String] = [:]
    @State private var deleting: URL?

    var body: some View {
        NavigationStack {
            List {
                Section(tr("Đang mở", "Open now")) { row(model.session.folderURL) }
                Section(tr("Đã lưu", "Saved")) {
                    if model.savedSessions.isEmpty { Text(tr("Chưa có phiên nào khác", "No other sessions yet")).foregroundStyle(.secondary) }
                    ForEach(model.savedSessions, id: \.self) { u in
                        Button { model.openSession(u); dismiss() } label: { row(u) }
                            .tint(.primary)
                            .swipeActions { Button(tr("Xóa", "Delete"), systemImage: "trash") { deleting = u }.tint(.red) }
                            .contextMenu { Button(tr("Xóa phiên…", "Delete Session…"), systemImage: "trash", role: .destructive) { deleting = u } }
                    }
                }
            }
            .navigationTitle(tr("Phiên chụp", "Sessions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Xong", "Done")) { dismiss() } } }
            .alert(tr("Xóa phiên này?", "Delete this session?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { u in
                Button(tr("Xóa", "Delete"), role: .destructive) { model.deleteSession(u) }
                Button(tr("Hủy", "Cancel"), role: .cancel) {}
            } message: { u in
                Text(tr("Ảnh, chỉnh sửa và ảnh đã xuất trong “\(u.lastPathComponent)” sẽ mất hẳn. Ảnh trong thư viện Ảnh không bị ảnh hưởng.", "The photos, edits and exports in “\(u.lastPathComponent)” will be gone for good. Your photo library is not affected."))
            }
        }
        .task(id: model.savedSessions) {
            for u in [model.session.folderURL] + model.savedSessions where details[u] == nil {
                details[u] = await Task.detached { Self.detail(u) }.value
            }
        }
    }

    private func row(_ u: URL) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(u.lastPathComponent)
            Text(details[u] ?? " ").font(.footnote).foregroundStyle(.secondary)
        }
    }

    nonisolated private static func detail(_ u: URL) -> String {
        let count = (try? Session.load(u))?.photos.count ?? 0
        let files = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
        let size = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return tr("\(count) ảnh, \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))", "Photos: \(count), \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
    }
}
#endif
