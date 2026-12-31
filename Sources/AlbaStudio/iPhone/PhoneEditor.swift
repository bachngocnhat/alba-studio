#if os(iOS)
import AlbaCore
import PhotosUI
import SwiftUI

/// One photo with the tools below it, where the thumb reaches them.
struct PhoneEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var saving: Bool
    @State private var showInfo = false
    private let tools: [Tool] = [.preset, .light, .effects, .crop, .frame]

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                bar
                ZStack(alignment: .top) {
                    Color(platform: .workspace)
                    Viewer()
                    Toast()
                }
                .clipped()
                if model.panelHidden {
                    if model.session.photos.count > 1 { PhoneStrip() }
                } else if model.tool == .preset { PhonePresets() } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            switch model.tool {
                            case .light: LightPanel()
                            case .effects: EffectsPanel()
                            case .crop: CropPanel()
                            default: FramePanel()
                            }
                        }
                        .padding(.horizontal, 18).padding(.vertical, 14)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .buttonStyle(AlbaButton())
                    // Another tool starts at its top.
                    .id(model.tool)
                    .frame(height: min(max(g.size.height * 0.37, 230), 340))
                }
                Divider()
                row
            }
        }
        // The keyboard covers the tools, and the photo stays where it is.
        .sheet(isPresented: $showInfo) {
            ScrollView { VStack(alignment: .leading, spacing: 18) { InfoPanel() }.padding(20) }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            Button { model.leaveEditor() } label: { PhoneBarIcon(title: tr("Tất cả ảnh", "All Photos"), icon: "chevron.left") }
            Button { model.undo() } label: { PhoneBarIcon(title: tr("Hoàn tác", "Undo"), icon: "arrow.uturn.backward") }
            Button { model.redo() } label: { PhoneBarIcon(title: tr("Làm lại", "Redo"), icon: "arrow.uturn.forward") }
            Spacer(minLength: 4)
            if model.selection.count > 1 { Text(tr("Chỉnh \(model.selection.count) ảnh", "Editing \(model.selection.count)")).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 4)
            Menu {
                Section {
                    Button(tr("Chép chỉnh sửa", "Copy Edits"), systemImage: "doc.on.doc") { model.copyEdits(); model.say(tr("Đã chép chỉnh sửa. Mở ảnh khác rồi bấm Dán.", "Edits copied. Open another photo and choose Paste.")) }
                    Button(tr("Dán chỉnh sửa", "Paste Edits"), systemImage: "doc.on.clipboard") { model.pasteEdits() }.disabled(model.clipboard == nil)
                    if model.canMatch { Button(tr("Khớp màu các ảnh đang chọn", "Match Selected Photos"), systemImage: "square.on.square.dashed") { model.matchSelected() } }
                }
                Section {
                    Button(tr("Đặt lại chỉnh sửa", "Reset Edits"), systemImage: "arrow.counterclockwise") { model.resetEdits() }
                    Button(tr("Thông tin ảnh", "Photo Info"), systemImage: "info.circle") { showInfo = true }
                    Button(tr("Bỏ ảnh…", "Remove…"), systemImage: "trash", role: .destructive) { model.askToRemove() }
                }
            } label: { PhoneBarIcon(title: tr("Thao tác khác", "More actions"), icon: "ellipsis.circle") }
            .tint(.primary)
            Button(tr("Lưu", "Save")) { saving = true }.buttonStyle(AlbaButton(kind: .main)).padding(.leading, 6)
        }
        .buttonStyle(BarButton())
        .padding(.horizontal, 8)
        .frame(height: 46)
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(tools) { t in
                let on = model.tool == t && !model.panelHidden
                Button {
                    // A tap on the open tool folds it away and leaves the screen to the photo.
                    if model.tool == t { model.panelHidden.toggle() } else { model.tool = t; model.panelHidden = false }
                    if model.panelHidden { model.stopTouching() }
                } label: { PhoneTab(title: t.title, icon: t.icon, on: on) }
                .buttonStyle(BarButton())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6).padding(.top, 4)
    }
}

extension AppModel {
    /// Nothing waits for a tap on the photo any more.
    func stopTouching() {
        stopPicking()
        stopChoosing()
        stopBrushing()
        stopSpotting()
    }

    func leaveEditor() {
        stopTouching()
        showOriginal = false
        compare = .off
        actualSize = false
        save()
        grid = true
    }
}

private struct PhoneStrip: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(model.session.photos.reversed()) { p in
                        Color(platform: .well).frame(width: 46, height: 46)
                            .overlay { if let t = model.thumbnails.box(p.id).image { Image(decorative: t, scale: 1).resizable().scaledToFill() } }
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.id == model.focus ? Brand.primary : .clear, lineWidth: 2.5))
                            .contentShape(Rectangle())
                            .onTapGesture { model.select(p.id) }
                            .modifier(LoadsThumb(id: p.id))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(p.originalName)
                            .accessibilityAddTraits(.isButton)
                    }
                }.padding(.horizontal, 8)
            }
            .frame(height: 58)
            .onAppear { if let f = model.focus { proxy.scrollTo(f, anchor: .center) } }
            .onChange(of: model.focus) { _, f in if let f { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(f, anchor: .center) } } }
        }
    }
}

/// The presets as pictures of the photo itself, one group at a time.
private struct PhonePresets: View {
    @Environment(AppModel.self) private var model
    @State private var group: String?
    @State private var showAll = false

    var body: some View {
        let suggested = model.suggestedPresets.map(\.preset), groups = model.presetGroups
        let titles = (suggested.isEmpty ? [] : [(AppModel.suggestions, tr("Gợi ý", "Suggested"))]) + groups.map { ($0.0, $0.0) }
        let open = group.flatMap { g in titles.first { $0.0 == g }?.0 } ?? titles.first?.0
        let shown = open == AppModel.suggestions ? suggested : groups.first { $0.0 == open }?.1 ?? []
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(titles, id: \.0) { t in
                            Button { group = t.0 } label: {
                                Text(t.1).font(.footnote.weight(t.0 == open ? .semibold : .regular)).foregroundStyle(t.0 == open ? Color.primary : .secondary)
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .background(.primary.opacity(t.0 == open ? 0.12 : 0), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(t.0 == open ? .isSelected : [])
                        }
                    }.padding(.leading, 10)
                }
                Button { showAll = true } label: { PhoneBarIcon(title: tr("Quản lý preset", "Manage Presets"), icon: "list.bullet") }.buttonStyle(BarButton()).padding(.trailing, 6)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        tile(nil)
                        ForEach(shown) { tile($0) }
                    }.padding(.horizontal, 14)
                }
                .frame(height: 98)
                .onChange(of: open, initial: true) { _, _ in
                    let id = model.settings.presetID
                    proxy.scrollTo(shown.contains { $0.id == id } ? id ?? "none" : "none", anchor: .center)
                }
            }
            // Always there, so the photo keeps its size when a preset is chosen.
            HStack(spacing: 12) {
                Text(tr("Độ mạnh", "Strength")).font(.callout)
                AlbaSlider(title: tr("Độ mạnh", "Strength"), value: model.live.settings.presetAmount, range: 0...1.5) { v in model.edit("strength") { $0.presetAmount = v } }
                Text("\(Int((model.live.settings.presetAmount * 100).rounded()))%").font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            }
            .disabled(model.settings.presetID == nil).opacity(model.settings.presetID == nil ? 0.35 : 1)
            .padding(.horizontal, 18).frame(height: 32)
        }
        .padding(.top, 6).padding(.bottom, 8)
        .sheet(isPresented: $showAll) { PresetManager() }
    }

    private func tile(_ p: Preset?) -> some View {
        let on = model.settings.presetID == p?.id
        return Button { model.choosePreset(on ? nil : p?.id, suggested: false) } label: {
            VStack(spacing: 5) {
                PresetPicture(id: p?.id ?? PresetPreviews.none, icon: p == nil ? "circle.slash" : "camera.filters")
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Brand.primary : .clear, lineWidth: 2.5))
                Text(p?.name ?? tr("Gốc", "None")).font(.caption2).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(on ? Brand.text : .primary)
            }
            .frame(width: PresetPreviews.shape.width + 6, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(p?.id ?? "none")
        .accessibilityLabel(p?.name ?? tr("Không dùng preset", "No preset"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            if let p { Button(model.favorites.contains(p.id) ? tr("Bỏ khỏi yêu thích", "Remove from Favorites") : tr("Thêm vào yêu thích", "Add to Favorites"), systemImage: "star") { model.toggleFavorite(p.id) } }
        }
    }
}

/// The full list: save, import, rename, delete and mark presets.
private struct PresetManager: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var samples: [PhotosPickerItem] = []
    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView { VStack(alignment: .leading, spacing: 18) { PresetPanel() }.padding(16) }.buttonStyle(AlbaButton())
                Toast()
            }
            .navigationTitle("Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Xong", "Done")) { dismiss() } } }
        }
        .modifier(ControlTint())
        .photosPicker(isPresented: $model.pickSamples, selection: $samples, matching: .images, preferredItemEncoding: .current)
        .onChange(of: samples) { _, items in
            guard !items.isEmpty else { return }
            samples = []
            Task { await model.learnPicked(items) }
        }
    }
}
#endif
