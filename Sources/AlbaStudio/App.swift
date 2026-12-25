import SwiftUI
import AlbaCore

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
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { model?.save() } }
}

@main
struct AlbaStudioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Alba Studio", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 620)
                .onAppear {
                    delegate.model = model
                    model.start()
                    #if DEBUG
                    SelfCheck.runIfRequested(model)
                    #endif
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Phiên chụp mới…") { model.showSession = true }.keyboardShortcut("n")
                Button("Thêm ảnh…") { model.chooseFiles() }.keyboardShortcut("o")
                Button("Xuất ảnh…") { model.showExport = true }.keyboardShortcut("e").disabled(model.session.photos.isEmpty)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Hoàn tác") { model.undo() }.keyboardShortcut("z")
                Button("Làm lại") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Ảnh") {
                Button("Chụp") { Task { await model.camera.shoot() } }.keyboardShortcut("t")
                Divider()
                Button("Chép chỉnh sửa") { model.copyEdits() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Dán chỉnh sửa") { model.pasteEdits() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Chọn tất cả ảnh") { model.selectAll() }.keyboardShortcut("a", modifiers: [.command, .shift])
                Divider()
                Button("Ảnh trước") { model.step(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Ảnh sau") { model.step(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Divider()
                Button("Phóng 100%") { model.actualSize.toggle() }.keyboardShortcut("1")
                Button("Xem ảnh gốc") { model.showOriginal.toggle() }.keyboardShortcut("b")
                Button("Cảnh báo cháy/thiếu sáng") { model.showClipping.toggle() }.keyboardShortcut("j")
            }
        }
    }
}
