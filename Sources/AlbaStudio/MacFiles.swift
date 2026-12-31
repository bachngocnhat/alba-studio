#if os(macOS)
import AlbaCore
import AppKit

/// The Mac's open panels. The iPad has its own versions in `iPad/PadFiles.swift`.
extension AppModel {
    func applyTheme() { NSApp.appearance = theme.appearance }

    func chooseFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.prompt = tr("Thêm ảnh", "Add Photos")
        if p.runModal() == .OK { importFiles(p.urls) }
    }

    func chooseFolder(_ prompt: String, then use: (URL) -> Void) {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = prompt
        if p.runModal() == .OK, let u = p.url { use(u) }
    }

    func importPresets() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.message = tr("Chọn preset .xmp, .dng hoặc LUT .cube", "Choose .xmp or .dng presets, or a .cube LUT")
        p.prompt = tr("Nhập", "Import")
        if p.runModal() == .OK { importPresets(p.urls) }
    }

    func learnPreset() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image]
        p.message = tr("Chọn một hoặc nhiều ảnh có cùng kiểu màu bạn thích. Càng nhiều ảnh, preset càng sát.", "Choose one or more photos that share the look you like. More photos give a closer preset.")
        p.prompt = tr("Tạo preset", "Create Preset")
        if p.runModal() == .OK { learnPreset(from: p.urls) }
    }

    func importFrame() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png]
        p.prompt = tr("Thêm khung", "Add Frame")
        if p.runModal() == .OK, let u = p.url { importFrame(u) }
    }
}
#endif
