import CoreImage
import Foundation

/// Brings a photo to the same brightness and skin tone as a reference photo.
public enum LookMatcher {
    /// Colors in linear light. With a face this is only the skin, otherwise the whole photo.
    public struct Sample: Sendable {
        public var colors: [SIMD3<Float>]
        public var isSkin: Bool
    }

    public static func skin(_ analysis: PhotoAnalysis?, _ s: EditSettings) -> Sample? {
        guard let f = analysis?.faces?.first, f.skin.count == 3 else { return nil }
        var k: Float = 1
        if analysis?.subject?.isEmpty == false {
            let off = !s.skipped.isEmpty && SubjectParts(analysis?.parts)?.part(at: f.center).map(s.skipped.contains) == true
            k = Float(pow(2, off ? s.backgroundLight : s.subjectLight))
        }
        return Sample(colors: [SIMD3(Float(f.skin[0]), Float(f.skin[1]), Float(f.skin[2])) * k], isSkin: true)
    }

    public static func whole(_ image: CIImage, context: CIContext) -> Sample {
        Sample(colors: Analyzer.pixels(image, longEdge: 48, context: context).map { SIMD3($0.x, $0.y, $0.z) }, isSkin: false)
    }

    static func shown(_ s: Sample, _ a: Adjustments, _ lut: CubeLUT?, _ lutAmount: Double) -> SIMD3<Float> {
        let p = ColorBaker.Params(a, lut, lutAmount)
        let all = s.colors.map { ColorBaker.develop($0, p) }
        if s.isSkin { return all.first ?? .zero }
        // The middle half ignores a changing sky or dark corner.
        let sorted = all.sorted { ColorBaker.luma($0) < ColorBaker.luma($1) }
        let mid = sorted[(sorted.count / 4)..<max(sorted.count * 3 / 4, sorted.count / 4 + 1)]
        return mid.reduce(.zero, +) / Float(mid.count)
    }

    /// `photo.settings` must already hold the look of the reference. Only exposure and, for faces, white balance change.
    public static func match(_ photo: RenderRequest, _ sample: Sample, to reference: RenderRequest, _ goal: Sample) -> EditSettings {
        var r = photo
        let start = r.settings.manual, amount = min(r.settings.presetAmount, 1)
        let want = shown(goal, reference.adjustments, reference.lut, amount), wantLight = ColorBaker.luma(want)
        func now() -> SIMD3<Float> { shown(sample, r.adjustments, r.lut, amount) }
        func solve(_ key: WritableKeyPath<Adjustments, Double>, _ reach: Double, rising: Bool, _ value: () -> Float, _ target: Float) {
            var low = start[keyPath: key] - reach, high = start[keyPath: key] + reach
            for _ in 0..<14 {
                r.settings.manual[keyPath: key] = (low + high) / 2
                if (value() < target) == rising { low = r.settings.manual[keyPath: key] } else { high = r.settings.manual[keyPath: key] }
            }
        }
        let skin = sample.isSkin && goal.isSkin
        for _ in 0..<(skin ? 4 : 1) {
            solve(\.exposure, skin ? 2 : 1, rising: true, { ColorBaker.luma(now()) }, wantLight)
            guard skin else { break }
            solve(\.temperature, 30, rising: true, { let c = now(); return c.x - c.z }, want.x - want.z)
            solve(\.tint, 25, rising: true, { let c = now(); return (c.x + c.z) / 2 - c.y }, (want.x + want.z) / 2 - want.y)
        }
        if skin { solve(\.exposure, 2, rising: true, { ColorBaker.luma(now()) }, wantLight) }
        r.settings.manual.exposure = (r.settings.manual.exposure * 100).rounded() / 100
        for key in [\Adjustments.temperature, \.tint] { r.settings.manual[keyPath: key] = r.settings.manual[keyPath: key].rounded() }
        return r.settings
    }

    /// The parts of an edit that make up its light and color. Crop, frame, retouching and spots stay with the photo.
    public static func look(of s: EditSettings, on photo: EditSettings) -> EditSettings {
        var out = photo
        out.autoEnabled = s.autoEnabled
        out.presetID = s.presetID
        out.presetAmount = s.presetAmount
        out.presetReplacesAuto = s.presetReplacesAuto
        out.manual = s.manual
        out.balance = nil
        out.subjectLight = s.subjectLight
        out.backgroundLight = s.backgroundLight
        return out
    }
}
