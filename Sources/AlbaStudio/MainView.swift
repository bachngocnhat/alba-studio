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
        .confirmationDialog(tr("Có ảnh đã được sửa riêng", "Some photos have their own edits"), isPresented: $model.pasteWarning) {
            Button(tr("Ghi đè chỉnh sửa", "Overwrite Edits"), role: .destructive) { model.pasteEdits(confirmed: true) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(tr("Dán sẽ thay chỉnh sửa hiện có của các ảnh đang chọn. Bạn vẫn hoàn tác được bằng ⌘Z.", "Pasting replaces the current edits on the selected photos. You can undo it with ⌘Z.")) }
    }

    private var subtitle: String {
        let n = model.session.photos.count
        return model.importing > 0 ? tr("Đang lấy \(model.importing) ảnh từ thư viện…", "Getting photos from the library: \(model.importing)…") : tr("\(n) ảnh, \(model.session.shots) shot", "Photos: \(n), shots: \(model.session.shots)")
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
        if failed > 0 { model.say(tr("Không lấy được \(failed) ảnh từ thư viện", "Photos that could not be imported from the library: \(failed)")) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) { SessionMenu() }
        ToolbarItem(placement: .principal) { ViewPicker() }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button(tr("Từ thư viện Ảnh…", "From Photos Library…"), systemImage: "photo.on.rectangle") { showPicker = true }
                Button(tr("Từ thư mục hoặc thẻ nhớ…", "From Folder or Memory Card…"), systemImage: "folder.badge.plus") { model.chooseFiles() }
            } label: { Label(tr("Thêm ảnh", "Add Photos"), systemImage: "photo.badge.plus") }
            .help(tr("Thêm ảnh", "Add Photos"))
            ViewToggles()
            OutputMenu()
            AppearanceMenu()
            ExportButton()
        }
    }
}

struct SessionMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Menu {
            Button(tr("Phiên chụp mới…", "New Session…"), systemImage: "plus") { model.showSession = true }
            Button(tr("Mở thư mục phiên", "Open Session Folder"), systemImage: "folder") { NSWorkspace.shared.open(model.session.folderURL) }
            if !model.savedSessions.isEmpty {
                Section(tr("Mở lại phiên trước", "Reopen a Previous Session")) {
                    ForEach(model.savedSessions.prefix(15), id: \.self) { u in Button(u.lastPathComponent) { model.openSession(u) } }
                }
            }
        } label: { Label(tr("Phiên chụp", "Session"), systemImage: "folder") }
        .help(tr("Phiên chụp", "Session"))
    }
}

struct ViewPicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Picker(tr("Chế độ xem", "View"), selection: $model.grid) {
            Label(tr("Xem lớn", "Viewer"), systemImage: "photo").tag(false)
            Label(tr("Lưới ảnh", "Grid"), systemImage: "square.grid.2x2").tag(true)
        }
        .pickerStyle(.segmented)
        .help(tr("Xem lớn hoặc lưới ảnh", "Viewer or grid"))
    }
}

struct ViewToggles: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.showOriginal) { Label(tr("Ảnh gốc", "Original"), systemImage: "rectangle.righthalf.inset.filled") }.help(tr("Xem ảnh gốc (⌘B)", "Show original (⌘B)"))
        Toggle(isOn: $model.showClipping) { Label(tr("Cháy/thiếu sáng", "Clipping"), systemImage: "exclamationmark.triangle") }.help(tr("Đánh dấu vùng cháy và thiếu sáng (⌘J)", "Mark blown highlights and crushed shadows (⌘J)"))
        Toggle(isOn: $model.actualSize) { Label("100%", systemImage: "plus.magnifyingglass") }.help(tr("Phóng 100% (⌘1). Giữ ⌘ và cuộn chuột để phóng to, thu nhỏ", "Zoom to 100% (⌘1). Hold ⌘ and scroll to zoom"))
    }
}

struct AppearanceMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Menu {
            Picker(tr("Giao diện", "Appearance"), selection: $model.theme) {
                ForEach(Theme.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }.pickerStyle(.inline)
            Picker(tr("Thanh công cụ", "Tool panel"), selection: $model.panelOnLeft) {
                Label(tr("Bên trái", "On the left"), systemImage: "sidebar.left").tag(true)
                Label(tr("Bên phải", "On the right"), systemImage: "sidebar.right").tag(false)
            }.pickerStyle(.inline)
            Picker(tr("Dải ảnh trong app", "Photo strip in the app"), selection: $model.filmstrip) {
                ForEach([StripPlace.bottom, .left, .right]) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
            Picker(tr("Ngôn ngữ", "Language"), selection: $model.language) {
                ForEach(Language.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
        } label: { Label(tr("Giao diện", "Appearance"), systemImage: model.theme.icon) }
        .help(tr("Sáng, tối và vị trí thanh công cụ", "Appearance, panel side and language"))
    }
}

struct ExportButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.showExport = true } label: { Label(tr("Xuất ảnh", "Export"), systemImage: "square.and.arrow.up") }
            .disabled(model.session.photos.isEmpty)
            .help(tr("Xuất ảnh (⌘E)", "Export (⌘E)"))
    }
}

struct OutputMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var output = model.output
        Menu {
            Section(tr("Trình chiếu lên màn hình", "Show on display")) {
                ForEach(output.displays) { d in
                    Button { output.toggle(d.id) } label: {
                        Label(d.name + (d.isMainWindow ? tr(" – đang chứa app", " – app is here") : ""), systemImage: output.activeID == d.id ? "checkmark" : "display")
                    }
                    .disabled(d.isMainWindow && output.activeID != d.id)
                }
                if output.displays.count < 2 { Text(tr("Cắm màn hình ngoài và tắt phản chiếu (mirror) để dùng", "Connect a second display and turn off mirroring")) }
            }
            Picker(tr("Nội dung", "Content"), selection: $output.mode) { ForEach(OutputMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            Picker(tr("Dải ảnh đã chụp", "Strip of shots"), selection: $output.strip) { ForEach([StripPlace.off, .left, .right]) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            if output.isOn { Button(tr("Tắt trình chiếu", "Stop Showing"), systemImage: "xmark") { output.stop() } }
        } label: { Label(tr("Màn hình ngoài", "External Display"), systemImage: output.isOn ? "play.display" : "display.2") }
        .help(tr("Hiện ảnh toàn màn hình ngoài", "Show the photo full screen on another display"))
    }
}

struct CenterView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let strip = model.session.photos.isEmpty || model.grid ? StripPlace.off : model.filmstrip
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if strip == .left { SideFilmstrip(); Divider() }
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
                if strip == .right { Divider(); SideFilmstrip() }
            }
            if strip == .bottom { Divider(); Filmstrip() }
            Divider()
            StatusBar()
        }
    }
}

struct EmptyState: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 14) {
            BrandMark(size: 84)
            (Text("Alba").bold().foregroundStyle(Brand.text) + Text(" Studio").fontWeight(.light)).font(.system(size: 34))
            Text(tr("Chưa có ảnh trong phiên này", "No photos in this session yet")).font(.title2)
            Text(tr("Cắm máy ảnh rồi chụp, hoặc kéo ảnh vào đây.", "Connect a camera and shoot, or drop photos here.")).foregroundStyle(.secondary)
            Button(tr("Chọn ảnh…", "Choose Photos…"), systemImage: "photo.badge.plus") { model.chooseFiles() }.buttonStyle(AlbaButton(kind: .main)).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct CanvasHost: NSViewRepresentable {
    let model: AppModel
    let grid: Bool
    let draggable: Bool

    final class Coordinator { var start: CGPoint? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PhotoCanvas { model.canvas }

    func updateNSView(_ canvas: PhotoCanvas, context: Context) {
        canvas.showGrid = grid
        let state = context.coordinator
        canvas.onDrag = draggable ? { move, ended in
            if ended { state.start = nil } else { model.dragCrop(move, canvas.shownWidth, &state.start) }
        } : nil
    }
}

struct Viewer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let bad = model.focus.map(model.broken.contains) ?? false
        let cropping = model.tool == .crop && !model.showOriginal && !model.holdOriginal
        ZStack {
            CanvasHost(model: model, grid: cropping, draggable: cropping).opacity(bad ? 0 : 1)
                .accessibilityLabel(model.photo?.name ?? tr("Ảnh", "Photo"))
            if bad {
                ContentUnavailableView(tr("Không đọc được \(model.photo?.name ?? "ảnh")", "Could not read \(model.photo?.name ?? "photo")"), systemImage: "photo.badge.exclamationmark", description: Text(tr("File có thể đã bị di chuyển hoặc định dạng chưa được hỗ trợ.", "The file may have moved, or its format is not supported yet.")))
            } else if !model.hasFrame { ProgressView().controlSize(.large) } else if model.actualSize && model.sharpening {
                ProgressView().controlSize(.small).padding(8).background(.regularMaterial, in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(12)
            }
            if !bad && model.hasFrame {
                CompareLabels()
                CompareBar().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(12)
            }
        }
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
                if photo.needsLevelReview { badge("level", tr("Chưa chắc đường chân trời, hãy xem lại", "Horizon is uncertain, please check")) }
                if photo.backup == .failed { badge("externaldrive.badge.xmark", tr("Sao lưu lỗi", "Backup failed")) }
                if photo.edited { badge("pencil", tr("Đã sửa riêng", "Edited")) }
            }.padding(5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Brand.primary : .clear, lineWidth: focused ? 3 : 1.5))
        .contentShape(Rectangle())
        .onTapGesture {
            let f = NSEvent.modifierFlags
            model.select(photo.id, command: f.contains(.command), shift: f.contains(.shift))
        }
        .contextMenu {
            Button(tr("Chép chỉnh sửa", "Copy Edits")) { model.select(photo.id); model.copyEdits() }
            Button(tr("Dán chỉnh sửa", "Paste Edits")) { if !model.selection.contains(photo.id) { model.select(photo.id) }; model.pasteEdits() }.disabled(model.clipboard == nil)
            Divider()
            Button(tr("Hiện file gốc trong Finder", "Show Original File in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([photo.url]) }
            Button(tr("Bỏ khỏi phiên", "Remove from Session")) { if !model.selection.contains(photo.id) { model.select(photo.id) }; model.removeSelected() }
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
                    Button(tr("Xem lại cân ngang", "Check horizon"), systemImage: "level") { model.tool = .crop }.buttonStyle(.plain).foregroundStyle(Brand.selected).underline()
                }
            }
            Spacer()
            if model.export.running {
                ProgressView(value: Double(model.export.done), total: Double(max(model.export.total, 1))).tint(Brand.primary).frame(width: 90)
                Text(tr("Xuất \(model.export.done)/\(model.export.total)", "Exporting \(model.export.done)/\(model.export.total)")).monospacedDigit()
            }
            if model.selection.count > 1 { Text(tr("Đang chọn \(model.selection.count) ảnh", "\(model.selection.count) photos selected")).foregroundStyle(.secondary) }
            Toggle(tr("Tự chuyển sang ảnh mới", "Jump to new photos"), isOn: $model.followNew).toggleStyle(.checkbox)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.bar)
    }
}
