import CoreImage
import Foundation

/// What is in a photo, each part from 0 (none) to 1 (a lot).
public struct PhotoScene: Equatable, Sendable {
    public enum Trait: Int, CaseIterable, Sendable { case person, greenery, sky, pink, red, golden, dark, bright, muted, colorful }
    var values = [Double](repeating: 0, count: Trait.allCases.count)

    public subscript(_ t: Trait) -> Double {
        get { values[t.rawValue] }
        set { values[t.rawValue] = min(max(newValue, 0), 1) }
    }

    /// Pixels are display values from 0 to 1. `face` is the height of the largest face compared with the long edge.
    init(_ pixels: [SIMD3<Float>], face: Double?) {
        guard !pixels.isEmpty else { return }
        func rise(_ v: Double, _ from: Double, _ to: Double) -> Double { min(max((v - from) / (to - from), 0), 1) }
        let lum = pixels.map { Double(ColorBaker.luma($0)) }.sorted(), n = Double(pixels.count)
        var green = 0.0, blue = 0.0, pink = 0.0, red = 0.0, chroma = 0.0, warm = 0.0, plain = 0.0
        for p in pixels {
            let c = Double(p.max() - p.min())
            chroma += c
            if c < 0.25 {
                warm += Double(p.x - p.z)
                plain += 1
            }
            guard c > 0.07 else { continue }
            let hue = ColorBaker.toHSL(p).h
            if hue > 65 && hue < 170 { green += 1 }
            if hue > 185 && hue < 250 { blue += 1 }
            if hue > 295 && hue < 355 { pink += 1 }
            // Skin is more orange and paler than this.
            if c > 0.22 && (hue > 345 || hue < 8) { red += 1 }
        }
        chroma /= n
        self[.person] = face.map { 0.5 + 0.5 * rise($0, 0.04, 0.12) } ?? 0
        self[.greenery] = rise(green / n, 0.08, 0.4)
        self[.sky] = rise(blue / n, 0.08, 0.35)
        self[.pink] = rise(pink / n, 0.02, 0.15)
        self[.red] = rise(red / n, 0.06, 0.25)
        self[.golden] = plain > n * 0.05 ? rise(warm / plain, 0.04, 0.13) : 0
        self[.dark] = rise(lum[lum.count / 2], 0.38, 0.2)
        self[.bright] = rise(lum[lum.count / 2], 0.52, 0.72)
        self[.muted] = rise(chroma, 0.17, 0.08)
        self[.colorful] = rise(chroma, 0.2, 0.36)
    }
}

/// Ranks presets for one photo by what is in it and by what each preset does to its skin, light and color.
public enum PresetAdvisor {
    public struct Suggestion: Equatable, Sendable {
        public var id: String
        public var reason: String
        var score = 0.0
    }

    /// The kinds of photo each built-in look was made for.
    static let homes: [String: [PhotoScene.Trait: Double]] = [
        "concept.heritage": [.golden: 0.45, .dark: 0.35, .person: 0.25],
        "concept.rain": [.greenery: 0.45, .muted: 0.3, .person: 0.25],
        "concept.mum": [.pink: 0.45, .person: 0.4, .golden: 0.2],
        "concept.velvet": [.red: 0.65, .person: 0.25, .dark: 0.15],
        "country.cherry": [.greenery: 0.45, .pink: 0.5, .muted: 0.1],
        "country.dusk": [.golden: 0.65, .dark: 0.2, .sky: 0.15],
        "country.late": [.golden: 0.6, .greenery: 0.3],
        "country.paddy": [.greenery: 0.5, .sky: 0.4],
        "country.road": [.greenery: 0.5, .golden: 0.3],
        "country.summer": [.greenery: 0.65, .bright: 0.3],
        "country.rain": [.sky: 0.45, .muted: 0.35, .dark: 0.2],
        "compact.day": [.bright: 0.45, .sky: 0.45],
        "compact.teal": [.sky: 0.5, .muted: 0.35],
        "compact.flash": [.person: 0.4, .dark: 0.5],
        "compact.dusk": [.golden: 0.5, .dark: 0.35],
        "compact.85": [.person: 0.35, .muted: 0.35],
        "fair.canon": [.person: 0.75, .greenery: 0.1],
        "fair.bright": [.person: 0.6, .bright: 0.3],
        "fair.clear": [.person: 0.55, .bright: 0.25, .sky: 0.15],
        "fair.peach": [.person: 0.6, .golden: 0.25],
        "fuji.chrome": [.muted: 0.5, .sky: 0.35],
        "fuji.neg": [.golden: 0.45, .greenery: 0.35],
        "fuji.nostalgic": [.golden: 0.6, .person: 0.2],
        "fuji.velvia": [.colorful: 0.45, .greenery: 0.2, .sky: 0.35],
        "fuji.astia": [.person: 0.55, .pink: 0.3],
        "fuji.eterna": [.muted: 0.5, .dark: 0.4],
        "fuji.bleach": [.muted: 0.45, .dark: 0.3],
        "fuji.reala": [.person: 0.4, .greenery: 0.25, .sky: 0.25],
        "fuji.acros": [.muted: 0.7, .person: 0.2],
        "gr.positive": [.colorful: 0.5, .sky: 0.4],
        "gr.negative": [.golden: 0.3, .bright: 0.35, .muted: 0.2],
        "gr.highland": [.greenery: 0.6, .muted: 0.35],
        "gr.bleach": [.muted: 0.5, .dark: 0.2],
        "gr.retro": [.golden: 0.45, .colorful: 0.3],
        "gr.cross": [.colorful: 0.6, .greenery: 0.2],
        "gr.hicontrast": [.muted: 0.6, .dark: 0.3],
        "film.portra": [.person: 0.55, .golden: 0.3],
        "film.gold": [.golden: 0.6, .greenery: 0.25],
        "film.ektar": [.sky: 0.45, .colorful: 0.45],
        "film.superia": [.greenery: 0.55, .bright: 0.2],
        "film.cine": [.dark: 0.75, .sky: 0.2],
        "film.kodachrome": [.colorful: 0.5, .golden: 0.35],
        "film.trix": [.dark: 0.4, .muted: 0.4],
        "film.hp5": [.muted: 0.6, .bright: 0.15],
        "vintage.70s": [.golden: 0.6, .muted: 0.1],
        "vintage.instant": [.person: 0.25, .bright: 0.45],
        "vintage.disposable": [.dark: 0.35, .person: 0.3],
        "vintage.lomo": [.colorful: 0.55, .dark: 0.2],
        "vintage.expired": [.golden: 0.35, .muted: 0.3],
        "vintage.sepia": [.golden: 0.35, .muted: 0.3],
        "clear": [.bright: 0.45, .sky: 0.3, .greenery: 0.2],
        "warmfilm": [.golden: 0.5, .person: 0.25],
        "cool": [.sky: 0.45, .muted: 0.4],
        "punch": [.colorful: 0.4, .sky: 0.3],
        "skin": [.person: 0.6, .bright: 0.2],
        "mono": [.muted: 0.6, .person: 0.1]
    ]

    static func reason(_ t: PhotoScene.Trait) -> String {
        switch t {
        case .person: return tr("Hợp màu da", "Suits skin")
        case .greenery: return tr("Hợp cây xanh", "Suits greenery")
        case .sky: return tr("Hợp tông xanh", "Suits blues")
        case .pink: return tr("Hợp tông hồng", "Suits pinks")
        case .red: return tr("Hợp tông đỏ", "Suits reds")
        case .golden: return tr("Hợp nắng ấm", "Suits warm light")
        case .dark: return tr("Hợp ảnh tối", "Suits low light")
        case .bright: return tr("Hợp ảnh sáng", "Suits bright scenes")
        case .muted: return tr("Hợp màu dịu", "Suits soft colors")
        case .colorful: return tr("Hợp màu rực", "Suits vivid colors")
        }
    }

    /// The clearest thing a look does to the photo, or nil when it barely changes it.
    static func change(_ from: [SIMD3<Float>], _ to: [SIMD3<Float>], gray: Bool) -> String? {
        if gray { return tr("đen trắng", "black & white") }
        func facts(_ c: [SIMD3<Float>]) -> (warm: Double, light: Double, range: Double, chroma: Double) {
            let n = Double(max(c.count, 1)), lum = c.map { Double(ColorBaker.luma($0)) }.sorted()
            return (c.reduce(0) { $0 + Double($1.x - $1.z) } / n, lum.reduce(0, +) / n, lum[lum.count * 9 / 10] - lum[lum.count / 10], c.reduce(0) { $0 + Double($1.max() - $1.min()) } / n)
        }
        let a = facts(from), b = facts(to)
        // Each is measured in steps that are about equally easy to see.
        let all: [(Double, String, String)] = [
            ((b.warm - a.warm) / 0.025, tr("ấm hơn", "warmer"), tr("lạnh hơn", "cooler")),
            ((b.light - a.light) / 0.035, tr("sáng hơn", "brighter"), tr("trầm hơn", "darker")),
            ((b.range - a.range) / 0.06, tr("đậm nét hơn", "more contrast"), tr("mềm hơn", "softer")),
            ((b.chroma - a.chroma) / 0.03, tr("màu tươi hơn", "richer color"), tr("màu nhạt hơn", "paler color"))
        ]
        guard let top = all.max(by: { abs($0.0) < abs($1.0) }), abs(top.0) > 0.4 else { return nil }
        return top.0 > 0 ? top.1 : top.2
    }

    public static func pixels(_ base: CIImage, context: CIContext) -> [SIMD3<Float>] {
        Analyzer.pixels(base, longEdge: 48, context: context).map { SIMD3($0.x, $0.y, $0.z) }
    }

    static func develop(_ pixels: [SIMD3<Float>], _ a: Adjustments, _ lut: CubeLUT? = nil) -> [SIMD3<Float>] {
        let p = ColorBaker.Params(a, lut, 1)
        return pixels.map { ColorBaker.develop($0, p).clamped(lowerBound: .zero, upperBound: .one) }
    }

    /// How far skin is from believable, from 0 upward.
    static func strain(_ c: SIMD3<Float>, gray: Bool) -> Double {
        func outside(_ v: Double, _ r: ClosedRange<Double>, _ scale: Double) -> Double { max(r.lowerBound - v, v - r.upperBound, 0) / scale }
        let light = outside(Double(ColorBaker.luma(c)), 0.46...0.8, 0.2)
        if gray { return light }
        var hue = Double(ColorBaker.toHSL(c).h)
        if hue > 180 { hue -= 360 }
        return light + outside(hue, 12...32, 18) + outside(Double(c.max() - c.min()), 0.1...0.36, 0.2)
    }

    public static func scene(_ pixels: [SIMD3<Float>], _ settings: EditSettings, _ analysis: PhotoAnalysis) -> PhotoScene {
        let plain = Adjustments.resolve(auto: settings.autoEnabled ? analysis.auto : nil, preset: nil, presetReplacesAuto: false, manual: settings.manual)
        return PhotoScene(develop(pixels, plain), face: analysis.faces?.map(\.height).max())
    }

    /// `pixels` are linear light. Only light and color settings matter, the preset in `settings` is ignored.
    public static func suggest(_ presets: [Preset], pixels: [SIMD3<Float>], settings: EditSettings, analysis: PhotoAnalysis,
                               count: Int = 5, lut: (Preset) -> CubeLUT? = { _ in nil }) -> [Suggestion] {
        guard pixels.count > 16 else { return [] }
        let auto = settings.autoEnabled ? analysis.auto : nil
        let scene = scene(pixels, settings, analysis)
        let faces = (analysis.faces ?? []).filter { $0.skin.count == 3 }.prefix(3).map { SIMD3(Float($0.skin[0]), Float($0.skin[1]), Float($0.skin[2])) }
        let plain = Adjustments.resolve(auto: auto, preset: nil, presetReplacesAuto: false, manual: settings.manual)
        func harm(_ colors: [SIMD3<Float>]) -> Double {
            var bad = 0.0
            for c in colors {
                if c.min() > 0.985 || c.max() < 0.02 { bad += 1 }
                if c.max() - c.min() > 0.8 { bad += 0.7 }
            }
            return bad / Double(colors.count)
        }
        let start = develop(pixels, plain), before = harm(start)

        var found: [(suggestion: Suggestion, group: String, gray: Bool, colors: [SIMD3<Float>])] = []
        for p in presets {
            let a = Adjustments.resolve(auto: auto, preset: p.adjustments, presetReplacesAuto: false, manual: settings.manual), lut = lut(p)
            let colors = develop(pixels, a, lut), skin = develop(faces, a, lut)
            var best: (PhotoScene.Trait, Double)?
            var fit = 0.0
            if let home = homes[p.id.replacingOccurrences(of: "builtin.", with: "")], p.builtIn {
                for (t, w) in home.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                    fit += w * scene[t]
                    if w * scene[t] > best?.1 ?? 0.08 { best = (t, w * scene[t]) }
                }
            } else { fit = 0.35 }
            let strained = skin.isEmpty ? 0 : skin.map { strain($0, gray: a.grayscale) }.reduce(0, +) / Double(skin.count)
            fit -= min(strained * 0.45, 0.6) + max(harm(colors) - before, 0) * 2.5
            // Losing all color is a bigger step than a tint, so it has to suit the photo clearly.
            if a.grayscale { fit -= 0.25 + 0.2 * scene[.colorful] }
            let words = best.map { reason($0.0) } ?? (skin.isEmpty || strained > 0.1 ? tr("Hợp độ sáng", "Suits the light") : reason(.person))
            found.append((Suggestion(id: p.id, reason: [words, change(start, colors, gray: a.grayscale)].compactMap { $0 }.joined(separator: ", "), score: fit), p.group, a.grayscale, colors))
        }

        // Close relatives of a look already chosen say little new, so they step back.
        var out: [Suggestion] = [], taken: [Int] = []
        while out.count < count {
            var top: (Int, Double)?
            for i in found.indices where !taken.contains(i) {
                var v = found[i].suggestion.score
                for j in taken {
                    var gap: Float = 0
                    for (a, b) in zip(found[i].colors, found[j].colors) {
                        let d = a - b
                        gap += abs(d.x) + abs(d.y) + abs(d.z)
                    }
                    v -= 0.3 * Double(max(0, 1 - gap / Float(found[i].colors.count * 3) / 0.05))
                    if found[i].group == found[j].group { v -= 0.08 }
                    if found[i].gray && found[j].gray { v -= 0.5 }
                }
                if v > top?.1 ?? -.infinity { top = (i, v) }
            }
            guard let top else { break }
            taken.append(top.0)
            out.append(found[top.0].suggestion)
        }
        return out
    }
}
