#if os(iOS)
import AlbaCore
import PhotosUI
import SwiftUI

/// The iPhone, held upright: a grid with all photos, and one photo with its tools below it.
struct PhoneMainView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var saving = false

    var body: some View {
        @Bindable var model = model
        Group {
            if model.grid || model.photo == nil { PhoneGrid(saving: $saving) } else { PhoneEditor(saving: $saving) }
        }
        .background(Color(platform: .panel).ignoresSafeArea())
        .photosPicker(isPresented: $model.pickPhotos, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await model.addPicked(items) }
        }
        .sheet(isPresented: $saving) { PhoneSaveSheet() }
        .fullScreenCover(item: $model.collage) { CollageSheet(editor: $0) }
        .alert(tr("Có ảnh đã được sửa riêng", "Some photos have their own edits"), isPresented: $model.pasteWarning) {
            Button(tr("Ghi đè chỉnh sửa", "Overwrite Edits"), role: .destructive) { model.pasteEdits(confirmed: true) }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(tr("Dán sẽ thay chỉnh sửa hiện có của các ảnh đang chọn. Bạn vẫn hoàn tác được.", "Pasting replaces the current edits on the selected photos. You can undo it.")) }
        .alert(RemoveText.title(model.removing.count), isPresented: $model.removeWarning) {
            // The app has its own copy of every photo, so nothing is kept that can no longer be seen.
            Button(RemoveText.button(model.removing.count), role: .destructive) {
                model.removeSelected(model.removing, deleting: true)
                model.selecting = false
            }
            Button(tr("Hủy", "Cancel"), role: .cancel) {}
        } message: { Text(RemoveText.note) }
        .onChange(of: model.export.running, initial: true) { _, busy in UIApplication.shared.isIdleTimerDisabled = busy }
    }
}

struct PhoneBarIcon: View {
    let title: String, icon: String
    var body: some View {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 42, height: 40).contentShape(Rectangle()).accessibilityLabel(title)
    }
}

private struct AddMenu<L: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder let label: L
    var body: some View {
        Menu {
            Button(tr("Từ thư viện Ảnh", "From Photos"), systemImage: "photo.on.rectangle") { model.pickPhotos = true }
            Button(tr("Từ Tệp", "From Files"), systemImage: "folder") { model.chooseFiles() }
        } label: { label } primaryAction: { model.pickPhotos = true }
    }
}

struct PhoneGrid: View {
    @Environment(AppModel.self) private var model
    @Binding var saving: Bool

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack(alignment: .top) {
                if model.session.photos.isEmpty { empty } else { photos }
                Toast()
            }
            .frame(maxHeight: .infinity)
            if model.selecting { actions }
        }
        .onDisappear { model.selecting = false }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            if model.selecting {
                Text(model.selection.isEmpty ? tr("Chọn ảnh", "Select Photos") : tr("Đã chọn \(model.selection.count) ảnh", "\(model.selection.count) selected")).font(.headline).padding(.leading, 6)
                Spacer()
                let all = model.selection.count == model.session.photos.count
                Button(all ? tr("Bỏ chọn", "Clear") : tr("Tất cả", "All")) { if all { model.selection = [] } else { model.selectAll() } }.padding(.horizontal, 10)
                Button(tr("Xong", "Done")) { model.selecting = false }.fontWeight(.semibold).padding(.horizontal, 6)
            } else {
                BrandMark(size: 26).padding(.leading, 4)
                (Text("Alba").bold().foregroundStyle(Brand.text) + Text(" Studio").fontWeight(.light)).font(.title3).padding(.leading, 4)
                Spacer()
                if model.importing > 0 {
                    ProgressView().controlSize(.small)
                    Text("\(model.importing)").font(.footnote).monospacedDigit().foregroundStyle(.secondary).padding(.trailing, 4)
                }
                AppearanceMenu().environment(\.inBar, true)
                if !model.session.photos.isEmpty {
                    Button { model.selection = []; model.selecting = true } label: { PhoneBarIcon(title: tr("Chọn", "Select"), icon: "checkmark.circle") }.buttonStyle(BarButton())
                    AddMenu { PhoneBarIcon(title: tr("Thêm ảnh", "Add Photos"), icon: "plus") }.tint(.primary)
                }
            }
        }
        .tint(Brand.text)
        .padding(.horizontal, 10)
        .frame(height: 46)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            BrandMark(size: 88)
            Text(tr("Chọn ảnh để bắt đầu", "Choose photos to start")).font(.title2)
            Text(tr("App chỉnh trên bản sao, ảnh gốc trong thư viện giữ nguyên.", "The app edits copies. The originals in your library stay as they are."))
                .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
            Button(tr("Từ thư viện Ảnh", "From Photos"), systemImage: "photo.on.rectangle") { model.pickPhotos = true }.buttonStyle(AlbaButton(kind: .main)).padding(.top, 8)
            Button(tr("Từ Tệp", "From Files"), systemImage: "folder") { model.chooseFiles() }.buttonStyle(AlbaButton())
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var photos: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 3)], spacing: 3) {
                    ForEach(model.session.photos.reversed()) { PhoneCell(photo: $0, saving: $saving) }
                }
                .padding(.horizontal, 3)
            }
            .onAppear { if let f = model.focus { proxy.scrollTo(f, anchor: .center) } }
        }
    }

    private var actions: some View {
        let none = model.selection.isEmpty
        return HStack(spacing: 0) {
            action(tr("Chỉnh chung", "Edit"), "slider.horizontal.3") {
                if !model.selection.contains(where: { $0 == model.focus }) { model.focus = model.session.photos.last { model.selection.contains($0.id) }?.id }
                model.grid = false
                model.refresh()
            }
            action(tr("Dán", "Paste"), "doc.on.clipboard") { model.pasteEdits() }.disabled(model.clipboard == nil)
            action(tr("Ghép ảnh", "Collage"), "rectangle.3.group") { model.startCollage() }
            action(tr("Lưu", "Save"), "square.and.arrow.down") { saving = true }
            action(tr("Bỏ", "Remove"), "trash") { model.askToRemove() }
        }
        .disabled(none)
        .padding(.top, 6)
        .overlay(alignment: .top) { Divider() }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View { Button(action: run) { PhoneTab(title: title, icon: icon, on: false) }.buttonStyle(BarButton()) }
}

struct PhoneTab: View {
    let title: String, icon: String
    let on: Bool
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 18)).frame(height: 22)
            Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(on ? Brand.text : .primary)
        .frame(maxWidth: .infinity, minHeight: 46)
        .contentShape(Rectangle())
    }
}

private struct PhoneCell: View {
    @Environment(AppModel.self) private var model
    let photo: Photo
    @Binding var saving: Bool
    var height: CGFloat?

    var body: some View {
        let id = photo.id, on = model.selecting && model.selection.contains(id)
        Color(platform: .well)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let t = model.thumbnails.box(id).image { Image(decorative: t, scale: 1).resizable().interpolation(.high).scaledToFill() }
                else if model.broken.contains(id) { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
                else { ProgressView().controlSize(.small) }
            }
            .clipped()
            .overlay { if on { Color.white.opacity(0.25).overlay(Rectangle().strokeBorder(Brand.primary, lineWidth: 3)) } }
            .overlay(alignment: .bottomTrailing) {
                if model.selecting {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20)).foregroundStyle(.white, on ? Brand.primary : .clear).shadow(radius: 2).padding(6)
                } else if photo.edited {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).shadow(radius: 2).padding(6)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if model.selecting {
                    if on { model.selection.remove(id) } else { model.selection.insert(id) }
                } else { open() }
            }
            .contextMenu {
                if !model.selecting {
                    Button(tr("Mở", "Open"), systemImage: "photo") { open() }
                    Button(tr("Chép chỉnh sửa", "Copy Edits"), systemImage: "doc.on.doc") { model.select(id); model.copyEdits() }
                    Button(tr("Dán chỉnh sửa", "Paste Edits"), systemImage: "doc.on.clipboard") { model.select(id); model.pasteEdits() }.disabled(model.clipboard == nil)
                    Button(tr("Lưu hoặc chia sẻ…", "Save or Share…"), systemImage: "square.and.arrow.up") { model.select(id); saving = true }
                    Button(tr("Bỏ ảnh…", "Remove…"), systemImage: "trash", role: .destructive) { model.select(id); model.askToRemove() }
                }
            }
            .modifier(LoadsThumb(id: id))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(photo.originalName)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func open() {
        model.grid = false
        model.select(photo.id)
    }
}

/// Draws a small picture when its cell is scrolled into view, and lets go of far ones once there are many.
struct LoadsThumb: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: UUID
    func body(content: Content) -> some View {
        content
            .onAppear {
                model.shownCells.insert(id)
                if model.thumbnails[id] == nil { model.refreshThumbnail(id) }
            }
            .onDisappear {
                model.shownCells.remove(id)
                if model.thumbnails.count > 150 { model.thumbnails[id] = nil }
            }
    }
}
#endif
