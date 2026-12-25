import AlbaCore
import SwiftUI

extension AppModel {
    var canBalance: Bool { photo != nil && !usesDefaults }

    func startPicking() {
        guard canBalance else { return }
        if picking { return stopPicking() }
        grid = false
        showOriginal = false
        compare = .off
        removeBalance()
        picking = true
    }

    func removeBalance() {
        guard settings.balance != nil else { return }
        edit("unbalance\(Date())") { $0.removeBalance() }
    }

    func stopPicking() { if picking { picking = false } }

    func pick(at fraction: CGPoint) {
        guard picking, canBalance, let p = photo else { return }
        let request = request(settings, p.analysis, p.info), raw = ImageLoader.isRAW(p.url), renderer = pipeline.renderer
        let reach = 0.0025 / max(actualSize ? zoomScale : 1, 1)
        engine.probe(p.url, baseSize: previewSize) { base, context in
            request.sourcePoint(fraction, base: base.extent.size, renderer: renderer)
                .flatMap { WhiteBalance.sample(base, at: $0, radius: max(max(base.extent.width, base.extent.height) * reach, 1), context: context) }
                .map { WhiteBalance.neutral($0, isRAW: raw) }
        } done: { [weak self] result in
            guard let self, focus == p.id, picking else { return }
            guard let found = result ?? nil else { return say(tr("Hãy bấm vào bên trong ảnh.", "Click inside the photo.")) }
            if case .success = found { stopPicking() }
            balance(found, automatic: false)
        }
    }

    func autoBalance() {
        guard canBalance, let p = photo else { return }
        stopPicking()
        if settings.balance?.automatic == true { return removeBalance() }
        let raw = ImageLoader.isRAW(p.url)
        engine.probe(p.url, baseSize: previewSize) { WhiteBalance.automatic($0, context: $1, isRAW: raw) } done: { [weak self] result in
            guard let self, focus == p.id, let result else { return }
            balance(result, automatic: true)
        }
    }

    private func balance(_ result: Result<WhiteBalance, WhiteBalance.Problem>, automatic: Bool) {
        switch result {
        case let .success(w):
            edit("balance\(Date())") { $0.apply(w, automatic: automatic) }
            if w.limited { say(tr("Ảnh ám màu quá mạnh, app đã sửa tới mức tối đa.", "The color cast is very strong. It was corrected as far as possible.")) }
        case .failure(.tooBright): say(tr("Chỗ này sáng quá nên mất màu. Hãy bấm vào vùng trắng hoặc xám tối hơn.", "That spot is too bright to read. Click a darker white or gray area."))
        case .failure(.tooDark): say(tr("Chỗ này tối quá. Hãy bấm vào vùng trắng hoặc xám sáng hơn.", "That spot is too dark. Click a brighter white or gray area."))
        case .failure(.unsure): say(tr("App không chắc đâu là màu trắng trong ảnh này. Hãy dùng ống hút.", "No clear white was found in this photo. Use the eyedropper instead."))
        }
    }
}

struct BalanceRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let mark = model.live.settings.balance
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { model.startPicking() } label: { Label(tr("Ống hút", "Eyedropper"), systemImage: "eyedropper") }
                    .buttonStyle(AlbaButton(kind: .tile, on: model.picking))
                    .help(tr("Bấm vào chỗ vốn trắng hoặc xám trong ảnh để sửa màu ám (W)", "Click something white or gray in the photo to remove a color cast (W)"))
                    .accessibilityAddTraits(model.picking ? .isSelected : [])
                Button { model.autoBalance() } label: { Label(tr("Tự cân trắng", "Auto Balance"), systemImage: "wand.and.stars") }
                    .buttonStyle(AlbaButton(kind: .tile, on: mark?.automatic == true && !model.picking))
                    .help(mark?.automatic == true ? tr("Bấm lần nữa để bỏ và về màu cũ (⇧W)", "Click again to turn off and restore the color (⇧W)") : tr("App tự tìm màu trắng và sửa màu ám (⇧W)", "Find white automatically and remove the color cast (⇧W)"))
                    .accessibilityAddTraits(mark?.automatic == true ? .isSelected : [])
            }
            .disabled(!model.canBalance)
        }
    }
}

struct BalanceReset: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ResetIcon(visible: model.picking || model.live.settings.balance != nil, help: tr("Bỏ cân trắng, về màu cũ", "Remove white balance and restore the color")) {
            model.stopPicking()
            model.removeBalance()
        }
    }
}

struct ResetIcon: View {
    let visible: Bool
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .modifier(SoftFill(on: false, radius: 5))
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .disabled(!visible)
        .accessibilityHidden(!visible)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct ColorMixer: View {
    @Environment(AppModel.self) private var model
    @State private var band = 1

    private struct Band { let name, hint: String; let color: Color }
    private let bands: [Band] = [
        Band(name: tr("Đỏ", "Red"), hint: tr("môi, hoa đỏ", "lips, red flowers"), color: Color(red: 0.90, green: 0.27, blue: 0.25)),
        Band(name: tr("Cam", "Orange"), hint: tr("da người, gỗ", "skin, wood"), color: Color(red: 0.95, green: 0.57, blue: 0.24)),
        Band(name: tr("Vàng", "Yellow"), hint: tr("nắng, lúa chín", "sunlight, ripe rice"), color: Color(red: 0.94, green: 0.81, blue: 0.27)),
        Band(name: tr("Xanh lá", "Green"), hint: tr("cây cỏ", "plants"), color: Color(red: 0.36, green: 0.72, blue: 0.36)),
        Band(name: tr("Xanh ngọc", "Aqua"), hint: tr("nước biển", "sea water"), color: Color(red: 0.27, green: 0.74, blue: 0.75)),
        Band(name: tr("Xanh dương", "Blue"), hint: tr("bầu trời", "sky"), color: Color(red: 0.29, green: 0.48, blue: 0.90)),
        Band(name: tr("Tím", "Purple"), hint: tr("hoa tím", "purple flowers"), color: Color(red: 0.56, green: 0.40, blue: 0.86)),
        Band(name: tr("Hồng", "Magenta"), hint: tr("hoa hồng, má hồng", "pink flowers, blush"), color: Color(red: 0.88, green: 0.38, blue: 0.70))
    ]

    private func used(_ i: Int) -> Bool {
        let a = model.live.settings.manual
        return a.hue[i] != 0 || a.bandSaturation[i] != 0 || a.bandLuminance[i] != 0
    }

    var body: some View {
        let i = band, b = bands[i]
        HStack(spacing: 0) {
            ForEach(bands.indices, id: \.self) { n in
                Button { band = n } label: {
                    VStack(spacing: 4) {
                        Circle().fill(bands[n].color).frame(width: 20, height: 20)
                            .padding(3)
                            .background(Circle().fill(n == i ? Brand.selected : .clear))
                        Circle().fill(used(n) ? Brand.selected : .clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(bands[n].name)
                .accessibilityLabel(bands[n].name)
                .accessibilityAddTraits(n == i ? .isSelected : [])
            }
        }
        HStack {
            Text(b.name).font(.callout.weight(.semibold)) + Text("  " + b.hint).font(.caption).foregroundStyle(.secondary)
            Spacer()
            ResetIcon(visible: used(i), help: tr("Đặt lại màu này", "Reset this color")) {
                model.edit("band\(i)reset") { $0.manual.hue[i] = 0; $0.manual.bandSaturation[i] = 0; $0.manual.bandLuminance[i] = 0 }
            }
        }
        Group {
            BandRow(title: tr("Sắc màu", "Hue"), key: "hue\(i)", path: \.manual.hue[i])
            BandRow(title: tr("Độ đậm", "Saturation"), key: "saturation\(i)", path: \.manual.bandSaturation[i])
            BandRow(title: tr("Độ sáng", "Brightness"), key: "brightness\(i)", path: \.manual.bandLuminance[i])
        }
        .id(i)
    }
}

private struct BandRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let key: String
    let path: WritableKeyPath<EditSettings, Double>
    var body: some View {
        SliderFace(title: title, value: model.live.settings[keyPath: path], range: -100...100, reset: 0, format: "%+.0f") { v in
            model.edit(key) { $0[keyPath: path] = v }
        }
        .equatable()
    }
}
