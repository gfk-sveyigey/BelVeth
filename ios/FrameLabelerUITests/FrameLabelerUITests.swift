import XCTest

final class FrameLabelerUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-fixture"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func openFrame(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["open-frame-list"].waitForExistence(timeout: 10))
        app.buttons["open-frame-list"].tap()
        app.buttons["第 1 帧标注"].tap()
        XCTAssertTrue(app.buttons["fixed-frame-preview"].waitForExistence(timeout: 15))
    }
    func testFixedPreviewAndFrameIdentity() throws {
        let app = launch()
        capture("01-acquisition")
        openFrame(app)
        capture("02-annotation")
        let preview = app.buttons["fixed-frame-preview"]
        let before = preview.frame
        let form = app.descendants(matching: .any)["frame-edit-form"].firstMatch
        form.swipeUp()
        form.swipeUp()
        XCTAssertTrue(preview.isHittable)
        XCTAssertEqual(preview.frame.minY, before.minY, accuracy: 2)
        XCTAssertTrue(preview.label.contains("500"))
        capture("03-form-scrolled-fixed-image")
        app.buttons["下一帧"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        let correct = NSPredicate(format: "label CONTAINS '1000'")
        expectation(for: correct, evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        capture("04-next-frame")
        app.buttons["保存"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["第 2 帧一键重标"].waitForExistence(timeout: 5))
        app.buttons["第 2 帧一键重标"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(preview.label.contains("1000"))
        capture("05-relabel-same-frame")
    }
    func testKeyboardLandscapeAndDarkAppearance() throws {
        let app = launch()
        openFrame(app)
        let advanced = app.buttons["区域、边界与叠加层"].firstMatch
        if !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        let match = app.textFields["match-field"]
        for _ in 0..<5 where !match.isHittable { app.swipeUp() }
        match.tap()
        match.typeText("sample-match")
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        capture("06-keyboard-fixed-image")
        app.buttons["收起键盘"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        capture("07-landscape")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        let dark = XCUIApplication()
        dark.launchArguments = ["--ui-fixture", "-AppleInterfaceStyle", "Dark"]
        dark.launch()
        openFrame(dark)
        capture("08-dark")
    }
    func testAccessibilityTextSize() throws {
        let app = launch(large: true)
        openFrame(app)
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        capture("09-accessibility-largest-text")
    }
    func testLiveActivityDisplaySample() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-fixture", "--ui-activity-sample"]
        app.launch()
        XCTAssertTrue(app.buttons["open-frame-list"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        capture("10-activitykit-display-sample-home")
        // The sample has a 20-second lifetime; app recovery also removes unknown activities.
        app.activate()
    }
}
