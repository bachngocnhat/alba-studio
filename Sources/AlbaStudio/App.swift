import SwiftUI
import AlbaCore

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { model?.importFiles(urls) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { model.map(QuitGuard.mayQuit) ?? true } ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { model?.save() } }
}

@main
struct AlbaStudioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Alba Studio", id: "main") {
            MainView()
                .id(model.language)
                .environment(model)
                .modifier(ControlTint())
                .frame(minWidth: 980, minHeight: 620)
                .background(CloseButtonGuard())
                .onAppear {
                    delegate.model = model
                    model.start()
                    #if DEBUG
                    SelfCheck.runIfRequested(model)
                    #endif
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands { AlbaCommands(model: model) }
    }
}
#endif

/// The menus and their keys. On the iPad they appear with a keyboard connected.
struct AlbaCommands: Commands {
    let model: AppModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(tr("Phiên chụp mới…", "New Session…")) { model.showSession = true }.keyboardShortcut("n")
            Button(tr("Thêm ảnh…", "Add Photos…")) { model.chooseFiles() }.keyboardShortcut("o")
            Button(tr("Ghép ảnh…", "Collage…")) { model.startCollage() }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model.session.photos.count < 2)
            Button(tr("Xuất ảnh…", "Export…")) { model.showExport = true }.keyboardShortcut("e").disabled(model.session.photos.isEmpty)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(tr("Hoàn tác", "Undo")) { model.undo() }.keyboardShortcut("z")
            Button(tr("Làm lại", "Redo")) { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandMenu(tr("Ảnh", "Photo")) {
            Button(tr("Chụp", "Shoot")) { Task { await model.camera.shoot() } }.keyboardShortcut("t")
            Divider()
            Button(tr("Chép chỉnh sửa", "Copy Edits")) { model.copyEdits() }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button(tr("Dán chỉnh sửa", "Paste Edits")) { model.pasteEdits() }.keyboardShortcut("v", modifiers: [.command, .shift])
            Button(tr("Khớp màu theo ảnh đang xem", "Match Selected to This Photo")) { model.matchSelected() }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(!model.canMatch)
            Button(tr("Chọn tất cả ảnh", "Select All Photos")) { model.selectAll() }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button(tr("Bỏ khỏi phiên… (phím Delete)", "Remove from Session… (Delete key)")) { model.askToRemove() }.disabled(model.photo == nil)
            Divider()
            Button(tr("Ảnh trước", "Previous Photo")) { model.movePhoto(123) }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button(tr("Ảnh sau", "Next Photo")) { model.movePhoto(124) }.keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Button(tr("Phóng 100%", "Zoom to 100%")) { model.actualSize.toggle() }.keyboardShortcut("1")
            Button(tr("Phóng to", "Zoom In")) { model.zoomStep(1) }.keyboardShortcut("=")
            Button(tr("Thu nhỏ", "Zoom Out")) { model.zoomStep(-1) }.keyboardShortcut("-")
            Button(tr("Vừa khung", "Fit")) { model.actualSize = false }.keyboardShortcut("0")
            Button(tr("Xem ảnh gốc", "Show Original")) { model.showOriginal.toggle() }.keyboardShortcut("b")
            Button(tr("Chia đôi trước/sau", "Split Before/After")) { model.toggleCompare(.split) }.keyboardShortcut("\\")
            Button(tr("Trước/sau cạnh nhau", "Before/After Side by Side")) { model.toggleCompare(.side) }.keyboardShortcut("\\", modifiers: [.command, .shift])
            Button(tr("Cảnh báo cháy/thiếu sáng", "Clipping Warning")) { model.showClipping.toggle() }.keyboardShortcut("j")
        }
    }
}
