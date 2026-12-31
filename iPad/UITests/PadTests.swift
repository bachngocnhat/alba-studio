import XCTest

/// Uses the app the way a hand does. Needs a folder with photos: TEST_RUNNER_ALBA_SAMPLES=<folder>.
/// Set TEST_RUNNER_ALBA_SHOTS=<folder> as well to keep pictures of the screen.
class PadCase: XCTestCase {
    var app: XCUIApplication!
    var home: URL!
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "Made for the iPad")
        guard let samples = env["ALBA_SAMPLES"] else { throw XCTSkip("No sample photos") }
        home = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-language", "english", "-theme", env["ALBA_THEME"] ?? "light", "-panelOnLeft", "NO"]
        app.launchEnvironment = ["ALBA_HOME": home.path, "ALBA_OPEN": samples]
        app.launch()
        XCTAssert(photo("d_people.jpg").waitForExistence(timeout: 30))
    }

    override func tearDown() {
        app?.terminate()
        if let home { try? FileManager.default.removeItem(at: home) }
    }

    func photo(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    var canvas: XCUIElement { app.images["canvas"].firstMatch }

    func show(_ name: String = "d_people.jpg") {
        photo(name).doubleTap()
        XCTAssert(canvas.waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Hold for original"].waitForExistence(timeout: 20))
    }

    func tool(_ name: String) { app.buttons[name].firstMatch.tap() }

    func shot(_ name: String) {
        guard let folder = env["ALBA_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    /// The saved session, once `ready` agrees with it.
    @discardableResult
    func session(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ ready: ([String: Any]) -> Bool) -> [String: Any] {
        let end = Date().addingTimeInterval(8)
        var last: [String: Any] = [:]
        repeat {
            let folder = home.appendingPathComponent("Sessions")
            for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                if let d = try? Data(contentsOf: f.appendingPathComponent("session.json")), let s = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { last = s }
            }
            if ready(last) { return last }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        XCTFail(message, file: file, line: line)
        return last
    }

    func settings(_ s: [String: Any], _ name: String = "d_people.jpg") -> [String: Any] {
        ((s["photos"] as? [[String: Any]])?.first { $0["originalName"] as? String == name }?["settings"] as? [String: Any]) ?? [:]
    }

    func number(_ s: [String: Any], _ path: String...) -> Double {
        var at: Any? = settings(s)
        for p in path { at = (at as? [String: Any])?[p] }
        return (at as? NSNumber)?.doubleValue ?? 0
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    /// The part of the panel that scrolls sits at the right in landscape.
    func reveal(_ e: XCUIElement) {
        let panel = app.scrollViews.containing(.any, identifier: nil).allElementsBoundByIndex.last ?? app.scrollViews.firstMatch
        for _ in 0..<8 where !e.isHittable { panel.swipeUp(velocity: .slow) }
    }
}

final class EditTests: PadCase {
    func testSliders() {
        show()
        tool("Light")
        shot("light")
        let slider = app.otherElements["Exposure"].firstMatch
        XCTAssert(slider.waitForExistence(timeout: 5))
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        let s = session("exposure was not saved") { number($0, "manual", "exposure") > 0.3 }
        shot("exposure")
        let was = number(s, "manual", "exposure")
        // Scrolling the panel with a finger on a slider must not move it.
        from.press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -5)))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        session("scrolling moved the slider") { number($0, "manual", "exposure") == was }
        app.buttons["Undo"].firstMatch.tap()
        session("undo did nothing") { number($0, "manual", "exposure") == 0 }
        app.buttons["Redo"].firstMatch.tap()
        session("redo did nothing") { number($0, "manual", "exposure") == was }
    }

    func testPreset() {
        show()
        tool("Preset")
        let none = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'No preset'")).firstMatch
        XCTAssert(none.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        shot("presets")
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        shot("presets2")
        none.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 2.3)).tap()
        session("no preset was chosen") { settings($0)["presetID"] is String }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("preset")
    }

    func testBrush() {
        show()
        tool("Light")
        let button = app.buttons["Paint on Photo"].firstMatch
        reveal(button)
        button.tap()
        point(0.45, 0.4).press(forDuration: 0.05, thenDragTo: point(0.55, 0.5))
        let s = session("nothing was painted") { (settings($0)["paintedAreas"] as? [Any] ?? settings($0)["areas"] as? [Any] ?? []).count == 1 || String(describing: settings($0)).contains("strokes") }
        XCTAssert(String(describing: settings(s)).contains("strokes"))
        shot("brush")
        // Two fingers zoom without painting.
        let before = String(describing: settings(s)).components(separatedBy: "radius").count
        canvas.pinch(withScale: 2, velocity: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        session("zooming painted") { String(describing: settings($0)).components(separatedBy: "radius").count == before }
        XCTAssert(app.buttons["zoomed"].firstMatch.exists, "pinching while painting did not zoom")
        shot("brush_zoomed")
    }

    func testSpot() {
        show()
        tool("Effects")
        let button = app.buttons["Tap on Photo"].firstMatch
        reveal(button)
        button.tap()
        point(0.5, 0.3).tap()
        session("no spot was removed") { String(describing: settings($0)).contains("healing") }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("spot")
    }

    func testCropAndFrame() {
        show()
        tool("Crop")
        app.buttons["1:1"].firstMatch.tap()
        session("ratio was not set") { number($0, "crop", "ratioWidth") == 1 }
        point(0.5, 0.45).press(forDuration: 0.05, thenDragTo: point(0.5, 0.65))
        session("dragging did not move the crop") { abs(number($0, "crop", "offsetY")) > 0.02 }
        shot("crop")
        tool("Frame")
        app.buttons["Polaroid"].firstMatch.tap()
        session("no frame") { (settings($0)["frame"] as? [String: Any])?["kind"] as? String == "polaroid" }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("frame")
    }
}

final class ViewTests: PadCase {
    private var percent: XCUIElement { app.buttons["zoomed"].firstMatch }

    func testZoomAndSwipe() {
        show()
        canvas.pinch(withScale: 3, velocity: 3)
        XCTAssert(percent.waitForExistence(timeout: 3), "pinching did not zoom")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("zoomed")
        point(0.6, 0.6).press(forDuration: 0.02, thenDragTo: point(0.3, 0.3))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("panned")
        XCTAssert(percent.exists)
        canvas.doubleTap()
        XCTAssert(percent.waitForNonExistence(timeout: 3), "a double tap did not go back")
        canvas.doubleTap()
        XCTAssert(percent.waitForExistence(timeout: 3), "a double tap did not zoom")
        percent.tap()
        XCTAssert(percent.waitForNonExistence(timeout: 3))
        canvas.swipeLeft()
        XCTAssert(app.staticTexts["c_girl.arw"].waitForExistence(timeout: 5), "a swipe did not go to the next photo")
        canvas.swipeRight()
        XCTAssert(app.staticTexts["d_people.jpg"].waitForExistence(timeout: 5))
    }

    func testCompareAndKeys() {
        show()
        app.typeKey("3", modifierFlags: [])
        XCTAssert(app.buttons["Add Preset"].firstMatch.waitForExistence(timeout: 4), "key 3 did not open the presets")
        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
        // The list at the side has the newest photo on top, so → goes down to the one before.
        XCTAssert(app.staticTexts["c_girl.arw"].waitForExistence(timeout: 4), "→ did not go to the photo below")
        app.buttons["Side by side (⇧⌘\\)"].firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("side")
        app.buttons["Split before/after, drag the line to compare (⌘\\)"].firstMatch.tap()
        XCTAssert(app.staticTexts["Edited"].waitForExistence(timeout: 3))
        point(0.5, 0.5).press(forDuration: 0.05, thenDragTo: point(0.55, 0.5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("split")
    }

    func testSelectCollageRemove() {
        app.buttons["Select"].firstMatch.tap()
        for n in ["a_plain.dng", "b_horse.cr3", "c_girl.arw"] { photo(n).tap() }
        XCTAssert(app.staticTexts["2 photos selected"].waitForExistence(timeout: 4), "taps did not change the selection")
        app.buttons["Collage"].firstMatch.tap()
        XCTAssert(app.buttons["Save Collage"].waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        shot("collage")
        app.buttons["Save Collage"].tap()
        XCTAssert(app.buttons["Share"].waitForExistence(timeout: 20), "the collage was not saved")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Remove from Session…"].firstMatch.tap()
        XCTAssert(app.buttons["Remove 2 Photos"].waitForExistence(timeout: 4))
        shot("remove")
        app.buttons["Remove 2 Photos"].tap()
        session("photos were not removed") { ($0["photos"] as? [Any])?.count == 3 }
    }

    func testExportThroughTheBackground() {
        app.buttons["Export"].firstMatch.tap()
        let go = app.buttons["Export (5)"].firstMatch
        XCTAssert(go.waitForExistence(timeout: 5))
        shot("export")
        go.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        app.activate()
        XCTAssert(app.buttons["Share"].waitForExistence(timeout: 90), "the export did not finish")
        shot("exported")
        let folder = home.appendingPathComponent("Sessions")
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.path.contains("/Exports/") && $0.pathExtension == "jpg" }
        XCTAssertEqual(files.count, 5)
        if let keep = ProcessInfo.processInfo.environment["ALBA_SHOTS"] {
            for f in files { try? FileManager.default.copyItem(at: f, to: URL(fileURLWithPath: keep).appendingPathComponent("out_" + f.lastPathComponent)) }
        }
        app.buttons["Close"].firstMatch.tap()
    }

    func testStaysInLandscape() {
        show()
        for o in [UIDeviceOrientation.portrait, .portraitUpsideDown, .landscapeRight] {
            XCUIDevice.shared.orientation = o
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            let size = app.windows.firstMatch.frame.size
            XCTAssertGreaterThan(size.width, size.height, "the app turned upright")
            shot("turned_\(o.rawValue)")
        }
    }

    func testCopyPasteThenOpenAgain() {
        show()
        tool("Crop")
        app.buttons["1:1"].firstMatch.tap()
        session("ratio was not set") { number($0, "crop", "ratioWidth") == 1 }
        app.buttons["Copy"].firstMatch.tap()
        photo("e_portrait.arw").tap()
        XCTAssert(app.staticTexts["e_portrait.arw"].waitForExistence(timeout: 5))
        app.buttons["Paste"].firstMatch.tap()
        session("nothing was pasted") { (settings($0, "e_portrait.arw")["crop"] as? [String: Any])?["ratioWidth"] as? Double == 1 }
        // Opened again, the same session is there with its edits.
        app.terminate()
        app.launchEnvironment["ALBA_OPEN"] = nil
        app.launch()
        XCTAssert(photo("d_people.jpg").waitForExistence(timeout: 20), "the last session did not open")
        session("the edits were lost") { number($0, "crop", "ratioWidth") == 1 && ($0["photos"] as? [Any])?.count == 5 }
        shot("again")
    }

    /// Only for looking at the pictures.
    func testScreens() {
        app.buttons["Session"].firstMatch.tap()
        shot("menu")
        app.buttons["New Session…"].firstMatch.tap()
        XCTAssert(app.buttons["Create"].waitForExistence(timeout: 4))
        shot("new")
        app.buttons["Cancel"].firstMatch.tap()
        show()
        for t in ["Camera", "Effects", "Info"] {
            tool(t)
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            shot("tool_" + t)
        }
        app.buttons["Export"].firstMatch.tap()
        XCTAssert(app.buttons["Close"].waitForExistence(timeout: 4))
        shot("sheet_export")
    }

    func testDeleteFiles() {
        func originals() -> Int {
            ((FileManager.default.enumerator(at: home.appendingPathComponent("Sessions"), includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []).filter { $0.path.contains("/Originals/") }.count
        }
        XCTAssertEqual(originals(), 5)
        photo("d_people.jpg").tap()
        app.buttons["Remove from Session…"].firstMatch.tap()
        XCTAssert(app.buttons["Remove and Delete Files"].waitForExistence(timeout: 4))
        app.buttons["Remove and Delete Files"].tap()
        session("the photo was not removed") { ($0["photos"] as? [Any])?.count == 4 }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(originals(), 4)
    }

    func testSessions() {
        app.buttons["Session"].firstMatch.tap()
        app.buttons["New Session…"].firstMatch.tap()
        XCTAssert(app.buttons["Create"].waitForExistence(timeout: 4))
        app.buttons["Create"].tap()
        XCTAssert(app.buttons["From Photos"].waitForExistence(timeout: 5))
        shot("empty")
        app.buttons["Session"].firstMatch.tap()
        app.buttons["Saved Sessions…"].firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shot("sessions")
        app.cells.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Session' AND NOT label ENDSWITH ')'")).firstMatch.tap()
        XCTAssert(photo("d_people.jpg").waitForExistence(timeout: 8), "the earlier session did not open")
    }
}
