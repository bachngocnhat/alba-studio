import Foundation

extension Preset {
    private static let fade = [CurvePoint(0, 20), CurvePoint(48, 54), CurvePoint(128, 130), CurvePoint(200, 200), CurvePoint(255, 245)]
    private static let strongFade = [CurvePoint(0, 38), CurvePoint(60, 72), CurvePoint(128, 134), CurvePoint(200, 196), CurvePoint(255, 236)]
    private static let compactCurve = [CurvePoint(0, 12), CurvePoint(50, 42), CurvePoint(128, 128), CurvePoint(200, 213), CurvePoint(255, 249)]
    private static func lift(_ v: Double) -> [CurvePoint] {
        [CurvePoint(0, 0), CurvePoint(30, 30 + v * 0.22), CurvePoint(75, 75 + v * 0.72), CurvePoint(128, 128 + v), CurvePoint(200, 200 + v * 0.62), CurvePoint(255, 255)]
    }
    private static let slide = [CurvePoint(0, 0), CurvePoint(52, 38), CurvePoint(128, 128), CurvePoint(200, 214), CurvePoint(255, 255)]
    private static let cinema = [CurvePoint(0, 14), CurvePoint(64, 66), CurvePoint(128, 124), CurvePoint(200, 188), CurvePoint(255, 240)]

    public static var builtIns: [Preset] {
        func make(_ group: String, _ id: String, _ name: String, _ edit: (inout Adjustments) -> Void) -> Preset {
            var a = Adjustments()
            edit(&a)
            return Preset(id: "builtin." + id, name: name, group: group, adjustments: a, builtIn: true)
        }
        let fuji = tr("Kiểu Fujifilm", "Fujifilm style"), ricoh = tr("Kiểu Ricoh GR", "Ricoh GR style")
        let film = tr("Phim màu và đen trắng", "Film stocks"), vintage = "Vintage", basic = tr("Cơ bản", "Basic")
        let compact = tr("Phim máy compact", "Compact camera film"), fair = tr("Da trắng hồng", "Fair pink skin")
        let country = tr("Đồng quê Nhật", "Japanese countryside")
        let concept = tr("Chân dung concept", "Concept portrait")
        return [
            make(concept, "concept.heritage", tr("Cổ phục cam teal", "Heritage orange and teal")) {
                $0.contrast = 12; $0.highlights = -55; $0.shadows = 12; $0.blacks = -18; $0.vibrance = 8; $0.saturation = -4
                $0.hue = [5, -8, -48, 100, 15, -5, 0, 0]; $0.bandSaturation = [5, 10, -15, -45, -25, -25, -10, -5]; $0.bandLuminance = [0, 22, -15, -60, -25, -10, 0, 10]
                $0.primaryHue = [5, 60, -8]; $0.primarySaturation = [5, -5, 8]
                $0.gradeShadow = GradeZone(hue: 212, saturation: 24); $0.gradeMidtone = GradeZone(hue: 20, saturation: 8); $0.gradeHighlight = GradeZone(hue: 20, saturation: 14); $0.gradeBalance = -10
                $0.curve = [CurvePoint(0, 4), CurvePoint(56, 46), CurvePoint(128, 126), CurvePoint(192, 194), CurvePoint(255, 250)]
                $0.curveRed = [CurvePoint(0, 0), CurvePoint(64, 61), CurvePoint(192, 194), CurvePoint(255, 255)]
                $0.curveGreen = [CurvePoint(0, 2), CurvePoint(128, 128), CurvePoint(255, 254)]
                $0.curveBlue = [CurvePoint(0, 8), CurvePoint(64, 67), CurvePoint(128, 127), CurvePoint(255, 253)]
                $0.texture = -8; $0.vignette = -20
            },
            make(concept, "concept.rain", tr("Mưa xanh", "Green rain")) {
                $0.temperature = -24; $0.contrast = 5; $0.highlights = -50; $0.shadows = 12; $0.whites = -25; $0.blacks = -8; $0.saturation = -6
                $0.hue = [4, 0, -8, 25, -5, -25, 0, 0]; $0.bandSaturation = [-10, -12, -10, -20, -10, -20, -35, -30]; $0.bandLuminance = [2, 22, 5, -22, 5, 0, 0, 10]
                $0.primaryHue = [5, 8, -15]; $0.primarySaturation = [-5, -5, 0]
                $0.gradeShadow = GradeZone(hue: 140, saturation: 12); $0.gradeMidtone = GradeZone(hue: 170, saturation: 6); $0.gradeHighlight = GradeZone(hue: 180, saturation: 26)
                $0.curve = [CurvePoint(0, 6), CurvePoint(64, 54), CurvePoint(128, 124), CurvePoint(192, 186), CurvePoint(255, 236)]
                $0.curveRed = [CurvePoint(0, 2), CurvePoint(64, 63), CurvePoint(192, 184), CurvePoint(255, 240)]
                $0.curveGreen = [CurvePoint(0, 5), CurvePoint(128, 130), CurvePoint(255, 255)]
                $0.curveBlue = [CurvePoint(0, 0), CurvePoint(64, 61), CurvePoint(192, 190), CurvePoint(255, 250)]
                $0.clarity = -8; $0.texture = -5; $0.grain = 8; $0.vignette = -15
            },
            make(concept, "concept.mum", tr("Cúc hồng áo dài", "Pink chrysanthemum")) {
                $0.contrast = 8; $0.highlights = -30; $0.saturation = -12
                $0.curve = [CurvePoint(0, 0), CurvePoint(36, 22), CurvePoint(66, 64), CurvePoint(118, 146), CurvePoint(170, 197), CurvePoint(215, 226), CurvePoint(255, 250)]
                $0.hue = [4, -14, -44, 30, -4, -28, 24, 26]; $0.bandSaturation = [-10, -26, -58, -42, -22, -24, -28, -22]; $0.bandLuminance = [8, 26, 8, -34, 6, 8, 8, 20]
                $0.gradeShadow = GradeZone(hue: 20, saturation: 2); $0.gradeMidtone = GradeZone(hue: 22, saturation: 5); $0.gradeHighlight = GradeZone(hue: 38, saturation: 10)
                $0.texture = -8; $0.vignette = -8
            },
            make(concept, "concept.velvet", tr("Đỏ nhung cung đình", "Royal red velvet")) {
                $0.contrast = 8; $0.highlights = -42; $0.saturation = -4
                $0.curve = [CurvePoint(0, 11), CurvePoint(40, 29), CurvePoint(90, 78), CurvePoint(140, 142), CurvePoint(200, 203), CurvePoint(255, 236)]
                $0.hue = [-7, -54, -32, -10, 6, -6, 0, 10]; $0.bandSaturation = [-26, -42, -26, -20, -4, 8, -20, -6]; $0.bandLuminance = [-15, 42, 10, -20, -6, -8, -6, -8]
                $0.gradeShadow = GradeZone(hue: 2, saturation: 6); $0.gradeMidtone = GradeZone(hue: 5, saturation: 4); $0.gradeHighlight = GradeZone(hue: 2, saturation: 6)
                $0.texture = -8; $0.vignette = -22
            },

            make(country, "country.cherry", tr("Mùa hoa Tớ Dày", "Wild cherry season")) {
                $0.contrast = 8; $0.highlights = -14; $0.saturation = -6
                $0.curve = [CurvePoint(0, 13), CurvePoint(38, 38), CurvePoint(94, 90), CurvePoint(153, 153), CurvePoint(205, 213), CurvePoint(255, 252)]
                $0.hue = [14, -14, -8, 26, -22, -8, 0, 64]; $0.bandSaturation = [-4, -10, -36, -26, -26, -36, -16, -20]; $0.bandLuminance = [4, 4, -10, -22, -12, 4, 4, 8]
                $0.gradeShadow = GradeZone(hue: 150, saturation: 6); $0.gradeMidtone = GradeZone(hue: 5, saturation: 3); $0.gradeHighlight = GradeZone(hue: 258, saturation: 14)
                $0.clarity = -4; $0.vignette = -8
            },
            make(country, "country.dusk", tr("Chiều tà", "Golden dusk")) {
                $0.temperature = 25; $0.tint = -9; $0.saturation = 0; $0.curve = [CurvePoint(0, 9), CurvePoint(55, 44), CurvePoint(128, 114), CurvePoint(200, 178), CurvePoint(255, 222)]
                $0.hue = [6, 1, -36, -41, -24, -35, -21, 0]; $0.bandSaturation = [-10, 20, -11, -17, 9, 1, 1, 0]; $0.bandLuminance = [-20, -14, -28, -15, 2, 12, 7, 0]
                $0.gradeShadow = GradeZone(hue: 188, saturation: 31); $0.gradeMidtone = GradeZone(hue: 28, saturation: 20); $0.gradeHighlight = GradeZone(hue: 47, saturation: 45)
                $0.texture = -6; $0.grain = 6; $0.vignette = -10
            },
            make(country, "country.late", tr("Nắng muộn", "Late sun")) {
                $0.temperature = 25; $0.tint = -15; $0.saturation = 15; $0.curve = [CurvePoint(0, 4), CurvePoint(55, 50), CurvePoint(128, 128), CurvePoint(200, 194), CurvePoint(255, 240)]
                $0.hue = [8, 4, -37, -53, -31, -51, -31, 0]; $0.bandSaturation = [-12, 13, 29, -16, 11, -5, -3, 0]; $0.bandLuminance = [-5, 8, -20, 8, 28, 28, 17, 0]
                $0.gradeShadow = GradeZone(hue: 201, saturation: 25); $0.gradeMidtone = GradeZone(hue: 25, saturation: 12); $0.gradeHighlight = GradeZone(hue: 43, saturation: 45)
                $0.texture = -6; $0.grain = 6
            },
            make(country, "country.paddy", tr("Ruộng nước", "Rice paddy")) {
                $0.temperature = -17; $0.tint = 15; $0.saturation = -7; $0.curve = [CurvePoint(0, 47), CurvePoint(55, 67), CurvePoint(128, 138), CurvePoint(200, 195), CurvePoint(255, 234)]
                $0.hue = [-12, -14, -7, -15, -15, -43, -26, 0]; $0.bandSaturation = [7, -1, -8, 7, 2, -7, -4, 0]; $0.bandLuminance = [6, 3, -5, -5, -1, 1, 1, 0]
                $0.gradeShadow = GradeZone(hue: 175, saturation: 22); $0.gradeMidtone = GradeZone(hue: 206, saturation: 25); $0.gradeHighlight = GradeZone(hue: 20, saturation: 45)
                $0.texture = -10; $0.grain = 6
            },
            make(country, "country.road", tr("Quán ven đường", "Roadside shop")) {
                $0.temperature = 25; $0.tint = 2; $0.saturation = 12; $0.curve = [CurvePoint(0, 19), CurvePoint(55, 53), CurvePoint(128, 127), CurvePoint(200, 192), CurvePoint(255, 230)]
                $0.hue = [6, -10, 1, 15, 2, -38, -23, 0]; $0.bandSaturation = [-6, 1, -32, 17, 16, 1, 1, 0]; $0.bandLuminance = [-5, 11, -14, -3, 1, 10, 6, 0]
                $0.gradeShadow = GradeZone(hue: 177, saturation: 12); $0.gradeMidtone = GradeZone(hue: 148, saturation: 9); $0.gradeHighlight = GradeZone(hue: 29, saturation: 45)
                $0.texture = -6; $0.grain = 6
            },
            make(country, "country.summer", tr("Đồng lúa mùa hè", "Summer field")) {
                $0.temperature = 25; $0.tint = 15; $0.saturation = 20; $0.curve = [CurvePoint(0, 27), CurvePoint(55, 71), CurvePoint(128, 139), CurvePoint(200, 191), CurvePoint(255, 232)]
                $0.hue = [8, -14, 4, 20, -21, -46, -28, 0]; $0.bandSaturation = [-8, -3, -7, 23, 14, -8, -5, 0]; $0.bandLuminance = [7, 17, -10, -3, 11, 20, 12, 0]
                $0.gradeShadow = GradeZone(hue: 187, saturation: 15); $0.gradeMidtone = GradeZone(hue: 131, saturation: 13); $0.gradeHighlight = GradeZone(hue: 27, saturation: 45)
                $0.texture = -6; $0.grain = 6
            },
            make(country, "country.rain", tr("Trước cơn mưa", "Before the rain")) {
                $0.temperature = 25; $0.tint = 15; $0.saturation = 6; $0.curve = [CurvePoint(0, 21), CurvePoint(55, 53), CurvePoint(128, 107), CurvePoint(200, 181), CurvePoint(255, 232)]
                $0.hue = [14, -4, 4, 16, -14, -50, -30, 0]; $0.bandSaturation = [6, -28, 14, 13, -34, -45, -27, 0]; $0.bandLuminance = [-9, 18, 2, -9, -25, -22, -13, 0]
                $0.gradeShadow = GradeZone(hue: 204, saturation: 43); $0.gradeMidtone = GradeZone(hue: 66, saturation: 10); $0.gradeHighlight = GradeZone(hue: 40, saturation: 45)
                $0.clarity = 8; $0.grain = 8
            },

            make(compact, "compact.day", tr("Nắng trong", "Clear daylight")) {
                $0.exposure = 0.14; $0.contrast = 24; $0.whites = 12; $0.saturation = -20; $0.curve = compactCurve
                $0.hue = [4, -2, 6, -50, -8, -46, 0, 0]; $0.bandSaturation = [12, -4, -2, 0, 0, -26, -24, 0]
                $0.bandLuminance = [-4, 8, 8, 6, 4, 18, 0, 0]
                $0.gradeShadow = GradeZone(hue: 140, saturation: 18); $0.gradeMidtone = GradeZone(hue: 110, saturation: 5); $0.gradeHighlight = GradeZone(hue: 240, saturation: 5)
                $0.grain = 16; $0.grainSize = 22; $0.vignette = -10
            },
            make(compact, "compact.teal", tr("Sương xanh", "Teal haze")) {
                $0.exposure = 0.1; $0.contrast = 18; $0.whites = 16; $0.temperature = -12; $0.saturation = -14; $0.curve = compactCurve
                $0.hue = [4, 0, 14, 70, 14, -54, -34, 0]; $0.bandSaturation = [14, -8, -18, -6, 14, 2, 0, 0]
                $0.bandLuminance = [-4, 4, 8, -4, 2, 8, 0, 0]
                $0.gradeShadow = GradeZone(hue: 196, saturation: 38); $0.gradeMidtone = GradeZone(hue: 182, saturation: 15); $0.gradeHighlight = GradeZone(hue: 40, saturation: 3)
                $0.grain = 18; $0.grainSize = 22; $0.vignette = -12
            },
            make(compact, "compact.flash", tr("Đèn flash", "Party flash")) {
                $0.contrast = 40; $0.blacks = -18; $0.whites = 14; $0.saturation = -18
                $0.curve = [CurvePoint(0, 5), CurvePoint(50, 33), CurvePoint(128, 126), CurvePoint(205, 217), CurvePoint(255, 250)]
                $0.hue = [6, -10, 0, 26, 0, -22, 0, 0]; $0.bandSaturation = [22, -12, 0, -10, 0, -14, 0, 0]; $0.bandLuminance = [-14, 12, 4, -14, 0, -4, 0, 0]
                $0.gradeShadow = GradeZone(hue: 150, saturation: 6); $0.gradeHighlight = GradeZone(hue: 12, saturation: 7)
                $0.grain = 26; $0.grainSize = 26; $0.vignette = -26
            },
            make(compact, "compact.dusk", tr("Hoàng hôn", "Dusk")) {
                $0.contrast = 26; $0.highlights = -20; $0.blacks = -14; $0.temperature = 10; $0.saturation = -8; $0.curve = compactCurve
                $0.hue = [14, 6, -6, -10, 6, -60, -40, 0]; $0.bandSaturation = [10, 12, 6, -14, 6, -16, -20, 0]; $0.bandLuminance = [-4, 0, 0, -10, -8, -14, 0, 0]
                $0.gradeShadow = GradeZone(hue: 175, saturation: 14); $0.gradeMidtone = GradeZone(hue: 75, saturation: 10); $0.gradeHighlight = GradeZone(hue: 46, saturation: 24)
                $0.grain = 30; $0.grainSize = 28; $0.vignette = -30
            },
            make(compact, "compact.85", "Compact 85") {
                $0.contrast = 2; $0.highlights = -18; $0.saturation = -20
                $0.curve = [CurvePoint(0, 14), CurvePoint(60, 56), CurvePoint(128, 122), CurvePoint(200, 188), CurvePoint(255, 232)]
                $0.hue = [6, 4, -4, -30, 0, -24, 0, 0]; $0.bandSaturation = [-4, -4, -6, -14, -6, -6, 0, 0]
                $0.gradeShadow = GradeZone(hue: 40, saturation: 7); $0.gradeMidtone = GradeZone(hue: 90, saturation: 6); $0.gradeHighlight = GradeZone(hue: 215, saturation: 7)
                $0.grain = 22; $0.grainSize = 26; $0.vignette = -18
            },

            make(fair, "fair.canon", tr("Hồng tự nhiên kiểu Canon", "Natural pink, Canon style")) {
                $0.contrast = 8; $0.shadows = 4; $0.highlights = -8; $0.tint = 3; $0.curve = lift(8)
                $0.hue = [0, -15, -8, 0, 0, 0, 0, 0]; $0.bandSaturation = [-8, -18, -20, -4, 0, 0, 0, 0]; $0.bandLuminance = [8, 14, 6, 0, 0, 0, 0, 0]
                $0.texture = -8
            },
            make(fair, "fair.bright", tr("Trắng hồng sáng", "Bright pink")) {
                $0.shadows = 10; $0.highlights = -16; $0.tint = 4; $0.temperature = -5; $0.curve = lift(28)
                $0.hue = [-4, -30, -30, 0, 0, 0, 0, 0]; $0.bandSaturation = [-10, -18, -34, -10, 0, 0, 0, 0]; $0.bandLuminance = [18, 30, 14, 4, 0, 0, 0, 0]
                $0.gradeHighlight = GradeZone(hue: 345, saturation: 8); $0.texture = -16; $0.clarity = -6
            },
            make(fair, "fair.clear", tr("Trong veo", "Crystal clear")) {
                $0.contrast = 12; $0.shadows = 8; $0.highlights = -10; $0.whites = 6; $0.temperature = -11; $0.tint = 3; $0.curve = lift(27)
                $0.hue = [-2, -24, -24, 0, 0, -6, 0, 0]; $0.bandSaturation = [-10, -30, -44, -14, 0, -6, 0, 0]; $0.bandLuminance = [16, 30, 14, 6, 4, 8, 0, 0]
                $0.gradeShadow = GradeZone(hue: 225, saturation: 4); $0.gradeHighlight = GradeZone(hue: 335, saturation: 5); $0.texture = -12
            },
            make(fair, "fair.peach", tr("Hồng đào ấm", "Warm peach")) {
                $0.contrast = 2; $0.shadows = 10; $0.highlights = -14; $0.tint = 4; $0.temperature = 3; $0.curve = lift(20)
                $0.hue = [0, -18, -18, 0, 0, 0, 0, 0]; $0.bandSaturation = [-8, -16, -26, -10, 0, 0, 0, 0]; $0.bandLuminance = [14, 24, 10, 0, 0, 0, 0, 0]
                $0.gradeHighlight = GradeZone(hue: 12, saturation: 8); $0.texture = -14; $0.clarity = -6
            },

            make(fuji, "fuji.chrome", "Classic Chrome") {
                $0.contrast = 10; $0.saturation = -20; $0.shadows = -10; $0.highlights = -8
                $0.hue = [6, 4, -14, 10, -8, -18, 0, 0]
                $0.bandSaturation = [-6, -8, -22, -26, -12, -8, -20, -20]
                $0.bandLuminance = [-8, 0, -6, -12, -10, -18, 0, 0]
                $0.gradeShadow = GradeZone(hue: 200, saturation: 8); $0.gradeHighlight = GradeZone(hue: 45, saturation: 5)
            },
            make(fuji, "fuji.neg", "Classic Neg") {
                $0.contrast = 24; $0.saturation = -8; $0.curve = fade
                $0.hue = [10, 0, -10, 26, 6, -24, 0, 10]
                $0.bandSaturation = [12, 4, -14, -24, -6, -6, -20, -10]
                $0.bandLuminance = [-10, 4, 0, -14, 0, -8, 0, 0]
                $0.gradeShadow = GradeZone(hue: 165, saturation: 16); $0.gradeHighlight = GradeZone(hue: 18, saturation: 10)
                $0.grain = 12
            },
            make(fuji, "fuji.nostalgic", "Nostalgic Neg") {
                $0.contrast = 4; $0.temperature = 8; $0.shadows = 12; $0.saturation = 4; $0.curve = fade
                $0.hue = [6, 6, -18, -8, 0, -10, 0, 0]; $0.bandSaturation = [8, 8, 0, -14, -14, -18, -10, 0]
                $0.gradeHighlight = GradeZone(hue: 40, saturation: 32); $0.gradeShadow = GradeZone(hue: 22, saturation: 14)
                $0.grain = 12
            },
            make(fuji, "fuji.velvia", "Velvia") {
                $0.contrast = 24; $0.vibrance = 22; $0.saturation = 18; $0.curve = slide; $0.clarity = 6
                $0.hue = [-4, 0, -4, 8, 0, 6, 0, 0]; $0.bandSaturation = [10, 2, 6, 14, 10, 14, 10, 10]
                $0.bandLuminance = [-4, 0, 0, -8, -6, -14, 0, 0]; $0.tint = 4
            },
            make(fuji, "fuji.astia", "Astia") {
                $0.contrast = -10; $0.shadows = 14; $0.highlights = -10; $0.vibrance = 12; $0.tint = 4
                $0.bandLuminance = [6, 12, 4, 0, 0, 0, 0, 4]; $0.bandSaturation = [4, -6, 0, 6, 4, 6, 0, 0]
            },
            make(fuji, "fuji.eterna", "Eterna") {
                $0.contrast = -16; $0.saturation = -24; $0.shadows = 10; $0.curve = cinema
                $0.bandSaturation = [-8, -6, -14, -16, 0, -6, -10, -10]
                $0.gradeShadow = GradeZone(hue: 190, saturation: 13); $0.gradeHighlight = GradeZone(hue: 48, saturation: 6)
            },
            make(fuji, "fuji.bleach", "Eterna Bleach Bypass") {
                $0.contrast = 40; $0.saturation = -52; $0.clarity = 14; $0.highlights = -10
                $0.gradeShadow = GradeZone(hue: 205, saturation: 10); $0.grain = 16
            },
            make(fuji, "fuji.reala", "Reala Ace") {
                $0.contrast = 12; $0.vibrance = 8; $0.shadows = -4
                $0.hue = [2, 0, -4, 8, 0, -6, 0, 0]; $0.bandSaturation = [0, -4, -4, -8, 0, 4, 0, 0]
                $0.gradeShadow = GradeZone(hue: 170, saturation: 5)
            },
            make(fuji, "fuji.acros", "Acros") {
                $0.grayscale = true; $0.contrast = 24; $0.shadows = 6; $0.clarity = 10; $0.grain = 16; $0.grainSize = 20
                $0.bandLuminance = [8, 14, 8, -6, -10, -22, 0, 0]
            },

            make(ricoh, "gr.positive", "GR Positive") {
                $0.contrast = 26; $0.saturation = 14; $0.vibrance = 12; $0.shadows = 10; $0.clarity = 10; $0.vignette = -16
                $0.hue = [0, 0, -10, 10, -6, -16, 0, 0]; $0.bandSaturation = [12, 0, 6, -6, 6, 12, 0, 0]
                $0.bandLuminance = [-6, 0, 0, -12, -8, -16, 0, 0]; $0.gradeHighlight = GradeZone(hue: 50, saturation: 7)
            },
            make(ricoh, "gr.negative", "GR Negative") {
                $0.contrast = 2; $0.saturation = -12; $0.curve = fade; $0.vignette = -8
                $0.hue = [18, 4, 6, 34, 6, -10, 0, 0]; $0.bandSaturation = [4, 0, -12, -10, 0, 0, 0, 0]
                $0.gradeShadow = GradeZone(hue: 188, saturation: 12); $0.gradeHighlight = GradeZone(hue: 34, saturation: 11); $0.grain = 12
            },
            make(ricoh, "gr.highland", tr("GR Vùng cao", "GR Highland")) {
                $0.contrast = 14; $0.highlights = -40; $0.shadows = -6; $0.saturation = -6; $0.clarity = 12
                $0.curve = [CurvePoint(0, 15), CurvePoint(38, 33), CurvePoint(94, 82), CurvePoint(153, 138), CurvePoint(205, 196), CurvePoint(255, 238)]
                $0.hue = [6, -20, 44, 64, 10, -62, -30, 0]; $0.bandSaturation = [4, 0, -30, -4, -4, -2, -20, -10]; $0.bandLuminance = [-6, 2, -8, -28, -14, -18, -10, 0]
                $0.gradeShadow = GradeZone(hue: 168, saturation: 12); $0.gradeMidtone = GradeZone(hue: 160, saturation: 7); $0.gradeHighlight = GradeZone(hue: 205, saturation: 6)
                $0.grain = 8; $0.vignette = -18
            },
            make(ricoh, "gr.bleach", "GR Bleach Bypass") {
                $0.contrast = 46; $0.saturation = -62; $0.clarity = 22; $0.blacks = -10; $0.vignette = -18
                $0.gradeGlobal = GradeZone(hue: 80, saturation: 5); $0.grain = 20
            },
            make(ricoh, "gr.retro", "GR Retro") {
                $0.contrast = -6; $0.saturation = -28; $0.curve = strongFade; $0.vignette = -22
                $0.gradeHighlight = GradeZone(hue: 46, saturation: 30); $0.gradeShadow = GradeZone(hue: 215, saturation: 18); $0.grain = 18
            },
            make(ricoh, "gr.cross", "GR Cross Process") {
                $0.contrast = 26; $0.saturation = 10; $0.vignette = -20
                $0.curveRed = [CurvePoint(0, 0), CurvePoint(64, 44), CurvePoint(190, 212), CurvePoint(255, 255)]
                $0.curveGreen = [CurvePoint(0, 0), CurvePoint(64, 60), CurvePoint(190, 208), CurvePoint(255, 252)]
                $0.curveBlue = [CurvePoint(0, 44), CurvePoint(128, 124), CurvePoint(255, 204)]
            },
            make(ricoh, "gr.hicontrast", "GR Hi-Contrast B&W") {
                $0.grayscale = true; $0.contrast = 70; $0.clarity = 34; $0.blacks = -26; $0.whites = 18
                $0.grain = 48; $0.grainSize = 42; $0.vignette = -28
            },

            make(film, "film.portra", "Portra 400") {
                $0.contrast = -12; $0.shadows = 16; $0.highlights = -10; $0.temperature = 7; $0.saturation = -6; $0.curve = fade
                $0.hue = [6, 4, -8, 10, 0, -14, 0, 0]; $0.bandSaturation = [-4, 2, -12, -24, -8, -16, 0, 0]
                $0.bandLuminance = [4, 12, 6, 4, 0, 4, 0, 0]
                $0.gradeHighlight = GradeZone(hue: 36, saturation: 13); $0.gradeShadow = GradeZone(hue: 185, saturation: 6); $0.grain = 15
            },
            make(film, "film.gold", "Gold 200") {
                $0.temperature = 16; $0.contrast = 8; $0.vibrance = 10; $0.curve = fade
                $0.hue = [6, 8, -16, -10, 0, -8, 0, 0]; $0.bandSaturation = [8, 10, 14, -8, -10, -14, 0, 0]
                $0.gradeHighlight = GradeZone(hue: 46, saturation: 22); $0.gradeShadow = GradeZone(hue: 26, saturation: 10); $0.grain = 20
            },
            make(film, "film.ektar", "Ektar 100") {
                $0.contrast = 22; $0.vibrance = 20; $0.saturation = 10; $0.temperature = 3; $0.curve = slide
                $0.hue = [-6, -4, 0, 10, -6, -8, 0, 0]; $0.bandSaturation = [18, 6, 4, 4, 12, 18, 0, 0]; $0.bandLuminance = [-8, 0, 0, -6, -8, -12, 0, 0]
                $0.grain = 6
            },
            make(film, "film.superia", "Superia 400") {
                $0.contrast = 12; $0.temperature = -4; $0.tint = -7; $0.vibrance = 6; $0.curve = fade
                $0.hue = [-4, 0, 4, 16, 0, -6, 0, 0]; $0.bandSaturation = [10, 0, -6, 8, 6, 0, 0, 6]
                $0.gradeShadow = GradeZone(hue: 150, saturation: 14); $0.gradeHighlight = GradeZone(hue: 350, saturation: 6); $0.grain = 20
            },
            make(film, "film.cine", "CineStill 800T") {
                $0.temperature = -52; $0.tint = 8; $0.contrast = 12; $0.saturation = -6; $0.shadows = 10; $0.curve = fade
                $0.bandSaturation = [14, 10, 0, -16, 10, 0, 0, 0]
                $0.gradeShadow = GradeZone(hue: 195, saturation: 34); $0.gradeHighlight = GradeZone(hue: 10, saturation: 16); $0.grain = 28
            },
            make(film, "film.kodachrome", "Kodachrome 64") {
                $0.contrast = 28; $0.temperature = 6; $0.saturation = 2; $0.blacks = -10; $0.curve = slide
                $0.hue = [-6, -2, -8, 10, 6, -12, 0, 0]; $0.bandSaturation = [22, 8, 6, -18, -4, 4, 0, 0]; $0.bandLuminance = [-14, 0, 2, -16, -10, -18, 0, 0]
                $0.gradeHighlight = GradeZone(hue: 42, saturation: 9); $0.grain = 8
            },
            make(film, "film.trix", "Tri-X 400") {
                $0.grayscale = true; $0.contrast = 40; $0.clarity = 16; $0.blacks = -8; $0.grain = 36; $0.grainSize = 34
            },
            make(film, "film.hp5", "HP5 Plus") {
                $0.grayscale = true; $0.contrast = 10; $0.shadows = 14; $0.clarity = 8; $0.curve = fade; $0.grain = 30; $0.grainSize = 32
            },

            make(vintage, "vintage.70s", tr("Thập niên 70", "Faded 70s")) {
                $0.temperature = 18; $0.saturation = -22; $0.curve = strongFade; $0.contrast = -4; $0.vignette = -14
                $0.gradeHighlight = GradeZone(hue: 44, saturation: 34); $0.gradeShadow = GradeZone(hue: 12, saturation: 22); $0.grain = 24
            },
            make(vintage, "vintage.instant", tr("Ảnh lấy liền", "Instant film")) {
                $0.contrast = -10; $0.saturation = -18; $0.exposure = 0.1; $0.curve = strongFade; $0.texture = -14; $0.vignette = -16
                $0.gradeShadow = GradeZone(hue: 200, saturation: 26); $0.gradeHighlight = GradeZone(hue: 52, saturation: 22); $0.grain = 10
            },
            make(vintage, "vintage.disposable", tr("Máy dùng một lần 90s", "Disposable 90s")) {
                $0.contrast = 30; $0.vibrance = 14; $0.temperature = 5; $0.tint = -5; $0.whites = 14; $0.curve = fade; $0.vignette = -30
                $0.gradeShadow = GradeZone(hue: 160, saturation: 20); $0.gradeHighlight = GradeZone(hue: 48, saturation: 12); $0.grain = 38; $0.grainSize = 38
            },
            make(vintage, "vintage.lomo", "Lomo") {
                $0.contrast = 42; $0.saturation = 22; $0.vignette = -55; $0.clarity = 10; $0.temperature = 6
                $0.curveBlue = [CurvePoint(0, 24), CurvePoint(128, 118), CurvePoint(255, 226)]; $0.grain = 20
            },
            make(vintage, "vintage.expired", tr("Phim hết hạn", "Expired film")) {
                $0.contrast = -16; $0.saturation = -26; $0.tint = 12; $0.curve = strongFade
                $0.gradeShadow = GradeZone(hue: 300, saturation: 26); $0.gradeHighlight = GradeZone(hue: 62, saturation: 26); $0.grain = 46; $0.grainSize = 44
            },
            make(vintage, "vintage.sepia", tr("Nâu cổ điển", "Sepia")) {
                $0.grayscale = true; $0.contrast = 4; $0.curve = strongFade; $0.vignette = -26
                $0.gradeGlobal = GradeZone(hue: 36, saturation: 42); $0.grain = 24
            },

            make(basic, "clear", tr("Trong trẻo", "Clean")) { $0.contrast = -8; $0.shadows = 22; $0.whites = 12; $0.vibrance = 18; $0.temperature = -4; $0.clarity = 6 },
            make(basic, "warmfilm", tr("Phim ấm", "Warm film")) {
                $0.temperature = 12; $0.contrast = -10; $0.blacks = 28; $0.vibrance = 8; $0.grain = 22
                $0.gradeShadow = GradeZone(hue: 210, saturation: 14)
                $0.gradeHighlight = GradeZone(hue: 42, saturation: 20)
            },
            make(basic, "cool", tr("Xanh lạnh", "Cool blue")) {
                $0.temperature = -14; $0.contrast = 12; $0.saturation = -12
                $0.gradeShadow = GradeZone(hue: 215, saturation: 22)
            },
            make(basic, "punch", tr("Đậm nét", "Punchy")) { $0.contrast = 28; $0.clarity = 18; $0.vibrance = 22; $0.blacks = -14 },
            make(basic, "skin", tr("Da mịn sáng", "Soft bright skin")) {
                $0.exposure = 0.15; $0.texture = -18; $0.clarity = -10; $0.shadows = 14
                $0.bandLuminance[1] = 18; $0.bandSaturation[1] = -8
            },
            make(basic, "mono", tr("Đen trắng", "Black & white")) { $0.grayscale = true; $0.contrast = 22; $0.clarity = 12; $0.grain = 14 }
        ]
    }
}
