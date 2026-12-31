import AlbaCore
import SwiftUI

extension AppModel {
    /// The separate subjects of the photo on screen, nil when there are not at least two.
    var subjectParts: SubjectParts? {
        guard !usesDefaults, let data = photo?.analysis?.parts, !data.isEmpty else { return nil }
        if let hit = partsCache, hit.data == data { return hit.parts }
        guard let parts = SubjectParts(data) else { return nil }
        partsCache = (data, parts)
        return parts
    }

    func toggleChoosing() {
        if choosing { return stopChoosing() }
        guard subjectParts != nil else { return }
        stopPicking()
        stopSpotting()
        stopBrushing()
        grid = false
        showOriginal = false
        compare = .off
        choosing = true
    }

    func stopChoosing() { if choosing { choosing = false } }

    func choose(at fraction: CGPoint) {
        guard choosing, let p = photo, p.info.width > 0, p.info.height > 0, let parts = subjectParts else { return }
        let size = CGSize(width: p.info.width, height: p.info.height)
        let point = request(settings, p.analysis, p.info).sourcePoint(fraction, base: size, renderer: pipeline.renderer)
        guard let point, let part = parts.part(at: CGPoint(x: point.x / size.width, y: point.y / size.height)) else {
            return say(tr("Chỗ này là nền. Hãy bấm vào một chủ thể đang được tô màu.", Device.words("This is the background. Click one of the tinted subjects.", pad: "This is the background. Tap one of the tinted subjects.")))
        }
        let on = !settings.skipped.contains(part)
        if on && parts.count - settings.skipped.count < 2 { return say(tr("Cần giữ lại ít nhất một chủ thể", "Keep at least one subject")) }
        edit("subject\(Date())", only: p.id) { s in s.skipped = on ? s.skipped + [part] : s.skipped.filter { $0 != part } }
    }
}

struct SubjectGroup: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let none = !model.usesDefaults && model.photo?.analysis?.subject?.isEmpty == true
        Fold(title: tr("Chủ thể và nền", "Subject and background"), key: "subject", edited: { $0.subjectLight != 0 || $0.backgroundLight != 0 || !$0.skipped.isEmpty }) {
            $0.subjectLight = 0
            $0.backgroundLight = 0
            $0.skipped = []
        } content: {
            if let parts = model.subjectParts {
                let all = parts.count, chosen = all - model.live.settings.skipped.count
                Button { model.toggleChoosing() } label: {
                    Label(model.choosing ? tr("Xong", "Done") : chosen == all ? tr("Chọn trong \(all) chủ thể…", "Choose from \(all) Subjects…") : tr("Đang chỉnh \(chosen)/\(all) chủ thể…", "\(chosen) of \(all) Subjects…"), systemImage: model.choosing ? "checkmark" : "person.crop.rectangle.stack")
                }
                .buttonStyle(AlbaButton(kind: .tile, on: model.choosing))
                .help(tr("Bấm vào từng người, con vật hay đồ vật trên ảnh để chọn hoặc bỏ", "Click each person, animal or thing in the photo to include or leave it out"))
                .accessibilityAddTraits(model.choosing ? .isSelected : [])
                if model.choosing {
                    Text(tr("Màu cam là đang chọn, màu trắng là bỏ qua và sáng theo nền. Bấm lên ảnh để đổi.", Device.words("Orange is included. White is left out and lit like the background. Click the photo to change it.", pad: "Orange is included. White is left out and lit like the background. Tap the photo to change it.")))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            SliderRow(title: tr("Sáng chủ thể", "Subject"), path: \.subjectLight, range: -2...2, format: "%+.2f").disabled(none)
            SliderRow(title: tr("Sáng nền", "Background"), path: \.backgroundLight, range: -2...2, format: "%+.2f").disabled(none)
            if none {
                Text(tr("Không tách được chủ thể trong ảnh này.", "No clear subject found in this photo.")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
