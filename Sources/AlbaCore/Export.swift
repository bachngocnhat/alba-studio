import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ExportFormat: String, Codable, CaseIterable, Sendable {
    case jpeg, tiff
    public var ext: String { self == .jpeg ? "jpg" : "tif" }
}

public struct ExportOptions: Codable, Equatable, Sendable {
    public var format: ExportFormat = .jpeg
    public var quality = 0.92
    public var longEdge = 0
    public var displayP3 = false
    public var pattern = "{goc}"
    public var writeSidecar = false
    public var replaceSidecar = false
    public init() {}
}

public enum Exporter {
    public enum ExportError: LocalizedError {
        case render, write
        public var errorDescription: String? { self == .render ? tr("Không dựng được ảnh", "Could not render the photo") : tr("Không ghi được file", "Could not write the file") }
    }

    public static func export(_ source: URL, request: RenderRequest, options: ExportOptions, to url: URL, renderer: Renderer) throws {
        let base = try ImageLoader.load(source)
        var image = renderer.render(base, request)
        if options.longEdge > 0 {
            let k = CGFloat(options.longEdge) / max(image.extent.width, image.extent.height)
            if k < 1 { image = ImageLoader.scale(image, k) }
        }
        let space = CGColorSpace(name: options.displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        guard let cg = renderer.cgImage(image, deep: options.format == .tiff, colorSpace: space) else { throw ExportError.render }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        let type = options.format == .jpeg ? UTType.jpeg : UTType.tiff
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, type.identifier as CFString, 1, nil) else { throw ExportError.write }
        var properties: [CFString: Any] = [:]
        if let src = CGImageSourceCreateWithURL(source as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyGPSDictionary] { properties[key] = p[key] }
        }
        var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation] = 1
        tiff[kCGImagePropertyTIFFSoftware] = "Alba Studio"
        properties[kCGImagePropertyTIFFDictionary] = tiff
        properties[kCGImagePropertyOrientation] = 1
        if options.format == .jpeg { properties[kCGImageDestinationLossyCompressionQuality] = options.quality }
        CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.write }
        try FileManager.default.moveItem(at: temp, to: url)
    }
}

public enum Sidecar {
    public static func url(for raw: URL) -> URL { raw.deletingPathExtension().appendingPathExtension("xmp") }

    public static func xml(_ request: RenderRequest, imageSize: CGSize, includeCrop: Bool) -> String {
        let a = request.adjustments
        var attributes: [(String, String)] = [("Version", "15.4"), ("ProcessVersion", "15.4"), ("HasSettings", "True")]
        func number(_ v: Double) -> String { v == 0 ? "0" : String(format: "%+d", Int(v.rounded())) }
        for (key, path) in XMPPreset.scalars where !key.hasPrefix("Incremental") {
            if key == "Sharpness" && a.sharpness == 0 { continue }
            attributes.append((key, key == "Exposure2012" ? String(format: "%+.2f", a.exposure) : number(a[keyPath: path])))
        }
        if a.grain > 0 { attributes.append(("GrainSize", "\(Int(a.grainSize))")) }
        for (i, band) in XMPPreset.bands.enumerated() {
            attributes.append(("HueAdjustment" + band, number(a.hue[i])))
            attributes.append(("SaturationAdjustment" + band, number(a.bandSaturation[i])))
            attributes.append(("LuminanceAdjustment" + band, number(a.bandLuminance[i])))
        }
        for (i, n) in ["Shadows", "Darks", "Lights", "Highlights"].enumerated() { attributes.append(("Parametric" + n, number(a.parametric[i]))) }
        for (i, n) in ["Red", "Green", "Blue"].enumerated() {
            attributes.append((n + "Hue", number(a.primaryHue[i])))
            attributes.append((n + "Saturation", number(a.primarySaturation[i])))
        }
        func plain(_ v: Double) -> String { "\(Int(v.rounded()))" }
        attributes += [
            ("SplitToningShadowHue", plain(a.gradeShadow.hue)), ("SplitToningShadowSaturation", plain(a.gradeShadow.saturation)),
            ("SplitToningHighlightHue", plain(a.gradeHighlight.hue)), ("SplitToningHighlightSaturation", plain(a.gradeHighlight.saturation)),
            ("SplitToningBalance", number(a.gradeBalance)),
            ("ColorGradeMidtoneHue", plain(a.gradeMidtone.hue)), ("ColorGradeMidtoneSat", plain(a.gradeMidtone.saturation)),
            ("ColorGradeGlobalHue", plain(a.gradeGlobal.hue)), ("ColorGradeGlobalSat", plain(a.gradeGlobal.saturation)),
            ("ColorGradeShadowLum", number(a.gradeShadow.luminance)), ("ColorGradeMidtoneLum", number(a.gradeMidtone.luminance)),
            ("ColorGradeHighlightLum", number(a.gradeHighlight.luminance)), ("ColorGradeGlobalLum", number(a.gradeGlobal.luminance)),
            ("ConvertToGrayscale", a.grayscale ? "True" : "False")
        ]
        let g = request.geometry(for: imageSize)
        let cropped = g.angle != 0 || abs(g.size.width - imageSize.width) > 1 || abs(g.size.height - imageSize.height) > 1
        if includeCrop && cropped {
            let c = g.corners
            func unit(_ v: CGFloat) -> String { String(format: "%.6f", min(max(v, 0), 1)) }
            attributes += [("HasCrop", "True"),
                           ("CropLeft", unit(c[0].x / imageSize.width)), ("CropTop", unit(1 - c[0].y / imageSize.height)),
                           ("CropRight", unit(c[2].x / imageSize.width)), ("CropBottom", unit(1 - c[2].y / imageSize.height)),
                           ("CropAngle", String(format: "%.4f", g.angle))]
        } else { attributes.append(("HasCrop", "False")) }
        func curve(_ name: String, _ p: [CurvePoint]) -> String {
            guard p.count > 1 else { return "" }
            let li = p.map { "<rdf:li>\(Int($0.x)), \(Int(($0.x + ($0.y - $0.x) * a.curveAmount).rounded()))</rdf:li>" }.joined()
            return "<crs:\(name)><rdf:Seq>\(li)</rdf:Seq></crs:\(name)>\n"
        }
        let list = attributes.map { "   crs:\($0.0)=\"\($0.1)\"" }.joined(separator: "\n")
        return """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Alba Studio">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
        \(list)>
        \(curve("ToneCurvePV2012", a.curve))\(curve("ToneCurvePV2012Red", a.curveRed))\(curve("ToneCurvePV2012Green", a.curveGreen))\(curve("ToneCurvePV2012Blue", a.curveBlue))  </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
    }

    public static func write(for raw: URL, request: RenderRequest, replace: Bool) throws -> Bool {
        let target = url(for: raw)
        if FileManager.default.fileExists(atPath: target.path) && !replace { return false }
        let src = CGImageSourceCreateWithURL(raw as CFURL, nil)
        let p = src.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        let orientation = p?[kCGImagePropertyOrientation] as? Int ?? 1
        let info = ImageLoader.info(raw)
        let size = CGSize(width: max(info.width, 1), height: max(info.height, 1))
        try xml(request, imageSize: size, includeCrop: orientation == 1 && info.width > 0).write(to: target, atomically: true, encoding: .utf8)
        return true
    }
}
