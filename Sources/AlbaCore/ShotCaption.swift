import CoreGraphics
import CoreText
import Foundation

public struct ShotCaption: Equatable, Sendable {
    public var lead = ""
    public var name = ""
    public var brand = ""
    public var details = ""

    public static let defaultWidth = 2.6

    public init(_ f: FrameSettings, _ info: PhotoInfo?) {
        let own = f.captionName.trimmingCharacters(in: .whitespaces)
        name = own.isEmpty ? Self.cameraName(info) : own
        brand = f.captionBrand ? Self.brandName(info) : ""
        if !name.isEmpty || !brand.isEmpty { lead = f.captionLead.trimmingCharacters(in: .whitespaces) }
        if f.captionDetails { details = Self.details(info) }
    }

    public var isEmpty: Bool { name.isEmpty && brand.isEmpty && details.isEmpty }

    static func details(_ info: PhotoInfo?) -> String {
        guard let info else { return "" }
        var parts: [String] = []
        if let v = info.focalLength, v > 0 { parts.append(v < 10 ? String(format: "%.1fmm", v) : "\(Int(v.rounded()))mm") }
        if let v = info.aperture, v > 0 { parts.append(String(format: "f/%.1f", v)) }
        if let v = info.shutterText { parts.append(v.hasSuffix("s") ? v : v + "s") }
        if let v = info.iso { parts.append("ISO\(v)") }
        return parts.joined(separator: "  ")
    }

    private static let brands: [(key: String, name: String)] = [
        ("sony", "SONY"), ("fujifilm", "FUJIFILM"), ("nikon", "NIKON"), ("canon", "Canon"), ("panasonic", "LUMIX"), ("olympus", "OLYMPUS"),
        ("om digital", "OM SYSTEM"), ("ricoh", "RICOH"), ("pentax", "PENTAX"), ("leica", "LEICA"), ("hasselblad", "HASSELBLAD"),
        ("sigma", "SIGMA"), ("apple", "Apple"), ("samsung", "SAMSUNG"), ("google", "Google"), ("dji", "DJI")
    ]

    public static func brandName(_ info: PhotoInfo?) -> String {
        let model = info?.camera?.lowercased() ?? ""
        if let make = info?.make?.trimmingCharacters(in: .whitespacesAndNewlines), !make.isEmpty {
            return brands.first { make.lowercased().hasPrefix($0.key) }?.name ?? make
        }
        if ["ilce-", "ilme-", "ilca-", "dsc-", "zv-"].contains(where: model.hasPrefix) { return "SONY" }
        return brands.first { model.hasPrefix($0.key) }?.name ?? ""
    }

    public static func cameraName(_ info: PhotoInfo?) -> String {
        guard var n = info?.camera?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return "" }
        for b in brands where n.lowercased().hasPrefix(b.key + " ") { n = String(n.dropFirst(b.key.count + 1)) }
        func swap(_ pattern: String, _ with: String) { n = n.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        let roman = ["", "", "II", "III", "IV", "V", "VI", "VII", "VIII"]
        func generation(_ pattern: String) {
            guard let r = n.range(of: pattern, options: .regularExpression) else { return }
            let digit = Int(n[r].filter(\.isNumber)) ?? 0
            if roman.indices.contains(digit), digit > 1 { n.replaceSubrange(r, with: " " + roman[digit]) }
        }
        if brandName(info) == "SONY" {
            swap("^ILCE-", "α")
            swap("^(ILME|ILCA|DSC)-", "")
            swap("(M[2-8])[A-Z]$", "$1")
            generation("M[2-8]$")
        }
        if brandName(info) == "NIKON" {
            swap("^Z (?=[0-9f])", "Z")
            generation("_[2-8]$")
        }
        return n
    }

    struct Key: Equatable {
        var caption: ShotCaption
        var unit: Int
        var limit: Int
        var light: Bool
    }

    static func draw(_ key: Key) -> CGImage? {
        let unit = CGFloat(key.unit), c = key.caption
        let ink: CGFloat = key.light ? 0.04 : 0.97, soft: CGFloat = key.light ? 0.48 : 0.62, mid: CGFloat = key.light ? 0.16 : 0.88
        func text(_ s: String, _ font: String, _ size: CGFloat, _ gray: CGFloat) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1)
            ])
        }
        func lines(_ k: CGFloat) -> [(CTLine, CGFloat)] {
            let big = unit * 0.0205 * k, small = unit * 0.0148 * k
            let title = NSMutableAttributedString()
            for (s, font, gray) in [(c.lead, "HelveticaNeue", soft), (c.name, "HelveticaNeue-Bold", ink), (c.brand, "HelveticaNeue", mid)] where !s.isEmpty {
                if title.length > 0 { title.append(text("  ", "HelveticaNeue", big * 0.75, soft)) }
                title.append(text(s, font, big, gray))
            }
            var out: [(CTLine, CGFloat)] = []
            if title.length > 0 { out.append((CTLineCreateWithAttributedString(title), big)) }
            if !c.details.isEmpty { out.append((CTLineCreateWithAttributedString(text(c.details, "HelveticaNeue", small, soft)), small)) }
            return out
        }
        func width(_ l: [(CTLine, CGFloat)]) -> CGFloat { l.map { CGFloat(CTLineGetTypographicBounds($0.0, nil, nil, nil)) }.max() ?? 0 }
        var rows = lines(1)
        let wide = width(rows)
        if wide > CGFloat(key.limit) { rows = lines(CGFloat(key.limit) / wide) }
        guard !rows.isEmpty else { return nil }
        let gap = unit * 0.0125, pad = max((unit * 0.006).rounded(.up), 2)
        let caps = rows.map { $0.1 * 0.72 }
        let height = caps.reduce(0, +) + gap * CGFloat(rows.count - 1) + pad * 2, w = width(rows) + pad * 2
        guard let g = CGContext(data: nil, width: Int(w.rounded(.up)), height: Int(height.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.setShouldSmoothFonts(false)
        var y = height - pad
        for (i, row) in rows.enumerated() {
            y -= caps[i]
            g.textPosition = CGPoint(x: (w - CGFloat(CTLineGetTypographicBounds(row.0, nil, nil, nil))) / 2, y: y)
            CTLineDraw(row.0, g)
            y -= gap
        }
        return g.makeImage()
    }
}
