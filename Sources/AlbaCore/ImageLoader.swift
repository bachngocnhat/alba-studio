import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PhotoInfo: Codable, Equatable, Sendable {
    public var make: String?
    public var camera: String?
    public var lens: String?
    public var iso: Int?
    public var shutter: Double?
    public var aperture: Double?
    public var focalLength: Double?
    public var captured: Date?
    public var width = 0
    public var height = 0
    public var fileSize: Int64 = 0
    public init() {}

    public var shutterText: String? {
        shutter.map { $0 > 0 && $0 < 0.4 ? "1/\(Int((1 / $0).rounded()))" : String(format: "%gs", ($0 * 10).rounded() / 10) }
    }
}

public enum ImageLoader {
    public enum LoadError: LocalizedError {
        case unreadable
        public var errorDescription: String? { tr("Không đọc được ảnh này", "Could not read this photo") }
    }

    public static let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    public static let rawExtensions: Set<String> = ["arw", "sr2", "srf", "cr2", "cr3", "crw", "nef", "nrw", "raf", "orf", "rw2", "dng", "pef", "srw", "3fr", "iiq", "rwl", "erf"]
    public static let imageExtensions: Set<String> = rawExtensions.union(["jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff"])

    public static func isRAW(_ url: URL) -> Bool { rawExtensions.contains(url.pathExtension.lowercased()) }
    public static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// The photos among `urls` and inside the folders among them.
    public static func images(in urls: [URL]) -> [URL] {
        var files: [URL] = []
        for u in urls {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if dir.boolValue {
                let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                files += (all?.allObjects as? [URL] ?? []).filter(isImage).sorted { $0.path < $1.path }
            } else if isImage(u) { files.append(u) }
        }
        return files
    }

    public static func info(_ url: URL) -> PhotoInfo {
        var r = PhotoInfo()
        r.fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return r }
        r.width = p[kCGImagePropertyPixelWidth] as? Int ?? 0
        r.height = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let o = p[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&r.width, &r.height) }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        r.make = tiff[kCGImagePropertyTIFFMake] as? String
        r.camera = tiff[kCGImagePropertyTIFFModel] as? String
        r.lens = exif[kCGImagePropertyExifLensModel] as? String
        r.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        r.shutter = exif[kCGImagePropertyExifExposureTime] as? Double
        r.aperture = exif[kCGImagePropertyExifFNumber] as? Double
        r.focalLength = exif[kCGImagePropertyExifFocalLength] as? Double
        if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            r.captured = f.date(from: s)
        }
        return r
    }

    public static func load(_ url: URL, maxPixel: CGFloat? = nil) throws -> CIImage {
        var image: CIImage?
        if isRAW(url), let raw = CIRAWFilter(imageURL: url) {
            raw.extendedDynamicRangeAmount = 1
            if let maxPixel {
                let longest = max(raw.nativeSize.width, raw.nativeSize.height)
                if longest > 0 { raw.scaleFactor = Float(min(1, maxPixel / longest)) }
            }
            image = raw.outputImage
        }
        if image == nil || image!.extent.isEmpty || image!.extent.isInfinite {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        guard var out = image, !out.extent.isEmpty, !out.extent.isInfinite else { throw LoadError.unreadable }
        out = out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
        if let maxPixel {
            let k = maxPixel / max(out.extent.width, out.extent.height)
            if k < 0.99 { out = scale(out, k) }
        }
        return out
    }

    public static func scale(_ image: CIImage, _ k: CGFloat) -> CIImage {
        let target = CGRect(x: 0, y: 0, width: (image.extent.width * k).rounded(), height: (image.extent.height * k).rounded())
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY)).clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
            .cropped(to: target)
    }
}
