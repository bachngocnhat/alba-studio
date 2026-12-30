import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One photo in a collage and which part of it shows.
public struct CollagePlace: Codable, Equatable, Sendable {
    /// The point of the photo to keep in the middle, from 0 to 1 with y going up.
    public var center: CGPoint
    public var zoom = 1.0
    public init(center: CGPoint = CGPoint(x: 0.5, y: 0.5), zoom: Double = 1) {
        self.center = center
        self.zoom = zoom
    }
}

public struct CollageSettings: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable { case magazine, film }
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case portrait, tall, square, story, wide
        public var title: String { ["portrait": "4:5", "tall": "3:4", "square": "1:1", "story": "9:16", "wide": "3:2"][rawValue]! }
        /// Width and height for a 1080 pixel wide post.
        public var size: CGSize {
            switch self {
            case .portrait: return CGSize(width: 1080, height: 1350)
            case .tall: return CGSize(width: 1080, height: 1440)
            case .square: return CGSize(width: 1080, height: 1080)
            case .story: return CGSize(width: 1080, height: 1920)
            case .wide: return CGSize(width: 1080, height: 720)
            }
        }
    }
    public enum Face: String, Codable, CaseIterable, Sendable {
        case serif, sans, script, typewriter
        // All four hold every Vietnamese letter.
        var bold: String { ["serif": "Baskerville", "sans": "HelveticaNeue-CondensedBold", "script": "SnellRoundhand", "typewriter": "AmericanTypewriter"][rawValue]! }
        var plain: String { ["serif": "Baskerville-Italic", "sans": "HelveticaNeue", "script": "Baskerville", "typewriter": "AmericanTypewriter-Light"][rawValue]! }
    }
    public enum TextPlace: String, Codable, CaseIterable, Sendable { case top, bottom, over }

    public var style = Style.magazine
    public var shape = Shape.portrait
    public var layout = 0
    /// Both are parts of the shorter side, in percent.
    public var margin = 5.0
    public var gap = 1.5
    public var paper = "FFFFFF"
    public var title = ""
    public var subtitle = ""
    public var face = Face.serif
    public var textPlace = TextPlace.bottom
    public init() {}
}

public enum Collage {
    public static let counts = 2...4

    /// Cells on a 1 by 1 page with y going down.
    public static func layouts(_ count: Int) -> [[CGRect]] {
        func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        let t = 1.0 / 3
        switch count {
        case 2: return [[r(0, 0, 0.5, 1), r(0.5, 0, 0.5, 1)], [r(0, 0, 1, 0.5), r(0, 0.5, 1, 0.5)],
                        [r(0, 0, 0.64, 1), r(0.64, 0, 0.36, 1)], [r(0, 0, 1, 0.64), r(0, 0.64, 1, 0.36)]]
        case 3: return [[r(0, 0, 0.62, 1), r(0.62, 0, 0.38, 0.5), r(0.62, 0.5, 0.38, 0.5)], [r(0, 0, 1, 0.6), r(0, 0.6, 0.5, 0.4), r(0.5, 0.6, 0.5, 0.4)],
                        [r(0, 0, t, 1), r(t, 0, t, 1), r(2 * t, 0, t, 1)], [r(0, 0, 1, t), r(0, t, 1, t), r(0, 2 * t, 1, t)]]
        case 4: return [[r(0, 0, 0.5, 0.5), r(0.5, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)],
                        [r(0, 0, 1, 0.66), r(0, 0.66, t, 0.34), r(t, 0.66, t, 0.34), r(2 * t, 0.66, t, 0.34)],
                        [r(0, 0, 0.66, 1), r(0.66, 0, 0.34, t), r(0.66, t, 0.34, t), r(0.66, 2 * t, 0.34, t)],
                        [r(0, 0, 0.45, 0.6), r(0.45, 0, 0.55, 0.4), r(0, 0.6, 0.45, 0.4), r(0.45, 0.4, 0.55, 0.6)]]
        default: return []
        }
    }

    /// Where everything goes on a page of the given size, with y going down.
    public struct Plan: Equatable, Sendable {
        public var cells: [CGRect] = []
        var strips: [CGRect] = []
        /// The perforated edges run down the sides of each strip instead of along it.
        var upright = false
        var text = CGRect.null
    }

    public static func plan(_ s: CollageSettings, count: Int, size: CGSize) -> Plan {
        var out = Plan()
        guard counts.contains(count), size.width > 0, size.height > 0 else { return out }
        let short = min(size.width, size.height), margin = short * s.margin / 100
        var page = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
        let hasTitle = !clean(s.title).isEmpty, hasLine = !clean(s.subtitle).isEmpty
        if hasTitle || hasLine {
            let band = short * ((hasTitle ? 0.1 : 0) + (hasLine ? 0.045 : 0))
            switch s.textPlace {
            case .top:
                out.text = CGRect(x: page.minX, y: page.minY, width: page.width, height: band)
                page = CGRect(x: page.minX, y: page.minY + band + short * 0.02, width: page.width, height: page.height - band - short * 0.02)
            case .bottom:
                out.text = CGRect(x: page.minX, y: page.maxY - band, width: page.width, height: band)
                page.size.height -= band + short * 0.02
            case .over:
                let inside = short * 0.035
                out.text = CGRect(x: page.minX + inside, y: page.minY + inside, width: page.width - inside * 2, height: band * 1.25)
            }
        }
        if s.style == .film {
            film(&out, page, count, short * s.gap / 100, alternate: s.layout % 2 == 1)
        } else {
            let all = layouts(count), gap = short * s.gap / 100
            let wide = page.insetBy(dx: -gap / 2, dy: -gap / 2)
            out.cells = all[min(max(s.layout, 0), all.count - 1)].map {
                CGRect(x: wide.minX + $0.minX * wide.width, y: wide.minY + $0.minY * wide.height, width: $0.width * wide.width, height: $0.height * wide.height)
                    .insetBy(dx: gap / 2, dy: gap / 2)
            }
        }
        return out
    }

    public static func layoutCount(_ s: CollageSettings, _ count: Int) -> Int { s.style == .film ? 2 : layouts(count).count }

    private static func film(_ out: inout Plan, _ page: CGRect, _ count: Int, _ gap: CGFloat, alternate: Bool) {
        // One long strip, or two next to each other. The second choice turns the film the other way.
        out.upright = (page.height >= page.width) != alternate
        let rows = count == 4 ? 2 : 1, each = count / rows
        let along = out.upright ? page.height : page.width, across = out.upright ? page.width : page.height
        let space = rows > 1 ? max(gap, across * 0.02) : 0
        // The film is only as wide as frames up to 3:2 need, so a short strip does not become a band of tall slivers.
        let frame = along / CGFloat(each)
        let strip = min((across - space * CGFloat(rows - 1)) / CGFloat(rows), frame * 1.5 / 0.71)
        let used = strip * CGFloat(rows) + space * CGFloat(rows - 1)
        for row in 0..<rows {
            let start = (across - used) / 2 + CGFloat(row) * (strip + space)
            let rect = out.upright ? CGRect(x: page.minX + start, y: page.minY, width: strip, height: along) : CGRect(x: page.minX, y: page.minY + start, width: along, height: strip)
            out.strips.append(rect)
            let edge = strip * 0.145, between = strip * 0.03
            for i in 0..<each {
                let from = CGFloat(i) * frame
                let cell = out.upright ? CGRect(x: rect.minX + edge, y: rect.minY + from, width: strip - edge * 2, height: frame).insetBy(dx: 0, dy: between / 2)
                    : CGRect(x: rect.minX + from, y: rect.minY + edge, width: frame, height: strip - edge * 2).insetBy(dx: between / 2, dy: 0)
                out.cells.append(cell)
            }
        }
    }

    /// Where a whole photo lands so that its cell is always covered. Same y direction as the cell.
    public static func cover(_ cell: CGRect, _ image: CGSize, _ place: CollagePlace) -> CGRect {
        guard image.width > 0, image.height > 0 else { return cell }
        let k = max(cell.width / image.width, cell.height / image.height) * min(max(place.zoom, 1), 4)
        let size = CGSize(width: image.width * k, height: image.height * k)
        let x = min(max(cell.midX - place.center.x * size.width, cell.maxX - size.width), cell.minX)
        let y = min(max(cell.midY - (1 - place.center.y) * size.height, cell.maxY - size.height), cell.minY)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// Moves the photo inside its cell by a drag. Dragging past the edge does not build up slack.
    public static func moved(_ place: CollagePlace, by drag: CGSize, cell: CGRect, image: CGSize) -> CollagePlace {
        let r = cover(cell, image, place).offsetBy(dx: drag.width, dy: drag.height)
        var out = place
        func inside(_ v: CGFloat, _ half: CGFloat) -> CGFloat { half >= 0.5 ? 0.5 : min(max(v, half), 1 - half) }
        out.center = CGPoint(x: inside((cell.midX - r.minX) / r.width, cell.width / r.width / 2),
                             y: 1 - inside((cell.midY - r.minY) / r.height, cell.height / r.height / 2))
        return out
    }

    /// Starts on the faces, or the middle when there are none.
    public static func start(_ r: RenderRequest, size: CGSize) -> CollagePlace {
        let g = r.geometry(for: size)
        let centers = (r.analysis.faces ?? []).map { f in CGPoint(x: f.center.x * size.width, y: f.center.y * size.height).applying(g.transform) }
            .map { CGPoint(x: $0.x / max(g.size.width, 1), y: $0.y / max(g.size.height, 1)) }.filter { (0...1).contains($0.x) && (0...1).contains($0.y) }
        guard !centers.isEmpty else { return CollagePlace() }
        let n = CGFloat(centers.count)
        // A little below the face, so the body gets more room than the space above the head.
        return CollagePlace(center: CGPoint(x: centers.map(\.x).reduce(0, +) / n, y: max(centers.map(\.y).reduce(0, +) / n - 0.06, 0)))
    }

    static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func color(_ hex: String) -> CGColor {
        let c = Renderer.color(hex)
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1)
    }

    /// Draws into a context whose y goes up, at any size. The preview and the exported file share this.
    public static func draw(_ s: CollageSettings, _ images: [CGImage?], _ places: [CollagePlace], in g: CGContext, size: CGSize) {
        let plan = plan(s, count: images.count, size: size)
        func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height) }
        g.saveGState()
        defer { g.restoreGState() }
        g.interpolationQuality = .high
        g.setFillColor(color(s.paper))
        g.fill(CGRect(origin: .zero, size: size))
        for (i, strip) in plan.strips.enumerated() { draw(strip: up(strip), plan.upright, each: plan.cells.count / plan.strips.count, first: i * plan.cells.count / plan.strips.count, paper: color(s.paper), in: g) }
        for (i, cell) in plan.cells.enumerated() {
            g.saveGState()
            g.clip(to: up(cell))
            if i < images.count, let image = images[i] {
                g.draw(image, in: up(cover(cell, CGSize(width: image.width, height: image.height), i < places.count ? places[i] : CollagePlace())))
            } else {
                g.setFillColor(CGColor(gray: 0.5, alpha: 0.35))
                g.fill(up(cell))
            }
            g.restoreGState()
        }
        if !plan.text.isNull { write(s, up(plan.text), short: min(size.width, size.height), in: g) }
    }

    private static func draw(strip r: CGRect, _ upright: Bool, each: Int, first: Int, paper: CGColor, in g: CGContext) {
        g.setFillColor(CGColor(srgbRed: 0.045, green: 0.04, blue: 0.038, alpha: 1))
        g.fill(r)
        // Work along the strip as if it lay flat, then turn it.
        g.saveGState()
        g.translateBy(x: r.minX, y: upright ? r.maxY : r.minY)
        if upright { g.rotate(by: -.pi / 2) }
        let long = upright ? r.height : r.width, wide = upright ? r.width : r.height
        let edge = wide * 0.145, hole = CGSize(width: wide * 0.036, height: wide * 0.05)
        let n = max(Int((long / (wide * 0.085)).rounded()), 2), step = long / CGFloat(n)
        // On dark paper the holes stay visible as light falling through them.
        let bright = (paper.components ?? [1]).prefix(3).max() ?? 1
        g.setFillColor(bright < 0.3 ? CGColor(gray: 0.3, alpha: 1) : paper)
        for side in [edge * 0.58, wide - edge * 0.58] {
            for i in 0..<n {
                let hole = CGRect(x: (CGFloat(i) + 0.5) * step - hole.width / 2, y: side - hole.height / 2, width: hole.width, height: hole.height)
                g.addPath(CGPath(roundedRect: hole, cornerWidth: hole.width * 0.28, cornerHeight: hole.width * 0.28, transform: nil))
            }
        }
        g.fillPath()
        let ink = CGColor(srgbRed: 0.93, green: 0.6, blue: 0.24, alpha: 1), small = edge * 0.2
        for i in 0..<each {
            let x = long * CGFloat(i) / CGFloat(each), frame = long / CGFloat(each)
            for (words, at, y) in [("\(first + i + 1)", 0.08, wide - edge * 0.23), ("\(first + i + 1)A", 0.58, wide - edge * 0.23), ("ALBA 400", 0.3, edge * 0.09)] {
                g.textPosition = CGPoint(x: x + frame * at, y: y)
                CTLineDraw(line(words, "HelveticaNeue-Medium", small, ink), g)
            }
        }
        g.restoreGState()
    }

    private static func line(_ s: String, _ font: String, _ size: CGFloat, _ color: CGColor, spacing: CGFloat = 0) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): spacing
        ]))
    }

    private static func write(_ s: CollageSettings, _ r: CGRect, short: CGFloat, in g: CGContext) {
        let title = clean(s.title), sub = clean(s.subtitle), over = s.textPlace == .over
        let paper = Renderer.color(s.paper), light = 0.2126 * paper.red + 0.7152 * paper.green + 0.0722 * paper.blue > 0.45
        let ink = CGColor(gray: over || !light ? 1 : 0.07, alpha: 1), soft = CGColor(gray: over || !light ? 1 : 0.07, alpha: over ? 0.92 : 0.65)
        g.saveGState()
        defer { g.restoreGState() }
        if over { g.setShadow(offset: .zero, blur: short * 0.02, color: CGColor(gray: 0, alpha: 0.55)) }
        // Font metrics keep room for stacked Vietnamese accents and hanging tails.
        func fitted(_ text: String, _ font: String, _ height: CGFloat, _ color: CGColor, _ spacing: CGFloat) -> (CTLine, CGFloat, CGFloat, CGFloat) {
            var size = height
            for _ in 0..<2 {
                let l = line(text, font, size, color, spacing: size * spacing)
                var up: CGFloat = 0, down: CGFloat = 0
                let wide = CGFloat(CTLineGetTypographicBounds(l, &up, &down, nil))
                let ink = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
                let k = min(1, height / max(up + down, ink.height, 1), r.width / max(wide, ink.width, 1))
                if k > 0.999 { break }
                size *= k
            }
            let l = line(text, font, size, color, spacing: size * spacing), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
            return (l, b.midX, b.minY, b.maxY)
        }
        func place(_ text: String, _ font: String, _ box: CGRect, _ color: CGColor, _ spacing: CGFloat) {
            let (l, middle, low, high) = fitted(text, font, box.height, color, spacing)
            g.textPosition = CGPoint(x: box.midX - middle, y: box.midY - (low + high) / 2)
            CTLineDraw(l, g)
        }
        let part = title.isEmpty ? 0 : sub.isEmpty ? 1 : 0.69
        if !title.isEmpty { place(title, s.face.bold, CGRect(x: r.minX, y: r.maxY - r.height * part, width: r.width, height: r.height * part), ink, s.face == .script ? 0 : 0.03) }
        if !sub.isEmpty { place(sub, s.face.plain, CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * (1 - part) * 0.9), soft, 0.05) }
    }

    /// The long edge a photo has to be opened at to stay sharp in its cell.
    static func needed(_ cell: CGRect, _ r: RenderRequest, _ place: CollagePlace, full: CGSize) -> CGFloat? {
        guard full.width > 0, full.height > 0 else { return nil }
        let shown = r.geometry(for: full).size
        let k = cover(cell, shown, place).width / max(shown.width, 1)
        return k >= 0.95 ? nil : (max(full.width, full.height) * k).rounded(.up)
    }

    /// The photo with its own edits. Its frame is left out because the collage is the frame.
    public static func picture(_ source: URL, _ request: RenderRequest, maxPixel: CGFloat?, renderer: Renderer) throws -> CGImage {
        try autoreleasepool {
            let base = try ImageLoader.load(source, maxPixel: maxPixel)
            guard let image = renderer.cgImage(renderer.develop(base, plain(request))) else { throw Exporter.ExportError.render }
            return image
        }
    }

    public static func plain(_ request: RenderRequest) -> RenderRequest {
        var r = request
        r.settings.frame = FrameSettings()
        r.template = nil
        r.frameImage = nil
        return r
    }

    /// `scale` 1 gives a 1080 pixel wide picture.
    public static func export(_ s: CollageSettings, _ photos: [(url: URL, request: RenderRequest, info: PhotoInfo, place: CollagePlace)], scale: Int, quality: Double,
                              to url: URL, renderer: Renderer) throws {
        let size = CGSize(width: s.shape.size.width * CGFloat(scale), height: s.shape.size.height * CGFloat(scale))
        let cells = plan(s, count: photos.count, size: size).cells
        guard cells.count == photos.count, let g = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Exporter.ExportError.render }
        g.setShouldSmoothFonts(false)
        let images = try zip(photos, cells).map { p, cell in
            let r = plain(p.request)
            return try picture(p.url, r, maxPixel: needed(cell, r, p.place, full: CGSize(width: p.info.width, height: p.info.height)), renderer: renderer)
        }
        draw(s, images, photos.map(\.place), in: g, size: size)
        guard let image = g.makeImage() else { throw Exporter.ExportError.render }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Exporter.ExportError.write }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "Alba Studio"]] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Exporter.ExportError.write }
        try FileManager.default.moveItem(at: temp, to: url)
    }
}
