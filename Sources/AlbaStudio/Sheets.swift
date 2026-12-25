import SwiftUI
import AlbaCore

struct SessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = AppModel.defaultName
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Phiên chụp mới").font(.title2.bold())
            TextField("Tên phiên", text: $name).textFieldStyle(.roundedBorder).onSubmit(create)
            Text("Preset, khung và chỗ sao lưu của phiên hiện tại được giữ lại.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Hủy", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Tạo phiên", action: create).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 400)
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
            Text("Xuất ảnh").font(.title2.bold()).padding([.horizontal, .top], 20)
            Form {
                Picker("Ảnh", selection: $all) {
                    Text("Đang chọn (\(model.targets.count))").tag(false)
                    Text("Cả phiên (\(model.session.photos.count))").tag(true)
                }
                Picker("Định dạng", selection: $model.exportOptions.format) {
                    Text("JPEG").tag(ExportFormat.jpeg)
                    Text("TIFF 16-bit").tag(ExportFormat.tiff)
                }
                if model.exportOptions.format == .jpeg {
                    LabeledContent("Chất lượng") {
                        HStack { Slider(value: $model.exportOptions.quality, in: 0.5...1); Text("\(Int(model.exportOptions.quality * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing) }
                    }
                }
                Picker("Cạnh dài", selection: $model.exportOptions.longEdge) {
                    Text("Giữ nguyên").tag(0)
                    Text("4096 px").tag(4096)
                    Text("2048 px").tag(2048)
                    Text("1080 px").tag(1080)
                }
                Picker("Hệ màu", selection: $model.exportOptions.displayP3) {
                    Text("sRGB (đăng mạng, in)").tag(false)
                    Text("Display P3").tag(true)
                }
                TextField("Tên file", text: $model.exportOptions.pattern).help("Dùng {goc} {phien} {ngay} {gio} {so}")
                LabeledContent("Lưu vào") {
                    HStack { Text((folder ?? model.session.exports).lastPathComponent).lineLimit(1).help((folder ?? model.session.exports).path); Button("Đổi…") { folder = model.chooseFolder("Lưu vào đây") ?? folder } }
                }
                Toggle("Ghi file .xmp cạnh ảnh RAW để mở bằng Camera Raw", isOn: $model.exportOptions.writeSidecar)
                if model.exportOptions.writeSidecar { Toggle("Thay file .xmp đã có", isOn: $model.exportOptions.replaceSidecar) }
            }
            .formStyle(.grouped)
            .disabled(model.export.running)

            if model.export.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(model.export.done), total: Double(model.export.total)) { Text(model.export.running ? "Đang xuất \(model.export.done)/\(model.export.total)" : "Xong \(model.export.done - model.export.problems.count)/\(model.export.total) ảnh") }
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
                if let f = model.export.folder, !model.export.running { Button("Mở thư mục", systemImage: "folder") { NSWorkspace.shared.open(f) } }
                Spacer()
                Button("Đóng") { dismiss() }.keyboardShortcut(.cancelAction)
                if model.export.running { Button("Dừng") { model.cancelExport() } } else {
                    Button("Xuất \(ids.count) ảnh") { model.runExport(ids, to: folder ?? model.session.exports) }.keyboardShortcut(.defaultAction).disabled(ids.isEmpty)
                }
            }.padding(20)
        }
        .frame(width: 520)
        .onAppear { if !model.export.running { model.export = ExportProgress() } }
    }
}
