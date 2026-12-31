#if os(iOS)
import AlbaCore
import SwiftUI

/// The bar above the photo, laid out as the window toolbar on the Mac. The system's own bar draws every button as a large
/// glass pill, which is too heavy beside a photo.
struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showSessions: Bool
    let compact: Bool

    var body: some View {
        ZStack {
            HStack(spacing: 2) {
                session
                Spacer(minLength: 160)
                Button { model.selecting.toggle() } label: {
                    BarLabel(title: model.selecting ? tr("Xong", "Done") : tr("Chọn", "Select"), icon: model.selecting ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .buttonStyle(BarButton(on: model.selecting))
                .disabled(model.session.photos.isEmpty)
                Button { model.undo() } label: { BarLabel(title: tr("Hoàn tác", "Undo"), icon: "arrow.uturn.backward") }
                Button { model.redo() } label: { BarLabel(title: tr("Làm lại", "Redo"), icon: "arrow.uturn.forward") }
                line
                if !compact {
                    ViewToggles().toggleStyle(BarToggle())
                    line
                }
                Menu {
                    Button(tr("Từ thư viện Ảnh…", "From Photos Library…"), systemImage: "photo.on.rectangle") { model.pickPhotos = true }
                    Button(tr("Từ Tệp hoặc thẻ nhớ…", "From Files or Memory Card…"), systemImage: "folder.badge.plus") { model.chooseFiles() }
                } label: { BarLabel(title: tr("Thêm ảnh", "Add Photos"), icon: "photo.badge.plus") }
                if compact {
                    Menu {
                        Group {
                            ViewToggles()
                            OutputMenu()
                            AppearanceMenu()
                            CollageButton()
                        }
                        .environment(\.inBar, false)
                    } label: { BarLabel(title: tr("Thêm", "More"), icon: "ellipsis.circle") }
                } else {
                    OutputMenu()
                    AppearanceMenu()
                    CollageButton()
                }
                ExportButton()
            }
            Segments(title: tr("Chế độ xem", "View"), selection: Bindable(model).grid, items: [(tr("Xem lớn", "Viewer"), false), (tr("Lưới ảnh", "Grid"), true)])
                .frame(width: 168)
        }
        .buttonStyle(BarButton())
        .environment(\.inBar, true)
        .padding(.horizontal, 10)
        .frame(height: 42)
        .modifier(ClearOfWindowButtons())
        .background(Color(platform: .panel))
    }

    private var line: some View { Divider().frame(height: 18).padding(.horizontal, 5) }

    private var session: some View {
        Menu {
            Button(tr("Phiên chụp mới…", "New Session…"), systemImage: "plus") { model.showSession = true }
            Button(tr("Các phiên đã lưu…", "Saved Sessions…"), systemImage: "clock.arrow.circlepath") { model.reloadSavedSessions(); showSessions = true }
            Button(tr("Mở thư mục phiên trong Tệp", "Open Session Folder in Files"), systemImage: "folder") { FileViewer.open(model.session.folderURL) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 15)).frame(width: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.importing > 0 ? tr("Đang lấy ảnh… \(model.importing)", "Getting photos… \(model.importing)") : model.session.name).font(.callout.weight(.semibold))
                    Text(tr("\(model.session.photos.count) ảnh, \(model.session.shots) shot", "Photos: \(model.session.photos.count), shots: \(model.session.shots)")).font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: 260, minHeight: 34, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(tr("Phiên chụp", "Session"))
    }
}

private struct BarButton: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .foregroundStyle(Color.primary)
                .modifier(SoftFill(on: on || configuration.isPressed))
                .opacity(enabled ? 1 : 0.35)
        }
    }
}

private struct BarToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(BarButton(on: configuration.isOn))
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// In a window that does not fill the screen, the system puts its close and size buttons in the corner.
private struct ClearOfWindowButtons: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.containerCornerOffset(.leading, sizeToFit: true) } else { content }
    }
}
#endif
