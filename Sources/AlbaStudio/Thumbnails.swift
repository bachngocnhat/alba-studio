import AlbaCore
import SwiftUI

/// One observable box per photo, so a new thumbnail redraws its own cell and not the whole strip.
@MainActor
final class ThumbStore {
    @MainActor @Observable
    final class Box { fileprivate(set) var image: CGImage? }
    private var boxes: [UUID: Box] = [:]
    var count: Int { boxes.values.reduce(0) { $0 + ($1.image == nil ? 0 : 1) } }

    func box(_ id: UUID) -> Box {
        if let b = boxes[id] { return b }
        let b = Box()
        boxes[id] = b
        return b
    }

    subscript(_ id: UUID) -> CGImage? {
        get { box(id).image }
        set { box(id).image = newValue }
    }

    func remove(_ id: UUID) { boxes[id] = nil }
    func removeAll() { boxes = [:] }
}

struct Thumb: View {
    @Environment(AppModel.self) private var model
    let photo: Photo
    var height: CGFloat
    var body: some View {
        ThumbFace(id: photo.id, name: photo.name, height: height, box: model.thumbnails.box(photo.id), selected: model.selection.contains(photo.id), focused: model.focus == photo.id,
                  broken: model.broken.contains(photo.id), level: photo.needsLevelReview, unsaved: photo.backup == .failed, edited: photo.edited, model: model)
            .equatable()
    }
}

private struct ThumbFace: View, Equatable {
    let id: UUID
    let name: String
    let height: CGFloat
    let box: ThumbStore.Box
    let selected, focused, broken, level, unsaved, edited: Bool
    let model: AppModel

    nonisolated static func == (a: ThumbFace, b: ThumbFace) -> Bool {
        a.id == b.id && a.name == b.name && a.height == b.height && a.box === b.box && a.selected == b.selected && a.focused == b.focused
            && a.broken == b.broken && a.level == b.level && a.unsaved == b.unsaved && a.edited == b.edited
    }

    var body: some View {
        ZStack {
            Color(platform: .well)
            if let t = box.image {
                Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fit).padding(4)
            } else if broken {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
        .frame(height: height)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 3) {
                if level { badge("level", tr("Chưa chắc đường chân trời, hãy xem lại", "Horizon is uncertain, please check")) }
                if unsaved { badge("externaldrive.badge.xmark", tr("Sao lưu lỗi", "Backup failed")) }
                if edited { badge("pencil", tr("Đã sửa riêng", "Edited")) }
            }.padding(5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Brand.primary : .clear, lineWidth: focused ? 3 : 1.5))
        .contentShape(Rectangle())
        .onTapGesture {
            #if os(macOS)
            let f = NSEvent.modifierFlags
            model.click(id, command: f.contains(.command), shift: f.contains(.shift))
            #else
            let f = KeyCatcher.flags
            model.click(id, command: model.selecting || f.contains(.command), shift: f.contains(.shift))
            #endif
        }
        .contextMenu {
            if Device.isPad && model.grid { Button(tr("Xem lớn", "Open"), systemImage: "photo") { model.select(id); model.grid = false } }
            Button(tr("Chép chỉnh sửa", "Copy Edits")) { model.select(id); model.copyEdits() }
            Button(tr("Dán chỉnh sửa", "Paste Edits")) { pick(); model.pasteEdits() }.disabled(model.clipboard == nil)
            if model.selection.count > 1, model.selection.contains(id) {
                Button(tr("Khớp màu theo ảnh đang xem", "Match Selected to This Photo")) { model.matchSelected() }.disabled(!model.canMatch)
                if model.canCollage { Button(tr("Ghép các ảnh đang chọn…", "Collage Selected Photos…")) { model.startCollage() } }
            }
            Divider()
            Button(Device.words(tr("Hiện file gốc trong Finder", "Show Original File in Finder"), pad: tr("Mở file gốc trong Tệp", "Show Original in Files"))) { model.index(id).map { FileViewer.reveal(model.session.photos[$0].url) } }
            Button(tr("Bỏ khỏi phiên…", "Remove from Session…"), role: .destructive) { pick(); model.askToRemove() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func pick() { if !model.selection.contains(id) { model.select(id) } }

    private func badge(_ icon: String, _ help: String) -> some View {
        Image(systemName: icon).font(.system(size: 9, weight: .bold)).padding(4).background(.regularMaterial, in: Circle()).help(help)
    }
}
