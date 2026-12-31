#if os(iOS)
import AlbaCore
import SwiftUI

/// Finished pictures only pass through the app on their way to the photo library or to another app.
enum PhoneOutput {
    static func folder() -> URL {
        let all = FileManager.default.temporaryDirectory.appendingPathComponent("out")
        // What was shared before has arrived by now.
        try? FileManager.default.removeItem(at: all)
        return all.appendingPathComponent(UUID().uuidString)
    }

    @MainActor static func share(_ files: [URL]) {
        guard !files.isEmpty, let top = UIApplication.shared.topController else { return }
        let c = UIActivityViewController(activityItems: files, applicationActivities: nil)
        c.popoverPresentationController?.sourceView = top.view
        c.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 40, width: 1, height: 1)
        top.present(c, animated: true)
    }
}

struct PhoneSaveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        let ids = model.targets, busy = model.export.running
        VStack(alignment: .leading, spacing: 18) {
            Text(ids.count > 1 ? tr("Lưu \(ids.count) ảnh", "Save \(ids.count) Photos") : tr("Lưu ảnh", "Save Photo")).font(.title3.bold())
            row(tr("Cạnh dài", "Long edge")) {
                Segments(title: tr("Cạnh dài", "Long edge"), selection: $model.exportOptions.longEdge, items: [(tr("Gốc", "Original"), 0), ("4096", 4096), ("2048", 2048), ("1080", 1080)])
            }
            row(tr("Chất lượng", "Quality")) {
                HStack {
                    AlbaSlider(title: tr("Chất lượng", "Quality"), value: model.exportOptions.quality, range: 0.5...1) { model.exportOptions.quality = $0 }
                    Text("\(Int((model.exportOptions.quality * 100).rounded()))%").font(.callout).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            if model.export.total > 0, busy || !model.export.problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if busy { ProgressView(value: Double(model.export.done), total: Double(model.export.total)).tint(Brand.primary) }
                    ForEach(model.export.problems.prefix(3), id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.footnote) }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if busy { Button { model.cancelExport() } label: { wide(tr("Dừng", "Stop"), "stop.fill") } } else {
                    Button { run(ids, share: true) } label: { wide(tr("Chia sẻ", "Share"), "square.and.arrow.up") }
                    Button { run(ids, share: false) } label: { wide(tr("Lưu vào Ảnh", "Save to Photos"), "square.and.arrow.down") }.buttonStyle(AlbaButton(kind: .main))
                }
            }
            .buttonStyle(AlbaButton()).controlSize(.large)
        }
        .padding(20)
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .onAppear { if !busy { model.export = ExportProgress() } }
    }

    private func wide(_ title: String, _ icon: String) -> some View { Label(title, systemImage: icon).frame(maxWidth: .infinity) }

    private func row<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.callout).frame(width: 78, alignment: .leading)
            content()
        }
    }

    private func run(_ ids: [UUID], share: Bool) {
        var options = model.exportOptions
        (options.format, options.writeSidecar) = (.jpeg, false)
        model.runExport(ids, to: PhoneOutput.folder(), options: options) { files in
            guard !files.isEmpty else { return }
            if share {
                PhoneOutput.share(files)
                return
            }
            if let e = await PhotoLibrary.save(files) { return model.export.problems.append(e) }
            guard model.export.problems.isEmpty else { return model.export.problems.append(tr("Các ảnh còn lại đã lưu vào thư viện Ảnh", "The other photos were saved to your library")) }
            model.selecting = false
            model.say(tr("Đã lưu \(files.count) ảnh vào thư viện Ảnh", "Saved to your photo library: \(files.count)"))
            dismiss()
        }
    }
}
#endif
