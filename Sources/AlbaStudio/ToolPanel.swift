import SwiftUI
import AlbaCore

struct ToolPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 0) {
            if model.panelOnLeft { rail; Divider(); content } else { content; Divider(); rail }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var rail: some View {
        VStack(spacing: 4) {
            ForEach(Tool.allCases) { t in
                Button { model.tool = t } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 18)).frame(height: 22)
                        Text(t.title).font(.system(size: 10))
                    }
                    .frame(width: 64, height: 52)
                    .foregroundStyle(model.tool == t ? Color.accentColor : Color.primary.opacity(0.75))
                    .background(model.tool == t ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.title)
                .accessibilityAddTraits(model.tool == t ? .isSelected : [])
            }
            Spacer()
        }
        .padding(6)
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.tool != .camera {
                LiveHistogram().frame(height: 84).padding(12)
            }
            if ![.camera, .info].contains(model.tool) { TargetBar().padding(.horizontal, 12).padding(.top, 0).padding(.bottom, 10); Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch model.tool {
                    case .camera: CameraPanel()
                    case .light: LightPanel()
                    case .preset: PresetPanel()
                    case .effects: EffectsPanel()
                    case .crop: CropPanel()
                    case .frame: FramePanel()
                    case .info: InfoPanel()
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if ![.camera, .info].contains(model.tool) { Divider(); EditActions().padding(10) }
        }
        .frame(width: 292)
    }
}

struct TargetBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Picker("Áp dụng cho", selection: $model.editingDefaults) {
            Text(model.selection.count > 1 ? "\(model.selection.count) ảnh đã chọn" : "Ảnh này").tag(false)
            Text("Ảnh chụp mới").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help("Chỉnh ảnh đang chọn, hoặc đặt sẵn cho ảnh chụp sau này")
    }
}

struct EditActions: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Button("Chép", systemImage: "doc.on.doc") { model.copyEdits() }.disabled(model.photo == nil)
            Button("Dán", systemImage: "doc.on.clipboard") { model.pasteEdits() }.disabled(model.clipboard == nil)
            Spacer()
            Menu {
                Button("Dùng cho ảnh chụp mới") { model.useForNew() }.disabled(model.photo == nil)
                Button("Đặt lại chỉnh sửa") { model.resetEdits() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Thao tác khác")
        }
        .controlSize(.small)
    }
}

struct LiveHistogram: View {
    @Environment(AppModel.self) private var model
    var body: some View { HistogramView(histogram: model.histogram) }
}

struct HistogramView: View {
    let histogram: Histogram
    var body: some View {
        Canvas { ctx, size in
            for (values, color) in [(histogram.red, Color.red), (histogram.green, .green), (histogram.blue, .blue)] {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in values.enumerated() {
                    p.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1), y: size.height * (1 - CGFloat(v.squareRoot()))))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                ctx.fill(p, with: .color(color.opacity(0.42)))
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) {
            HStack {
                if histogram.clippedShadows > 0.005 { mark(histogram.clippedShadows, "thiếu", .blue) }
                Spacer()
                if histogram.clippedHighlights > 0.005 { mark(histogram.clippedHighlights, "cháy", .red) }
            }.padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        .accessibilityLabel("Biểu đồ sáng tối")
    }
    private func mark(_ v: Double, _ text: String, _ color: Color) -> some View {
        Label(String(format: "%.0f%% %@", max(v * 100, 1), text), systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 9, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 4).padding(.vertical, 2).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct Group2<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
    }
}

struct SliderRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let path: WritableKeyPath<EditSettings, Double>
    var range: ClosedRange<Double> = -100...100
    var reset = 0.0
    var format = "%+.0f"
    var body: some View {
        SliderFace(title: title, value: model.live.settings[keyPath: path], range: range, reset: reset, format: format) { v in
            model.edit(title) { $0[keyPath: path] = v }
        }
        .equatable()
    }
}

struct SliderFace: View, Equatable {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let reset: Double
    let format: String
    let set: (Double) -> Void

    nonisolated static func == (a: SliderFace, b: SliderFace) -> Bool {
        a.title == b.title && a.value == b.value && a.range == b.range
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(value == reset && reset == 0 ? "0" : String(format: format, value)).monospacedDigit()
                    .foregroundStyle(value == reset ? .secondary : .primary)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { set(reset) }
            .help("Bấm đúp để đặt lại")
            Slider(value: Binding(get: { value }, set: set), in: range).controlSize(.small).accessibilityLabel(title)
        }
        .font(.callout)
    }
}

struct AutoRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: model.binding(\.autoEnabled)) { Label("Tự chỉnh sáng và màu", systemImage: "wand.and.stars") }.toggleStyle(.switch)
            if model.settings.autoEnabled, !model.usesDefaults, let a = model.photo?.analysis?.auto {
                Text(String(format: "Auto: sáng %+.2f, vùng sáng %+.0f, vùng tối %+.0f, tương phản %+.0f", a.exposure, a.highlights, a.shadows, a.contrast))
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.usesDefaults { Text("Mỗi ảnh mới được tính riêng.").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct LightPanel: View {
    var body: some View {
        AutoRow()
        Group2(title: "Ánh sáng") {
            SliderRow(title: "Độ sáng", path: \.manual.exposure, range: -4...4, format: "%+.2f")
            SliderRow(title: "Tương phản", path: \.manual.contrast)
            SliderRow(title: "Vùng sáng", path: \.manual.highlights)
            SliderRow(title: "Vùng tối", path: \.manual.shadows)
            SliderRow(title: "Điểm trắng", path: \.manual.whites)
            SliderRow(title: "Điểm đen", path: \.manual.blacks)
        }
        Group2(title: "Màu") {
            SliderRow(title: "Lạnh – ấm", path: \.manual.temperature)
            SliderRow(title: "Xanh lá – hồng", path: \.manual.tint)
            SliderRow(title: "Rực màu nhạt", path: \.manual.vibrance)
            SliderRow(title: "Bão hòa", path: \.manual.saturation)
        }
    }
}

struct PresetPanel: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var renaming: Preset?
    @State private var name = ""

    var body: some View {
        HStack {
            Button("Nhập…", systemImage: "square.and.arrow.down") { model.importPresets() }
            Button("Lưu từ ảnh…", systemImage: "plus") { name = ""; naming = true }.disabled(model.photo == nil)
        }
        if model.settings.presetID != nil {
            VStack(alignment: .leading, spacing: 10) {
                SliderRow(title: "Độ mạnh", path: \.presetAmount, range: 0...1.5, reset: 1, format: "%.2f")
                Picker("Khi trùng với Auto", selection: model.binding(\.presetReplacesAuto)) {
                    Text("Cộng thêm").tag(false)
                    Text("Preset thay Auto").tag(true)
                }.font(.callout)
            }
        }
        VStack(alignment: .leading, spacing: 2) {
            row(nil)
            ForEach(groups, id: \.0) { g in
                Text(g.0).font(.caption).foregroundStyle(.secondary).padding(.top, 10).padding(.bottom, 2)
                ForEach(g.1) { row($0) }
            }
        }
        .alert("Lưu preset mới", isPresented: $naming) {
            TextField("Tên preset", text: $name)
            Button("Lưu") { model.savePreset(named: name) }
            Button("Hủy", role: .cancel) {}
        }
        .alert("Đổi tên preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
            TextField("Tên preset", text: $name)
            Button("Đổi tên") { model.rename(p, to: name) }
            Button("Hủy", role: .cancel) {}
        }
    }

    private var groups: [(String, [Preset])] {
        var out: [(String, [Preset])] = []
        for p in model.presets {
            if let i = out.firstIndex(where: { $0.0 == p.group }) { out[i].1.append(p) } else { out.append((p.group, [p])) }
        }
        return out
    }

    private func row(_ p: Preset?) -> some View {
        let on = model.settings.presetID == p?.id
        return Button { model.edit("preset") { $0.presetID = p?.id; $0.presetAmount = 1 } } label: {
            HStack {
                Image(systemName: p == nil ? "circle.slash" : p?.lutFile != nil ? "cube" : "camera.filters").foregroundStyle(on ? Color.accentColor : .secondary).frame(width: 18)
                Text(p?.name ?? "Không dùng preset").lineLimit(1)
                Spacer()
                if let p, !p.ignored.isEmpty { Image(systemName: "info.circle").foregroundStyle(.secondary).help("Không hỗ trợ: " + p.ignored.joined(separator: ", ")) }
                if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(on ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let p, !p.builtIn {
                Button("Đổi tên…") { name = p.name; renaming = p }
                Button("Xóa preset", role: .destructive) { model.delete(p) }
            }
        }
    }
}

struct EffectsPanel: View {
    var body: some View {
        Group2(title: "Hạt phim") {
            SliderRow(title: "Lượng hạt", path: \.manual.grain, range: 0...100, format: "%.0f")
            SliderRow(title: "Cỡ hạt", path: \.manual.grainSize, range: 5...100, reset: 25, format: "%.0f")
        }
        Group2(title: "Mờ và nét") {
            SliderRow(title: "Làm mờ", path: \.blur, range: 0...100, format: "%.0f")
            SliderRow(title: "Làm nét", path: \.manual.sharpness, range: 0...100, format: "%.0f")
            SliderRow(title: "Kết cấu", path: \.manual.texture)
            SliderRow(title: "Độ trong", path: \.manual.clarity)
        }
        Group2(title: "Không khí") {
            SliderRow(title: "Khử sương", path: \.manual.dehaze)
            SliderRow(title: "Tối góc", path: \.manual.vignette)
        }
    }
}

struct CropPanel: View {
    @Environment(AppModel.self) private var model
    private let ratios: [(String, Double, Double)] = [("Gốc", 0, 0), ("1:1", 1, 1), ("4:5", 4, 5), ("5:4", 5, 4), ("2:3", 2, 3), ("3:2", 3, 2), ("3:4", 3, 4), ("4:3", 4, 3), ("9:16", 9, 16), ("16:9", 16, 9)]
    var body: some View {
        let s = model.settings
        Group2(title: "Cân đường chân trời") {
            Picker("Cân ngang", selection: model.binding(\.levelMode)) {
                Text("Tắt").tag(LevelMode.off)
                Text("Tự động").tag(LevelMode.auto)
                Text("Tự xoay").tag(LevelMode.manual)
            }.pickerStyle(.segmented).labelsHidden()
            if s.levelMode == .manual { SliderRow(title: "Góc xoay", path: \.manualAngle, range: -15...15, format: "%+.1f°") }
            if s.levelMode == .auto && !model.usesDefaults { levelNote }
        }
        Group2(title: "Tỉ lệ") {
            if s.frame.kind == .png {
                Text("Ảnh đang tự cắt theo ô của khung PNG.").font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(ratios, id: \.0) { r in
                        let on = s.crop.ratioWidth == r.1 && s.crop.ratioHeight == r.2
                        Button { set(r.1, r.2) } label: {
                            Text(r.0).font(.callout).frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(on ? Color.accentColor.opacity(0.2) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.accentColor : Color(nsColor: .separatorColor)))
                        }.buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("Tự nhập")
                    TextField("Rộng", value: model.binding(\.crop.ratioWidth), format: .number)
                    Text(":")
                    TextField("Cao", value: model.binding(\.crop.ratioHeight), format: .number)
                }.font(.callout).textFieldStyle(.roundedBorder)
            }
            SliderRow(title: "Phóng khung cắt", path: \.crop.zoom, range: 1...4, reset: 1, format: "%.2f×")
            Text("Kéo trên ảnh để đổi vị trí cắt.").font(.caption).foregroundStyle(.secondary)
            if s.crop.offsetX != 0 || s.crop.offsetY != 0 {
                Button("Đưa về giữa") { model.edit("center") { $0.crop.offsetX = 0; $0.crop.offsetY = 0 } }.controlSize(.small)
            }
        }
    }

    private func set(_ w: Double, _ h: Double) {
        model.edit("ratio") { $0.crop.ratioWidth = w; $0.crop.ratioHeight = h; $0.crop.offsetX = 0; $0.crop.offsetY = 0 }
    }

    @ViewBuilder private var levelNote: some View {
        if let a = model.photo?.analysis {
            if let d = a.detectedAngle, a.levelConfident {
                Text(String(format: "Đã xoay %.1f°.", d)).font(.callout).foregroundStyle(.secondary)
            } else if let d = a.detectedAngle, abs(d) >= 0.5 {
                Text(String(format: "Có thể lệch %.1f°, nhưng chưa đủ chắc để tự xoay.", abs(d))).font(.callout)
                Button("Xoay theo gợi ý") { model.edit("suggest") { $0.levelMode = .manual; $0.manualAngle = min(max(d, -15), 15) } }.controlSize(.small)
            } else { Text("Không thấy đường chân trời bị lệch.").font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct FramePanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.settings
        Group2(title: "Kiểu khung") {
            Picker("Kiểu khung", selection: kind) {
                Text("Không").tag(FrameKind.none)
                Text("Viền").tag(FrameKind.border)
                Text("Polaroid").tag(FrameKind.polaroid)
                Text("PNG").tag(FrameKind.png)
            }.pickerStyle(.segmented).labelsHidden()
        }
        if s.frame.kind == .border || s.frame.kind == .polaroid {
            SliderRow(title: "Độ dày", path: \.frame.width, range: 1...15, reset: 4, format: "%.1f%%")
            ColorPicker("Màu viền", selection: color, supportsOpacity: false)
        }
        if s.frame.kind == .png {
            Text("Ảnh tự cắt vừa vùng trong suốt của khung.").font(.callout).foregroundStyle(.secondary)
            ForEach(model.frames) { f in
                let on = s.frame.templateID == f.id
                Button { model.edit("frame") { $0.frame.templateID = f.id } } label: {
                    HStack {
                        if let i = NSImage(contentsOf: model.frameStore.url(f)) { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(width: 44, height: 44) }
                        Text(f.name).lineLimit(1)
                        Spacer()
                        if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .padding(6)
                    .background(on ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { Button("Xóa khung", role: .destructive) { model.delete(f) } }
            }
            Button("Thêm khung PNG…", systemImage: "plus") { model.importFrame() }
        }
    }

    private var kind: Binding<FrameKind> {
        Binding(get: { model.settings.frame.kind }, set: { k in
            model.edit("frameKind") {
                $0.frame.kind = k
                if k == .png && $0.frame.templateID == nil { $0.frame.templateID = model.frames.first?.id }
            }
        })
    }

    private var color: Binding<Color> {
        Binding(get: { Color(cgColor: CGColor(srgbRed: part(0), green: part(1), blue: part(2), alpha: 1)) }, set: { c in
            guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
            let hex = String(format: "%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
            model.edit("frameColor") { $0.frame.colorHex = hex }
        })
    }
    private func part(_ i: Int) -> CGFloat {
        let v = Int(model.settings.frame.colorHex, radix: 16) ?? 0xFFFFFF
        return CGFloat(v >> (16 - i * 8) & 255) / 255
    }
}

struct InfoRow: View {
    let title: String
    let value: String?
    var body: some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Text(value).multilineTextAlignment(.trailing).monospacedDigit().textSelection(.enabled)
            }.font(.callout)
        }
    }
}

struct InfoPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let p = model.photo {
            let i = p.info
            Group2(title: "Ảnh") {
                InfoRow(title: "Tên file", value: p.name)
                InfoRow(title: "Tên gốc", value: p.originalName == p.name ? nil : p.originalName)
                InfoRow(title: "Ngày giờ chụp", value: i.captured?.formatted(date: .numeric, time: .standard))
                InfoRow(title: "Kích thước", value: i.width > 0 ? "\(i.width) × \(i.height)" : nil)
                InfoRow(title: "Dung lượng", value: ByteCountFormatter.string(fromByteCount: i.fileSize, countStyle: .file))
                InfoRow(title: "Sao lưu", value: ["none": "Không", "pending": "Đang chép", "done": "Đã xong", "failed": "Lỗi"][p.backup.rawValue])
            }
            Group2(title: "Máy và thông số") {
                InfoRow(title: "Máy ảnh", value: i.camera)
                InfoRow(title: "Ống kính", value: i.lens)
                InfoRow(title: "Tốc độ", value: i.shutterText)
                InfoRow(title: "Khẩu độ", value: i.aperture.map { String(format: "f/%g", $0) })
                InfoRow(title: "ISO", value: i.iso.map(String.init))
                InfoRow(title: "Tiêu cự", value: i.focalLength.map { String(format: "%g mm", $0) })
                if i.camera == nil && i.iso == nil { Text("Ảnh này không kèm thông số chụp.").font(.callout).foregroundStyle(.secondary) }
            }
            Button("Hiện trong Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
        } else { Text("Chọn một ảnh để xem thông tin.").foregroundStyle(.secondary) }
    }
}

struct CameraPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        let cam = model.camera, s = cam.status
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: cam.state == .ready ? "camera.fill" : "camera").font(.title2).foregroundStyle(cam.state == .ready ? Color.green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cam.current == nil ? "Chưa có máy ảnh" : s.model).font(.headline)
                    Text(stateText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if cam.state == .ready {
                Button { Task { await cam.shoot() } } label: {
                    Label(cam.shooting ? "Đang chụp…" : "Chụp", systemImage: "camera.shutter.button").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(cam.shooting)
            }
            if cam.state == .needsRemoteMode {
                Text("Trên máy Sony: Menu → Mạng/USB → Chế độ kết nối USB → PC Remote (Điều khiển từ PC). Rồi rút và cắm lại dây.").font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            let others = cam.devices.filter { $0 !== cam.current }
            if !others.isEmpty {
                Menu("Chọn thiết bị khác") { ForEach(others, id: \.self) { d in Button(d.name ?? "Thiết bị") { cam.connect(d) } } }.font(.callout)
            }
        }
        if cam.current != nil {
            Group2(title: "Thông tin máy") {
                InfoRow(title: "Pin", value: s.battery.map { "\($0)%" })
                InfoRow(title: "Tốc độ", value: s.shutter)
                InfoRow(title: "Khẩu độ", value: s.aperture)
                InfoRow(title: "ISO", value: s.iso)
                InfoRow(title: "Bù sáng", value: s.compensation)
                InfoRow(title: "Ống kính", value: model.session.photos.last { $0.source == .camera }?.info.lens)
                InfoRow(title: "Còn chụp được", value: s.remainingShots.map { "\($0) ảnh" })
                InfoRow(title: "Hãng", value: s.maker)
                InfoRow(title: "Firmware", value: s.firmware)
                InfoRow(title: "Số máy", value: s.serial)
            }
        }
        Group2(title: "Phiên chụp") {
            InfoRow(title: "Tên", value: model.session.name)
            InfoRow(title: "Số shot", value: "\(model.session.shots)")
            InfoRow(title: "Tạo lúc", value: model.session.created.formatted(date: .numeric, time: .shortened))
            LabeledContent("Tên file") {
                TextField("Mẫu tên", text: $model.session.namePattern).textFieldStyle(.roundedBorder).onSubmit { model.saveSoon() }
            }.font(.callout).help("Dùng {phien} {ngay} {gio} {so} {goc}")
        }
        Group2(title: "Nhận ảnh từ thư mục") {
            folder(model.watching?.path, on: "Đang theo dõi", off: "Ảnh mới trong thư mục sẽ tự vào phiên.", icon: "folder.badge.gearshape") {
                if let u = model.chooseFolder("Theo dõi") { model.watch(u) }
            } clear: { model.watch(nil) }
        }
        Group2(title: "Sao lưu") {
            folder(model.session.backupFolder, on: "Đang chép sang", off: "Chép thêm một bản ảnh gốc sang ổ khác.", icon: "externaldrive") {
                if let u = model.chooseFolder("Sao lưu vào đây") { model.setBackup(u) }
            } clear: { model.setBackup(nil) }
            if model.session.photos.contains(where: { $0.backup == .failed }) {
                Button("Thử sao lưu lại", systemImage: "arrow.clockwise") { model.retryBackup() }.controlSize(.small)
            }
        }
    }

    private var stateText: String {
        switch model.camera.state {
        case .searching: "Cắm dây USB và bật máy"
        case .connecting: "Đang kết nối…"
        case .ready: "Đã kết nối"
        case .needsRemoteMode: "Cần bật PC Remote"
        case let .failed(m): m
        }
    }

    @ViewBuilder private func folder(_ path: String?, on: String, off: String, icon: String, pick: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        if let path {
            Label("\(on) \((path as NSString).lastPathComponent)", systemImage: icon).font(.callout).help(path)
            HStack { Button("Đổi…", action: pick); Button("Tắt", action: clear) }.controlSize(.small)
        } else {
            Text(off).font(.callout).foregroundStyle(.secondary)
            Button("Chọn thư mục…", systemImage: icon, action: pick)
        }
    }
}
