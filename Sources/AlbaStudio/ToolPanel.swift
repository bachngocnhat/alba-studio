import SwiftUI
import AlbaCore

struct ToolPanel: View {
    @Environment(AppModel.self) private var model
    /// On a tall iPad screen the panel lies below the photo, with its buttons in a row.
    var stacked = false
    /// The width of the settings on the iPad. The Mac has its own.
    static let width: CGFloat = Device.isPad ? 308 : 292

    var body: some View {
        let open = !(Device.isPad && model.panelHidden)
        Group {
            if stacked {
                VStack(spacing: 0) { rail; if open { Divider(); content } }
            } else {
                HStack(spacing: 0) {
                    if model.panelOnLeft { rail; if open { Divider(); content } } else { if open { content; Divider() }; rail }
                }
            }
        }
        .background(Color(platform: .panel))
    }

    @ViewBuilder private var rail: some View {
        if stacked {
            HStack(spacing: 4) { ForEach(Tool.allCases) { button($0).frame(maxWidth: .infinity) } }.padding(6)
        } else {
            VStack(spacing: 4) {
                ForEach(Tool.allCases) { t in
                    if [.light, .crop, .info].contains(t) { Divider().frame(width: 40).padding(.vertical, 2) }
                    button(t)
                }
                Spacer()
            }
            .padding(6)
        }
    }

    private func button(_ t: Tool) -> some View {
        let on = model.tool == t
        return Button { choose(t) } label: {
            VStack(spacing: 4) {
                Image(systemName: t.icon).font(.system(size: 18)).frame(height: 22)
                Text(t.title).font(.system(size: 10)).lineLimit(1)
            }
            .frame(minWidth: stacked ? 40 : 64, maxWidth: stacked ? .infinity : 64)
            .frame(height: 52)
            .foregroundStyle(on ? Brand.selected : Color.primary.opacity(0.75))
            .modifier(SoftFill(on: on, radius: 8))
        }
        .buttonStyle(.plain)
        .help("\(t.title) (\(t.key))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ t: Tool) {
        // On the iPad a second tap folds the panel away and leaves more room for the photo.
        if Device.isPad { model.panelHidden = model.tool == t && !model.panelHidden }
        model.tool = t
    }

    private var content: some View {
        VStack(spacing: 0) {
            if stacked && model.tool != .camera {
                HStack(spacing: 12) {
                    LiveHistogram().frame(width: 200, height: 48)
                    if ![.camera, .info].contains(model.tool) { TargetBar() } else { Spacer() }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
            } else {
                if model.tool != .camera {
                    LiveHistogram().frame(height: 84).padding(12)
                }
                if ![.camera, .info].contains(model.tool) { TargetBar().padding(.horizontal, 12).padding(.top, 0).padding(.bottom, 10); Divider() }
            }
            ScrollViewReader { proxy in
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
                .frame(maxWidth: stacked ? 620 : .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: model.presetSteps) { _, _ in
                let id = model.presetRow
                DispatchQueue.main.async { proxy.scrollTo(id) }
            }
            }
            if ![.camera, .info].contains(model.tool) { Divider(); EditActions().padding(10) }
        }
        .buttonStyle(AlbaButton())
        .frame(width: stacked ? nil : Self.width)
    }
}

/// Shows where a photo's file is: in Finder, or in the Files app.
struct RevealButton: View {
    let url: URL
    var body: some View {
        Button(Device.words(tr("Hiện trong Finder", "Show in Finder"), pad: tr("Mở trong Tệp", "Open in Files")), systemImage: "folder") { FileViewer.reveal(url) }
    }
}

struct TargetBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Segments(title: tr("Áp dụng cho", "Apply to"), selection: $model.editingDefaults, items: [
            (model.selection.count > 1 ? tr("\(model.selection.count) ảnh đã chọn", "\(model.selection.count) selected") : tr("Ảnh này", "This photo"), false),
            (tr("Ảnh chụp mới", "New photos"), true)
        ])
        .help(tr("Chỉnh ảnh đang chọn, hoặc đặt sẵn cho ảnh chụp sau này", "Edit the selected photos, or set defaults for upcoming shots"))
    }
}

struct EditActions: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Button(tr("Chép", "Copy"), systemImage: "doc.on.doc") { model.copyEdits() }.disabled(model.photo == nil)
            Button(tr("Dán", "Paste"), systemImage: "doc.on.clipboard") { model.pasteEdits() }.disabled(model.clipboard == nil)
            Spacer()
            Menu {
                Button(tr("Dùng cho ảnh chụp mới", "Use for New Photos")) { model.useForNew() }.disabled(model.photo == nil)
                Button(tr("Đặt lại chỉnh sửa", "Reset Edits")) { model.resetEdits() }
            } label: { Image(systemName: "ellipsis.circle") }
            .modifier(PlainMenu())
            .help(tr("Thao tác khác", "More actions"))
        }
        .controlSize(.small)
    }
}

private struct PlainMenu: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
        content.font(.title3).tint(.primary).frame(minWidth: 40, minHeight: 32)
        #endif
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
        .background(Color(platform: .well))
        .overlay(alignment: .top) {
            HStack {
                if histogram.clippedShadows > 0.005 { mark(histogram.clippedShadows, tr("thiếu", "dark"), .blue) }
                Spacer()
                if histogram.clippedHighlights > 0.005 { mark(histogram.clippedHighlights, tr("cháy", "blown"), .red) }
            }.padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        .accessibilityLabel(tr("Biểu đồ sáng tối", "Histogram"))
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

struct ToneRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let key: WritableKeyPath<Adjustments, Double>
    var range: ClosedRange<Double> = -100...100
    var format = "%+.0f"
    var body: some View {
        let auto = model.autoValue(key)
        let sum = auto + model.live.settings.manual[keyPath: key]
        let value = key == \.temperature || key == \.tint ? sum : min(max(sum, range.lowerBound), range.upperBound)
        SliderFace(title: title, value: value, range: range, reset: auto, format: format, signed: true) { v in
            let own = v - auto
            model.edit(title) { $0.manual[keyPath: key] = abs(own) < 0.0001 ? 0 : own }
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
    var signed = false
    let set: (Double) -> Void

    nonisolated static func == (a: SliderFace, b: SliderFace) -> Bool {
        a.title == b.title && a.value == b.value && a.range == b.range && a.reset == b.reset
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(abs(value) < 0.0001 && (signed || reset == 0) ? "0" : String(format: format, value)).monospacedDigit()
                    .foregroundStyle(abs(value - reset) < 0.0001 ? Color.secondary : Brand.text)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { set(reset) }
            .help(signed && reset != 0 ? tr("Bấm đúp để về giá trị Auto", "Double-click to return to the Auto value") : tr("Bấm đúp để đặt lại", "Double-click to reset"))
            AlbaSlider(title: title, value: value, range: range, set: set)
        }
        .font(.callout)
    }
}

struct AutoRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: model.binding(\.autoEnabled)) { Label(tr("Tự chỉnh sáng và màu", "Auto light and color"), systemImage: "wand.and.stars") }.toggleStyle(AlbaSwitch())
            Text(note).font(.caption).foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: 32, alignment: .top)
        }
    }

    private var note: String {
        if !model.settings.autoEnabled { return tr("Đang tắt. Các thanh bên dưới chỉ có phần bạn tự chỉnh.", "Off. The sliders below only show your own edits.") }
        if model.usesDefaults { return tr("Mỗi ảnh mới được tính riêng, rồi cộng thêm các thanh bên dưới.", "Calculated for each new photo, then the sliders below are added.") }
        guard let a = model.photo?.analysis?.auto else { return tr("Đang tính cho ảnh này…", "Calculating for this photo…") }
        return String(format: tr("Auto: sáng %+.2f, vùng sáng %+.0f, vùng tối %+.0f, tương phản %+.0f", "Auto: exposure %+.2f, highlights %+.0f, shadows %+.0f, contrast %+.0f"), a.exposure, a.highlights, a.shadows, a.contrast)
    }
}

struct MatchRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if !model.usesDefaults, model.selection.count > 1 {
            VStack(alignment: .leading, spacing: 5) {
                Button { model.matchSelected() } label: {
                    Label(model.matching ? tr("Đang khớp màu…", "Matching…") : tr("Khớp màu theo ảnh đang xem", "Match to This Photo"), systemImage: "square.on.square.dashed").frame(maxWidth: .infinity)
                }
                .disabled(!model.canMatch)
                Text(tr("Các ảnh đã chọn nhận preset và màu của ảnh này, rồi tự chỉnh cho độ sáng và màu da giống nhau.", "The selected photos get this look, then brightness and skin tone are evened out."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct LightPanel: View {
    private static let light: [WritableKeyPath<Adjustments, Double>] = [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks]
    private static let color: [WritableKeyPath<Adjustments, Double>] = [\.temperature, \.tint, \.vibrance, \.saturation]
    @Environment(AppModel.self) private var model
    var body: some View {
        // While painting, only the brush is shown, so nothing has to be scrolled to.
        if model.brushing && model.canBalance { BrushGroup() } else { sliders }
    }

    @ViewBuilder private var sliders: some View {
        AutoRow()
        MatchRow()
        Fold(title: tr("Ánh sáng", "Light"), key: "light", edited: { s in Self.light.contains { s.manual[keyPath: $0] != 0 } }) { s in Self.light.forEach { s.manual[keyPath: $0] = 0 } } content: {
            ToneRow(title: tr("Độ sáng", "Exposure"), key: \.exposure, range: -4...4, format: "%+.2f")
            ToneRow(title: tr("Tương phản", "Contrast"), key: \.contrast)
            ToneRow(title: tr("Vùng sáng", "Highlights"), key: \.highlights)
            ToneRow(title: tr("Vùng tối", "Shadows"), key: \.shadows)
            ToneRow(title: tr("Điểm trắng", "Whites"), key: \.whites)
            ToneRow(title: tr("Điểm đen", "Blacks"), key: \.blacks)
        }
        SubjectGroup()
        BrushGroup()
        Fold(title: tr("Màu", "Color"), key: "color", edited: { s in s.balance != nil || Self.color.contains { s.manual[keyPath: $0] != 0 } }) { s in
            s.balance = nil
            Self.color.forEach { s.manual[keyPath: $0] = 0 }
        } content: {
            BalanceRow()
            ToneRow(title: tr("Lạnh – ấm", "Temperature"), key: \.temperature)
            ToneRow(title: tr("Xanh lá – hồng", "Tint"), key: \.tint)
            ToneRow(title: tr("Rực màu nhạt", "Vibrance"), key: \.vibrance)
            ToneRow(title: tr("Bão hòa", "Saturation"), key: \.saturation)
        }
        Fold(title: tr("Chỉnh từng màu", "Color mixer"), key: "mixer", open: false, edited: { s in [s.manual.hue, s.manual.bandSaturation, s.manual.bandLuminance].contains { $0.contains { $0 != 0 } } }) { s in
            let none = [Double](repeating: 0, count: 8)
            s.manual.hue = none
            s.manual.bandSaturation = none
            s.manual.bandLuminance = none
        } content: { ColorMixer() }
    }
}

struct UseForNewRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let same = model.newPhotosMatch
        let name = model.session.defaults.presetID.flatMap { id in model.presets.first { $0.id == id }?.name } ?? tr("không có preset", "no preset")
        VStack(alignment: .leading, spacing: 5) {
            Button { model.useForNew() } label: {
                Label(same ? tr("Ảnh chụp mới đang dùng kiểu này", "New photos use this look") : tr("Dùng cho ảnh chụp mới", "Use for New Photos"), systemImage: same ? "checkmark" : "camera.badge.ellipsis")
                    .frame(maxWidth: .infinity)
            }
            .disabled(same)
            .help(tr("Ảnh chụp sau sẽ nhận preset, ánh sáng, màu, hiệu ứng, khung và tỉ lệ cắt của ảnh này", "Upcoming shots get this photo's preset, light, color, effects, frame and crop ratio"))
            if !same { Text(tr("Ảnh chụp mới hiện dùng: \(name)", "New photos now use: \(name)")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

struct PresetPanel: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var renaming: Preset?
    @State private var name = ""
    @State private var hovered: String?

    var body: some View {
        Menu {
            Button(tr("Lưu từ ảnh đang xem…", "Save from This Photo…"), systemImage: "photo") { name = ""; naming = true }.disabled(model.photo == nil)
            #if os(iOS)
            Button(tr("Tạo từ ảnh mẫu trong thư viện Ảnh…", "Create from Samples in Photos…"), systemImage: "eyedropper.halffull") { model.pickSamples = true }.disabled(model.learning)
            Button(tr("Tạo từ ảnh mẫu trong Tệp…", "Create from Samples in Files…"), systemImage: "folder") { model.learnPreset() }.disabled(model.learning)
            #else
            Button(tr("Tạo từ ảnh mẫu…", "Create from Sample Photos…"), systemImage: "eyedropper.halffull") { model.learnPreset() }.disabled(model.learning)
            #endif
            Button(tr("Nhập file .xmp, .dng, .cube…", "Import .xmp, .dng or .cube…"), systemImage: "square.and.arrow.down") { model.importPresets() }
        } label: {
            Label(model.learning ? tr("Đang đọc màu…", "Reading colors…") : tr("Thêm preset", "Add Preset"), systemImage: "plus")
        }
        .menuStyle(.button).buttonStyle(AlbaButton(kind: .tile))
        .help(tr("Lưu, nhập, hoặc để app dựng preset từ ảnh có màu bạn thích", "Save, import, or let the app build a preset from photos with colors you like"))
        if !model.usesDefaults && !Device.isPhone { UseForNewRow() }
        if model.settings.presetID != nil {
            VStack(alignment: .leading, spacing: 10) {
                SliderRow(title: tr("Độ mạnh", "Strength"), path: \.presetAmount, range: 0...1.5, reset: model.usualStrength, format: "%.2f")
                Picker(tr("Khi trùng với Auto", "When Auto overlaps"), selection: model.binding(\.presetReplacesAuto)) {
                    Text(tr("Cộng thêm", "Add together")).tag(false)
                    Text(tr("Preset thay Auto", "Preset replaces Auto")).tag(true)
                }.font(.callout)
            }
        }
        VStack(alignment: .leading, spacing: 2) {
            row(nil)
            let suggested = model.suggestedPresets, closed = model.closedPresets
            if !suggested.isEmpty {
                header(tr("Gợi ý cho ảnh này", "Suggested for this photo"), AppModel.suggestions, suggested.count)
                if !closed.contains(AppModel.suggestions) { ForEach(suggested, id: \.preset.id) { row($0.preset, reason: $0.reason) } }
            }
            ForEach(model.presetGroups, id: \.0) { g in
                header(g.0, g.0, g.1.count)
                if !closed.contains(g.0) { ForEach(g.1) { row($0) } }
            }
        }
        .help(tr("Dùng phím ↑ ↓ để đổi preset. Bấm vào một ảnh trong danh sách thì ↑ ↓ chuyển sang đổi ảnh.", "Use the ↑ ↓ keys to change presets. After a click on a photo in the list, they change photos instead."))
        .alert(tr("Lưu preset mới", "Save New Preset"), isPresented: $naming) {
            TextField(tr("Tên preset", "Preset name"), text: $name)
            Button(tr("Lưu", "Save")) { model.savePreset(named: name) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        }
        .alert(tr("Đổi tên preset", "Rename Preset"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
            TextField(tr("Tên preset", "Preset name"), text: $name)
            Button(tr("Đổi tên", "Rename")) { model.rename(p, to: name) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        }
    }

    private func header(_ title: String, _ key: String, _ count: Int) -> some View {
        let open = !model.closedPresets.contains(key)
        return Button {
            model.arrowsOnPhotos = false
            if open { model.closedPresets.insert(key) } else { model.closedPresets.remove(key) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.caption2).rotationEffect(.degrees(open ? 90 : 0))
                Text(title)
                Spacer()
                Text("\(count)").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary).padding(.top, 10).padding(.bottom, 2).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func star(_ p: Preset) -> some View {
        let on = model.favorites.contains(p.id)
        let help = on ? tr("Bỏ khỏi yêu thích", "Remove from Favorites") : tr("Thêm vào yêu thích", "Add to Favorites")
        return Button { model.toggleFavorite(p.id) } label: {
            Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Brand.selected : Color.secondary)
                .frame(width: Device.height(24, pad: 34), height: Device.height(24, pad: 40)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(on || hovered == p.id ? 1 : Device.isPad ? 0.35 : 0)
        .padding(.trailing, 6)
        .help(help)
        .accessibilityLabel(help)
    }

    private func row(_ p: Preset?, reason: String? = nil) -> some View {
        let on = model.settings.presetID == p?.id
        return Button {
            model.arrowsOnPhotos = false
            model.choosePreset(on ? nil : p?.id, suggested: reason != nil)
        } label: {
            HStack {
                PresetPicture(id: p?.id ?? PresetPreviews.none, icon: p == nil ? "circle.slash" : p?.lutFile != nil ? "cube" : "camera.filters")
                VStack(alignment: .leading, spacing: 2) {
                    Text(p?.name ?? tr("Không dùng preset", "No preset")).lineLimit(reason == nil ? 2 : 1)
                    if let reason { Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85) }
                }.multilineTextAlignment(.leading)
                Spacer()
                if let p, !p.ignored.isEmpty { Image(systemName: "info.circle").foregroundStyle(.secondary).help(tr("Không hỗ trợ: ", "Not supported: ") + p.ignoredTitles.joined(separator: ", ")) }
                if on { Image(systemName: "checkmark").foregroundStyle(Brand.selected) }
            }
            .padding(.leading, 4).padding(.trailing, p == nil ? 8 : Device.height(32, pad: 42)).padding(.vertical, 4)
            .modifier(SoftFill(on: on))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { if let p { star(p) } }
        .onHover { inside in if inside { hovered = p?.id } else if hovered == p?.id { hovered = nil } }
        .help(on && p != nil ? tr("Bấm lần nữa để bỏ preset", "Click again to remove the preset") : p?.name ?? "")
        .id(AppModel.presetRow(p?.id, suggested: reason != nil))
        .contextMenu {
            if let p { Button(model.favorites.contains(p.id) ? tr("Bỏ khỏi yêu thích", "Remove from Favorites") : tr("Thêm vào yêu thích", "Add to Favorites")) { model.toggleFavorite(p.id) } }
            if let p, !p.builtIn {
                Button(tr("Đổi tên…", "Rename…")) { name = p.name; renaming = p }
                Button(tr("Xóa preset", "Delete Preset"), role: .destructive) { model.delete(p) }
            }
        }
    }
}

private struct LevelRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let path: WritableKeyPath<EditSettings, Double>
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.callout).lineLimit(1).minimumScaleFactor(0.85).frame(width: 72, alignment: .leading)
            Segments(title: title, selection: Binding(get: { model.live.settings[keyPath: path] }, set: { v in model.chooseLevel(path, v) }), items: [
                (tr("Tắt", "Off"), 0), (tr("Nhẹ", "Low"), 30), (tr("Vừa", "Mid"), 60), (tr("Mạnh", "High"), 90)
            ])
            .help(tr("Bấm lại mức đang chọn để tắt", "Click the selected level again to turn it off"))
        }
    }
}

struct EffectsPanel: View {
    @Environment(AppModel.self) private var model
    private static let detail: [WritableKeyPath<Adjustments, Double>] = [\.sharpness, \.texture, \.clarity]
    private static let mood: [WritableKeyPath<Adjustments, Double>] = [\.dehaze, \.vignette, \.grain]
    var body: some View {
        Fold(title: tr("Chân dung", "Portrait"), key: "portrait", edited: { $0.skin > 0 || $0.eyes > 0 || $0.teeth > 0 || !$0.spots.isEmpty }) {
            $0.skin = 0
            $0.eyes = 0
            $0.teeth = 0
            $0.spots = []
        } content: {
            LevelRow(title: tr("Mịn da", "Skin"), path: \.skin)
            LevelRow(title: tr("Sáng mắt", "Eyes"), path: \.eyes)
            LevelRow(title: tr("Trắng răng", "Teeth"), path: \.teeth)
            SliderRow(title: tr("Mịn da, chỉnh kỹ", "Skin, fine control"), path: \.skin, range: 0...100, format: "%.0f")
            if !model.usesDefaults, model.photo?.analysis?.faces?.isEmpty == true {
                Text(tr("Không thấy khuôn mặt trong ảnh này.", "No face found in this photo.")).font(.caption).foregroundStyle(.secondary)
            }
            SpotGroup()
        }
        Fold(title: tr("Độ nét và nhiễu", "Detail and noise"), key: "detail", edited: { s in s.noise > 0 || s.blur > 0 || Self.detail.contains { s.manual[keyPath: $0] != 0 } }) { s in
            s.noise = 0
            s.blur = 0
            Self.detail.forEach { s.manual[keyPath: $0] = 0 }
        } content: {
            SliderRow(title: tr("Khử nhiễu", "Noise reduction"), path: \.noise, range: 0...100, format: "%.0f")
                .help(tr("Phóng 100% để thấy rõ kết quả", "Zoom to 100% to judge the result"))
            SliderRow(title: tr("Làm nét", "Sharpen"), path: \.manual.sharpness, range: 0...100, format: "%.0f")
            SliderRow(title: tr("Kết cấu", "Texture"), path: \.manual.texture)
            SliderRow(title: tr("Độ trong", "Clarity"), path: \.manual.clarity)
            SliderRow(title: tr("Làm mờ", "Blur"), path: \.blur, range: 0...100, format: "%.0f")
        }
        Fold(title: tr("Không khí và hạt phim", "Mood and grain"), key: "mood", edited: { s in Self.mood.contains { s.manual[keyPath: $0] != 0 } }) { s in
            Self.mood.forEach { s.manual[keyPath: $0] = 0 }
            s.manual.grainSize = 25
        } content: {
            SliderRow(title: tr("Khử sương", "Dehaze"), path: \.manual.dehaze)
            SliderRow(title: tr("Tối góc", "Vignette"), path: \.manual.vignette)
            SliderRow(title: tr("Hạt phim", "Film grain"), path: \.manual.grain, range: 0...100, format: "%.0f")
            if model.live.settings.manual.grain > 0 { SliderRow(title: tr("Cỡ hạt", "Grain size"), path: \.manual.grainSize, range: 5...100, reset: 25, format: "%.0f") }
        }
    }
}

struct CropPanel: View {
    @Environment(AppModel.self) private var model
    private let ratios: [(String, Double, Double)] = [(tr("Gốc", "Original"), 0, 0), ("1:1", 1, 1), ("4:5", 4, 5), ("5:4", 5, 4), ("2:3", 2, 3), ("3:2", 3, 2), ("3:4", 3, 4), ("4:3", 4, 3), ("9:16", 9, 16), ("16:9", 16, 9)]
    var body: some View {
        let s = model.settings
        Group2(title: tr("Cân đường chân trời", "Level the horizon")) {
            Segments(title: tr("Cân ngang", "Level"), selection: model.binding(\.levelMode), items: [
                (tr("Tắt", "Off"), .off), (tr("Tự động", "Auto"), .auto), (tr("Tự xoay", "Manual"), .manual)
            ])
            if s.levelMode == .manual { SliderRow(title: tr("Góc xoay", "Angle"), path: \.manualAngle, range: -15...15, format: "%+.1f°") }
            if s.levelMode == .auto && !model.usesDefaults { levelNote }
        }
        Group2(title: tr("Tỉ lệ", "Aspect ratio")) {
            if s.frame.kind == .png {
                Text(tr("Ảnh đang tự cắt theo ô của khung PNG.", "The photo is cropped to fit the PNG frame.")).font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(ratios, id: \.0) { r in
                        let on = s.crop.ratioWidth == r.1 && s.crop.ratioHeight == r.2
                        Button { set(r.1, r.2) } label: {
                            Text(r.0)
                        }
                        .buttonStyle(AlbaButton(kind: .tile, on: on))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                HStack {
                    Text(tr("Tự nhập", "Custom"))
                    TextField(tr("Rộng", "Width"), value: model.binding(\.crop.ratioWidth), format: .number)
                    Text(":")
                    TextField(tr("Cao", "Height"), value: model.binding(\.crop.ratioHeight), format: .number)
                }.font(.callout).textFieldStyle(.roundedBorder)
            }
            SliderRow(title: tr("Phóng khung cắt", "Crop zoom"), path: \.crop.zoom, range: 1...4, reset: 1, format: "%.2f×")
            Text(tr("Kéo trên ảnh để đổi vị trí cắt.", "Drag the photo to move the crop.")).font(.caption).foregroundStyle(.secondary)
            if s.crop.offsetX != 0 || s.crop.offsetY != 0 {
                Button(tr("Đưa về giữa", "Center")) { model.edit("center") { $0.crop.offsetX = 0; $0.crop.offsetY = 0 } }.controlSize(.small)
            }
        }
    }

    private func set(_ w: Double, _ h: Double) {
        model.edit("ratio") { $0.crop.ratioWidth = w; $0.crop.ratioHeight = h; $0.crop.offsetX = 0; $0.crop.offsetY = 0 }
    }

    @ViewBuilder private var levelNote: some View {
        if let a = model.photo?.analysis {
            if let d = a.detectedAngle, a.levelConfident {
                Text(String(format: tr("Đã xoay %.1f°.", "Rotated %.1f°."), d)).font(.callout).foregroundStyle(.secondary)
            } else if let d = a.detectedAngle, abs(d) >= 0.5 {
                Text(String(format: tr("Có thể lệch %.1f°, nhưng chưa đủ chắc để tự xoay.", "May be off by %.1f°, but not certain enough to rotate automatically."), abs(d))).font(.callout)
                Button(tr("Xoay theo gợi ý", "Apply Suggestion")) { model.edit("suggest") { $0.levelMode = .manual; $0.manualAngle = min(max(d, -15), 15) } }.controlSize(.small)
            } else { Text(tr("Không thấy đường chân trời bị lệch.", "No tilt detected.")).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct FramePanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.settings
        Group2(title: tr("Kiểu khung", "Frame style")) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(kinds, id: \.1) { k in tile(k.0, on: s.frame.kind == k.1) { choose(k.1) } }
            }
        }
        if s.frame.kind == .border || s.frame.kind == .polaroid {
            SliderRow(title: tr("Độ dày", "Thickness"), path: \.frame.width, range: 1...15, reset: 4, format: "%.1f%%")
            ColorPicker(tr("Màu viền", "Border color"), selection: color, supportsOpacity: false)
        }
        if s.frame.kind == .shot {
            let info = model.usesDefaults ? nil : model.photo?.info
            SliderRow(title: tr("Độ dày", "Thickness"), path: \.frame.width, range: 1...15, reset: ShotCaption.defaultWidth, format: "%.1f%%")
            ColorPicker(tr("Màu viền", "Border color"), selection: color, supportsOpacity: false)
            Group2(title: tr("Dòng chữ", "Caption")) {
                words(tr("Mở đầu", "Lead"), "Shot on", \.frame.captionLead)
                words(tr("Tên máy", "Camera"), info.map(ShotCaption.cameraName).flatMap { $0.isEmpty ? nil : $0 } ?? tr("Tự lấy từ ảnh", "From the photo"), \.frame.captionName)
                Toggle(tr("Hãng máy", "Brand"), isOn: model.binding(\.frame.captionBrand)).toggleStyle(AlbaSwitch())
                Toggle(tr("Thông số chụp", "Shooting data"), isOn: model.binding(\.frame.captionDetails)).toggleStyle(AlbaSwitch())
                if let info, info.camera == nil {
                    Text(tr("Ảnh này không ghi tên máy. Bạn có thể tự nhập ở trên.", "This photo does not name its camera. You can type it above.")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if s.frame.kind == .film {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(FilmStyle.allCases, id: \.self) { f in
                    tile(name(f), on: s.frame.film == f) { model.edit("film") { $0.frame.film = f } }
                }
            }
            SliderRow(title: tr("Độ dày", "Thickness"), path: \.frame.width, range: 1...15, reset: 4, format: "%.1f%%")
            SliderRow(title: tr("Độ lẹm và xước", "Edge wear and scratches"), path: \.frame.wear, range: 0...100, reset: 35, format: "%.0f")
            SliderRow(title: s.frame.film == .burn ? tr("Cháy sáng", "Light leak") : tr("Độ ố", "Stains"), path: \.frame.stain, range: 0...100, reset: 45, format: "%.0f")
            Button(tr("Đổi vết ngẫu nhiên", "Shuffle Marks"), systemImage: "dice") { model.edit("filmSeed\(Date())") { $0.frame.seed = $0.frame.seed % 997 + 1 } }
        }
        if s.frame.kind == .png {
            Text(tr("Ảnh tự cắt vừa vùng trong suốt của khung.", "The photo is cropped to the frame's transparent area.")).font(.callout).foregroundStyle(.secondary)
            ForEach(model.frames) { f in
                let on = s.frame.templateID == f.id
                Button { model.edit("frame") { $0.frame.templateID = f.id } } label: {
                    HStack {
                        if let i = Image(file: model.frameStore.url(f)) { i.resizable().aspectRatio(contentMode: .fit).frame(width: 44, height: 44) }
                        Text(f.name).lineLimit(1)
                        Spacer()
                        if on { Image(systemName: "checkmark").foregroundStyle(Brand.selected) }
                    }
                    .padding(6)
                    .modifier(SoftFill(on: on))
                }
                .buttonStyle(.plain)
                .contextMenu { Button(tr("Xóa khung", "Delete Frame"), role: .destructive) { model.delete(f) } }
            }
            Button(tr("Thêm khung PNG…", "Add PNG Frame…"), systemImage: "plus") { model.importFrame() }
        }
    }

    private func name(_ f: FilmStyle) -> String {
        switch f {
        case .scan: tr("Viền trắng lẹm", "Rough white")
        case .carrier: tr("Viền đen lẹm", "Rough black")
        case .strip: tr("Cuộn 35mm", "35mm strip")
        case .print: tr("Giấy ố", "Aged paper")
        case .burn: tr("Lọt sáng", "Light leak")
        }
    }

    private var kinds: [(String, FrameKind)] {
        [(tr("Không", "None"), .none), (tr("Viền", "Border"), .border), ("Polaroid", .polaroid), ("Shot on", .shot), ("Film", .film), ("PNG", .png)]
    }

    private func tile(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
        .buttonStyle(AlbaButton(kind: .tile, on: on, height: 33))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ k: FrameKind) {
        model.edit("frameKind") {
            if k == .shot && $0.frame.width == 4 { $0.frame.width = ShotCaption.defaultWidth }
            if k != .shot && $0.frame.width == ShotCaption.defaultWidth { $0.frame.width = 4 }
            $0.frame.kind = k
            if k == .png && $0.frame.templateID == nil { $0.frame.templateID = model.frames.first?.id }
        }
    }

    private func words(_ title: String, _ prompt: String, _ path: WritableKeyPath<EditSettings, String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: model.binding(path), prompt: Text(prompt)).textFieldStyle(.roundedBorder).labelsHidden().frame(width: 170)
        }
    }

    private var color: Binding<Color> {
        Binding(get: { Color(cgColor: CGColor(srgbRed: part(0), green: part(1), blue: part(2), alpha: 1)) }, set: { c in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let n = PlatformColor(c).cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, n.count >= 3 else { return }
            let hex = n.prefix(3).map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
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
            Group2(title: tr("Ảnh", "Photo")) {
                InfoRow(title: tr("Tên file", "File name"), value: p.name)
                InfoRow(title: tr("Tên gốc", "Original name"), value: p.originalName == p.name ? nil : p.originalName)
                InfoRow(title: tr("Ngày giờ chụp", "Captured"), value: i.captured?.formatted(date: .numeric, time: .standard))
                InfoRow(title: tr("Kích thước", "Dimensions"), value: i.width > 0 ? "\(i.width) × \(i.height)" : nil)
                InfoRow(title: tr("Dung lượng", "File size"), value: ByteCountFormatter.string(fromByteCount: i.fileSize, countStyle: .file))
                if !Device.isPhone { InfoRow(title: tr("Sao lưu", "Backup"), value: ["none": tr("Không", "None"), "pending": tr("Đang chép", "Copying"), "done": tr("Đã xong", "Done"), "failed": tr("Lỗi", "Failed")][p.backup.rawValue]) }
            }
            Group2(title: tr("Máy và thông số", "Camera and settings")) {
                InfoRow(title: tr("Máy ảnh", "Camera"), value: i.camera)
                InfoRow(title: tr("Ống kính", "Lens"), value: i.lens)
                InfoRow(title: tr("Tốc độ", "Shutter"), value: i.shutterText)
                InfoRow(title: tr("Khẩu độ", "Aperture"), value: i.aperture.map { String(format: "f/%g", $0) })
                InfoRow(title: "ISO", value: i.iso.map(String.init))
                InfoRow(title: tr("Tiêu cự", "Focal length"), value: i.focalLength.map { String(format: "%g mm", $0) })
                if i.camera == nil && i.iso == nil { Text(tr("Ảnh này không kèm thông số chụp.", "This photo has no shooting data.")).font(.callout).foregroundStyle(.secondary) }
            }
            if !Device.isPhone { RevealButton(url: p.url) }
        } else { Text(tr("Chọn một ảnh để xem thông tin.", "Select a photo to see its details.")).foregroundStyle(.secondary) }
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
                    Text(cam.current == nil ? tr("Chưa có máy ảnh", "No camera") : s.model).font(.headline)
                    Text(stateText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if cam.state == .ready {
                Button { Task { await cam.shoot() } } label: {
                    Label(cam.shooting ? tr("Đang chụp…", "Shooting…") : tr("Chụp", "Shoot"), systemImage: "camera.shutter.button").frame(maxWidth: .infinity)
                }
                .buttonStyle(AlbaButton(kind: .main)).controlSize(.large).disabled(cam.shooting)
            }
            if cam.state == .needsRemoteMode {
                Text(tr("Trên máy Sony: Menu → Mạng/USB → Chế độ kết nối USB → PC Remote (Điều khiển từ PC). Rồi rút và cắm lại dây.", "On the Sony camera: Menu → Network/USB → USB Connection Mode → PC Remote. Then unplug and reconnect the cable.")).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            let others = cam.devices.filter { $0 !== cam.current }
            if !others.isEmpty {
                Menu { ForEach(others, id: \.self) { d in Button(d.name ?? tr("Thiết bị", "Device")) { cam.connect(d) } } } label: {
                    Text(tr("Chọn thiết bị khác", "Choose Another Device")) + Text("  ") + Text(Image(systemName: "chevron.down")).font(.caption2)
                }
                .menuStyle(.button).buttonStyle(AlbaButton())
            }
        }
        #if os(macOS)
        // Otherwise macOS puts the cursor in the file name, and shortcut keys would type into it.
        .onAppear { DispatchQueue.main.async { NSApp.windows.first { $0.canBecomeMain }?.makeFirstResponder(nil) } }
        #endif
        if cam.current != nil {
            Fold(title: tr("Thông tin máy", "Camera details"), key: "camera") {
                InfoRow(title: tr("Pin", "Battery"), value: s.battery.map { "\($0)%" })
                InfoRow(title: tr("Tốc độ", "Shutter"), value: s.shutter)
                InfoRow(title: tr("Khẩu độ", "Aperture"), value: s.aperture)
                InfoRow(title: "ISO", value: s.iso)
                InfoRow(title: tr("Bù sáng", "Exposure comp."), value: s.compensation)
                InfoRow(title: tr("Ống kính", "Lens"), value: model.session.photos.last { $0.source == .camera }?.info.lens)
                InfoRow(title: tr("Còn chụp được", "Shots left"), value: s.remainingShots.map { tr("\($0) ảnh", "\($0)") })
                InfoRow(title: tr("Hãng", "Maker"), value: s.maker)
                InfoRow(title: "Firmware", value: s.firmware)
                InfoRow(title: tr("Số máy", "Serial number"), value: s.serial)
            }
        }
        Fold(title: tr("Phiên chụp", "Session"), key: "session") {
            InfoRow(title: tr("Tên", "Name"), value: model.session.name)
            InfoRow(title: tr("Số shot", "Shots"), value: "\(model.session.shots)")
            InfoRow(title: tr("Tạo lúc", "Created"), value: model.session.created.formatted(date: .numeric, time: .shortened))
            LabeledContent(tr("Tên file", "File name")) {
                TextField(tr("Mẫu tên", "Name pattern"), text: $model.session.namePattern).textFieldStyle(.roundedBorder).onSubmit { model.saveSoon() }
            }.font(.callout).help(tr("Dùng {phien} {ngay} {gio} {so} {goc}", "Use {session} {date} {time} {number} {original}"))
        }
        Fold(title: tr("Nhận ảnh từ thư mục", "Watch a folder"), key: "watch") {
            folder(model.watching?.path, on: tr("Đang theo dõi", "Watching"), off: tr("Ảnh mới trong thư mục sẽ tự vào phiên.", "New photos in the folder join the session automatically."), icon: "folder.badge.gearshape") {
                model.chooseFolder(tr("Theo dõi", "Watch")) { model.watch($0) }
            } clear: { model.watch(nil) }
        }
        Fold(title: tr("Sao lưu", "Backup"), key: "backup") {
            folder(model.session.backupFolder, on: tr("Đang chép sang", "Copying to"), off: tr("Chép thêm một bản ảnh gốc sang ổ khác.", "Keep an extra copy of the originals on another drive."), icon: "externaldrive") {
                model.chooseFolder(tr("Sao lưu vào đây", "Back Up Here")) { model.setBackup($0) }
            } clear: { model.setBackup(nil) }
            if model.session.photos.contains(where: { $0.backup == .failed }) {
                Button(tr("Thử sao lưu lại", "Retry Backup"), systemImage: "arrow.clockwise") { model.retryBackup() }.controlSize(.small)
            }
        }
    }

    private var stateText: String {
        switch model.camera.state {
        case .searching: tr("Cắm dây USB và bật máy", "Connect the USB cable and turn the camera on")
        case .connecting: tr("Đang kết nối…", "Connecting…")
        case .ready: tr("Đã kết nối", "Connected")
        case .needsRemoteMode: tr("Cần bật PC Remote", "Turn on PC Remote")
        case .notAllowed: tr("App chưa được phép dùng máy ảnh. Hãy bật trong Cài đặt của iPad.", "The app may not use the camera. Allow it in the iPad's Settings.")
        case let .failed(m): m
        }
    }

    @ViewBuilder private func folder(_ path: String?, on: String, off: String, icon: String, pick: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        if let path {
            Label("\(on) \((path as NSString).lastPathComponent)", systemImage: icon).font(.callout).help(path)
            HStack { Button(tr("Đổi…", "Change…"), action: pick); Button(tr("Tắt", "Off"), action: clear) }.controlSize(.small)
        } else {
            Text(off).font(.callout).foregroundStyle(.secondary)
            Button(tr("Chọn thư mục…", "Choose Folder…"), systemImage: icon, action: pick)
        }
    }
}
