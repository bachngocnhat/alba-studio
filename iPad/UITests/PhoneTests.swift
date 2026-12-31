import XCTest

/// The iPhone screens. Needs a folder with p1_portrait.heic, p2_girl.jpg, p3_horse.heic and p4_people.jpg: TEST_RUNNER_ALBA_SAMPLES=<folder>.
/// Saving needs permission first: xcrun simctl privacy <device> grant photos-add local.albastudio.app
final class PhoneTests: XCTestCase {
    private var app: XCUIApplication!
    private var home: URL!
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "Made for the iPhone")
        guard let samples = env["ALBA_SAMPLES"] else { throw XCTSkip("No sample photos") }
        home = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchArguments = ["-language", "english", "-theme", env["ALBA_THEME"] ?? "light"]
        app.launchEnvironment = ["ALBA_HOME": home.path, "ALBA_OPEN": samples]
        app.launch()
        XCTAssert(photo("p4_people.jpg").waitForExistence(timeout: 40))
        wait(2)
    }

    override func tearDown() {
        app?.terminate()
        if let home { try? FileManager.default.removeItem(at: home) }
    }

    private func photo(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private var canvas: XCUIElement { app.images["canvas"].firstMatch }
    private func tap(_ name: String) {
        let b = app.buttons[name].firstMatch
        XCTAssert(b.waitForExistence(timeout: 6), "no button \(name)")
        b.tap()
    }
    private func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
    private func open(_ name: String = "p4_people.jpg") {
        photo(name).tap()
        XCTAssert(app.buttons["Hold for original"].waitForExistence(timeout: 25))
        wait(1)
    }
    private func shot(_ name: String) {
        guard let folder = env["ALBA_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func photos() -> [[String: Any]] {
        let f = home.appendingPathComponent("Sessions/Photos/session.json")
        return ((try? Data(contentsOf: f)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["photos"] as? [[String: Any]] ?? []
    }
    private func settings(_ name: String = "p4_people.jpg") -> [String: Any] { photos().first { $0["originalName"] as? String == name }?["settings"] as? [String: Any] ?? [:] }
    private func until(_ message: String, _ ready: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(8)
        while Date() < end { if ready() { return }; wait(0.2) }
        XCTFail(message, line: line)
    }

    func testPreset() {
        shot("grid")
        XCTAssertEqual(settings()["autoEnabled"] as? Bool, false, "a finished picture must open unchanged")
        open()
        wait(5)
        shot("presets")
        let tile = app.buttons.matching(NSPredicate(format: "label == 'No preset'")).firstMatch
        XCTAssert(tile.waitForExistence(timeout: 5))
        tile.coordinate(withNormalizedOffset: CGVector(dx: 1.7, dy: 0.3)).tap()
        until("no preset") { self.settings()["presetID"] is String }
        XCTAssertEqual(settings()["presetAmount"] as? Double ?? 0, 0.75, accuracy: 0.001)
        wait(1)
        shot("preset")
        tap("Undo")
        until("undo did nothing") { !(self.settings()["presetID"] is String) }
        tap("Manage Presets")
        XCTAssert(app.buttons["Add Preset"].firstMatch.waitForExistence(timeout: 5))
        wait(1)
        shot("manage")
        tap("Done")
    }

    func testLightAndSwipe() {
        open()
        tap("Light")
        let slider = app.otherElements["Exposure"].firstMatch
        XCTAssert(slider.waitForExistence(timeout: 5))
        for _ in 0..<4 where !slider.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)))
        until("exposure was not saved") { ((self.settings()["manual"] as? [String: Any])?["exposure"] as? Double ?? 0) > 0.3 }
        shot("light")
        tap("Light")
        wait(1)
        shot("folded")
        XCTAssert(photo("p2_girl.jpg").exists, "the strip is missing")
        canvas.swipeLeft()
        wait(2)
        shot("swiped")
        canvas.pinch(withScale: 3, velocity: 3)
        XCTAssert(app.buttons["zoomed"].firstMatch.waitForExistence(timeout: 4))
        wait(1)
        shot("zoomed")
        app.buttons["zoomed"].firstMatch.tap()
        tap("All Photos")
        XCTAssert(app.buttons["Select"].firstMatch.waitForExistence(timeout: 5))
        wait(1)
        shot("grid_edited")
    }

    func testToolsAndUpright() {
        open("p1_portrait.heic")
        tap("Effects"); wait(1); shot("effects")
        tap("Crop")
        tap("1:1")
        until("ratio was not set") { ((self.settings("p1_portrait.heic")["crop"] as? [String: Any])?["ratioWidth"] as? Double) == 1 }
        wait(1); shot("crop")
        tap("Frame")
        tap("Polaroid"); wait(1); shot("frame")
        tap("Light")
        let paint = app.buttons["Paint on Photo"].firstMatch
        for _ in 0..<6 where !paint.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        paint.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        until("nothing was painted") { String(describing: self.settings("p1_portrait.heic")).contains("strokes") }
        wait(1); shot("brush")
        XCUIDevice.shared.orientation = .landscapeLeft
        wait(2)
        let size = app.windows.firstMatch.frame.size
        XCTAssertGreaterThan(size.height, size.width, "the app turned on its side")
        XCUIDevice.shared.orientation = .portrait
    }

    func testSave() {
        open("p3_horse.heic")
        tap("Save")
        XCTAssert(app.buttons["Save to Photos"].firstMatch.waitForExistence(timeout: 5))
        wait(1); shot("save")
        tap("Save to Photos")
        XCTAssert(app.staticTexts["Saved to your photo library: 1"].waitForExistence(timeout: 40), "the photo was not saved")
        shot("saved")
        tap("Save")
        wait(1)
        tap("Share")
        wait(6)
        shot("share")
    }

    func testSelectCollageRemove() {
        tap("Select")
        photo("p1_portrait.heic").tap()
        photo("p2_girl.jpg").tap()
        XCTAssert(app.staticTexts["2 selected"].waitForExistence(timeout: 4))
        shot("select")
        tap("Collage")
        XCTAssert(app.buttons["Save to Photos"].firstMatch.waitForExistence(timeout: 8))
        wait(3); shot("collage")
        tap("Save to Photos")
        XCTAssert(app.staticTexts["Collage saved to your photo library"].waitForExistence(timeout: 40))
        tap("Select")
        photo("p1_portrait.heic").tap()
        photo("p2_girl.jpg").tap()
        tap("Edit")
        XCTAssert(app.staticTexts["Editing 2"].waitForExistence(timeout: 10))
        tap("Frame")
        tap("Polaroid")
        until("not both were edited") { ["p1_portrait.heic", "p2_girl.jpg"].allSatisfy { ((self.settings($0)["frame"] as? [String: Any])?["kind"] as? String) == "polaroid" } }
        wait(1); shot("together")
        tap("All Photos")
        photo("p4_people.jpg").press(forDuration: 1.2)
        shot("held")
        tap("Remove…")
        tap("Remove Photo")
        until("the photo was not removed") { self.photos().count == 3 }
        wait(1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("Sessions/Photos/Originals/p4_people.jpg").path))
    }

    func testStartsEmpty() {
        app.terminate()
        app.launchEnvironment = ["ALBA_HOME": home.appendingPathComponent("new").path]
        app.launchArguments += ["-lastSession", "none"]
        app.launch()
        XCTAssert(app.buttons["From Photos"].waitForExistence(timeout: 15))
        shot("empty")
        app.buttons["From Photos"].tap()
        XCTAssert(app.staticTexts["Loading…"].waitForNonExistence(timeout: 30))
        wait(6)
        shot("picker")
        let grid = app.windows.firstMatch
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.575)).tap()
        wait(1)
        shot("picked")
        tap("Add")
        XCTAssert(app.buttons["Hold for original"].waitForExistence(timeout: 30), "one new photo opens right away")
        wait(2); shot("added")
        // Nothing was changed, so the saved picture must look like the original.
        tap("Save")
        tap("Save to Photos")
        XCTAssert(app.staticTexts["Saved to your photo library: 1"].waitForExistence(timeout: 40))
    }
}
