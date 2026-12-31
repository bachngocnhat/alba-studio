import PhotosUI
import SwiftUI
import AlbaCore

#if os(macOS)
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
        .sheet(item: $model.collage) { CollageSheet(editor: $0) }
        .confirmationDialog(tr("Có ảnh đã được sửa riêng", "Some photos have their own edits"), isPresented: $model.pasteWarning) {
            Button(tr("Ghi đè chỉnh sửa", "Overwrite Edits"), role: .destructive) { model.pasteEdits(confirmed: true) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(tr("Dán sẽ thay chỉnh sửa hiện có của các ảnh đang chọn. Bạn vẫn hoàn tác được bằng ⌘Z.", "Pasting replaces the current edits on the selected photos. You can undo it with ⌘Z.")) }
        .confirmationDialog(RemoveText.title(model.removing.count), isPresented: $model.removeWarning) {
            Button(RemoveText.button(model.removing.count), role: .destructive) { model.removeSelected(model.removing) }.keyboardShortcut(.defaultAction)
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(RemoveText.note) }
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
            CollageButton()
            ExportButton()
        }
    }
}
#endif

@MainActor
enum RemoveText {
    static func title(_ n: Int) -> String {
        if Device.isPhone { return n == 1 ? tr("Bỏ ảnh này?", "Remove this photo?") : tr("Bỏ \(n) ảnh đang chọn?", "Remove the \(n) selected photos?") }
        return n == 1 ? tr("Bỏ ảnh này khỏi phiên?", "Remove this photo from the session?") : tr("Bỏ \(n) ảnh đang chọn khỏi phiên?", "Remove the \(n) selected photos from the session?")
    }
    static func button(_ n: Int) -> String { n == 1 ? tr("Bỏ ảnh", "Remove Photo") : tr("Bỏ \(n) ảnh", "Remove \(n) Photos") }
    static var note: String {
        if Device.isPhone { return tr("Các chỉnh sửa trong app sẽ mất. Ảnh trong thư viện Ảnh không bị ảnh hưởng.", "The edits in this app will be lost. Your photo library is not affected.") }
        return Device.words(tr("File gốc vẫn còn trên máy. Thêm lại ảnh thì các chỉnh sửa cũng trở lại.", "The original files stay on your Mac. If you add the photos again, their edits come back."),
                     pad: tr("Bỏ ảnh thì file vẫn nằm trong app Tệp. Xóa luôn file sẽ lấy lại dung lượng nhưng không hoàn tác được. Ảnh trong thư viện Ảnh không bị ảnh hưởng.", "Removed photos keep their files in the Files app. Deleting the files too frees space and can't be undone. Your photo library is not affected."))
    }
}

struct SessionMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Menu {
            Button(tr("Phiên chụp mới…", "New Session…"), systemImage: "plus") { model.showSession = true }
            Button(tr("Mở thư mục phiên", "Open Session Folder"), systemImage: "folder") { FileViewer.open(model.session.folderURL) }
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
        Toggle(isOn: $model.showOriginal) { BarLabel(title: tr("Ảnh gốc", "Original"), icon: "rectangle.righthalf.inset.filled") }.help(tr("Xem ảnh gốc (⌘B)", "Show original (⌘B)"))
        Toggle(isOn: $model.showClipping) { BarLabel(title: tr("Cháy/thiếu sáng", "Clipping"), icon: "exclamationmark.triangle") }.help(tr("Đánh dấu vùng cháy và thiếu sáng (⌘J)", "Mark blown highlights and crushed shadows (⌘J)"))
        Toggle(isOn: $model.actualSize) { BarLabel(title: "100%", icon: "plus.magnifyingglass") }.help(tr("Phóng 100% (⌘1). Giữ ⌘ và cuộn chuột để phóng to, thu nhỏ", "Zoom to 100% (⌘1). Hold ⌘ and scroll to zoom"))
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
            if !Device.isPhone { Picker(tr("Thanh công cụ", "Tool panel"), selection: $model.panelOnLeft) {
                Label(tr("Bên trái", "On the left"), systemImage: "sidebar.left").tag(true)
                Label(tr("Bên phải", "On the right"), systemImage: "sidebar.right").tag(false)
            }.pickerStyle(.inline)
            Picker(tr("Dải ảnh trong app", "Photo strip in the app"), selection: $model.filmstrip) {
                ForEach([StripPlace.bottom, .left, .right]) { Text($0.title).tag($0) }
            }.pickerStyle(.inline) }
            Picker(tr("Ngôn ngữ", "Language"), selection: $model.language) {
                ForEach(Language.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.inline)
        } label: { BarLabel(title: tr("Giao diện", "Appearance"), icon: model.theme.icon) }
        .help(tr("Sáng, tối và vị trí thanh công cụ", "Appearance, panel side and language"))
    }
}

struct CollageButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.startCollage() } label: { BarLabel(title: tr("Ghép ảnh", "Collage"), icon: "rectangle.3.group") }
            .disabled(model.session.photos.count < 2)
            .help(tr("Ghép 2 đến 4 ảnh đang chọn thành một ảnh (⇧⌘G)", "Put the 2 to 4 selected photos in one picture (⇧⌘G)"))
    }
}

struct ExportButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.showExport = true } label: { BarLabel(title: tr("Xuất ảnh", "Export"), icon: "square.and.arrow.up") }
            .disabled(model.session.photos.isEmpty)
            .help(tr("Xuất ảnh (⌘E)", "Export (⌘E)"))
    }
}

#if os(macOS)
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
#endif

struct CenterView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let strip = model.session.photos.isEmpty || model.grid ? StripPlace.off : model.filmstrip
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if strip == .left { SideFilmstrip(); Divider() }
                ZStack(alignment: .top) {
                    Color(platform: .workspace)
                    if model.session.photos.isEmpty { EmptyState() } else if model.grid { GridView() } else { Viewer() }
                    Toast()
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

struct Toast: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let t = model.toast {
            Text(t).padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                .padding(12)
                .onTapGesture { model.toast = nil }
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
            #if os(macOS)
            Button(tr("Chọn ảnh…", "Choose Photos…"), systemImage: "photo.badge.plus") { model.chooseFiles() }.buttonStyle(AlbaButton(kind: .main)).controlSize(.large)
            #else
            HStack(spacing: 10) {
                Button(tr("Từ thư viện Ảnh", "From Photos"), systemImage: "photo.on.rectangle") { model.pickPhotos = true }.buttonStyle(AlbaButton(kind: .main))
                Button(tr("Từ Tệp, thẻ nhớ", "From Files or Card"), systemImage: "folder") { model.chooseFiles() }.buttonStyle(AlbaButton())
            }
            .controlSize(.large)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(platform: .panel))
    }
}

#if os(macOS)
typealias CanvasRepresentable = NSViewRepresentable
#else
typealias CanvasRepresentable = UIViewRepresentable
#endif

struct CanvasHost: CanvasRepresentable {
    let model: AppModel
    let grid: Bool
    let draggable: Bool

    final class Coordinator { var start: CGPoint? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    #if os(macOS)
    func makeNSView(context: Context) -> PhotoCanvas { model.canvas }
    func updateNSView(_ canvas: PhotoCanvas, context: Context) { update(canvas, context) }
    #else
    func makeUIView(context: Context) -> PhotoCanvas { model.canvas }
    func updateUIView(_ canvas: PhotoCanvas, context: Context) { update(canvas, context) }
    #endif

    private func update(_ canvas: PhotoCanvas, _ context: Context) {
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
    private static let cell: CGFloat = 170, gap: CGFloat = 12
    /// As many as the adaptive grid below fits in, for the ↑ and ↓ keys.
    static func columns(_ width: CGFloat) -> Int { max(Int((width + gap) / (cell + gap)), 1) }
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell), spacing: Self.gap)], spacing: 14) {
                ForEach(model.session.photos) { p in
                    VStack(spacing: 5) {
                        Thumb(photo: p, height: 140)
                        Text(p.name).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.select(p.id); model.grid = false })
                    .id(p.id)
                }
            }
            .background(GeometryReader { g in
                Color.clear.onChange(of: g.size.width, initial: true) { _, w in model.gridColumns = Self.columns(w) }
            })
            .padding(16)
        }
        .onAppear { if let f = model.focus { proxy.scrollTo(f) } }
        .onChange(of: model.focus) { _, f in if let f { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(f) } } }
        }
    }
}

private struct Checkbox: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.toggleStyle(.checkbox)
        #else
        content.toggleStyle(CheckboxStyle())
        #endif
    }
}

#if os(iOS)
/// The iPad has no checkboxes of its own.
private struct CheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                configuration.label
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
#endif

struct StatusBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            if let p = model.photo {
                Text(p.name).lineLimit(1).truncationMode(.middle)
                if !(Device.isPad && model.selection.count > 1) { Group {
                    if let v = p.info.shutterText { Text(v) }
                    if let v = p.info.aperture { Text(String(format: "f/%g", v)) }
                    if let v = p.info.iso { Text("ISO \(v)") }
                    if let v = p.info.focalLength { Text(String(format: "%gmm", v)) }
                }.monospacedDigit().foregroundStyle(.secondary) }
                if p.needsLevelReview {
                    Button(tr("Xem lại cân ngang", "Check horizon"), systemImage: "level") { model.tool = .crop }.buttonStyle(.plain).foregroundStyle(Brand.selected).underline()
                }
            }
            Spacer()
            if model.export.running {
                ProgressView(value: Double(model.export.done), total: Double(max(model.export.total, 1))).tint(Brand.primary).frame(width: 90)
                Text(tr("Xuất \(model.export.done)/\(model.export.total)", "Exporting \(model.export.done)/\(model.export.total)")).monospacedDigit()
            }
            if model.selecting && model.selection.count < model.session.photos.count {
                Button(tr("Chọn tất cả", "Select All"), systemImage: "checkmark.circle") { model.selectAll() }.buttonStyle(.plain)
            }
            if model.selection.count > 1 {
                Text(tr("Đang chọn \(model.selection.count) ảnh", "\(model.selection.count) photos selected")).foregroundStyle(.secondary)
            }
            // Without a keyboard there is no Delete key, so on the iPad the button is there for one photo too.
            if model.selection.count > 1 || Device.isPad && model.photo != nil {
                Button(tr("Bỏ khỏi phiên…", "Remove from Session…"), systemImage: "trash") { model.askToRemove() }.buttonStyle(.plain)
                    .help(tr("Bỏ các ảnh đang chọn khỏi phiên (phím Delete)", "Remove the selected photos from the session (Delete key)"))
            }
            Toggle(tr("Tự chuyển sang ảnh mới", "Jump to new photos"), isOn: $model.followNew).modifier(Checkbox())
        }
        .font(Device.isPad ? .footnote : .callout)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Device.height(30, pad: 32))
        .background(.bar)
    }
}
