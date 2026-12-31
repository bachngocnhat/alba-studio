import AlbaCore
import SwiftUI

/// One collage being put together. Nothing here changes the photos themselves.
@MainActor @Observable
final class CollageEditor: Identifiable {
    struct Item: Identifiable {
        var photo: Photo
        var request: RenderRequest
        var place = CollagePlace()
        var image: CGImage?
        var id: UUID { photo.id }
    }

    var items: [Item]
    var settings: CollageSettings { didSet { if settings != oldValue { store() } } }
    var selected: UUID?
    var scale = 2
    private(set) var problem: String?
    private(set) var saving = false
    private(set) var saved: URL?
    @ObservationIgnored let renderer: Renderer
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ items: [Item], _ renderer: Renderer) {
        self.renderer = renderer
        self.items = items.map { i in
            var i = i
            i.place = Collage.start(i.request, size: CGSize(width: max(i.photo.info.width, 1), height: max(i.photo.info.height, 1)))
            return i
        }
        settings = UserDefaults.standard.data(forKey: "collage").flatMap { try? JSONDecoder().decode(CollageSettings.self, from: $0) } ?? CollageSettings()
        settings.layout = min(settings.layout, Collage.layoutCount(settings, items.count) - 1)
        selected = items.first?.id
    }

    /// The look is kept for next time. The words belong to this collage only.
    private func store() {
        saved = nil
        var s = settings
        (s.title, s.subtitle) = ("", "")
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: "collage") }
    }

    func load() async {
        for i in items where i.image == nil {
            let url = i.photo.url, r = i.request, renderer = renderer
            let image = await Task.detached(priority: .userInitiated) { try? Collage.picture(url, r, maxPixel: 1500, renderer: renderer) }.value
            if Task.isCancelled { return }
            guard let at = items.firstIndex(where: { $0.id == i.id }) else { continue }
            items[at].image = image
            if image == nil { problem = tr("Không đọc được \(i.photo.name)", "Could not read \(i.photo.name)") }
        }
    }

    var chosen: Int? { items.firstIndex { $0.id == selected } }

    func setStyle(_ style: CollageSettings.Style) {
        settings.style = style
        settings.layout = min(settings.layout, Collage.layoutCount(settings, items.count) - 1)
    }

    func cell(at point: CGPoint, _ size: CGSize) -> Int? { Collage.plan(settings, count: items.count, size: size).cells.firstIndex { $0.contains(point) } }

    func drag(_ i: Int, _ start: CollagePlace, _ move: CGSize, _ size: CGSize) {
        guard let image = items[i].image else { return }
        items[i].place = Collage.moved(start, by: move, cell: Collage.plan(settings, count: items.count, size: size).cells[i], image: CGSize(width: image.width, height: image.height))
    }

    func swap(_ step: Int) {
        guard let i = chosen, items.indices.contains(i + step) else { return }
        items.swapAt(i, i + step)
    }

    func save(to folder: URL, quality: Double) {
        guard !saving else { return }
        saving = true
        saved = nil
        problem = nil
        let photos = items.map { (url: $0.photo.url, request: $0.request, info: $0.photo.info, place: $0.place) }
        let s = settings, scale = scale, renderer = renderer
        task = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                Result {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = FileNaming.unique(folder, "Collage", "jpg")
                    try Collage.export(s, photos, scale: scale, quality: quality, to: url, renderer: renderer)
                    return url
                }
            }.value
            saving = false
            switch result {
            case .success(let url): saved = url
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }

    func fail(_ text: String) { problem = text }

    func finished() async { await task?.value }
}

struct CollageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var editor: CollageEditor

    static let papers: [(String, String, String)] = [("FFFFFF", "Trắng", "White"), ("F3ECE0", "Kem", "Cream"), ("F6DDE0", "Hồng nhạt", "Pale pink"),
                                                      ("D5DDD3", "Xanh rêu nhạt", "Sage"), ("8C8C90", "Xám", "Gray"), ("141414", "Đen", "Black")]

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                // A tall iPad screen has no room for the settings beside the picture.
                if g.size.width < 700 {
                    VStack(spacing: 0) {
                        preview.frame(height: g.size.height * 0.5)
                        Divider()
                        ScrollView { controls.padding(18) }
                    }
                } else {
                    HStack(spacing: 0) {
                        preview
                        Divider()
                        ScrollView { controls.padding(18) }.frame(width: Device.isPad ? 340 : 310)
                    }
                }
            }
            Divider()
            #if os(iOS)
            if Device.isPhone { phoneFooter } else { footer.padding(.horizontal, 20).padding(.vertical, 14) }
            #else
            footer.padding(.horizontal, 20).padding(.vertical, 14)
            #endif
        }
        .buttonStyle(AlbaButton())
        .sheetSize(width: 940, height: 680)
        .task { await editor.load() }
    }

    private var preview: some View { CollagePreview(editor: editor).padding(Device.isPhone ? 14 : 24).frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.05)) }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Ghép ảnh", "Collage")).font(.title2.bold())
            part(tr("Kiểu", "Style")) {
                Segments(title: tr("Kiểu", "Style"), selection: Binding(get: { editor.settings.style }, set: editor.setStyle), items: [(tr("Tạp chí", "Magazine"), .magazine), (tr("Cuộn phim", "Film strip"), .film)])
            }
            part(tr("Tỉ lệ", "Shape")) {
                Segments(title: tr("Tỉ lệ", "Shape"), selection: $editor.settings.shape, items: CollageSettings.Shape.allCases.map { ($0.title, $0) })
            }
            part(tr("Bố cục", "Layout")) {
                HStack(spacing: 8) {
                    ForEach(0..<Collage.layoutCount(editor.settings, editor.items.count), id: \.self) { i in
                        Button { editor.settings.layout = i } label: { LayoutIcon(settings: editor.settings, layout: i, count: editor.items.count) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("Bố cục \(i + 1)", "Layout \(i + 1)"))
                            .accessibilityAddTraits(editor.settings.layout == i ? .isSelected : [])
                    }
                }
            }
            part(tr("Ảnh đang chọn", "Selected photo")) {
                HStack(spacing: 8) {
                    Button { editor.swap(-1) } label: { Label(tr("Lên trước", "Earlier"), systemImage: "arrow.left") }.disabled(editor.chosen == nil || editor.chosen == 0)
                    Button { editor.swap(1) } label: { Label(tr("Ra sau", "Later"), systemImage: "arrow.right") }.disabled(editor.chosen == nil || editor.chosen == editor.items.count - 1)
                }
                if let i = editor.chosen { slider(tr("Phóng to", "Zoom"), editor.items[i].place.zoom, 1...4) { editor.items[i].place.zoom = $0 } }
                Text(tr("Kéo ảnh trong khung để đổi phần được thấy.", "Drag a photo to change the part that shows.")).font(.caption).foregroundStyle(.secondary)
            }
            part(tr("Nền và viền", "Paper and margins")) {
                HStack(spacing: 8) {
                    ForEach(Self.papers, id: \.0) { p in
                        Button { editor.settings.paper = p.0 } label: {
                            Circle().fill(Color(cgColor: hex(p.0))).frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1))
                                .padding(3)
                                .overlay(Circle().strokeBorder(editor.settings.paper == p.0 ? Brand.selected : .clear, lineWidth: 2))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain).help(tr(p.1, p.2)).accessibilityLabel(tr(p.1, p.2))
                        .accessibilityAddTraits(editor.settings.paper == p.0 ? .isSelected : [])
                    }
                }
                slider(tr("Viền", "Margin"), editor.settings.margin, 0...12) { editor.settings.margin = $0 }
                if editor.settings.style == .magazine { slider(tr("Khoảng cách", "Gap"), editor.settings.gap, 0...6) { editor.settings.gap = $0 } }
            }
            part(tr("Chữ", "Text")) {
                TextField(tr("Tiêu đề", "Title"), text: $editor.settings.title).textFieldStyle(.roundedBorder)
                TextField(tr("Dòng nhỏ", "Small line"), text: $editor.settings.subtitle).textFieldStyle(.roundedBorder)
                Segments(title: tr("Kiểu chữ", "Font"), selection: $editor.settings.face, items: [(tr("Có chân", "Serif"), .serif), (tr("Đậm", "Bold"), .sans), (tr("Viết tay", "Script"), .script), (tr("Máy chữ", "Typed"), .typewriter)])
                Segments(title: tr("Vị trí chữ", "Text position"), selection: $editor.settings.textPlace, items: [(tr("Trên", "Top"), .top), (tr("Dưới", "Bottom"), .bottom), (tr("Đè lên ảnh", "Over photo"), .over)])
            }
        }
    }

    private var footer: some View {
        let size = editor.settings.shape.size
        return HStack(spacing: 12) {
            if let url = editor.saved {
                Label(tr("Đã lưu \(url.lastPathComponent)", "Saved \(url.lastPathComponent)"), systemImage: "checkmark.circle").font(.callout).lineLimit(1)
                #if os(iOS)
                ShareLink(item: url) { Label(tr("Chia sẻ", "Share"), systemImage: "square.and.arrow.up") }
                Button(tr("Lưu vào Ảnh", "Save to Photos")) { Task { model.say(await PhotoLibrary.save([url]) ?? tr("Đã lưu vào thư viện Ảnh", "Saved to the photo library")); dismiss() } }
                #else
                RevealButton(url: url)
                #endif
            } else if let e = editor.problem { Label(e, systemImage: "exclamationmark.triangle").font(.callout).lineLimit(2) }
            Spacer()
            Picker(tr("Cỡ", "Size"), selection: $editor.scale) {
                ForEach([1, 2, 3], id: \.self) { k in Text(verbatim: "\(Int(size.width) * k) × \(Int(size.height) * k)").tag(k) }
            }.fixedSize()
            Button(tr("Đóng", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(editor.saving ? tr("Đang lưu…", "Saving…") : tr("Lưu ảnh ghép", "Save Collage")) { editor.save(to: model.exportTarget, quality: model.exportOptions.quality) }
                .buttonStyle(AlbaButton(kind: .main)).keyboardShortcut(.defaultAction).disabled(editor.saving || model.exportFolderMissing)
                .help(tr("Lưu vào ", "Saves to ") + ExportPlace.name(model))
        }
    }

    #if os(iOS)
    private var phoneFooter: some View {
        VStack(spacing: 8) {
            if let e = editor.problem { Label(e, systemImage: "exclamationmark.triangle").font(.footnote) }
            HStack(spacing: 8) {
                Button(tr("Đóng", "Close")) { dismiss() }
                Spacer(minLength: 0)
                Button(tr("Chia sẻ", "Share"), systemImage: "square.and.arrow.up") { finish(share: true) }
                Button(editor.saving ? tr("Đang lưu…", "Saving…") : tr("Lưu vào Ảnh", "Save to Photos")) { finish(share: false) }.buttonStyle(AlbaButton(kind: .main))
            }
            .disabled(editor.saving)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func finish(share: Bool) {
        Task {
            editor.save(to: PhoneOutput.folder(), quality: model.exportOptions.quality)
            await editor.finished()
            guard let url = editor.saved else { return }
            if share { return PhoneOutput.share([url]) }
            if let e = await PhotoLibrary.save([url]) { return editor.fail(e) }
            model.selecting = false
            model.say(tr("Đã lưu ảnh ghép vào thư viện Ảnh", "Collage saved to your photo library"))
            dismiss()
        }
    }
    #endif

    private func hex(_ s: String) -> CGColor {
        let c = Renderer.color(s)
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1)
    }

    private func part<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.callout.weight(.semibold))
            content()
        }
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout).frame(width: 82, alignment: .leading)
            AlbaSlider(title: title, value: value, range: range, set: set)
        }
    }
}

struct CollagePreview: View {
    let editor: CollageEditor
    @State private var grabbed: (index: Int, place: CollagePlace)?

    var body: some View {
        let items = editor.items, settings = editor.settings
        Canvas { context, size in
            context.withCGContext { g in
                g.translateBy(x: 0, y: size.height)
                g.scaleBy(x: 1, y: -1)
                Collage.draw(settings, items.map(\.image), items.map(\.place), in: g, size: size)
            }
        }
        .overlay {
            GeometryReader { box in
                if let i = editor.chosen, let cell = cell(i, box.size) {
                    Rectangle().strokeBorder(Brand.primary, lineWidth: 2).frame(width: cell.width, height: cell.height).offset(x: cell.minX, y: cell.minY).allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if grabbed == nil, let i = editor.cell(at: v.startLocation, box.size) {
                            editor.selected = editor.items[i].id
                            grabbed = (i, editor.items[i].place)
                        }
                        if let grabbed, v.translation != .zero { editor.drag(grabbed.index, grabbed.place, v.translation, box.size) }
                    }
                    .onEnded { _ in grabbed = nil })
            }
        }
        .aspectRatio(settings.shape.size, contentMode: .fit)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .overlay { if items.contains(where: { $0.image == nil }) && editor.problem == nil { ProgressView() } }
        .accessibilityLabel(tr("Xem trước ảnh ghép", "Collage preview"))
    }

    private func cell(_ i: Int, _ size: CGSize) -> CGRect? {
        let cells = Collage.plan(editor.settings, count: editor.items.count, size: size).cells
        return cells.indices.contains(i) ? cells[i] : nil
    }
}

private struct LayoutIcon: View {
    let settings: CollageSettings
    let layout: Int
    let count: Int
    var body: some View {
        let on = settings.layout == layout
        Canvas { context, size in
            var s = settings
            (s.layout, s.margin, s.gap, s.title, s.subtitle) = (layout, 0, 6, "", "")
            for c in Collage.plan(s, count: count, size: size).cells { context.fill(Path(c), with: .color(.primary.opacity(on ? 0.85 : 0.4))) }
        }
        .aspectRatio(settings.shape.size, contentMode: .fit)
        .frame(width: 34, height: 40)
        .padding(6)
        .modifier(SoftFill(on: on))
    }
}
