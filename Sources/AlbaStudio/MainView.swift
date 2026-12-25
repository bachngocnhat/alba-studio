import PhotosUI
import SwiftUI
import AlbaCore

struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(file.file.lastPathComponent)
            try FileManager.default.copyItem(at: file.file, to: copy)
            return PickedPhoto(url: copy)
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var showPicker = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            if model.panelOnLeft { ToolPanel(); Divider() }
            CenterView()
            if !model.panelOnLeft { Divider(); ToolPanel() }
        }
        .navigationTitle(model.session.name)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .photosPicker(isPresented: $showPicker, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await load(items) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let presets = urls.filter { ["xmp", "cube"].contains($0.pathExtension.lowercased()) }
            if !presets.isEmpty { model.importPresets(presets) }
            let rest = urls.filter { !presets.contains($0) }
            if !rest.isEmpty { model.importFiles(rest) }
            return true
        }
        .sheet(isPresented: $model.showExport) { ExportSheet() }
        .sheet(isPresented: $model.showSession) { SessionSheet() }
        .confirmationDialog("Có ảnh đã được sửa riêng", isPresented: $model.pasteWarning) {
            Button("Ghi đè chỉnh sửa", role: .destructive) { model.pasteEdits(confirmed: true) }
            Button("Hủy", role: .cancel) {}
        } message: { Text("Dán sẽ thay chỉnh sửa hiện có của các ảnh đang chọn. Bạn vẫn hoàn tác được bằng ⌘Z.") }
    }

    private var subtitle: String {
        let n = model.session.photos.count
        return model.importing > 0 ? "Đang lấy \(model.importing) ảnh từ thư viện…" : "\(n) ảnh, \(model.session.shots) shot"
    }

    private func load(_ items: [PhotosPickerItem]) async {
        model.importing = items.count
        var failed = 0
        for item in items {
            if let p = try? await item.loadTransferable(type: PickedPhoto.self) {
                model.receive(p.url.lastPathComponent, .library) { try FileManager.default.moveItem(at: p.url, to: $0) }
                try? FileManager.default.removeItem(at: p.url.deletingLastPathComponent())
            } else { failed += 1 }
            model.importing -= 1
        }
        if items.count > 1 { model.grid = true }
        if failed > 0 { model.say("Không lấy được \(failed) ảnh từ thư viện") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        ToolbarItem(placement: .navigation) {
            Menu {
                Button("Phiên chụp mới…", systemImage: "plus") { model.showSession = true }
                Button("Mở thư mục phiên", systemImage: "folder") { NSWorkspace.shared.open(model.session.folderURL) }
                let old = model.savedSessions
                if !old.isEmpty {
                    Divider()
                    ForEach(old.prefix(15), id: \.self) { u in Button(u.lastPathComponent) { model.openSession(u) } }
                }
            } label: { Label("Phiên chụp", systemImage: "folder") }
            .help("Phiên chụp")
        }
        ToolbarItemGroup(placement: .principal) {
            Picker("Chế độ xem", selection: $model.grid) {
                Label("Xem lớn", systemImage: "photo").tag(false)
                Label("Lưới ảnh", systemImage: "square.grid.2x2").tag(true)
            }
            .pickerStyle(.segmented)
            .help("Xem lớn hoặc lưới ảnh")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Từ thư viện Ảnh…", systemImage: "photo.on.rectangle") { showPicker = true }
                Button("Từ thư mục hoặc thẻ nhớ…", systemImage: "folder.badge.plus") { model.chooseFiles() }
            } label: { Label("Thêm ảnh", systemImage: "photo.badge.plus") }
            .help("Thêm ảnh")
            Toggle(isOn: $model.showOriginal) { Label("Ảnh gốc", systemImage: "rectangle.righthalf.inset.filled") }.help("Xem ảnh gốc (⌘B)")
            Toggle(isOn: $model.showClipping) { Label("Cháy/thiếu sáng", systemImage: "exclamationmark.triangle") }.help("Đánh dấu vùng cháy và thiếu sáng (⌘J)")
            Toggle(isOn: $model.actualSize) { Label("100%", systemImage: "plus.magnifyingglass") }.help("Phóng 100% (⌘1)")
            OutputMenu()
            Menu {
                Picker("Giao diện", selection: $model.theme) {
                    ForEach(Theme.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }.pickerStyle(.inline)
                Picker("Thanh công cụ", selection: $model.panelOnLeft) {
                    Label("Bên trái", systemImage: "sidebar.left").tag(true)
                    Label("Bên phải", systemImage: "sidebar.right").tag(false)
                }.pickerStyle(.inline)
            } label: { Label("Giao diện", systemImage: model.theme.icon) }
            .help("Sáng, tối và vị trí thanh công cụ")
            Button { model.showExport = true } label: { Label("Xuất ảnh", systemImage: "square.and.arrow.up") }
                .disabled(model.session.photos.isEmpty)
                .help("Xuất ảnh (⌘E)")
        }
    }
}

struct OutputMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var output = model.output
        Menu {
            Section("Trình chiếu lên màn hình") {
                ForEach(output.displays) { d in
                    Button { output.toggle(d.id) } label: {
                        Label(d.name + (d.isMainWindow ? " – đang chứa app" : ""), systemImage: output.activeID == d.id ? "checkmark" : "display")
                    }
                    .disabled(d.isMainWindow && output.activeID != d.id)
                }
                if output.displays.count < 2 { Text("Cắm màn hình ngoài và tắt phản chiếu (mirror) để dùng") }
            }
            Picker("Nội dung", selection: $output.mode) { ForEach(OutputMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            if output.isOn { Button("Tắt trình chiếu", systemImage: "xmark") { output.stop() } }
        } label: { Label("Màn hình ngoài", systemImage: output.isOn ? "play.display" : "display.2") }
        .help("Hiện ảnh toàn màn hình ngoài")
    }
}

struct CenterView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Color(nsColor: .underPageBackgroundColor)
                if model.session.photos.isEmpty { EmptyState() } else if model.grid { GridView() } else { Viewer() }
                if let t = model.toast {
                    Text(t).padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                        .padding(12)
                        .onTapGesture { model.toast = nil }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            if !model.session.photos.isEmpty && !model.grid { Divider(); Filmstrip() }
            Divider()
            StatusBar()
        }
    }
}

struct EmptyState: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture").font(.system(size: 52, weight: .thin)).foregroundStyle(.secondary)
            Text("Chưa có ảnh trong phiên này").font(.title2)
            Text("Cắm máy ảnh rồi chụp, hoặc kéo ảnh vào đây.").foregroundStyle(.secondary)
            Button("Chọn ảnh…", systemImage: "photo.badge.plus") { model.chooseFiles() }.controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Viewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geo in
            if let p = model.photo, model.broken.contains(p.id) {
                ContentUnavailableView("Không đọc được \(p.name)", systemImage: "photo.badge.exclamationmark", description: Text("File có thể đã bị di chuyển hoặc định dạng chưa được hỗ trợ."))
            } else if model.actualSize, let full = model.fullImage {
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: full, scale: scale).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .defaultScrollAnchor(.center)
            } else if let image = model.preview {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay { if model.tool == .crop && !model.showOriginal { ThirdsGrid() } }
                    .gesture(drag(geo.size, image), including: model.tool == .crop ? .all : .none)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.actualSize && model.fullImage == nil || model.preview == nil && !model.broken.contains(model.focus ?? UUID()) {
                ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func drag(_ area: CGSize, _ image: CGImage) -> some Gesture {
        DragGesture(minimumDistance: 2).onChanged { v in
            guard let p = model.photo, p.info.width > 0 else { return }
            let g = model.request(p.settings, p.analysis).geometry(for: CGSize(width: p.info.width, height: p.info.height))
            let shown = min((area.width - 32) / CGFloat(image.width), (area.height - 32) / CGFloat(image.height)) * CGFloat(image.width)
            let k = g.size.width / max(shown, 1)
            let start = dragStart ?? CGPoint(x: p.settings.crop.offsetX, y: p.settings.crop.offsetY)
            dragStart = start
            model.edit("cropDrag") { s in
                if g.slack.width > 1 { s.crop.offsetX = min(max(start.x - v.translation.width * k / g.slack.width, -1), 1) }
                if g.slack.height > 1 { s.crop.offsetY = min(max(start.y + v.translation.height * k / g.slack.height, -1), 1) }
            }
        }
        .onEnded { _ in dragStart = nil }
    }
}

struct ThirdsGrid: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for i in 1..<3 {
                    let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.55), lineWidth: 0.7)
            .shadow(color: .black.opacity(0.6), radius: 0.5)
        }
        .allowsHitTesting(false)
    }
}

struct Thumb: View {
    @Environment(AppModel.self) private var model
    let photo: Photo
    var height: CGFloat
    var body: some View {
        let selected = model.selection.contains(photo.id), focused = model.focus == photo.id
        ZStack {
            Color(nsColor: .controlBackgroundColor)
            if let t = model.thumbnails[photo.id] {
                Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fit).padding(4)
            } else if model.broken.contains(photo.id) {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
        .frame(height: height)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 3) {
                if photo.needsLevelReview { badge("level", "Chưa chắc đường chân trời, hãy xem lại") }
                if photo.backup == .failed { badge("externaldrive.badge.xmark", "Sao lưu lỗi") }
                if photo.edited { badge("pencil", "Đã sửa riêng") }
            }.padding(5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: focused ? 3 : 1.5))
        .contentShape(Rectangle())
        .onTapGesture {
            let f = NSEvent.modifierFlags
            model.select(photo.id, command: f.contains(.command), shift: f.contains(.shift))
        }
        .contextMenu {
            Button("Chép chỉnh sửa") { model.select(photo.id); model.copyEdits() }
            Button("Dán chỉnh sửa") { if !model.selection.contains(photo.id) { model.select(photo.id) }; model.pasteEdits() }.disabled(model.clipboard == nil)
            Divider()
            Button("Hiện file gốc trong Finder") { NSWorkspace.shared.activateFileViewerSelecting([photo.url]) }
            Button("Bỏ khỏi phiên") { if !model.selection.contains(photo.id) { model.select(photo.id) }; model.removeSelected() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
    private func badge(_ icon: String, _ help: String) -> some View {
        Image(systemName: icon).font(.system(size: 9, weight: .bold)).padding(4).background(.regularMaterial, in: Circle()).help(help)
    }
}

struct Filmstrip: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(model.session.photos) { p in Thumb(photo: p, height: 78).frame(width: 112).id(p.id) }
                }.padding(8)
            }
            .frame(height: 94)
            .onAppear { if let f = model.focus { proxy.scrollTo(f) } }
            .onChange(of: model.focus) { _, f in if let f { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(f) } } }
        }
    }
}

struct GridView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 14) {
                ForEach(model.session.photos) { p in
                    VStack(spacing: 5) {
                        Thumb(photo: p, height: 140)
                        Text(p.name).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.select(p.id); model.grid = false })
                }
            }.padding(16)
        }
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            if let p = model.photo {
                Text(p.name).lineLimit(1).truncationMode(.middle)
                Group {
                    if let v = p.info.shutterText { Text(v) }
                    if let v = p.info.aperture { Text(String(format: "f/%g", v)) }
                    if let v = p.info.iso { Text("ISO \(v)") }
                    if let v = p.info.focalLength { Text(String(format: "%gmm", v)) }
                }.monospacedDigit().foregroundStyle(.secondary)
                if p.needsLevelReview {
                    Button("Xem lại cân ngang", systemImage: "level") { model.tool = .crop }.buttonStyle(.link)
                }
            }
            Spacer()
            if model.export.running {
                ProgressView(value: Double(model.export.done), total: Double(max(model.export.total, 1))).frame(width: 90)
                Text("Xuất \(model.export.done)/\(model.export.total)").monospacedDigit()
            }
            if model.selection.count > 1 { Text("Đang chọn \(model.selection.count) ảnh").foregroundStyle(.secondary) }
            Toggle("Tự chuyển sang ảnh mới", isOn: $model.followNew).toggleStyle(.checkbox)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.bar)
    }
}
