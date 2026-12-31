import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AlbaCore

final class FakeSony: PTPTransport {
    var log: [UInt16] = []
    var controls: [(UInt32, UInt16)] = []
    var queue: [(String, Data)] = []
    var phase = 0
    var truncate = false
    var illegalReads = 0

    static func bytes<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func string(_ s: String) -> Data {
        var d = Data([UInt8(s.utf16.count + 1)])
        s.utf16.forEach { d += bytes($0) }
        return d + bytes(UInt16(0))
    }
    static func prop<T: FixedWidthInteger>(_ code: UInt16, _ type: UInt16, _ v: T, list: [T] = [], second: Bool = false) -> Data {
        var d = bytes(code) + bytes(type) + Data([0, 1]) + bytes(v) + bytes(v)
        if list.isEmpty { return d + Data([0]) }
        d += Data([2])
        for _ in 0..<(second ? 2 : 1) {
            d += bytes(UInt16(list.count))
            list.forEach { d += bytes($0) }
        }
        return d
    }

    func properties() -> Data {
        var d = Data(count: 8)
        d += Self.prop(0x5007, 4, UInt16(280), list: [180, 280, 400])
        d += Self.prop(0xD20D, 6, UInt32(1 << 16 | 250), list: [1 << 16 | 250], second: true)
        d += Self.bytes(UInt16(0xD2F0)) + Self.bytes(UInt16(0xFFFF)) + Data([0, 1]) + Self.string("a") + Self.string("b") + Data([0])
        d += Self.prop(0xD21E, 6, UInt32(0xFFFFFF))
        d += Self.prop(0xD218, 1, Int8(76))
        d += Self.prop(0xD249, 6, UInt32(812))
        d += Self.prop(0xD213, 2, UInt8(2))
        d += Self.prop(0xD215, 4, queue.isEmpty ? UInt16(0) : UInt16(0x8000 + queue.count))
        return d
    }

    func transact(_ op: UInt16, _ p: [UInt32], out: Data?) async throws -> PTPResponse {
        log.append(op)
        switch op {
        case 0x9201: phase = Int(p[0]); return PTPResponse(code: 0x2001, data: Data(count: 8))
        case 0x9202: return PTPResponse(code: 0x2001, data: Data([0x2C, 1, 0, 0, 0, 0]))
        case 0x9209: return PTPResponse(code: 0x2001, data: properties())
        case 0x9207:
            let v = UInt16(out![0]) | UInt16(out![1]) << 8
            controls.append((p[0], v))
            if p[0] == 0xD2C2 && v == 2 { queue.append(("DSC00009.ARW", Data(repeating: 7, count: 500))) }
            return PTPResponse(code: 0x2001, data: Data())
        case 0x1008, 0x1009:
            guard p[0] == 0xFFFFC001, let f = queue.first else { illegalReads += 1; return PTPResponse(code: 0x2009, data: Data()) }
            if op == 0x1009 {
                queue.removeFirst()
                return PTPResponse(code: 0x2001, data: truncate ? f.1.dropLast(3) : f.1)
            }
            var d = Self.bytes(UInt32(0)) + Self.bytes(UInt16(0xB101)) + Self.bytes(UInt16(0)) + Self.bytes(UInt32(f.1.count))
            d += Data(count: 52 - d.count) + Self.string(f.0)
            return PTPResponse(code: 0x2001, data: d)
        default: return PTPResponse(code: 0x2005, data: Data())
        }
    }
}

final class CoreTests: XCTestCase {
    static let renderer = Renderer()
    var renderer: Renderer { Self.renderer }
    var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    func info() -> PTPDeviceInfo {
        var d = FakeSony.bytes(UInt16(100)) + FakeSony.bytes(UInt32(0x11)) + FakeSony.bytes(UInt16(100)) + FakeSony.string("Sony PTP") + FakeSony.bytes(UInt16(0))
        d += FakeSony.bytes(UInt32(2)) + FakeSony.bytes(UInt16(0x1001)) + FakeSony.bytes(UInt16(0x9201))
        for _ in 0..<4 { d += FakeSony.bytes(UInt32(0)) }
        for s in ["Sony Corporation", "ZV-E10", "2.02", "123"] { d += FakeSony.string(s) }
        return PTPDeviceInfo(d)!
    }

    func scene(tilt: Double, size: CGSize = CGSize(width: 1500, height: 1000), dim: CGFloat = 1) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.rotate(by: tilt * .pi / 180)
        ctx.setFillColor(red: 0.6 * dim, green: 0.78 * dim, blue: 0.95 * dim, alpha: 1)
        ctx.fill(CGRect(x: -2000, y: 0, width: 4000, height: 2000))
        ctx.setFillColor(red: 0.1 * dim, green: 0.25 * dim, blue: 0.35 * dim, alpha: 1)
        ctx.fill(CGRect(x: -2000, y: -2000, width: 4000, height: 2000))
        return ctx.makeImage()!
    }

    func write(_ image: CGImage, _ name: String, type: UTType = .jpeg) -> URL {
        let url = temp.appendingPathComponent(name)
        let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifISOSpeedRatings: [400]]] as CFDictionary)
        CGImageDestinationFinalize(d)
        return url
    }

    func testSonyFlow() async throws {
        let cam = FakeSony()
        let i = info()
        XCTAssertEqual(i.model, "ZV-E10")
        XCTAssertTrue(i.operations.contains(SonyRemote.connectOperation))
        let remote = SonyRemote(transport: cam, info: i, warmup: 0)
        try await remote.connect()
        XCTAssertEqual(cam.log, [0x9201, 0x9201, 0x9202, 0x9201])
        let none = try await remote.poll()
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(cam.illegalReads, 0)
        cam.queue = [("DSC00001.ARW", Data(repeating: 1, count: 900)), ("DSC00001.JPG", Data(repeating: 2, count: 90))]
        let two = try await remote.poll()
        XCTAssertEqual(two.map(\.name), ["DSC00001.ARW", "DSC00001.JPG"])
        XCTAssertEqual(two[0].data.count, 900)
        try await remote.shoot()
        XCTAssertEqual(cam.controls.map(\.0), [0xD2C1, 0xD2C2, 0xD2C2, 0xD2C1])
        XCTAssertEqual(cam.controls.map(\.1), [2, 2, 1, 1])
        let shot = try await remote.poll()
        XCTAssertEqual(shot.first?.name, "DSC00009.ARW")
        let s = await remote.status
        XCTAssertEqual(s.battery, 76)
        XCTAssertEqual(s.remainingShots, 812)
        XCTAssertEqual(s.iso, "Tự động")
        XCTAssertEqual(s.shutter, "1/250")
        XCTAssertEqual(s.aperture, "f/2.8")
        cam.queue = [("X.ARW", Data(count: 50))]
        cam.truncate = true
        do { _ = try await remote.poll(); XCTFail("truncated file accepted") } catch {}
    }

    func testWire() {
        let c = PTPWire.command(0x9201, 5, [1, 0, 0])
        XCTAssertEqual([UInt8](c.prefix(12)), [24, 0, 0, 0, 1, 0, 1, 0x92, 5, 0, 0, 0])
        let ok = Data([12, 0, 0, 0, 3, 0, 1, 0x20, 5, 0, 0, 0])
        XCTAssertEqual(PTPWire.decode(Data([9, 9]), ok, operation: 1)?.data, Data([9, 9]))
        XCTAssertEqual(PTPWire.decode(ok, Data([9]), operation: 1)?.code, 0x2001)
        XCTAssertNil(PTPWire.decode(Data(), Data(), operation: 1))
        for n in 0..<60 { _ = SonyProperties.parse(FakeSony().properties().prefix(n)); _ = PTPDeviceInfo(Data(repeating: 0xFF, count: n)) }
    }

    func testPresetSpellings() throws {
        let head = "<?xpacket begin='' id='x'?><x:xmpmeta xmlns:x='adobe:ns:meta/'><rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>"
        let name = "<crs:Name><rdf:Alt><rdf:li xml:lang='x-default'>Tr\u{1EDD}i &amp; m\u{01B0}a</rdf:li></rdf:Alt></crs:Name>"
        let curve = "<crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>126, 122</rdf:li><rdf:li>255, 240</rdf:li></rdf:Seq></crs:ToneCurvePV2012>"
        let tail = "</rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end='w'?>"
        let crs = "xmlns:crs='http://ns.adobe.com/camera-raw-settings/1.0/'"
        // Camera Raw writes the settings as attributes, some other programs as elements.
        for body in ["<rdf:Description \(crs) crs:Exposure2012='+0.10' crs:Contrast2012='-37'>\(name)\(curve)",
                     "<rdf:Description \(crs)><crs:Exposure2012>+0.10</crs:Exposure2012><crs:Contrast2012>-37</crs:Contrast2012>\(name)\(curve)"] {
            let p = try XMPPreset.parse(Data((head + body + tail).utf8), fallbackName: "x")
            XCTAssertEqual(p.name, "Tr\u{1EDD}i & m\u{01B0}a")
            XCTAssertEqual(p.adjustments.exposure, 0.10)
            XCTAssertEqual(p.adjustments.contrast, -37)
            XCTAssertEqual(p.adjustments.curve, [CurvePoint(0, 0), CurvePoint(126, 122), CurvePoint(255, 240)])
        }
        XCTAssertThrowsError(try XMPPreset.parse(Data("<a><b></a>".utf8), fallbackName: "x"))
    }

    func testRealPreset() throws {
        guard let path = ProcessInfo.processInfo.environment["ALBA_PRESET"] else { throw XCTSkip("no preset") }
        for ext in ["CleanBlueFujifilm.xmp", "Clean Blue Fujifilm.dng"] {
            let p = try XMPPreset.parse(Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent(ext)), fallbackName: "Clean Blue Fujifilm")
            XCTAssertEqual(p.name, "Clean Blue Fujifilm")
            XCTAssertEqual(p.adjustments.exposure, 0.10)
            XCTAssertEqual(p.adjustments.contrast, -37)
            XCTAssertEqual(p.adjustments.hue[3], 58)
            XCTAssertEqual(p.adjustments.bandSaturation[2], -100)
            XCTAssertEqual(p.adjustments.curve, [CurvePoint(0, 0), CurvePoint(126, 122), CurvePoint(246, 232)])
            XCTAssertEqual(p.adjustments.gradeHighlight.saturation, 18)
            XCTAssertEqual(p.ignored, ["Làm nét", "Khử nhiễu"])
        }
        let dng = URL(fileURLWithPath: path).appendingPathComponent("Clean Blue Fujifilm.dng")
        let image = try ImageLoader.load(dng, maxPixel: 600)
        XCTAssertEqual(max(image.extent.width, image.extent.height), 600, accuracy: 2)
    }

    func testStacking() {
        var auto = Adjustments(), preset = Adjustments(), manual = Adjustments()
        auto.exposure = 1; auto.shadows = 20
        preset.exposure = 0.1; preset.contrast = -37
        manual.exposure = 0.2
        let stacked = Adjustments.resolve(auto: auto, preset: preset, presetReplacesAuto: false, manual: manual)
        XCTAssertEqual(stacked.exposure, 1.3, accuracy: 1e-9)
        let replaced = Adjustments.resolve(auto: auto, preset: preset, presetReplacesAuto: true, manual: manual)
        XCTAssertEqual(replaced.exposure, 0.3, accuracy: 1e-9)
        XCTAssertEqual(replaced.shadows, 20)
    }

    func testNeutralColorIsIdentity() {
        for v in stride(from: Float(0), through: 1, by: 0.05) {
            let c = SIMD3(ColorBaker.toLinear(v), ColorBaker.toLinear(v * 0.5), ColorBaker.toLinear(v * 0.2))
            let r = ColorBaker.apply(c, Adjustments())
            XCTAssertEqual(r.x, v, accuracy: 0.002)
            XCTAssertEqual(r.y, v * 0.5, accuracy: 0.002)
        }
    }

    func testSlidersAreMonotonic() {
        for key in [\Adjustments.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.dehaze] {
            for amount in [-100.0, 100] {
                var a = Adjustments()
                a[keyPath: key] = amount
                var last: Float = -1
                for i in 0...200 {
                    let v = ColorBaker.apply(SIMD3(repeating: ColorBaker.toLinear(Float(i) / 200)), a).y
                    XCTAssertGreaterThanOrEqual(v, last - 0.0005, "\(key) \(amount) \(i)")
                    last = v
                }
            }
        }
    }

    func testRenderedIdentity() throws {
        let base = CIImage(cgImage: scene(tilt: 0, size: CGSize(width: 300, height: 200)))
        var s = EditSettings()
        s.autoEnabled = false
        s.levelMode = .off
        let out = renderer.cgImage(renderer.render(base, RenderRequest(settings: s, analysis: PhotoAnalysis())))!
        XCTAssertEqual(out.width, 300)
        let p = Analyzer.pixels(CIImage(cgImage: out), longEdge: 300, context: renderer.context)
        XCTAssertEqual(ColorBaker.toGamma(p[150 * 300 + 150].x), 0.1, accuracy: 0.03)
        XCTAssertEqual(ColorBaker.toGamma(p[20 * 300 + 150].z), 0.95, accuracy: 0.03)
    }

    func testShotCaption() throws {
        func info(_ make: String?, _ model: String?) -> PhotoInfo { var i = PhotoInfo(); i.make = make; i.camera = model; return i }
        let names: [(String?, String, String, String)] = [
            ("SONY", "ILCE-1", "α1", "SONY"), ("SONY", "ILCE-7M4", "α7 IV", "SONY"), ("SONY", "ILCE-7RM5", "α7R V", "SONY"), (nil, "ZV-E10", "ZV-E10", "SONY"),
            ("SONY", "ZV-E10M2", "ZV-E10 II", "SONY"), ("SONY", "ILCE-6400", "α6400", "SONY"), ("SONY", "ILME-FX3", "FX3", "SONY"),
            ("FUJIFILM", "X-T30 II", "X-T30 II", "FUJIFILM"), ("NIKON CORPORATION", "NIKON Z 6_2", "Z6 II", "NIKON"), ("NIKON CORPORATION", "NIKON D850", "D850", "NIKON"),
            ("Canon", "Canon EOS 6D Mark II", "EOS 6D Mark II", "Canon"), ("RICOH IMAGING COMPANY, LTD.", "RICOH GR III", "GR III", "RICOH")
        ]
        for (make, model, name, brand) in names {
            XCTAssertEqual(ShotCaption.cameraName(info(make, model)), name)
            XCTAssertEqual(ShotCaption.brandName(info(make, model)), brand)
        }
        var i = info("FUJIFILM", "X-T30 II")
        i.focalLength = 56; i.aperture = 3.6; i.shutter = 1.0 / 800; i.iso = 160
        var s = EditSettings()
        s.autoEnabled = false; s.frame.kind = .shot; s.frame.width = ShotCaption.defaultWidth
        XCTAssertEqual(ShotCaption(s.frame, i).details, "56mm  f/3.6  1/800s  ISO160")
        XCTAssertTrue(ShotCaption(s.frame, PhotoInfo()).isEmpty)
        for size in [CGSize(width: 1900, height: 1268), CGSize(width: 800, height: 1200), CGSize(width: 240, height: 160)] {
            let base = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.3)).cropped(to: CGRect(origin: .zero, size: size))
            for hex in ["FFFFFF", "101010"] {
                s.frame.colorHex = hex
                let r = RenderRequest(settings: s, analysis: PhotoAnalysis(), info: i), place = renderer.placement(size, r)
                let out = renderer.cgImage(renderer.render(base, r))!
                XCTAssertEqual(CGSize(width: out.width, height: out.height), place.canvas)
                let band = CGRect(x: 0, y: CGFloat(out.height) - place.origin.y + 1, width: CGFloat(out.width), height: place.origin.y - 1)
                let light = Analyzer.pixels(CIImage(cgImage: out.cropping(to: band)!), longEdge: 600, context: renderer.context).map(\.y)
                XCTAssertGreaterThan(light.max()! - light.min()!, 0.2, "\(size) \(hex)")
            }
        }
        let old = try JSONDecoder().decode(FrameSettings.self, from: Data("{\"kind\":\"border\"}".utf8))
        XCTAssertEqual(old.captionLead, "Shot on")
        XCTAssertTrue(old.captionDetails)
    }

    func testWhiteBalancePicksNeutral() throws {
        for c in [SIMD3<Float>(0.5, 0.38, 0.25), SIMD3(0.3, 0.36, 0.45), SIMD3(0.4, 0.34, 0.41), SIMD3(0.7, 0.4, 0.2), SIMD3(0.32, 0.4, 0.33)] {
            let w = try WhiteBalance.neutral(c).get()
            var a = Adjustments()
            a.temperature = w.temperature
            a.tint = w.tint
            let out = ColorBaker.apply(c, a)
            XCTAssertFalse(w.limited)
            XCTAssertLessThan(out.max() - out.min(), 0.006, "\(c) \(w) \(out)")
        }
        XCTAssertEqual(try WhiteBalance.neutral(SIMD3(0.2, 0.2, 0.2)).get(), try WhiteBalance.neutral(SIMD3(0.4, 0.4, 0.4)).get())
        XCTAssertEqual(WhiteBalance.neutral(SIMD3(1, 1, 0.9)), .failure(.tooBright))
        XCTAssertEqual(WhiteBalance.neutral(SIMD3(0.001, 0.001, 0.001)), .failure(.tooDark))
        XCTAssertTrue(try WhiteBalance.neutral(SIMD3(0.9, 0.3, 0.02)).get().limited)
    }

    func testAutomaticWhiteBalance() throws {
        var scene: [SIMD3<Float>] = []
        for i in 0..<3000 { scene.append(SIMD3(repeating: 0.05 + Float(i % 60) / 100)) }
        for i in 0..<1500 { scene.append(SIMD3(0.45, 0.25, 0.17) * (0.6 + Float(i % 40) / 60)) }
        for i in 0..<1500 { scene.append(SIMD3(0.06, 0.16, 0.05) * (0.6 + Float(i % 40) / 60)) }
        let clean = try WhiteBalance.automatic(scene).get()
        XCTAssertLessThan(abs(clean.temperature), 8)
        XCTAssertLessThan(abs(clean.tint), 12)
        for cast in [SIMD3<Float>(1.2, 1, 0.75), SIMD3(0.85, 1, 1.2), SIMD3(0.95, 1.08, 0.95)] {
            let w = try WhiteBalance.automatic(scene.map { $0 * cast }).get()
            var a = Adjustments()
            a.temperature = w.temperature
            a.tint = w.tint
            let out = ColorBaker.apply(cast * 0.3, a)
            XCTAssertLessThan(out.max() - out.min(), 0.05, "\(cast) \(w) \(out)")
        }
        XCTAssertEqual(WhiteBalance.automatic([SIMD3<Float>](repeating: SIMD3(0.5, 0.03, 0.02), count: 4000)), .failure(.unsure))
    }

    func testColorBandsStack() {
        var preset = Adjustments(), own = Adjustments()
        preset.bandSaturation[1] = 40
        own.bandSaturation[1] = -20
        own.bandLuminance[5] = 80
        let r = Adjustments.resolve(auto: nil, preset: preset, presetReplacesAuto: false, manual: own)
        XCTAssertEqual(r.bandSaturation[1], 20)
        XCTAssertEqual(r.bandLuminance[5], 80)
        XCTAssertEqual(Adjustments.resolve(auto: nil, preset: preset, presetReplacesAuto: false, manual: Adjustments()).bandSaturation[1], 40)
        var mute = Adjustments()
        mute.bandSaturation[1] = -100
        let skin = SIMD3<Float>(0.5, 0.25, 0.1), sky = SIMD3<Float>(0.1, 0.2, 0.5)
        let a = ColorBaker.apply(skin, mute), b = ColorBaker.apply(skin, Adjustments())
        XCTAssertLessThan(a.max() - a.min(), (b.max() - b.min()) * 0.5)
        let d = ColorBaker.apply(sky, mute) - ColorBaker.apply(sky, Adjustments())
        XCTAssertLessThan(max(d.max(), -d.min()), 0.0001)
    }

    func testPickPointFollowsCropAndFrame() throws {
        let renderer = Renderer(), base = CGSize(width: 1200, height: 800)
        var s = EditSettings()
        s.crop = CropSettings(ratioWidth: 1, ratioHeight: 1)
        s.levelMode = .manual
        s.manualAngle = 4
        s.frame.kind = .polaroid
        let r = RenderRequest(settings: s, analysis: PhotoAnalysis())
        let mark = CGPoint(x: 660, y: 470)
        let dot = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: mark.x - 6, y: mark.y - 6, width: 12, height: 12))
        let source = dot.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: base)))
        let g = r.geometry(for: base)
        let size = CGSize(width: g.size.width.rounded(.down), height: g.size.height.rounded(.down)), place = renderer.placement(size, r)
        let shown = mark.applying(g.transform)
        let f = CGPoint(x: (shown.x + place.origin.x) / place.canvas.width, y: (shown.y + place.origin.y) / place.canvas.height)
        let p = try XCTUnwrap(r.sourcePoint(f, base: base, renderer: renderer))
        XCTAssertEqual(p.x, mark.x, accuracy: 0.01)
        XCTAssertEqual(p.y, mark.y, accuracy: 0.01)
        XCTAssertNil(r.sourcePoint(CGPoint(x: 0.5, y: 0.01), base: base, renderer: renderer))
        let hit = try XCTUnwrap(WhiteBalance.sample(source, at: p, radius: 3, context: renderer.context))
        XCTAssertGreaterThan(hit.min(), 0.99)
        XCTAssertLessThan(try XCTUnwrap(WhiteBalance.sample(source, at: CGPoint(x: 200, y: 200), radius: 3, context: renderer.context)).max(), 0.01)
    }

    func testLUT() throws {
        var text = "TITLE \"t\"\nLUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { text += "\(b) \(g) \(r)\n" } } }
        let lut = try CubeLUT(text: text)
        let c = lut.sample(SIMD3(0.2, 0.5, 0.9))
        XCTAssertEqual(c.x, 0.9, accuracy: 1e-5)
        XCTAssertEqual(c.z, 0.2, accuracy: 1e-5)
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 2\n0 0 0"))
    }

    func testAutoBrightensAndDarkens() {
        let dark = Analyzer.autoTone(CIImage(cgImage: scene(tilt: 0, dim: 0.25)), context: renderer.context)
        XCTAssertGreaterThan(dark.exposure, 0.8)
        let bright = Analyzer.autoTone(pixels: (0..<1000).map { SIMD3(repeating: 0.6 + Float($0) / 1000) })
        XCTAssertLessThan(bright.exposure, -0.5)
    }

    func testHorizonIsCorrected() throws {
        for tilt in [-5.0, 3.0] {
            let base = CIImage(cgImage: scene(tilt: tilt))
            let h = Analyzer.horizon(base, context: renderer.context)
            XCTAssertEqual(abs(h.angle ?? 0), abs(tilt), accuracy: 0.5)
            XCTAssertTrue(h.confident)
            var s = EditSettings()
            s.autoEnabled = false
            s.levelMode = .auto
            var a = PhotoAnalysis()
            a.detectedAngle = h.angle
            a.levelConfident = true
            let fixed = Analyzer.horizon(renderer.develop(base, RenderRequest(settings: s, analysis: a)), context: renderer.context)
            XCTAssertEqual(fixed.angle ?? 0, 0, accuracy: 0.5, "tilt \(tilt), detected \(String(describing: h.angle))")
        }
        XCTAssertFalse(Analyzer.horizon(CIImage(cgImage: scene(tilt: 25)), context: renderer.context).confident)
    }

    func testCropStaysInsideImage() {
        let size = CGSize(width: 6000, height: 4000)
        for angle in [-8.0, 0, 5] {
            for r in [(1.0, 1.0), (4, 5), (16, 9), (0, 0)] {
                for o in [-1.0, 0, 1] {
                    var c = CropSettings(ratioWidth: r.0, ratioHeight: r.1)
                    c.offsetX = o; c.offsetY = -o; c.zoom = 1.3
                    let g = CropGeometry.solve(image: size, angleDegrees: angle, crop: c)
                    XCTAssertEqual(g.size.width / g.size.height, r.0 == 0 ? 1.5 : r.0 / r.1, accuracy: 0.001)
                    for p in g.corners { XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(p), "\(p)") }
                }
            }
        }
    }

    func framePNG() -> URL {
        let ctx = CGContext(data: nil, width: 1000, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 1200))
        ctx.clear(CGRect(x: 100, y: 300, width: 800, height: 800))
        return write(ctx.makeImage()!, "khung.png", type: .png)
    }

    func testAutoProtectsFaces() {
        let dark = [SIMD3<Float>](repeating: SIMD3(repeating: 0.02), count: 400), light = [SIMD3<Float>](repeating: SIMD3(repeating: 0.8), count: 400)
        let lit = Analyzer.FaceTone(middle: 0.25, bright: 0.4)
        XCTAssertGreaterThan(Analyzer.autoTone(pixels: dark).exposure, 0.8)
        XCTAssertLessThan(Analyzer.autoTone(pixels: dark, face: lit).exposure, 0.5)
        XCTAssertLessThan(Analyzer.autoTone(pixels: light).exposure, -0.5)
        XCTAssertEqual(Analyzer.autoTone(pixels: light, face: lit).exposure, 0)
        XCTAssertEqual(Analyzer.autoTone(pixels: dark, face: Analyzer.FaceTone(middle: 0.02, bright: 0.03)), Analyzer.autoTone(pixels: dark))
        XCTAssertNil(Analyzer.face(CIImage(cgImage: scene(tilt: 0)), context: renderer.context))
    }

    func testAutoKeepsBrightScenesAndUsesTheFullRange() {
        func ramp(_ low: Float, _ high: Float) -> [SIMD3<Float>] { (0..<1000).map { SIMD3(repeating: ColorBaker.toLinear(low + (high - low) * Float($0) / 999)) } }
        func tones(_ pixels: [SIMD3<Float>], _ a: Adjustments) -> (low: Float, high: Float) {
            let v = pixels.map { ColorBaker.apply($0, a).y }.sorted()
            return (v[v.count / 100], v[v.count * 99 / 100])
        }
        let hazy = ramp(0.35, 0.85), a = Analyzer.autoTone(pixels: hazy)
        XCTAssertEqual(a.exposure, 0)
        XCTAssertGreaterThan(tones(hazy, a).high, tones(hazy, Adjustments()).high)
        XCTAssertLessThan(tones(hazy, a).low, tones(hazy, Adjustments()).low)
        let sunny = ramp(0.02, 1.3), b = Analyzer.autoTone(pixels: sunny)
        XCTAssertLessThan(b.highlights, -30)
        XCTAssertLessThan(tones(sunny, b).high, 0.99)
        let middle = { (p: [SIMD3<Float>]) in ColorBaker.apply(p[500], Analyzer.autoTone(pixels: p)).y }
        XCTAssertEqual(middle(hazy.map { $0 / 2 }), middle(hazy), accuracy: 0.08)
        XCTAssertGreaterThan(Analyzer.autoTone(pixels: hazy.map { $0 / 2 }).exposure, 0.5)
        let shaded = Analyzer.FaceTone(middle: 0.08, bright: 0.16)
        XCTAssertGreaterThan(Analyzer.autoTone(pixels: sunny, face: shaded).exposure, 0.3)
    }

    func testSubjectAndBackgroundChangeSeparately() throws {
        let gray = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400))
        let c = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
        var analysis = PhotoAnalysis()
        analysis.subject = try Data(contentsOf: write(c.makeImage()!, "mask.png", type: .png))
        var s = EditSettings()
        s.autoEnabled = false
        func sides(_ s: EditSettings, _ a: PhotoAnalysis) -> (left: Float, right: Float) {
            let p = Analyzer.pixels(renderer.develop(gray, RenderRequest(settings: s, analysis: a)), longEdge: 60, context: renderer.context)
            return (p[20 * 60 + 8].x, p[20 * 60 + 52].x)
        }
        XCTAssertTrue(SubjectLight.ready)
        let plain = sides(s, analysis)
        s.subjectLight = 1
        XCTAssertEqual(sides(s, analysis).left, 0.4, accuracy: 0.02)
        XCTAssertEqual(sides(s, analysis).right, plain.right, accuracy: 0.005)
        s.subjectLight = 0; s.backgroundLight = -1
        XCTAssertEqual(sides(s, analysis).left, plain.left, accuracy: 0.005)
        XCTAssertEqual(sides(s, analysis).right, 0.1, accuracy: 0.01)
        analysis.subject = Data()
        XCTAssertEqual(sides(s, analysis).right, plain.right, accuracy: 0.001)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(EditSettings()), as: UTF8.self).contains("subjectAmount"))
    }

    /// Two shapes that touch: a person on the left, an animal on the right, and a separate thing far right.
    func testSubjectsAreToldApart() throws {
        let w = 120, h = 80
        var mask = [UInt8](repeating: 0, count: w * h), things = mask, people = mask, body = mask
        for y in 20..<70 { for x in 0..<w {
            let i = y * w + x
            if (10..<70).contains(x) { mask[i] = 255; things[i] = 1 }
            if (90..<110).contains(x) { mask[i] = 255; things[i] = 2 }
            if (10..<40).contains(x) { body[i] = 230 }
        } }
        let plain = Analyzer.split(mask, things: things, people: people, body: nil, width: w, height: h)
        XCTAssertEqual(plain.count, 2)
        let parts = Analyzer.split(mask, things: things, people: people, body: body, width: w, height: h)
        XCTAssertEqual(parts.count, 3)
        let kept = try XCTUnwrap(SubjectParts(GrayPNG.write(parts.labels, w, h)))
        XCTAssertEqual(kept.labels, parts.labels)
        let person = kept.part(at: CGPoint(x: 0.2, y: 0.4)), animal = kept.part(at: CGPoint(x: 0.5, y: 0.4)), thing = kept.part(at: CGPoint(x: 0.83, y: 0.4))
        XCTAssertEqual(Set([person, animal, thing]).count, 3)
        XCTAssertFalse([person, animal, thing].contains(nil))
        XCTAssertNil(kept.part(at: CGPoint(x: 0.5, y: 0.95)))
        // Two people in one shape, with a few pixels nobody claimed.
        for y in 20..<70 { for x in 10..<70 where x != 40 { people[y * w + x] = x < 40 ? 1 : 2 } }
        let pair = Analyzer.split(mask, things: things, people: people, body: nil, width: w, height: h)
        XCTAssertEqual(pair.count, 3)
        XCTAssertFalse(zip(pair.labels, mask).contains { $0 == 0 && $1 > 0 })
    }

    func testSkippedSubjectIsLitLikeTheBackground() throws {
        let w = 160, h = 100, renderer = Renderer()
        var mask = [UInt8](repeating: 0, count: w * h), labels = mask
        for y in 0..<h { for x in 0..<w where (20..<60).contains(x) || (100..<140).contains(x) { mask[y * w + x] = 252; labels[y * w + x] = x < 80 ? 1 : 2 } }
        var analysis = PhotoAnalysis()
        analysis.subject = GrayPNG.write(mask, w, h)
        analysis.parts = GrayPNG.write(labels, w, h)
        let base = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: w * 4, height: h * 4))
        func light(_ s: EditSettings, _ x: Int) -> Float {
            let image = renderer.develop(base, RenderRequest(settings: s, analysis: analysis))
            return Analyzer.pixels(image.cropped(to: CGRect(x: x * 4 - 8, y: 180, width: 16, height: 16)), longEdge: 16, context: renderer.context)[100].x
        }
        var s = EditSettings()
        s.autoEnabled = false
        s.subjectLight = 1
        XCTAssertEqual(light(s, 40), light(s, 120), accuracy: 0.01)
        s.skipped = [2]
        XCTAssertGreaterThan(light(s, 40), light(s, 120) * 1.4)
        XCTAssertEqual(light(s, 120), light(s, 80), accuracy: 0.01)
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s)).skipped, [2])
        XCTAssertEqual(LookMatcher.look(of: s, on: EditSettings()).skipped, [])
    }

    func testBrushStrokesKeepTheirPlaceAndOldSessionsOpen() throws {
        var s = BrushStroke(radius: 0.05)
        let points = [CGPoint(x: 0, y: 1), CGPoint(x: 0.25, y: 0.7), CGPoint(x: -0.2, y: 1.3)]
        points.forEach { s.append($0) }
        XCTAssertEqual(s.count, 3)
        for (i, p) in points.enumerated() { XCTAssertEqual(s[i].x, p.x, accuracy: 0.0001); XCTAssertEqual(s[i].y, p.y, accuracy: 0.0001) }
        var area = BrushArea(), e = EditSettings()
        area.strokes = [s]
        area.exposure = 1
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(e), as: UTF8.self).contains("brushed"))
        e.areas = [area]
        let back = try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(back.areas, [area])
        XCTAssertEqual(back.areas[0].strokes[0][1].x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(LookMatcher.look(of: e, on: EditSettings()).areas, [])
        XCTAssertEqual(LookMatcher.look(of: EditSettings(), on: e).areas, [area])
    }

    /// Reads a mask back. The first row is the top of the photo.
    private func gray(_ i: CIImage) -> [UInt8] {
        let w = Int(i.extent.width), h = Int(i.extent.height)
        var out = [UInt8](repeating: 0, count: w * h)
        renderer.context.render(i, toBitmap: &out, rowBytes: w, bounds: i.extent, format: .R8, colorSpace: nil)
        return out
    }

    func testDrawingOnGivesTheSameMaskAsDrawingAtOnce() throws {
        let size = CGSize(width: 3000, height: 2000), slow = BrushPainter(), fast = BrushPainter()
        var area = BrushArea()
        for (n, erase) in [false, true, false].enumerated() {
            area.strokes.append(BrushStroke(erase: erase, radius: 0.03 + Double(n) * 0.01, softness: Double(n) * 0.4))
            for i in 0..<14 {
                area.strokes[n].append(CGPoint(x: 0.2 + Double(i) * 0.04, y: 0.5 + sin(Double(i + n * 3)) * 0.1))
                XCTAssertNotNil(slow.mask(area, guide: nil, size: size))
            }
        }
        let a = gray(try XCTUnwrap(slow.mask(area, guide: nil, size: size))), b = gray(try XCTUnwrap(fast.mask(area, guide: nil, size: size)))
        XCTAssertEqual(a, b)
        XCTAssertTrue(a.contains(255) && a.contains(0))
        // Undo and then drawing something else must not leave anything behind.
        var less = area
        less.strokes.removeLast()
        XCTAssertEqual(gray(try XCTUnwrap(slow.mask(less, guide: nil, size: size))), gray(try XCTUnwrap(BrushPainter().mask(less, guide: nil, size: size))))
        // Only erasing, or no strokes at all, is no mask.
        less.strokes.removeAll { !$0.erase }
        XCTAssertNil(slow.mask(less, guide: nil, size: size))
    }

    func testBrushChangesOnlyThePaintedPart() throws {
        XCTAssertTrue(BrushLight.ready)
        let base = CIImage(color: CIColor(red: 0.2, green: 0.12, blue: 0.1, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400))
        var s = EditSettings(), area = BrushArea()
        s.autoEnabled = false
        area.strokes = [BrushStroke(radius: 0.08, softness: 0.2)]
        area.strokes[0].append(CGPoint(x: 0.25, y: 0.75))
        func at(_ x: Double, _ y: Double, _ s: EditSettings, zoom: CGFloat = 1) -> SIMD4<Float> {
            let image = renderer.develop(base, RenderRequest(settings: s, analysis: PhotoAnalysis()))
            return Analyzer.pixels(image.cropped(to: CGRect(x: x * 600 - 4, y: y * 400 - 4, width: 8, height: 8)), longEdge: 8, context: renderer.context)[27]
        }
        s.areas = [area]
        let plain = at(0.25, 0.75, s)
        func inside(_ change: (inout BrushArea) -> Void) -> SIMD4<Float> {
            var a = area, t = s
            change(&a)
            t.areas = [a]
            XCTAssertEqual(at(0.75, 0.25, t).x, plain.x, accuracy: 0.001)
            XCTAssertEqual(at(0.25, 0.25, t).x, plain.x, accuracy: 0.001)
            return at(0.25, 0.75, t)
        }
        XCTAssertEqual(inside { $0.exposure = 1 }.x, plain.x * 2, accuracy: 0.02)
        let warm = inside { $0.temperature = 60 }
        XCTAssertGreaterThan(warm.x / warm.z, plain.x / plain.z * 1.2)
        let gray = inside { $0.saturation = -100 }
        XCTAssertEqual(gray.x, gray.z, accuracy: 0.004)
        XCTAssertLessThan(inside { $0.contrast = 60 }.y, plain.y)
        // The same colors as the matching sliders for the whole photo.
        var whole = s
        whole.areas = []
        whole.manual.temperature = 60
        XCTAssertEqual(warm.x, at(0.25, 0.75, whole).x, accuracy: 0.01)
        XCTAssertEqual(warm.z, at(0.25, 0.75, whole).z, accuracy: 0.01)
    }

    func testBrushFollowsTheColorUnderIt() throws {
        // Red on the left, gray on the right, painted down the red side with a brush that reaches over.
        let red = CIImage(color: CIColor(red: 0.3, green: 0.05, blue: 0.05, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800))
        let base = red.composited(over: CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 800)))
        let guide = try XCTUnwrap(Analyzer.brushGuide(base, Adjustments(), context: renderer.context))
        XCTAssertLessThan(guide.count, 400_000)
        var area = BrushArea(), free = BrushArea()
        area.strokes = [BrushStroke(radius: 0.2, softness: 0, snap: true)]
        free.strokes = [BrushStroke(radius: 0.2, softness: 0)]
        for y in [0.2, 0.8] { area.strokes[0].append(CGPoint(x: 0.4, y: y)); free.strokes[0].append(CGPoint(x: 0.4, y: y)) }
        let painter = BrushPainter(), size = base.extent.size
        func value(_ a: BrushArea, _ x: Double) throws -> UInt8 {
            let m = try XCTUnwrap(painter.mask(a, guide: guide, size: size)), w = Int(m.extent.width)
            return gray(m)[Int(m.extent.height) / 2 * w + Int(x * Double(w))]
        }
        XCTAssertGreaterThan(try value(area, 0.45), 240)
        XCTAssertLessThan(try value(area, 0.55), 10)
        XCTAssertEqual(try value(free, 0.55), 255)
        // Without the small picture it still paints, just without matching.
        XCTAssertNotNil(BrushPainter().mask(area, guide: nil, size: size))
        XCTAssertNotNil(BrushPainter().mask(area, guide: Data([1, 2, 3]), size: size))
    }

    func testWarmUpFindsRecentCameras() throws {
        XCTAssertTrue(WarmUp.raw(WarmUp.Camera(make: "Alba", model: "Test")))
        let library = temp.appendingPathComponent("library")
        for (n, model) in ["ILCE-7M4", "ZV-E10"].enumerated() {
            var s = Session(name: "s\(n)", folder: library.appendingPathComponent("s\(n)"))
            for ext in ["arw", "jpg"] {
                var p = Photo(url: URL(fileURLWithPath: "/a.\(ext)"), originalName: "a", source: .folder, settings: EditSettings())
                p.info.make = "SONY"
                p.info.camera = ext == "jpg" ? "Phone" : model
                s.photos.append(p)
            }
            try s.save()
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(n) * 60 - 600)], ofItemAtPath: s.file.path)
        }
        XCTAssertEqual(WarmUp.cameras(in: library).map(\.model), ["ZV-E10", "ILCE-7M4"])
        XCTAssertEqual(WarmUp.cameras(in: library).first?.fullName, "Sony ZV-E10")
        XCTAssertEqual(WarmUp.cameras(in: temp.appendingPathComponent("nowhere")), [])
    }

    func testEmbeddedPreviewSurvivesBrokenFiles() throws {
        let renderer = Renderer()
        let picture = renderer.cgImage(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400)))!
        let jpeg = try Data(contentsOf: write(picture, "inside.jpg", type: .jpeg))
        func little(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 255) } }
        var tiff: [UInt8] = [0x49, 0x49] + little(42, 2) + little(8, 4) + little(3, 2)
        for (tag, type, value) in [(274, 3, 6), (513, 4, 50), (514, 4, jpeg.count)] { tiff += little(tag, 2) + little(type, 2) + little(1, 4) + little(value, 4) }
        tiff += little(0, 4)
        let file = Data(tiff) + jpeg, url = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString).arw")
        defer { try? FileManager.default.removeItem(at: url) }
        try file.write(to: url)
        let found = try XCTUnwrap(EmbeddedPreview.image(url))
        XCTAssertEqual([found.width, found.height], [240, 360])
        for cut in [0, 5, 20, 49, 60, 400] {
            try file.prefix(cut).write(to: url)
            XCTAssertNil(EmbeddedPreview.image(url))
        }
        // A directory that points at itself must not loop forever.
        var loop = Data(tiff)
        loop.replaceSubrange(46..<50, with: little(8, 4))
        try loop.write(to: url)
        XCTAssertNil(EmbeddedPreview.image(url))
    }

    func testNoiseReductionKeepsEdges() {
        XCTAssertTrue(NoiseReducer.ready)
        let box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0.04), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0.04), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0.04),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0.18, y: 0.18, z: 0.18, w: 1)]).cropped(to: box)
        let white = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 200, y: 0, width: 100, height: 200))
        let image = white.composited(over: noise)
        func spread(_ i: CIImage) -> Float {
            let p = Analyzer.pixels(i.cropped(to: CGRect(x: 40, y: 40, width: 100, height: 100)), longEdge: 100, context: renderer.context).map(\.x)
            let m = p.reduce(0, +) / Float(p.count)
            return (p.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(p.count)).squareRoot()
        }
        let clean = NoiseReducer.apply(image, amount: 0.7, long: 6000)
        XCTAssertLessThan(spread(clean), spread(image) * 0.4)
        let row = Analyzer.pixels(clean.cropped(to: CGRect(x: 150, y: 100, width: 100, height: 1)), longEdge: 100, context: renderer.context).map(\.x)
        XCTAssertGreaterThan(row[53] - row[46], 0.5)
    }

    func testLookIsLearnedFromSamples() throws {
        func scene(_ shift: Int) -> [SIMD3<Float>] {
            (0..<3000).map { i in
                // Brightness and colors spread like in an ordinary photo.
                let at = Double((i * 37 + shift) % 1000) / 1000, k = min(max(LookStats.marks.lastIndex { $0 <= at } ?? 0, 0), 5)
                let part = min(max((at - LookStats.marks[k]) / (LookStats.marks[k + 1] - LookStats.marks[k]), 0), 1)
                let l = Float(SampleLook.tones[k] + (SampleLook.tones[k + 1] - SampleLook.tones[k]) * part), band = (i / 3 + shift) % 8
                let hue = ColorBaker.hueColor(Float(SampleLook.bandHue[band])), tint = hue - ColorBaker.luma(hue)
                let c = (i % 3 == 0 ? tint * Float(SampleLook.bandChroma[band]) + l : SIMD3<Float>(SampleLook.warmth) + l).clamped(lowerBound: .zero, upperBound: .one)
                return SIMD3(ColorBaker.toLinear(c.x), ColorBaker.toLinear(c.y), ColorBaker.toLinear(c.z))
            }
        }
        func distance(_ a: Adjustments, _ b: Adjustments) -> Float {
            scene(311).reduce(0) { sum, p in let d = ColorBaker.apply(p, a) - ColorBaker.apply(p, b); return sum + (d * d).sum().squareRoot() } / 3000
        }
        for id in ["builtin.concept.rain", "builtin.vintage.instant", "builtin.film.kodachrome"] {
            let look = try XCTUnwrap(Preset.builtIns.first { $0.id == id }).adjustments
            let learned = try XCTUnwrap(SampleLook.adjustments(from: [scene(0).map { ColorBaker.apply($0, look) }]))
            XCTAssertLessThan(distance(learned, look), distance(Adjustments(), look) * 0.85, id)
        }
        let gray = scene(0).map { p in SIMD3<Float>(repeating: ColorBaker.luma(ColorBaker.apply(p, Adjustments()))) }
        XCTAssertTrue(try XCTUnwrap(SampleLook.adjustments(from: [gray])).grayscale)
        XCTAssertNil(SampleLook.adjustments(from: []))
    }

    func testMatchingEvensOutSkin() throws {
        func photo(_ skin: SIMD3<Float>) -> PhotoAnalysis {
            var a = PhotoAnalysis()
            a.faces = [FaceMark(outline: [], holes: [], height: 0.2, skin: [Double(skin.x), Double(skin.y), Double(skin.z)], parts: nil)]
            return a
        }
        let good = photo(SIMD3(0.42, 0.28, 0.20)), dark = photo(SIMD3(0.20, 0.13, 0.12))
        var s = EditSettings()
        s.presetID = "builtin.concept.heritage"; s.manual.contrast = 10; s.crop = CropSettings(ratioWidth: 1, ratioHeight: 1)
        var other = EditSettings()
        other.skin = 30; other.crop = CropSettings(ratioWidth: 4, ratioHeight: 5)
        let preset = Preset.builtIns.first { $0.id == s.presetID }
        let copied = LookMatcher.look(of: s, on: other)
        XCTAssertEqual(copied.presetID, s.presetID)
        XCTAssertEqual(copied.crop, other.crop)
        XCTAssertEqual(copied.skin, 30)
        let goal = RenderRequest(settings: s, analysis: good, preset: preset), from = try XCTUnwrap(LookMatcher.skin(dark, copied)), to = try XCTUnwrap(LookMatcher.skin(good, s))
        let done = LookMatcher.match(RenderRequest(settings: copied, analysis: dark, preset: preset), from, to: goal, to)
        let a = LookMatcher.shown(from, RenderRequest(settings: done, analysis: dark, preset: preset).adjustments, nil, 1), b = LookMatcher.shown(to, goal.adjustments, nil, 1)
        XCTAssertGreaterThan(done.manual.exposure, 0.5)
        for i in 0..<3 { XCTAssertEqual(a[i], b[i], accuracy: 0.03) }
        let same = LookMatcher.match(goal, to, to: goal, to)
        XCTAssertEqual(same.manual.exposure, s.manual.exposure, accuracy: 0.05)
        XCTAssertEqual(same.manual.temperature, s.manual.temperature, accuracy: 3)
    }

    func testFavoritesAreKept() throws {
        let folder = temp.appendingPathComponent("favorites"), store = PresetStore(folder: folder), mine = Preset(name: "Mine")
        try store.save(mine)
        try store.setFavorite(mine.id, true)
        try store.setFavorite("builtin.concept.rain", true)
        XCTAssertEqual(PresetStore(folder: folder).favorites, [mine.id, "builtin.concept.rain"])
        try store.delete(mine.id)
        XCTAssertEqual(PresetStore(folder: folder).favorites, ["builtin.concept.rain"])
    }

    func testScaleKeepsCroppedContent() {
        let dark = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 250, y: 200, width: 50, height: 100))
        let small = ImageLoader.scale(white.composited(over: dark).cropped(to: CGRect(x: 200, y: 200, width: 100, height: 100)), 0.4)
        let values = Analyzer.pixels(small, longEdge: 40, context: renderer.context).map(\.x).sorted()
        XCTAssertEqual(small.extent, CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertLessThan(values[200], 0.05)
        XCTAssertGreaterThan(values[1400], 0.95)
    }

    func testPNGFrameAutoCrops() throws {
        let store = FrameStore(folder: temp.appendingPathComponent("frames"))
        let t = try store.importPNG(framePNG())
        XCTAssertEqual(t.slotRatio!, 1, accuracy: 0.02)
        XCTAssertEqual(t.slots[0].minY, 100.0 / 1200, accuracy: 0.01)
        var s = EditSettings()
        s.autoEnabled = false; s.levelMode = .off; s.frame.kind = .png; s.frame.templateID = t.id
        let r = RenderRequest(settings: s, analysis: PhotoAnalysis(), template: t, frameImage: CIImage(contentsOf: store.url(t)))
        let out = renderer.render(CIImage(cgImage: scene(tilt: 0)), r)
        XCTAssertEqual(out.extent.width / out.extent.height, 1000.0 / 1200, accuracy: 0.01)
        let small = Analyzer.pixels(out, longEdge: 120, context: renderer.context)
        let mid = small[60 * 100 + 50], bottom = small[112 * 100 + 50]
        XCTAssertLessThan(mid.x, 0.9)
        XCTAssertGreaterThan(bottom.x, 0.9)
        XCTAssertLessThan(bottom.y, 0.05)
        XCTAssertThrowsError(try store.importPNG(write(scene(tilt: 0), "duc.png", type: .png)))
    }

    func testFilmFrames() throws {
        let base = CIImage(cgImage: scene(tilt: 0))
        for style in FilmStyle.allCases {
            var s = EditSettings()
            s.autoEnabled = false; s.levelMode = .off; s.frame.kind = .film; s.frame.film = style
            func bytes(_ s: EditSettings, fast: Bool = false) -> Data {
                let r = RenderRequest(settings: s, analysis: PhotoAnalysis())
                return renderer.cgImage(renderer.framed(renderer.develop(base, r), r, fast: fast))!.dataProvider!.data! as Data
            }
            let r = RenderRequest(settings: s, analysis: PhotoAnalysis())
            let out = renderer.render(base, r)
            XCTAssertEqual(out.extent.size, renderer.placement(base.extent.size, r).canvas)
            XCTAssertGreaterThan(out.extent.width, base.extent.width)
            let a = bytes(s)
            XCTAssertEqual(a, bytes(s))
            for change in [{ $0.seed = 2 }, { $0.wear = 90 }, { $0.stain = 90 }] as [(inout FrameSettings) -> Void] {
                var t = s
                change(&t.frame)
                XCTAssertNotEqual(a, bytes(t), "\(style)")
            }
            s.frame.wear = 0; s.frame.stain = 0
            let q = RenderRequest(settings: s, analysis: PhotoAnalysis())
            let photo = renderer.develop(base, q), origin = renderer.placement(photo.extent.size, q).origin
            let area = photo.extent.insetBy(dx: photo.extent.width * 0.1, dy: photo.extent.height * 0.1).integral
            let inside = renderer.framed(photo, q).cropped(to: area.offsetBy(dx: origin.x, dy: origin.y))
            XCTAssertEqual(renderer.cgImage(inside)!.dataProvider!.data! as Data, renderer.cgImage(photo.cropped(to: area))!.dataProvider!.data! as Data, "\(style)")
        }
    }

    func testOldSessionStillOpens() throws {
        var session = Session(name: "old", folder: temp)
        var s = EditSettings()
        s.frame.kind = .polaroid; s.frame.width = 7
        session.photos = [Photo(url: temp.appendingPathComponent("a.jpg"), originalName: "a.jpg", source: .folder, settings: s)]
        var text = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
        for part in ["film", "wear", "stain", "seed"] {
            text = text.replacingOccurrences(of: "\"\(part)\":(\"scan\"|[0-9.]+),?", with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: ",}", with: "}")
        XCTAssertFalse(text.contains("\"wear\""))
        try text.write(to: temp.appendingPathComponent("session.json"), atomically: true, encoding: .utf8)
        let back = try Session.load(temp)
        XCTAssertEqual(back.photos[0].settings.frame.width, 7)
        XCTAssertEqual(back.photos[0].settings.frame.kind, .polaroid)
        XCTAssertEqual(back.photos[0].settings.frame.wear, 35)
    }

    func testPresetsAndLanguage() {
        defer { Lang.english = false }
        XCTAssertEqual(Set(Preset.builtIns.map(\.id)).count, Preset.builtIns.count)
        for p in Preset.builtIns {
            for v in [Float(0), 0.02, 0.18, 0.5, 1, 3] {
                let c = ColorBaker.apply(SIMD3(v, v * 0.8, v * 0.6), p.adjustments)
                XCTAssertTrue(c.x.isFinite && c.min() >= 0 && c.max() <= 1, p.name)
            }
        }
        let ids = Preset.builtIns.map(\.id)
        Lang.english = true
        XCTAssertEqual(ids, Preset.builtIns.map(\.id))
        let text = Preset.builtIns.map { $0.name + $0.group }.joined() + Lang.term("Đã nhập")
        XCTAssertTrue(text.allSatisfy(\.isASCII))
        XCTAssertEqual(FileNaming.localized("{phien}_{so}"), "{session}_{number}")
        XCTAssertEqual(FileNaming.expand("{session}_{number}", session: "A", original: "x.jpg", date: Date(), number: 3), "A_0003")
        Lang.english = false
        XCTAssertEqual(FileNaming.localized("{session}_{so}"), "{phien}_{so}")
    }

    func testExportAndSidecar() throws {
        let src = write(scene(tilt: 0), "a.jpg")
        var s = EditSettings()
        s.crop = CropSettings(ratioWidth: 1, ratioHeight: 1)
        s.levelMode = .off
        s.manual.grain = 40; s.blur = 10; s.manual.vignette = -40; s.manual.clarity = 20
        s.frame.kind = .border
        let r = RenderRequest(settings: s, analysis: PhotoAnalysis(), preset: Preset.builtIns.first { $0.id == "builtin.warmfilm" })
        for format in ExportFormat.allCases {
            var o = ExportOptions()
            o.format = format; o.longEdge = 500
            let out = temp.appendingPathComponent("o." + format.ext)
            try Exporter.export(src, request: r, options: o, to: out, renderer: renderer)
            let i = ImageLoader.info(out)
            XCTAssertEqual(i.width, 500)
            XCTAssertEqual(i.height, 500)
            XCTAssertEqual(i.iso, 400)
        }
        let raw = temp.appendingPathComponent("b.arw")
        try FileManager.default.copyItem(at: src, to: raw)
        XCTAssertTrue(try Sidecar.write(for: raw, request: r, replace: false))
        XCTAssertFalse(try Sidecar.write(for: raw, request: r, replace: false))
        let back = try XMPPreset.parse(Data(contentsOf: Sidecar.url(for: raw)), fallbackName: "b")
        XCTAssertEqual(back.adjustments.contrast, r.adjustments.contrast.rounded())
        XCTAssertEqual(back.adjustments.gradeShadow.hue, 210)
        XCTAssertTrue(try String(contentsOf: Sidecar.url(for: raw), encoding: .utf8).contains("CropLeft=\"0.166667\""))
    }

    func testNamesBackupWatcherSession() throws {
        XCTAssertEqual(FileNaming.expand("{phien}_{so}_{goc}", session: "Lan/Huy", original: "DSC1.ARW", date: Date(), number: 7), "Lan-Huy_0007_DSC1")
        let f = write(scene(tilt: 0, size: CGSize(width: 60, height: 40)), "a.jpg")
        XCTAssertEqual(FileNaming.unique(temp, "a", "jpg").lastPathComponent, "a-2.jpg")
        let disk = temp.appendingPathComponent("disk")
        XCTAssertThrowsError(try Backup.copy(f, to: disk, session: "s"))
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        try Backup.copy(f, to: disk, session: "s")
        try Backup.copy(f, to: disk, session: "s")
        try Data([1]).write(to: disk.appendingPathComponent("s/a.jpg"))
        XCTAssertThrowsError(try Backup.copy(f, to: disk, session: "s"))

        let w = FolderWatcher(folder: temp)
        XCTAssertTrue(w.scan().isEmpty)
        let n = temp.appendingPathComponent("moi.jpg")
        try Data(count: 10).write(to: n)
        XCTAssertTrue(w.scan().isEmpty)
        try Data(count: 20).write(to: n)
        XCTAssertTrue(w.scan().isEmpty)
        XCTAssertEqual(w.scan().map(\.lastPathComponent), ["moi.jpg"])
        XCTAssertTrue(w.scan().isEmpty)

        let folder = temp.appendingPathComponent("ss")
        var s = Session(name: "ss", folder: folder)
        s.photos = [Photo(url: s.originals.appendingPathComponent("x.arw"), originalName: "x.arw", source: .camera, settings: EditSettings())]
        try s.save()
        let moved = temp.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        XCTAssertEqual(try Session.load(moved).photos[0].path, moved.path + "/Originals/x.arw")
    }

    func testBakeSpeed() {
        var a = Adjustments()
        a.contrast = 20; a.hue[3] = 20; a.vibrance = 10; a.shadows = 20
        measure { _ = ColorBaker.bake(a) }
    }

    func testSkinSettingStaysReadable() throws {
        var s = EditSettings()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("skin"))
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s)).skin, 0)
        s.skin = 60
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s)).skin, 60)
    }

    func testEyesAndTeethChangeAlone() throws {
        var s = EditSettings()
        s.autoEnabled = false
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("teeth"))
        s.eyes = 90
        s.teeth = 60
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s)), s)
        let n = 800
        func oval(_ x: Double, _ y: Double, _ a: Double, _ b: Double) -> [CGPoint] {
            (0..<24).map { i in CGPoint(x: (x + a * cos(Double(i) / 12 * .pi)) / Double(n), y: (y + b * sin(Double(i) / 12 * .pi)) / Double(n)) }
        }
        func scene(open: Bool) -> CIImage {
            var px = [Float](repeating: 1, count: n * n * 4)
            for j in 0..<n { for i in 0..<n {
                let x = Double(i), y = Double(n - 1 - j)
                var c: (Float, Float, Float) = (0.45, 0.3, 0.22)
                for ex in [300.0, 500.0] {
                    if hypot((x - ex) / 50, (y - 500) / 22) < 1 { c = (0.3, 0.29, 0.28) }
                    if hypot(x - ex, y - 500) < 20 { c = (0.05, 0.035, 0.02) }
                }
                if hypot((x - 400) / 80, (y - 280) / 36) < 1 { c = (0.4, 0.12, 0.12) }
                if open && hypot((x - 400) / 55, (y - 280) / 14) < 1 { c = (0.32, 0.29, 0.2) }
                let k = (j * n + i) * 4
                px[k] = c.0; px[k + 1] = c.1; px[k + 2] = c.2
            } }
            return CIImage(bitmapData: px.withUnsafeBytes { Data($0) }, bytesPerRow: n * 16, size: CGSize(width: n, height: n), format: .RGBAf, colorSpace: ImageLoader.linearSpace)
        }
        var mark = FaceMark(outline: oval(400, 400, 220, 280), holes: [], height: 0.6, skin: [0.45, 0.3, 0.22])
        mark.parts = FaceParts(eyes: [oval(300, 500, 50, 22), oval(500, 500, 50, 22)], pupils: [CGPoint(x: 0.375, y: 0.625), CGPoint(x: 0.625, y: 0.625)],
                               lips: oval(400, 280, 80, 36), mouth: oval(400, 280, 55, 14))
        let r = Renderer()
        func find(_ image: CIImage) -> TeethMark {
            Analyzer.teeth(mark.parts!.lips.map { CGPoint(x: $0.x * Double(n), y: $0.y * Double(n)) }, mark.parts!.mouth.map { CGPoint(x: $0.x * Double(n), y: $0.y * Double(n)) }, image, [0.45, 0.3, 0.22], r.context)
        }
        XCTAssertEqual(find(scene(open: false)), .none)
        let teeth = find(scene(open: true))
        mark.parts?.teeth = teeth
        XCTAssertGreaterThan(mark.parts?.teeth?.width ?? 0, 0)
        var analysis = PhotoAnalysis()
        analysis.faces = [mark]
        func color(_ image: CIImage, _ eyes: Double, _ teeth: Double, _ x: Int, _ y: Int) throws -> [Int] {
            s.eyes = eyes
            s.teeth = teeth
            let cg = try XCTUnwrap(r.cgImage(r.render(image, RenderRequest(settings: s, analysis: analysis)))), d = try XCTUnwrap(cg.dataProvider?.data as Data?)
            return (0..<3).map { Int(d[(n - 1 - y) * cg.bytesPerRow + x * 4 + $0]) }
        }
        let open = scene(open: true), shut = scene(open: false)
        let tooth = try color(open, 0, 0, 400, 280), white = try color(open, 0, 90, 400, 280)
        XCTAssertGreaterThan(white[2], tooth[2] + 10)
        XCTAssertLessThan(white[0] - white[2], tooth[0] - tooth[2])
        XCTAssertGreaterThan(try color(open, 90, 0, 338, 500)[1], try color(open, 0, 0, 338, 500)[1] + 5)
        XCTAssertGreaterThan(try color(open, 90, 0, 300, 490)[0], try color(open, 0, 0, 300, 490)[0])
        for (x, y) in [(400, 250), (300, 540), (400, 400), (20, 20)] { XCTAssertEqual(try color(open, 90, 90, x, y), try color(open, 0, 0, x, y)) }
        XCTAssertEqual(try color(shut, 0, 90, 400, 280), try color(shut, 0, 0, 400, 280))
        let both = try color(open, 90, 90, 400, 280)
        for (i, v) in white.enumerated() { XCTAssertEqual(both[i], v, accuracy: 1) }
        func shrunk(_ p: [CGPoint], _ x: Double, _ y: Double) -> [CGPoint] { p.map { CGPoint(x: $0.x * 0.25 + x, y: $0.y * 0.25 + y) } }
        var crowd = CIImage(color: CIColor(red: 0.45, green: 0.3, blue: 0.22, colorSpace: ImageLoader.linearSpace)!).cropped(to: CGRect(x: 0, y: 0, width: n, height: n))
        analysis.faces = []
        for i in 0..<8 {
            let x = Double(i % 4) * 0.25, y = Double(i / 4) * 0.25, at = CGAffineTransform(scaleX: 0.25, y: 0.25).concatenating(CGAffineTransform(translationX: x * Double(n), y: y * Double(n)))
            crowd = open.transformed(by: at).composited(over: crowd)
            var f = FaceMark(outline: shrunk(mark.outline, x, y), holes: [], height: 0.15, skin: mark.skin)
            f.parts = FaceParts(eyes: mark.parts!.eyes.map { shrunk($0, x, y) }, pupils: shrunk(mark.parts!.pupils, x, y), lips: shrunk(mark.parts!.lips, x, y), mouth: shrunk(mark.parts!.mouth, x, y))
            f.parts?.teeth = mark.parts?.teeth.map { t in
                var t = t
                t.box = CGRect(x: t.box.minX * 0.25 + x, y: t.box.minY * 0.25 + y, width: t.box.width * 0.25, height: t.box.height * 0.25)
                return t
            }
            analysis.faces?.append(f)
        }
        crowd = r.materialize(crowd.cropped(to: CGRect(x: 0, y: 0, width: n, height: n)))
        for skin in [0.0, 90] {
            s.skin = skin
            for i in 0..<8 { XCTAssertGreaterThan(try color(crowd, 0, 0, (i % 4) * 200 + 100, (i / 4) * 200 + 100)[0], 100, "smoothing \(skin) face \(i)") }
            for i in 0..<8 {
                let x = (i % 4) * 200, y = (i / 4) * 200
                XCTAssertGreaterThan(try color(crowd, 90, 90, x + 100, y + 70)[2], try color(crowd, 0, 0, x + 100, y + 70)[2] + 5)
                XCTAssertGreaterThan(try color(crowd, 90, 90, x + 100, y + 150)[0], 100)
            }
        }
    }

    func testWhiteningStaysOffTheLips() throws {
        let w = 600, h = 400, r = Renderer()
        func oval(_ a: Double, _ b: Double) -> [CGPoint] { (0..<24).map { i in CGPoint(x: 300 + a * cos(Double(i) / 12 * .pi), y: 200 + b * sin(Double(i) / 12 * .pi)) } }
        let kinds: [(String, (Float, Float, Float), (Float, Float, Float))] = [
            ("red", (0.4, 0.1, 0.1), (0.42, 0.38, 0.26)), ("natural", (0.36, 0.18, 0.15), (0.42, 0.38, 0.26)), ("pale", (0.42, 0.26, 0.21), (0.45, 0.42, 0.31)), ("shade", (0.09, 0.035, 0.03), (0.1, 0.09, 0.065))
        ]
        for (name, lip, tooth) in kinds {
            var px = [Float](repeating: 1, count: w * h * 4), lips: [Int] = [], teeth: [Int] = []
            for j in 0..<h { for i in 0..<w {
                let x = Double(i) - 300, y = Double(h - 1 - j) - 200, k = j * w + i
                var c: (Float, Float, Float) = (0.45, 0.3, 0.22)
                if hypot(x / 180, y / 80) < 1 { c = lip; if hypot(x / 172, y / 74) < 1 && hypot(x / 146, y / 52) > 1 { lips.append(k) } }
                if hypot(x / 140, y / 46) < 1 { c = (0.02, 0.006, 0.005) }
                if hypot(x / 125, y / 34) < 1 { c = abs(i % 40) < 2 ? (0.12, 0.08, 0.06) : tooth; if hypot(x / 115, y / 28) < 1 && (6...34).contains(i % 40) { teeth.append(k) } }
                if hypot((x - 40) / 22, (y + 63) / 5) < 1 || hypot((x + 50) / 16, (y - 62) / 4) < 1 { c = (lip.0 + 0.3, lip.1 + 0.32, lip.2 + 0.32) }
                px[k * 4] = c.0; px[k * 4 + 1] = c.1; px[k * 4 + 2] = c.2
            } }
            let image = CIImage(bitmapData: px.withUnsafeBytes { Data($0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: ImageLoader.linearSpace)
            // Vision's inner outline stops well before the corners, which is the last case.
            for (shift, reach) in [(0.0, 1.0), (6, 1), (0, 0.4)] {
                let outer = oval(180, 80), inner = oval(140, 46).map { CGPoint(x: 300 + ($0.x - 300) * reach + shift, y: $0.y + shift) }
                func unit(_ p: [CGPoint]) -> [CGPoint] { p.map { CGPoint(x: $0.x / Double(w), y: $0.y / Double(h)) } }
                var f = FaceMark(outline: unit(oval(280, 190)), holes: [], height: 0.6, skin: [0.45, 0.3, 0.22])
                f.parts = FaceParts(lips: unit(outer), mouth: unit(inner))
                f.parts?.teeth = Analyzer.teeth(outer, inner, image, [0.45, 0.3, 0.22], r.context)
                var a = PhotoAnalysis()
                a.faces = [f]
                func data(_ v: Double) throws -> (Data, Int) {
                    var s = EditSettings()
                    s.autoEnabled = false
                    s.teeth = v
                    let cg = try XCTUnwrap(r.cgImage(r.render(image, RenderRequest(settings: s, analysis: a))))
                    return (try XCTUnwrap(cg.dataProvider?.data as Data?), cg.bytesPerRow)
                }
                let (before, row) = try data(0), after = try data(90).0
                func moved(_ k: Int) -> Int { (0..<3).map { abs(Int(after[k / w * row + k % w * 4 + $0]) - Int(before[k / w * row + k % w * 4 + $0])) }.max()! }
                XCTAssertEqual(lips.filter { moved($0) > 2 }.count, 0, "\(name) lips, shift \(shift), reach \(reach)")
                XCTAssertGreaterThan(Double(teeth.filter { moved($0) > 3 }.count) / Double(teeth.count), 0.9, "\(name) teeth, shift \(shift), reach \(reach)")
            }
        }
    }

    func testOlderTeethMarksAreFoundAgain() throws {
        let old = #"{"box":[[0,0],[0,0]],"width":0,"height":0,"cells":"","lip":0,"tooth":0}"#
        XCTAssertTrue(try JSONDecoder().decode(TeethMark.self, from: Data(old.utf8)).outdated)
        XCTAssertFalse(try JSONDecoder().decode(TeethMark.self, from: JSONEncoder().encode(TeethMark.none)).outdated)
    }

    func testSkinSmoothingOnlyChangesTheFace() throws {
        let n = 600
        var px = [Float](repeating: 1, count: n * n * 4)
        for i in 0..<(n * n) {
            let v: Float = ((i % n) / 4 + (i / n) / 4) % 2 == 0 ? 0.92 : 1.08
            px[i * 4] = 0.45 * v; px[i * 4 + 1] = 0.3 * v; px[i * 4 + 2] = 0.22 * v
        }
        let base = CIImage(bitmapData: px.withUnsafeBytes { Data($0) }, bytesPerRow: n * 16, size: CGSize(width: n, height: n), format: .RGBAf, colorSpace: ImageLoader.linearSpace)
        let outline = (0..<24).map { i in CGPoint(x: 0.5 + 0.2 * cos(Double(i) / 12 * .pi), y: 0.5 + 0.2 * sin(Double(i) / 12 * .pi)) }
        var analysis = PhotoAnalysis()
        analysis.faces = [FaceMark(outline: outline, holes: [], height: 0.4, skin: [0.45, 0.3, 0.22])]
        let r = Renderer()
        func spread(_ skin: Double, _ x: Int, _ y: Int) throws -> Int {
            var s = EditSettings()
            s.autoEnabled = false
            s.skin = skin
            let image = try XCTUnwrap(r.cgImage(r.render(base, RenderRequest(settings: s, analysis: analysis))))
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            var lo = 255, hi = 0
            for j in y..<(y + 24) { for i in x..<(x + 24) { let v = Int(data[j * image.bytesPerRow + i * 4 + 1]); lo = min(lo, v); hi = max(hi, v) } }
            return hi - lo
        }
        let before = try spread(0, 288, 288), light = try spread(30, 288, 288), strong = try spread(90, 288, 288)
        XCTAssertGreaterThan(before, light)
        XCTAssertGreaterThan(light, strong)
        XCTAssertLessThan(Double(strong), Double(before) * 0.6)
        XCTAssertEqual(try spread(90, 20, 20), try spread(0, 20, 20))
    }

    func testSpotIsReplacedByCleanSkin() throws {
        let n = 400
        var px = [Float](repeating: 1, count: n * n * 4)
        for j in 0..<n { for i in 0..<n {
            let shade = 0.3 + 0.2 * Float(i) / Float(n), dark: Float = hypot(Double(i) - 200, Double(j) - 200) < 5 ? 0.3 : 1
            for (c, k) in [Float(1), 0.7, 0.5].enumerated() { px[(j * n + i) * 4 + c] = shade * k * dark }
        } }
        let base = CIImage(bitmapData: px.withUnsafeBytes { Data($0) }, bytesPerRow: n * 16, size: CGSize(width: n, height: n), format: .RGBAf, colorSpace: ImageLoader.linearSpace)
        let r = Renderer()
        let spot = try XCTUnwrap(Spot.find(base, at: CGPoint(x: 200, y: 200), radius: 0.025, avoiding: [], context: r.context))
        XCTAssertGreaterThan(hypot(spot.dx, spot.dy), 0.05)
        XCTAssertTrue(spot.contains(CGPoint(x: 206, y: 200), in: base.extent.size))
        XCTAssertFalse(spot.contains(CGPoint(x: 212, y: 200), in: base.extent.size))
        let done = r.healed(base, [spot])
        func red(_ i: CIImage, _ x: Int) -> Float {
            var v = [Float](repeating: 0, count: 4)
            r.context.render(i, toBitmap: &v, rowBytes: 16, bounds: CGRect(x: x, y: 200, width: 1, height: 1), format: .RGBAf, colorSpace: ImageLoader.linearSpace)
            return v[0]
        }
        XCTAssertLessThan(red(base, 200), 0.15)
        XCTAssertEqual(red(done, 200), 0.4, accuracy: 0.01)
        XCTAssertEqual(red(done, 193), 0.3 + 0.2 * 193 / 400, accuracy: 0.01)
        XCTAssertEqual(red(done, 240), red(base, 240), accuracy: 0.0005)
        let near = Spot(x: 0.52, y: 0.5, radius: 0.025, dx: 0.1, dy: 0)
        let live = r.healed(base, [spot, near]), baked = r.baked(base, [spot, near], size: base.extent.size)
        for x in stride(from: 180, to: 225, by: 3) { XCTAssertEqual(red(live, x), red(baked, x), accuracy: 0.002) }
        var s = EditSettings()
        s.spots = [spot]
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s)).spots, [spot])
    }

    private func flat(_ parts: [(SIMD3<Float>, Int)]) -> [SIMD3<Float>] {
        parts.flatMap { c, n in Array(repeating: SIMD3(ColorBaker.toLinear(c.x), ColorBaker.toLinear(c.y), ColorBaker.toLinear(c.z)), count: n) }
    }

    func testEveryBuiltInPresetHasAHome() {
        let ids = Set(PresetStore(folder: temp).all.filter(\.builtIn).map { $0.id.replacingOccurrences(of: "builtin.", with: "") })
        XCTAssertEqual(ids, Set(PresetAdvisor.homes.keys))
        for (id, home) in PresetAdvisor.homes { XCTAssertLessThanOrEqual(home.values.reduce(0, +), 1.06, id) }
    }

    func testSuggestionsFollowThePhoto() {
        let presets = PresetStore(folder: temp).all
        func ask(_ pixels: [SIMD3<Float>], _ analysis: PhotoAnalysis = PhotoAnalysis()) -> [String] {
            PresetAdvisor.suggest(presets, pixels: pixels, settings: EditSettings(), analysis: analysis).map { $0.id.replacingOccurrences(of: "builtin.", with: "") }
        }
        let forest = flat([(SIMD3(0.2, 0.36, 0.18), 700), (SIMD3(0.75, 0.77, 0.78), 300)])
        let sunset = flat([(SIMD3(0.75, 0.6, 0.5), 600), (SIMD3(0.35, 0.25, 0.18), 400)])
        let blossom = flat([(SIMD3(0.85, 0.5, 0.68), 400), (SIMD3(0.25, 0.38, 0.24), 600)])
        XCTAssertTrue(ask(forest).contains { ["gr.highland", "country.summer", "film.superia"].contains($0) })
        XCTAssertTrue(["country.dusk", "country.late", "film.gold", "vintage.70s", "fuji.nostalgic"].contains(ask(sunset)[0]))
        XCTAssertTrue(ask(blossom).prefix(2).contains("country.cherry"))
        let velvet = flat([(SIMD3(0.55, 0.1, 0.12), 400), (SIMD3(0.09, 0.05, 0.05), 600)])
        XCTAssertEqual(ask(velvet)[0], "concept.velvet")
        XCTAssertFalse(ask(blossom).contains("concept.velvet"))
        XCTAssertFalse(ask(sunset).contains("concept.velvet"))

        var portrait = PhotoAnalysis()
        portrait.faces = [FaceMark(outline: [CGPoint(x: 0.4, y: 0.6), CGPoint(x: 0.6, y: 0.8)], holes: [], height: 0.2, skin: [0.6, 0.36, 0.26])]
        let person = ask(flat([(SIMD3(0.8, 0.63, 0.55), 300), (SIMD3(0.55, 0.54, 0.52), 700)]), portrait)
        XCTAssertTrue(["fair", "concept", "film", "fuji"].contains { person[0].hasPrefix($0) }, person[0])

        for list in [ask(forest), ask(sunset), ask(blossom), person] {
            XCTAssertEqual(list.count, 5)
            XCTAssertEqual(Set(list).count, 5)
            XCTAssertLessThanOrEqual(list.filter { id in presets.first { $0.id == "builtin." + id }!.adjustments.grayscale }.count, 1)
        }
        XCTAssertEqual(ask(forest), ask(forest))
        XCTAssertTrue(ask([]).isEmpty)
        XCTAssertEqual(PresetAdvisor.suggest(Array(presets.prefix(2)), pixels: forest, settings: EditSettings(), analysis: PhotoAnalysis()).count, 2)
    }

    func testSuggestionsIgnoreTheChosenPreset() {
        let presets = PresetStore(folder: temp).all, pixels = flat([(SIMD3(0.4, 0.5, 0.7), 500), (SIMD3(0.5, 0.48, 0.45), 500)])
        var s = EditSettings()
        let before = PresetAdvisor.suggest(presets, pixels: pixels, settings: s, analysis: PhotoAnalysis())
        s.presetID = "builtin.film.gold"
        s.presetAmount = 0.4
        XCTAssertEqual(before, PresetAdvisor.suggest(presets, pixels: pixels, settings: s, analysis: PhotoAnalysis()))
        XCTAssertTrue(before.allSatisfy { !$0.reason.isEmpty })

        let gray = [SIMD3<Float>](repeating: SIMD3(0.5, 0.5, 0.5), count: 50), warm = [SIMD3<Float>](repeating: SIMD3(0.56, 0.5, 0.42), count: 50)
        XCTAssertNil(PresetAdvisor.change(gray, gray, gray: false))
        XCTAssertEqual(PresetAdvisor.change(gray, warm, gray: false), tr("ấm hơn", "warmer"))
        XCTAssertEqual(PresetAdvisor.change(warm, gray, gray: false), tr("lạnh hơn", "cooler"))
    }

    func testAddingAPhotoAgainFindsItsLatestEdits() throws {
        let fm = FileManager.default, library = temp.appendingPathComponent("Library"), place = temp.appendingPathComponent("Card")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        func shoot(_ url: URL, _ time: String, by name: String = "Camera") throws {
            let g = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let d = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(d, g.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: time], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: name]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(d))
        }
        func session(_ name: String, _ url: URL, _ amount: Double?, age: Double) throws -> Session {
            var s = Session(name: name, folder: library.appendingPathComponent(name)), p = Photo(url: url, originalName: url.lastPathComponent, source: .folder, settings: EditSettings())
            p.info = ImageLoader.info(url)
            if let amount { p.settings.presetAmount = amount; p.edited = true }
            s.photos = [p]
            try s.save()
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: s.file.path)
            return s
        }
        let a = place.appendingPathComponent("DSC1.jpg")
        try shoot(a, "2026:12:01 10:00:00")
        XCTAssertTrue(PastEdits.find([a], in: library).isEmpty)
        _ = try session("C", a, 0.2, age: 300)
        _ = try session("A", a, 0.5, age: 200)
        var last = try session("B", a, nil, age: 100)
        try Data("broken".utf8).write(to: library.appendingPathComponent("B").appendingPathComponent("note.txt"))
        XCTAssertEqual(PastEdits.find([a], in: library)[a]?.presetAmount, 0.5, "the newest edited one, not the newest session")

        // The open session wins, also after the photo was taken out of it and the session was saved.
        last.photos[0].settings.presetAmount = 0.7
        last.photos[0].edited = true
        XCTAssertEqual(PastEdits.find([a], in: library, current: last)[a]?.presetAmount, 0.7)
        last.remove([last.photos[0].id])
        XCTAssertTrue(last.photos.isEmpty)
        XCTAssertEqual(PastEdits.find([a], in: library, current: last)[a]?.presetAmount, 0.7)
        try last.save()
        XCTAssertEqual(PastEdits.find([a], in: library)[a]?.presetAmount, 0.7)

        // Moved: found. Another shot with the same name, or a file exported by this app: not found.
        let moved = temp.appendingPathComponent("DSC1.jpg")
        try fm.copyItem(at: a, to: moved)
        XCTAssertEqual(PastEdits.find([moved], in: library)[moved]?.presetAmount, 0.7)
        try fm.removeItem(at: moved)
        try shoot(moved, "2026:12:01 10:00:00", by: "Alba Studio")
        XCTAssertNil(PastEdits.find([moved], in: library)[moved])
        try fm.removeItem(at: a)
        try shoot(a, "2026:12:02 09:00:00")
        XCTAssertEqual(Int64(try Data(contentsOf: a).count), last.removed?.first?.info.fileSize, "same size, so only the time tells them apart")
        XCTAssertNil(PastEdits.find([a], in: library)[a])
    }

    func testOldSessionsStillOpen() throws {
        var s = Session(name: "Old", folder: temp.appendingPathComponent("Old"))
        s.photos = [Photo(url: temp.appendingPathComponent("x.jpg"), originalName: "x.jpg", source: .folder, settings: EditSettings())]
        try s.save()
        XCTAssertFalse(try String(contentsOf: s.file, encoding: .utf8).contains("removed"))
        XCTAssertEqual(try Session.load(s.folderURL), s)
    }

    func testCollageLayoutsFillThePage() {
        for n in Collage.counts {
            for (i, cells) in Collage.layouts(n).enumerated() {
                XCTAssertEqual(cells.count, n)
                XCTAssertEqual(cells.reduce(0) { $0 + $1.width * $1.height }, 1, accuracy: 1e-6, "\(n) \(i)")
                for a in 0..<n { for b in 0..<a { let c = cells[a].intersection(cells[b]); XCTAssertTrue(c.isNull || c.width * c.height < 1e-6, "\(n) \(i)") } }
            }
        }
        XCTAssertTrue(Collage.plan(CollageSettings(), count: 5, size: CGSize(width: 100, height: 100)).cells.isEmpty)
        for style in CollageSettings.Style.allCases { for shape in CollageSettings.Shape.allCases { for place in CollageSettings.TextPlace.allCases { for n in Collage.counts {
            var s = CollageSettings()
            (s.style, s.shape, s.textPlace, s.title, s.subtitle, s.margin, s.gap) = (style, shape, place, "A", "b", 12, 6)
            for l in 0..<Collage.layoutCount(s, n) {
                s.layout = l
                let small = Collage.plan(s, count: n, size: shape.size), big = Collage.plan(s, count: n, size: CGSize(width: shape.size.width * 3, height: shape.size.height * 3))
                let page = CGRect(origin: .zero, size: shape.size).insetBy(dx: -0.01, dy: -0.01)
                XCTAssertEqual(small.cells.count, n)
                for (a, b) in zip(small.cells, big.cells) {
                    XCTAssertTrue(page.contains(a) && a.width > 60 && a.height > 60, "\(style) \(shape) \(place) \(n) \(l) \(a)")
                    XCTAssertEqual(a.minX * 3, b.minX, accuracy: 0.01)
                    XCTAssertEqual(a.height * 3, b.height, accuracy: 0.01)
                    if place != .over { XCTAssertFalse(a.intersects(small.text)) }
                }
            }
        } } } }
    }

    func testCollagePhotosAlwaysCoverTheirCell() {
        let cell = CGRect(x: 30, y: 50, width: 200, height: 320)
        for image in [CGSize(width: 600, height: 400), CGSize(width: 400, height: 600), CGSize(width: 500, height: 800)] {
            for center in [CGPoint.zero, CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.2, y: 0.9)] { for zoom in [0.3, 1, 2.5] {
                XCTAssertTrue(Collage.cover(cell, image, CollagePlace(center: center, zoom: zoom)).insetBy(dx: -0.01, dy: -0.01).contains(cell))
            } }
        }
        let image = CGSize(width: 600, height: 400), start = CollagePlace(zoom: 2)
        let before = Collage.cover(cell, image, start), after = Collage.cover(cell, image, Collage.moved(start, by: CGSize(width: 25, height: -14), cell: cell, image: image))
        XCTAssertEqual(after.minX - before.minX, 25, accuracy: 0.01)
        XCTAssertEqual(after.minY - before.minY, -14, accuracy: 0.01)
        let far = Collage.moved(start, by: CGSize(width: 9000, height: 0), cell: cell, image: image)
        let back = Collage.moved(far, by: CGSize(width: -10, height: 0), cell: cell, image: image)
        XCTAssertEqual(Collage.cover(cell, image, back).minX, cell.minX - 10, accuracy: 0.01)
    }

    func testCollageIsSavedAsSeen() throws {
        func plainPhoto(_ name: String, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ w: Int, _ h: Int) -> URL {
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            return write(c.makeImage()!, name, type: .png)
        }
        let urls = [plainPhoto("r.png", 0.8, 0.2, 0.2, 900, 600), plainPhoto("g.png", 0.2, 0.7, 0.2, 600, 900), plainPhoto("b.png", 0.2, 0.2, 0.8, 700, 700)]
        var plain = EditSettings()
        plain.autoEnabled = false
        plain.frame.kind = .polaroid
        let photos = urls.map { (url: $0, request: RenderRequest(settings: plain, analysis: PhotoAnalysis()), info: ImageLoader.info($0), place: CollagePlace()) }
        for style in CollageSettings.Style.allCases {
            var s = CollageSettings()
            (s.style, s.layout, s.shape, s.paper, s.title) = (style, 1, .square, "F3ECE0", "Nắng Ệ")
            let out = temp.appendingPathComponent("\(style).jpg")
            try Collage.export(s, photos, scale: 1, quality: 1, to: out, renderer: renderer)
            let size = CGSize(width: 1080, height: 1080), image = try ImageLoader.load(out)
            XCTAssertEqual(image.extent.size, size)
            var px = [UInt8](repeating: 0, count: 1080 * 1080 * 4)
            renderer.context.render(image, toBitmap: &px, rowBytes: 1080 * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            func at(_ x: CGFloat, _ y: CGFloat) -> [Int] { (0..<3).map { Int(px[(Int(y) * 1080 + Int(x)) * 4 + $0]) } }
            for (cell, want) in zip(Collage.plan(s, count: 3, size: size).cells, [[204, 51, 51], [51, 179, 51], [51, 51, 204]]) {
                for (x, y) in [(cell.midX, cell.midY), (cell.minX + 4, cell.minY + 4), (cell.maxX - 5, cell.maxY - 5)] {
                    for (a, b) in zip(at(x, y), want) { XCTAssertEqual(a, b, accuracy: 6, "\(style)") }
                }
            }
            for (a, b) in zip(at(6, 6), [243, 236, 224]) { XCTAssertEqual(a, b, accuracy: 4) }
        }
        XCTAssertThrowsError(try Collage.export(CollageSettings(), [photos[0]], scale: 1, quality: 1, to: temp.appendingPathComponent("one.jpg"), renderer: renderer))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.path).filter { $0.hasSuffix(".tmp") }, [])
    }

    func testCollageFontsHoldVietnamese() {
        let letters = Array("ĂÂĐÊÔƠƯăâđêôơưẤẦẨẪẬắằẳẵặẾỀỂỄỆốồổỗộỚỜỞỠỢứừửữựỲÝỶỸỴàáảãạ".utf16)
        for face in CollageSettings.Face.allCases { for name in [face.bold, face.plain] {
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            var glyphs = [CGGlyph](repeating: 0, count: letters.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font, letters, &glyphs, letters.count), name)
            XCTAssertEqual(CTFontCopyPostScriptName(font) as String, name)
        } }
    }
}
