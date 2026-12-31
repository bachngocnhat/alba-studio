import AlbaCore
import SwiftUI

/// A titled group that can be folded away. A dot shows edits inside, so nothing hides unnoticed.
struct Fold<Content: View>: View {
    @Environment(AppModel.self) private var model
    @AppStorage private var open: Bool
    private let title: String
    private let edited: ((EditSettings) -> Bool)?
    private let reset: ((inout EditSettings) -> Void)?
    private let key: String
    /// The reset leaves other selected photos alone.
    private let onlyShown: Bool
    private let content: Content

    init(title: String, key: String, open: Bool = true, onlyShown: Bool = false, edited: ((EditSettings) -> Bool)? = nil, reset: ((inout EditSettings) -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.key = key
        self.onlyShown = onlyShown
        self.edited = edited
        self.reset = reset
        self.content = content()
        _open = AppStorage(wrappedValue: open, "fold." + key)
    }

    var body: some View {
        let changed = edited?(model.live.settings) == true
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                        Text(title).font(.headline)
                        if changed && !open { Circle().fill(Brand.primary).frame(width: 6, height: 6).accessibilityLabel(tr("Có chỉnh sửa", "Has edits")) }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(open ? tr("Đang mở", "Expanded") : tr("Đang thu gọn", "Collapsed"))
                if let reset { ResetIcon(visible: changed, help: tr("Đặt lại phần “\(title)”", "Reset “\(title)”")) { model.edit("reset \(key) \(Date())", only: onlyShown ? model.focus : nil, reset) } }
            }
            .frame(height: Device.height(18, pad: 26))
            if open { content }
        }
    }
}
