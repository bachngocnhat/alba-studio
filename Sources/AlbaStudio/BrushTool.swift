import AlbaCore
import SwiftUI

/// The brush as it is set now, and the stroke being drawn.
@MainActor @Observable
final class BrushTool {
    /// 0 to 100. The brush keeps its size on screen, so zooming in paints finer.
    var size = 45.0 { didSet { changed?() } }
    var softness = 50.0
    var erasing = false { didSet { changed?() } }
    var snap = UserDefaults.standard.object(forKey: "brushSnap") as? Bool ?? true { didSet { UserDefaults.standard.set(snap, forKey: "brushSnap") } }
    var shown = true
    var chosen: UUID?
    var startsNew = false
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored var drawing: (photo: UUID, area: UUID, stroke: Int, last: CGPoint)?
    @ObservationIgnored var guiding: Set<UUID> = []

    /// Radius in screen points.
    var points: Double { 4 * pow(40, size / 100) }
}

extension AppModel {
    /// The painted area the sliders belong to.
    var area: BrushArea? {
        guard !usesDefaults else { return nil }
        let all = live.settings.areas
        return all.first { $0.id == brush.chosen } ?? all.last
    }

    func toggleBrushing() {
        if brushing { return stopBrushing() }
        guard canBalance else { return }
        stopPicking()
        stopChoosing()
        stopSpotting()
        grid = false
        showOriginal = false
        compare = .off
        brush.erasing = false
        brush.shown = area?.adjusted != true
        brushing = true
        guideBrush()
        if settings.areas.isEmpty { say(Device.words(tr("Tô lên chỗ cần chỉnh. Giữ ⌥ để xóa, phím [ và ] để đổi cỡ.", "Paint over the part to change. Hold ⌥ to erase, [ and ] change the size."),
                                                       pad: Device.isPhone ? tr("Tô bằng ngón tay. Dùng hai ngón để phóng và kéo ảnh.", "Paint with a finger. Use two fingers to zoom and move the photo.") : tr("Tô bằng ngón tay hoặc Apple Pencil. Dùng hai ngón để phóng và kéo ảnh.", "Paint with a finger or Apple Pencil. Use two fingers to zoom and move the photo."))) }
    }

    func stopBrushing() {
        guard brushing else { return }
        brush.drawing = nil
        brush.startsNew = false
        brushing = false
    }

    func newArea() {
        guard settings.areas.count < BrushArea.limit else { return say(tr("Mỗi ảnh có tối đa \(BrushArea.limit) vùng", "A photo can have up to \(BrushArea.limit) areas")) }
        if !brushing { toggleBrushing() }
        brush.erasing = false
        brush.shown = true
        brush.startsNew = true
        redrawBrush()
    }

    func chooseArea(_ id: UUID) {
        brush.chosen = id
        brush.startsNew = false
        if brushing { brush.shown = true }
        redrawBrush()
    }

    func removeArea() {
        guard let focus, let id = area?.id else { return }
        edit("area\(Date())", only: focus) { $0.areas.removeAll { $0.id == id } }
        brush.chosen = nil
    }

    /// Moving a slider hides the orange, because the result is what matters then.
    func adjustArea(_ key: WritableKeyPath<BrushArea, Double>, _ value: Double) {
        guard let focus, let id = area?.id else { return }
        if brush.shown { brush.shown = false }
        edit("area \(id) \(key)", only: focus) { s in
            var all = s.areas
            guard let i = all.firstIndex(where: { $0.id == id }) else { return }
            all[i][keyPath: key] = value
            s.areas = all
        }
    }

    /// The area drawn in orange.
    var markedArea: UUID? { brushing && brush.shown && !brush.startsNew ? area?.id : nil }

    func paint(_ fraction: CGPoint, _ phase: PhotoCanvas.Paint, erase: Bool) {
        switch phase {
        case .began: beginStroke(fraction, erase: erase || brush.erasing)
        case .moved: extendStroke(fraction)
        case .ended:
            extendStroke(fraction, ended: true)
            brush.drawing = nil
        }
    }

    private func brushPoint(_ fraction: CGPoint) -> CGPoint? {
        guard let p = photo, p.info.width > 0, p.info.height > 0 else { return nil }
        let size = CGSize(width: p.info.width, height: p.info.height)
        return request(settings, p.analysis, p.info).sourcePoint(fraction, base: size, renderer: pipeline.renderer, anywhere: true).map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) }
    }

    private func beginStroke(_ fraction: CGPoint, erase: Bool) {
        guard brushing, canBalance, !showOriginal, !holdOriginal, let p = photo, let at = brushPoint(fraction), canvas.shownWidth > 1 else { return }
        let size = CGSize(width: p.info.width, height: p.info.height), request = request(settings, p.analysis, p.info)
        let canvasWidth = pipeline.renderer.placement(request.geometry(for: size).size, request).canvas.width
        let radius = brush.points / canvas.shownWidth * canvasWidth / max(size.width, size.height)
        let current = brush.startsNew ? nil : area
        if erase && current == nil { return say(tr("Chưa có vùng nào để xóa bớt", "There is nothing to erase yet")) }
        var new = BrushArea()
        if let current { new = current }
        guard new.strokes.count < 400 else { return say(tr("Vùng này đã có rất nhiều nét. Hãy tạo vùng mới.", "This area has too many strokes. Start a new one.")) }
        var stroke = BrushStroke(erase: erase, radius: min(max(radius, 0.0008), 0.25), softness: brush.softness / 100, snap: brush.snap)
        stroke.append(at)
        new.strokes.append(stroke)
        if stroke.snap { guideBrush() }
        edit("stroke\(Date())", only: p.id) { s in
            var all = s.areas
            if let i = all.firstIndex(where: { $0.id == new.id }) { all[i] = new } else { all.append(new) }
            s.areas = all
        }
        brush.chosen = new.id
        brush.startsNew = false
        if !new.adjusted && !brush.shown { brush.shown = true }
        brush.drawing = (p.id, new.id, new.strokes.count - 1, at)
    }

    private func extendStroke(_ fraction: CGPoint, ended: Bool = false) {
        guard let d = brush.drawing, focus == d.photo, let at = brushPoint(fraction), let p = photo else { return }
        let w = Double(p.info.width), h = Double(p.info.height), far = hypot((at.x - d.last.x) * w, (at.y - d.last.y) * h) / max(w, h)
        guard let i = settings.areas.firstIndex(where: { $0.id == d.area }), settings.areas[i].strokes.count == d.stroke + 1 else { return brush.drawing = nil }
        guard far > (ended ? 0 : min(max(settings.areas[i].strokes[d.stroke].radius * 0.08, 0.0004), 0.003)), settings.areas[i].strokes[d.stroke].count < 6000 else { return }
        edit("stroke", only: d.photo, joined: true) { s in
            var all = s.areas
            all[i].strokes[d.stroke].append(at)
            s.areas = all
        }
        brush.drawing?.last = at
    }

    /// Prepares the small picture the brush compares colors with, once for each photo.
    func guideBrush() {
        guard brush.snap, let p = photo, let analysis = p.analysis, analysis.guide == nil, brush.guiding.insert(p.id).inserted else { return }
        let auto = analysis.auto, folder = session.folder
        engine.probe(p.url, baseSize: previewSize) { base, context in Analyzer.brushGuide(base, auto, context: context) } done: { [weak self] found in
            guard let self else { return }
            brush.guiding.remove(p.id)
            guard let guide = found ?? nil, session.folder == folder, let i = index(p.id) else { return }
            session.photos[i].analysis?.guide = guide
            redrawBrush()
            refreshThumbnail(p.id)
            saveSoon()
        }
    }
}

struct BrushGroup: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.brushing && model.canBalance {
            Group2(title: tr("Cọ chỉnh vùng", "Brush")) { content }
        } else {
            // One button of constant height, so the sliders below stay where they are.
            Fold(title: tr("Cọ chỉnh vùng", "Brush"), key: "brush", onlyShown: true, edited: { !$0.areas.isEmpty }) { $0.areas = [] } content: { button.disabled(!model.canBalance) }
        }
    }

    private var button: some View {
        let count = model.live.settings.areas.count
        return Button { model.toggleBrushing() } label: {
            Label(model.brushing ? tr("Xong", "Done") : count > 0 ? tr("Sửa vùng đã tô (\(count))…", "Edit Painted Areas (\(count))…") : tr("Tô lên ảnh", "Paint on Photo"), systemImage: model.brushing ? "checkmark" : "paintbrush.pointed")
        }
        .buttonStyle(AlbaButton(kind: .tile, on: model.brushing && model.canBalance))
        .help(tr("Tô lên chỗ bất kỳ rồi chỉnh riêng chỗ đó. Nhấn B để bật tắt, Esc để thôi.", "Paint over any part, then adjust only that part. Press B to turn on or off, Esc to finish."))
        .accessibilityAddTraits(model.brushing ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        @Bindable var brush = model.brush
        let areas = model.live.settings.areas, current = model.brush.startsNew ? nil : model.area
        button
        Segments(title: tr("Kiểu cọ", "Brush mode"), selection: $brush.erasing, items: [(tr("Tô", "Paint"), false), (tr("Xóa bớt", "Erase"), true)])
            .help(tr("Giữ ⌥ khi tô để tạm chuyển sang xóa", "Hold ⌥ while painting to erase"))
        SliderFace(title: tr("Cỡ cọ", "Size"), value: brush.size, range: 0...100, reset: 45, format: "%.0f") { brush.size = $0 }.equatable()
            .help(tr("Nhấn [ để nhỏ lại, ] để to ra. Phóng to ảnh để tô chi tiết hơn.", "Press [ for smaller, ] for larger. Zoom in to paint finer."))
        SliderFace(title: tr("Độ mềm viền", "Soft edge"), value: brush.softness, range: 0...100, reset: 50, format: "%.0f") { brush.softness = $0 }.equatable()
        Toggle(isOn: $brush.snap) { Text(tr("Bám theo màu dưới cọ", "Follow the color under the brush")).font(.callout) }.toggleStyle(AlbaSwitch())
            .help(tr("Chỉ tô những chỗ có màu giống chỗ tâm cọ đi qua, để không lem ra ngoài vật", "Covers only colors like those under the center of the brush, so paint stays on the object"))
        if !areas.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(areas.enumerated()), id: \.element.id) { i, a in
                    Chip(text: "\(i + 1)", on: a.id == current?.id) { model.chooseArea(a.id) }
                        .accessibilityLabel(tr("Vùng \(i + 1)", "Area \(i + 1)"))
                }
                if areas.count < BrushArea.limit {
                    Chip(icon: "plus", on: brush.startsNew) { model.newArea() }.help(tr("Tô một vùng mới", "Paint a new area")).accessibilityLabel(tr("Vùng mới", "New area"))
                }
                Spacer(minLength: 0)
                if current != nil {
                    Chip(icon: "trash", on: false) { model.removeArea() }.help(tr("Xóa vùng này", "Delete this area")).accessibilityLabel(tr("Xóa vùng này", "Delete this area"))
                }
            }
        }
        if let current {
            Toggle(isOn: Binding(get: { brush.shown }, set: { brush.shown = $0; model.redrawBrush() })) { Text(tr("Hiện vùng đã tô", "Show the painted area")).font(.callout) }.toggleStyle(AlbaSwitch())
            row(tr("Độ sáng", "Exposure"), \.exposure, current, -3...3, "%+.2f")
            row(tr("Tương phản", "Contrast"), \.contrast, current)
            row(tr("Lạnh – ấm", "Temperature"), \.temperature, current)
            row(tr("Xanh lá – hồng", "Tint"), \.tint, current)
            row(tr("Bão hòa", "Saturation"), \.saturation, current)
            row(tr("Mờ – nét", "Blur to sharp"), \.detail, current)
        } else {
            Text(tr("Tô lên ảnh, rồi các thanh chỉnh cho chỗ đó sẽ hiện ở đây.", "Paint on the photo and the sliders for that part appear here.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ key: WritableKeyPath<BrushArea, Double>, _ a: BrushArea, _ range: ClosedRange<Double> = -100...100, _ format: String = "%+.0f") -> some View {
        SliderFace(title: title, value: a[keyPath: key], range: range, reset: 0, format: format, signed: true) { model.adjustArea(key, $0) }.equatable()
    }
}

private struct Chip: View {
    var text = ""
    var icon: String?
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group { if let icon { Image(systemName: icon) } else { Text(text).monospacedDigit() } }
                .font(.callout.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : .primary)
                .frame(minWidth: Device.height(22, pad: 27), minHeight: Device.height(22, pad: 27))
                .background(Color(platform: on ? Brand.segment : Brand.track).opacity(on ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
