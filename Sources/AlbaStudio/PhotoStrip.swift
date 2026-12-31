import AlbaCore
import SwiftUI

enum StripPlace: String, CaseIterable, Identifiable {
    case off, bottom, left, right
    var id: String { rawValue }
    var title: String { ["off": tr("Không hiện", "Hidden"), "bottom": tr("Ở dưới", "At the bottom"), "left": tr("Dọc bên trái", "Down the left side"), "right": tr("Dọc bên phải", "Down the right side")][rawValue]! }

    static func stored(_ key: String, _ fallback: StripPlace) -> StripPlace {
        UserDefaults.standard.string(forKey: key).flatMap(StripPlace.init) ?? fallback
    }
}

struct SideFilmstrip: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 6) {
                    ForEach(model.session.photos.reversed()) { p in Thumb(photo: p, height: 78).id(p.id) }
                }.padding(8)
            }
            .frame(width: 124)
            .onAppear { if let f = model.focus { proxy.scrollTo(f) } }
            .onChange(of: model.focus) { _, f in if let f { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(f) } } }
        }
    }
}

struct OutputStrip: View {
    let model: AppModel
    let width: CGFloat
    var body: some View {
        let shown = model.output.shown
        let gap = width * 0.07
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: gap) {
                    ForEach(model.session.photos.reversed()) { p in
                        cell(p, on: p.id == shown).id(p.id)
                    }
                }
                .padding(gap)
            }
            .onAppear { if let shown { proxy.scrollTo(shown) } }
            .onChange(of: shown) { _, id in if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) } } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .allowsHitTesting(false)
    }

    private func cell(_ p: Photo, on: Bool) -> some View {
        ZStack {
            Color.white.opacity(0.06)
            if let t = model.thumbnails[p.id] {
                Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fit).padding(width * 0.03)
            }
        }
        .frame(height: width * 0.7)
        .opacity(on ? 1 : 0.65)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Brand.primary : .clear, lineWidth: 3))
    }
}

#if os(macOS)
final class OutputView: NSView {
    private let canvas: PhotoCanvas
    private let model: AppModel
    private var strip: NSHostingView<OutputStrip>?
    private var stripWidth: CGFloat = 0
    var place: StripPlace { didSet { if place != oldValue { needsLayout = true } } }

    init(model: AppModel, place: StripPlace) {
        self.model = model
        self.place = place
        canvas = PhotoCanvas(engine: model.engine, channel: .output, inset: 0)
        super.init(frame: .zero)
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard place == .left || place == .right else {
            strip?.removeFromSuperview()
            strip = nil
            canvas.frame = bounds
            return
        }
        let w = min(max(bounds.width * 0.09, 110), 240).rounded()
        if strip == nil || stripWidth != w {
            strip?.removeFromSuperview()
            let s = NSHostingView(rootView: OutputStrip(model: model, width: w))
            s.sizingOptions = []
            addSubview(s)
            strip = s
            stripWidth = w
        }
        let onLeft = place == .left
        strip?.frame = NSRect(x: onLeft ? 0 : bounds.width - w, y: 0, width: w, height: bounds.height)
        canvas.frame = NSRect(x: onLeft ? w : 0, y: 0, width: bounds.width - w, height: bounds.height)
    }
}
#endif
