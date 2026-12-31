import Foundation

public struct CurvePoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

public struct GradeZone: Codable, Equatable, Sendable {
    public var hue = 0.0
    public var saturation = 0.0
    public var luminance = 0.0
    public init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
        self.hue = hue
        self.saturation = saturation
        self.luminance = luminance
    }
    func scaled(_ k: Double) -> GradeZone {
        GradeZone(hue: hue, saturation: saturation * k, luminance: luminance * k)
    }
}

public struct Adjustments: Codable, Equatable, Sendable {
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var vibrance = 0.0
    public var saturation = 0.0
    public var clarity = 0.0
    public var texture = 0.0
    public var dehaze = 0.0
    public var sharpness = 0.0
    public var grain = 0.0
    public var grainSize = 25.0
    public var vignette = 0.0
    public var hue = [Double](repeating: 0, count: 8)
    public var bandSaturation = [Double](repeating: 0, count: 8)
    public var bandLuminance = [Double](repeating: 0, count: 8)
    public var parametric = [Double](repeating: 0, count: 4)
    public var primaryHue = [Double](repeating: 0, count: 3)
    public var primarySaturation = [Double](repeating: 0, count: 3)
    public var gradeShadow = GradeZone()
    public var gradeMidtone = GradeZone()
    public var gradeHighlight = GradeZone()
    public var gradeGlobal = GradeZone()
    public var gradeBalance = 0.0
    public var curve: [CurvePoint] = []
    public var curveRed: [CurvePoint] = []
    public var curveGreen: [CurvePoint] = []
    public var curveBlue: [CurvePoint] = []
    public var curveAmount = 1.0
    public var grayscale = false

    public init() {}

    public static let toneKeys: [WritableKeyPath<Adjustments, Double>] = [
        \.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks,
        \.temperature, \.tint, \.vibrance, \.saturation, \.clarity, \.texture,
        \.dehaze, \.sharpness, \.grain, \.vignette
    ]

    static let bandKeys: [WritableKeyPath<Adjustments, [Double]>] = [
        \.hue, \.bandSaturation, \.bandLuminance, \.parametric, \.primaryHue, \.primarySaturation
    ]

    public func scaled(_ k: Double) -> Adjustments {
        var r = self
        for key in Self.toneKeys { r[keyPath: key] *= k }
        for key in Self.bandKeys { r[keyPath: key] = r[keyPath: key].map { $0 * k } }
        r.gradeShadow = gradeShadow.scaled(k)
        r.gradeMidtone = gradeMidtone.scaled(k)
        r.gradeHighlight = gradeHighlight.scaled(k)
        r.gradeGlobal = gradeGlobal.scaled(k)
        r.curveAmount = curveAmount * k
        r.grayscale = grayscale && k > 0.5
        return r
    }

    public func adding(_ o: Adjustments) -> Adjustments {
        var r = self
        for key in Self.toneKeys { r[keyPath: key] += o[keyPath: key] }
        for key in Self.bandKeys {
            for (i, v) in o[keyPath: key].enumerated() where v != 0 { r[keyPath: key][i] = min(max(r[keyPath: key][i] + v, -100), 100) }
        }
        return r
    }

    public static func resolve(auto: Adjustments?, preset: Adjustments?, presetReplacesAuto: Bool, manual: Adjustments) -> Adjustments {
        var base = preset ?? Adjustments()
        if let auto {
            for key in toneKeys {
                let p = base[keyPath: key]
                if presetReplacesAuto && p != 0 { continue }
                base[keyPath: key] = p + auto[keyPath: key]
            }
        }
        if manual.grainSize != 25 { base.grainSize = manual.grainSize }
        var r = base.adding(manual)
        r.grayscale = base.grayscale || manual.grayscale
        r.exposure = min(max(r.exposure, -5), 5)
        for key in toneKeys where key != \Adjustments.exposure {
            let limit = key == \Adjustments.temperature ? WhiteBalance.temperatureLimit : key == \Adjustments.tint ? WhiteBalance.tintLimit : 100
            r[keyPath: key] = min(max(r[keyPath: key], -limit), limit)
        }
        return r
    }
}

public enum LevelMode: String, Codable, CaseIterable, Sendable { case off, auto, manual }

public struct CropSettings: Codable, Equatable, Sendable {
    public var ratioWidth = 0.0
    public var ratioHeight = 0.0
    public var offsetX = 0.0
    public var offsetY = 0.0
    public var zoom = 1.0
    public init(ratioWidth: Double = 0, ratioHeight: Double = 0) {
        self.ratioWidth = ratioWidth
        self.ratioHeight = ratioHeight
    }
    public var ratio: Double? { ratioWidth > 0 && ratioHeight > 0 ? ratioWidth / ratioHeight : nil }
}

public enum FrameKind: String, Codable, CaseIterable, Sendable { case none, border, polaroid, film, png, shot }

public struct FrameSettings: Codable, Equatable, Sendable {
    public var kind: FrameKind = .none
    public var colorHex = "FFFFFF"
    public var width = 4.0
    public var templateID: String?
    public var film: FilmStyle = .scan
    public var wear = 35.0
    public var stain = 45.0
    public var seed = 1
    public var captionLead = "Shot on"
    public var captionName = ""
    public var captionBrand = true
    public var captionDetails = true
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(FrameKind.self, forKey: .kind) ?? kind
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? colorHex
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? width
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        film = try c.decodeIfPresent(FilmStyle.self, forKey: .film) ?? film
        wear = try c.decodeIfPresent(Double.self, forKey: .wear) ?? wear
        stain = try c.decodeIfPresent(Double.self, forKey: .stain) ?? stain
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? seed
        captionLead = try c.decodeIfPresent(String.self, forKey: .captionLead) ?? captionLead
        captionName = try c.decodeIfPresent(String.self, forKey: .captionName) ?? captionName
        captionBrand = try c.decodeIfPresent(Bool.self, forKey: .captionBrand) ?? captionBrand
        captionDetails = try c.decodeIfPresent(Bool.self, forKey: .captionDetails) ?? captionDetails
    }
}

public struct BalanceMark: Codable, Equatable, Sendable {
    public var automatic: Bool
    public var temperature: Double
    public var tint: Double
}

public struct EditSettings: Codable, Equatable, Sendable {
    public var autoEnabled = true
    public var presetID: String?
    public var presetAmount = 1.0
    public var presetReplacesAuto = false
    public var manual = Adjustments()
    public var blur = 0.0
    public var levelMode: LevelMode = .off
    public var manualAngle = 0.0
    public var crop = CropSettings()
    public var frame = FrameSettings()
    public var balance: BalanceMark?
    private var skinAmount: Double?
    private var eyesAmount: Double?
    private var teethAmount: Double?
    private var healing: [Spot]?
    private var subjectAmount: Double?
    private var backgroundAmount: Double?
    private var noiseAmount: Double?
    private var skippedSubjects: [Int]?
    private var brushed: [BrushArea]?
    /// Parts painted by hand. Belongs to one photo only.
    public var areas: [BrushArea] {
        get { brushed ?? [] }
        set { brushed = newValue.isEmpty ? nil : newValue }
    }
    /// Subjects the user turned off. They are lit like the background. Belongs to one photo only.
    public var skipped: [Int] {
        get { skippedSubjects ?? [] }
        set { skippedSubjects = newValue.isEmpty ? nil : newValue.sorted() }
    }
    /// Exposure of the subject alone, in stops.
    public var subjectLight: Double {
        get { subjectAmount ?? 0 }
        set { subjectAmount = newValue == 0 ? nil : newValue }
    }
    /// Exposure of everything behind the subject, in stops.
    public var backgroundLight: Double {
        get { backgroundAmount ?? 0 }
        set { backgroundAmount = newValue == 0 ? nil : newValue }
    }
    public var noise: Double {
        get { noiseAmount ?? 0 }
        set { noiseAmount = newValue > 0 ? newValue : nil }
    }
    public var spots: [Spot] {
        get { healing ?? [] }
        set { healing = newValue.isEmpty ? nil : newValue }
    }
    public var skin: Double {
        get { skinAmount ?? 0 }
        set { skinAmount = newValue > 0 ? newValue : nil }
    }
    public var eyes: Double {
        get { eyesAmount ?? 0 }
        set { eyesAmount = newValue > 0 ? newValue : nil }
    }
    public var teeth: Double {
        get { teethAmount ?? 0 }
        set { teethAmount = newValue > 0 ? newValue : nil }
    }
    public init() {}

    public mutating func apply(_ w: WhiteBalance, automatic: Bool) {
        balance = BalanceMark(automatic: automatic, temperature: balance?.temperature ?? manual.temperature, tint: balance?.tint ?? manual.tint)
        manual.temperature = w.temperature
        manual.tint = w.tint
    }

    public mutating func removeBalance() {
        guard let b = balance else { return }
        manual.temperature = b.temperature
        manual.tint = b.tint
        balance = nil
    }
}

public struct PhotoAnalysis: Codable, Equatable, Sendable {
    public var auto = Adjustments()
    public var detectedAngle: Double?
    public var levelConfident = false
    public var faces: [FaceMark]?
    /// Gray PNG of the subject. Empty when none was found, nil when it was never looked for.
    public var subject: Data?
    /// Gray PNG naming each subject by number. Empty when there are not at least two.
    public var parts: Data?
    /// Small JPEG the brush compares colors with. Made when the brush is first used on the photo.
    public var guide: Data?
    public var needsFaces: Bool { faces?.contains { $0.parts?.teeth?.outdated ?? true } ?? true }
    public var needsUpdate: Bool { needsFaces || subject == nil || parts == nil }
    public init() {}

    public func angle(for settings: EditSettings) -> Double {
        switch settings.levelMode {
        case .off: return 0
        case .manual: return settings.manualAngle
        case .auto: return levelConfident ? (detectedAngle ?? 0) : 0
        }
    }
}
