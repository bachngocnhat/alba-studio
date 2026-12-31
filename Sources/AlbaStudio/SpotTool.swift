import AlbaCore
import SwiftUI

extension AppModel {
    var spotRadius: Double {
        let usual = photo?.analysis?.faces?.first.map { min(max($0.height * 0.03, 0.002), 0.02) } ?? 0.006
        return usual * pow(4, (spotSize - 50) / 50)
    }

    func toggleSpotting() {
        if spotting { return stopSpotting() }
        guard canBalance else { return }
        stopPicking()
        stopChoosing()
        stopBrushing()
        grid = false
        showOriginal = false
        compare = .off
        spotting = true
        say(Device.words(tr("Bấm vào mụn để xóa, bấm lại vòng tròn để bỏ. Phím [ và ] để đổi cỡ.", "Click a blemish to remove it, click its circle to undo. [ and ] change the size."),
                         pad: tr("Chạm vào mụn để xóa, chạm lại vòng tròn để bỏ. Dùng hai ngón để phóng to.", "Tap a blemish to remove it, tap its circle to undo. Zoom in with two fingers.")))
    }

    func stopSpotting() { if spotting { spotting = false } }

    func removeSpots() {
        guard let focus, !settings.spots.isEmpty else { return }
        edit("spots\(Date())", only: focus) { $0.spots = [] }
    }

    func mark(at fraction: CGPoint) {
        guard spotting, canBalance, let p = photo, p.info.width > 0, p.info.height > 0 else { return }
        let size = CGSize(width: p.info.width, height: p.info.height), request = request(settings, p.analysis, p.info), renderer = pipeline.renderer
        guard let point = request.sourcePoint(fraction, base: size, renderer: renderer) else { return }
        if let i = settings.spots.lastIndex(where: { $0.contains(point, in: size) }) {
            edit("spot\(Date())", only: p.id) { $0.spots.remove(at: i) }
            return
        }
        let radius = spotRadius, others = settings.spots
        engine.probe(p.url, baseSize: previewSize) { base, context in
            let e = base.extent.size
            return Spot.find(base, at: CGPoint(x: point.x / size.width * e.width, y: point.y / size.height * e.height), radius: radius, avoiding: others, context: context)
        } done: { [weak self] found in
            guard let self, focus == p.id, spotting else { return }
            guard let spot = found ?? nil else { return say(tr("Không tìm được vùng da sạch ở gần. Hãy giảm cỡ chấm.", "No clean area was found nearby. Try a smaller size.")) }
            edit("spot\(Date())", only: p.id) { $0.spots.append(spot) }
        }
    }

    func updateMarks() {
        let on = spotting && canBalance, paint = brushing && canBalance
        canvas.picking = picking || choosing || on || paint
        canvas.paintRadius = paint ? brush.points : 0
        canvas.erasing = brush.erasing
        guard on, let p = photo, p.info.width > 0, p.info.height > 0 else {
            canvas.brush = 0
            canvas.marks = []
            return
        }
        let size = CGSize(width: p.info.width, height: p.info.height), request = request(settings, p.analysis, p.info), renderer = pipeline.renderer
        let g = request.geometry(for: size), width = renderer.placement(g.size, request).canvas.width, long = max(size.width, size.height)
        canvas.brush = spotRadius * long / width
        canvas.marks = settings.spots.map { PhotoCanvas.Mark(center: request.viewPoint($0.center(in: size), base: size, renderer: renderer), radius: $0.radius * long / width) }
    }
}

struct SpotGroup: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Chấm mụn", "Spot removal")).font(.callout)
                Spacer()
                ResetIcon(visible: !model.live.settings.spots.isEmpty && !model.usesDefaults, help: tr("Bỏ tất cả chỗ đã chấm", "Remove all spots")) { model.removeSpots() }
            }
            .frame(height: Device.height(16, pad: 24))
            Button { model.toggleSpotting() } label: { Label(tr("Chấm lên ảnh", Device.words("Click on Photo", pad: "Tap on Photo")), systemImage: "bandage") }
                .buttonStyle(AlbaButton(kind: .tile, on: model.spotting && model.canBalance))
                .help(tr("Bấm vào mụn hoặc bụi để xóa, bấm lại để bỏ. Nhấn S để bật tắt, Esc để thôi.", "Click a blemish or dust to remove it, click again to undo. Press S to turn on or off, Esc to finish."))
                .accessibilityAddTraits(model.spotting ? .isSelected : [])
                .disabled(!model.canBalance)
            if model.spotting && model.canBalance {
                SliderFace(title: tr("Cỡ chấm", "Size"), value: model.spotSize, range: 0...100, reset: 50, format: "%.0f") { model.spotSize = $0 }.equatable()
                    .help(tr("Nhấn [ để nhỏ lại, ] để to ra", "Press [ for smaller, ] for larger"))
            }
        }
    }
}
