import SwiftUI
import AlbaCore

struct SessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = AppModel.defaultName
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Phiên chụp mới", "New Session")).font(.title2.bold())
            TextField(tr("Tên phiên", "Session name"), text: $name).textFieldStyle(.roundedBorder).onSubmit(create)
            Text(tr("Preset, khung và chỗ sao lưu của phiên hiện tại được giữ lại.", "The current preset, frame and backup location carry over.")).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(tr("Hủy", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Tạo phiên", "Create"), action: create).buttonStyle(AlbaButton(kind: .main)).keyboardShortcut(.defaultAction)
            }
        }.buttonStyle(AlbaButton()).padding(20).frame(width: 400)
    }
    private func create() { model.newSession(name); dismiss() }
}

struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var all = false
    @State private var folder: URL?

    var body: some View {
        @Bindable var model = model
        let ids = all ? model.session.photos.map(\.id) : model.targets
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Xuất ảnh", "Export")).font(.title2.bold()).padding([.horizontal, .top], 20)
            Form {
                Picker(tr("Ảnh", "Photo"), selection: $all) {
                    Text(tr("Đang chọn (\(model.targets.count))", "Selected (\(model.targets.count))")).tag(false)
                    Text(tr("Cả phiên (\(model.session.photos.count))", "Whole session (\(model.session.photos.count))")).tag(true)
                }
                Picker(tr("Định dạng", "Format"), selection: $model.exportOptions.format) {
                    Text("JPEG").tag(ExportFormat.jpeg)
                    Text("TIFF 16-bit").tag(ExportFormat.tiff)
                }
                if model.exportOptions.format == .jpeg {
                    LabeledContent(tr("Chất lượng", "Quality")) {
                        HStack { AlbaSlider(title: tr("Chất lượng", "Quality"), value: model.exportOptions.quality, range: 0.5...1) { model.exportOptions.quality = $0 }; Text("\(Int(model.exportOptions.quality * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing) }
                    }
                }
                Picker(tr("Cạnh dài", "Long edge"), selection: $model.exportOptions.longEdge) {
                    Text(tr("Giữ nguyên", "Original size")).tag(0)
                    Text("4096 px").tag(4096)
                    Text("2048 px").tag(2048)
                    Text("1080 px").tag(1080)
                }
                Picker(tr("Hệ màu", "Color space"), selection: $model.exportOptions.displayP3) {
                    Text(tr("sRGB (đăng mạng, in)", "sRGB (web, print)")).tag(false)
                    Text("Display P3").tag(true)
                }
                TextField(tr("Tên file", "File name"), text: $model.exportOptions.pattern).help(tr("Dùng {goc} {phien} {ngay} {gio} {so}", "Use {original} {session} {date} {time} {number}"))
                HStack {
                    Text(tr("Lưu vào", "Save to"))
                    Spacer()
                    Text((folder ?? model.session.exports).lastPathComponent).lineLimit(1).foregroundStyle(.secondary).help((folder ?? model.session.exports).path)
                    Button(tr("Đổi…", "Change…")) { folder = model.chooseFolder(tr("Lưu vào đây", "Save Here")) ?? folder }
                }
                Toggle(tr("Ghi file .xmp cạnh ảnh RAW để mở bằng Camera Raw", "Write an .xmp file next to each RAW for Camera Raw"), isOn: $model.exportOptions.writeSidecar)
                if model.exportOptions.writeSidecar { Toggle(tr("Thay file .xmp đã có", "Replace existing .xmp files"), isOn: $model.exportOptions.replaceSidecar) }
            }
            .formStyle(.grouped)
            .toggleStyle(AlbaSwitch())
            .disabled(model.export.running)

            if model.export.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(model.export.done), total: Double(model.export.total)) { Text(model.export.running ? tr("Đang xuất \(model.export.done)/\(model.export.total)", "Exporting \(model.export.done)/\(model.export.total)") : tr("Xong \(model.export.done - model.export.problems.count)/\(model.export.total) ảnh", "Finished \(model.export.done - model.export.problems.count)/\(model.export.total) photos")) }
                        .tint(Brand.primary)
                    let lines = model.export.problems.map { ($0, true) } + model.export.notes.map { ($0, false) }
                    if !lines.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading) { ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Label(l.0, systemImage: l.1 ? "xmark.octagon" : "info.circle").font(.callout) } }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 90)
                    }
                }.padding(.horizontal, 20)
            }
            HStack {
                if let f = model.export.folder, !model.export.running { Button(tr("Mở thư mục", "Open Folder"), systemImage: "folder") { NSWorkspace.shared.open(f) } }
                Spacer()
                Button(tr("Đóng", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                if model.export.running { Button(tr("Dừng", "Stop")) { model.cancelExport() } } else {
                    Button(tr("Xuất \(ids.count) ảnh", "Export (\(ids.count))")) { model.runExport(ids, to: folder ?? model.session.exports) }.buttonStyle(AlbaButton(kind: .main)).keyboardShortcut(.defaultAction).disabled(ids.isEmpty)
                }
            }.padding(20)
        }
        .buttonStyle(AlbaButton())
        .frame(width: 520)
        .onAppear { if !model.export.running { model.export = ExportProgress() } }
    }
}
