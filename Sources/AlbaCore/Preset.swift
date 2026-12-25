import Foundation

public struct Preset: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    public var adjustments: Adjustments
    public var lutFile: String?
    public var builtIn: Bool
    public var ignored: [String]

    public init(id: String = UUID().uuidString, name: String, group: String = "Của tôi", adjustments: Adjustments = .init(),
                lutFile: String? = nil, builtIn: Bool = false, ignored: [String] = []) {
        self.id = id
        self.name = name
        self.group = group
        self.adjustments = adjustments
        self.lutFile = lutFile
        self.builtIn = builtIn
        self.ignored = ignored
    }

    public static let builtIns: [Preset] = {
        func make(_ id: String, _ name: String, _ edit: (inout Adjustments) -> Void) -> Preset {
            var a = Adjustments()
            edit(&a)
            return Preset(id: "builtin." + id, name: name, group: "Có sẵn", adjustments: a, builtIn: true)
        }
        return [
            make("clear", "Trong trẻo") { $0.contrast = -8; $0.shadows = 22; $0.whites = 12; $0.vibrance = 18; $0.temperature = -4; $0.clarity = 6 },
            make("warmfilm", "Phim ấm") {
                $0.temperature = 12; $0.contrast = -10; $0.blacks = 28; $0.vibrance = 8; $0.grain = 22
                $0.gradeShadow = GradeZone(hue: 210, saturation: 14)
                $0.gradeHighlight = GradeZone(hue: 42, saturation: 20)
            },
            make("cool", "Xanh lạnh") {
                $0.temperature = -14; $0.contrast = 12; $0.saturation = -12
                $0.gradeShadow = GradeZone(hue: 215, saturation: 22)
            },
            make("punch", "Đậm nét") { $0.contrast = 28; $0.clarity = 18; $0.vibrance = 22; $0.blacks = -14 },
            make("skin", "Da mịn sáng") {
                $0.exposure = 0.15; $0.texture = -18; $0.clarity = -10; $0.shadows = 14
                $0.bandLuminance[1] = 18; $0.bandSaturation[1] = -8
            },
            make("mono", "Đen trắng") { $0.grayscale = true; $0.contrast = 22; $0.clarity = 12; $0.grain = 14 }
        ]
    }()
}

public enum XMPPreset {
    public enum ParseError: LocalizedError {
        case noSettings
        public var errorDescription: String? { "Không tìm thấy thông số Camera Raw trong file này" }
    }

    static let crs = "http://ns.adobe.com/camera-raw-settings/1.0/"
    static let bands = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]

    static let scalars: [(String, WritableKeyPath<Adjustments, Double>)] = [
        ("Exposure2012", \.exposure), ("Contrast2012", \.contrast), ("Highlights2012", \.highlights),
        ("Shadows2012", \.shadows), ("Whites2012", \.whites), ("Blacks2012", \.blacks),
        ("IncrementalTemperature", \.temperature), ("IncrementalTint", \.tint),
        ("Vibrance", \.vibrance), ("Saturation", \.saturation), ("Clarity2012", \.clarity),
        ("Texture", \.texture), ("Dehaze", \.dehaze), ("Sharpness", \.sharpness),
        ("GrainAmount", \.grain), ("PostCropVignetteAmount", \.vignette)
    ]

    public static func packet(in data: Data) -> Data? {
        guard let start = data.range(of: Data("<x:xmpmeta".utf8)),
              let end = data.range(of: Data("</x:xmpmeta>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        return data.subdata(in: start.lowerBound..<end.upperBound)
    }

    public static func parse(_ data: Data, fallbackName: String) throws -> Preset {
        let source = packet(in: data) ?? data
        guard let doc = try? XMLDocument(data: source, options: [.nodeLoadExternalEntitiesNever]),
              let nodes = try? doc.nodes(forXPath: "//*[local-name()='Description']") else { throw ParseError.noSettings }
        var values: [String: String] = [:]
        var element: XMLElement?
        for case let node as XMLElement in nodes {
            var found: [String: String] = [:]
            for a in node.attributes ?? [] where a.uri == crs || a.prefix == "crs" {
                if let n = a.localName, let v = a.stringValue { found[n] = v }
            }
            for case let child as XMLElement in node.children ?? [] where child.uri == crs || child.prefix == "crs" {
                if let n = child.localName, let v = child.stringValue, (child.children ?? []).allSatisfy({ $0.kind == .text }) { found[n] = v }
            }
            if found.keys.contains(where: { k in scalars.contains { $0.0 == k } || k.hasPrefix("HueAdjustment") || k == "ProcessVersion" }) {
                values = found
                element = node
                break
            }
        }
        guard let element else { throw ParseError.noSettings }

        func number(_ key: String) -> Double { values[key].flatMap { Double($0.replacingOccurrences(of: "+", with: "")) } ?? 0 }
        func child(_ name: String) -> XMLElement? {
            element.children?.first { $0.localName == name } as? XMLElement
        }
        func items(_ name: String) -> [String] {
            guard let c = child(name), let li = try? c.nodes(forXPath: ".//*[local-name()='li']") else { return [] }
            return li.compactMap(\.stringValue)
        }
        func points(_ name: String) -> [CurvePoint] {
            items(name).compactMap { s in
                let p = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                return p.count == 2 ? CurvePoint(p[0], p[1]) : nil
            }
        }

        var a = Adjustments()
        for (key, path) in scalars { a[keyPath: path] = number(key) }
        a.sharpness = 0
        if number("GrainSize") > 0 { a.grainSize = number("GrainSize") }
        a.hue = bands.map { number("HueAdjustment" + $0) }
        a.bandSaturation = bands.map { number("SaturationAdjustment" + $0) }
        a.bandLuminance = bands.map { number("LuminanceAdjustment" + $0) }
        a.parametric = ["Shadows", "Darks", "Lights", "Highlights"].map { number("Parametric" + $0) }
        a.primaryHue = ["Red", "Green", "Blue"].map { number($0 + "Hue") }
        a.primarySaturation = ["Red", "Green", "Blue"].map { number($0 + "Saturation") }
        a.gradeShadow = GradeZone(hue: number("SplitToningShadowHue"), saturation: number("SplitToningShadowSaturation"), luminance: number("ColorGradeShadowLum"))
        a.gradeHighlight = GradeZone(hue: number("SplitToningHighlightHue"), saturation: number("SplitToningHighlightSaturation"), luminance: number("ColorGradeHighlightLum"))
        a.gradeMidtone = GradeZone(hue: number("ColorGradeMidtoneHue"), saturation: number("ColorGradeMidtoneSat"), luminance: number("ColorGradeMidtoneLum"))
        a.gradeGlobal = GradeZone(hue: number("ColorGradeGlobalHue"), saturation: number("ColorGradeGlobalSat"), luminance: number("ColorGradeGlobalLum"))
        a.gradeBalance = number("SplitToningBalance")
        a.curve = points("ToneCurvePV2012")
        a.curveRed = points("ToneCurvePV2012Red")
        a.curveGreen = points("ToneCurvePV2012Green")
        a.curveBlue = points("ToneCurvePV2012Blue")
        a.grayscale = values["ConvertToGrayscale"]?.lowercased() == "true" || values["Treatment"] == "Black &amp; White" || values["Treatment"] == "Black & White"

        var ignored: [String] = []
        if number("Temperature") != 0 { ignored.append("Nhiệt độ màu tuyệt đối") }
        if number("Sharpness") != 0 { ignored.append("Làm nét") }
        if number("LuminanceSmoothing") != 0 || number("ColorNoiseReduction") != 0 { ignored.append("Khử nhiễu") }
        if child("Look") != nil { ignored.append("Profile màu Adobe") }
        if child("MaskGroupBasedCorrections") != nil { ignored.append("Mask cục bộ") }
        if number("LensProfileEnable") != 0 { ignored.append("Profile ống kính") }

        let name = items("Name").first { !$0.isEmpty } ?? fallbackName
        return Preset(name: name, group: items("Group").first { !$0.isEmpty } ?? "Đã nhập", adjustments: a, ignored: ignored)
    }
}

public final class PresetStore {
    public let folder: URL
    public private(set) var custom: [Preset] = []
    private var luts: [String: CubeLUT] = [:]
    private let lock = NSLock()

    public init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index), let list = try? JSONDecoder().decode([Preset].self, from: data) { custom = list }
    }

    private var index: URL { folder.appendingPathComponent("presets.json") }
    public var all: [Preset] { custom + Preset.builtIns }
    public func preset(_ id: String?) -> Preset? { id.flatMap { i in all.first { $0.id == i } } }

    private func persist() throws {
        try JSONEncoder().encode(custom).write(to: index, options: .atomic)
    }

    public func save(_ preset: Preset) throws {
        if let i = custom.firstIndex(where: { $0.id == preset.id }) { custom[i] = preset } else { custom.insert(preset, at: 0) }
        try persist()
    }

    public func delete(_ id: String) throws {
        guard let i = custom.firstIndex(where: { $0.id == id }) else { return }
        if let f = custom[i].lutFile { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
        custom.remove(at: i)
        try persist()
    }

    @discardableResult
    public func importFile(_ url: URL) throws -> Preset {
        let name = url.deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: url)
        if url.pathExtension.lowercased() == "cube" {
            _ = try CubeLUT(text: String(decoding: data, as: UTF8.self))
            let file = UUID().uuidString + ".cube"
            try data.write(to: folder.appendingPathComponent(file))
            let p = Preset(name: name, group: "LUT", lutFile: file)
            try save(p)
            return p
        }
        let p = try XMPPreset.parse(data, fallbackName: name)
        try save(p)
        return p
    }

    public func lut(for preset: Preset?) -> CubeLUT? {
        guard let file = preset?.lutFile else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let l = luts[file] { return l }
        guard let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8), let l = try? CubeLUT(text: text) else { return nil }
        luts[file] = l
        return l
    }
}
