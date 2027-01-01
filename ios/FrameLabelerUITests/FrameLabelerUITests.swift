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
    private func revealMatchField(_ app: XCUIApplication) -> XCUIElement {
        let advanced = app.buttons["区域、边界与叠加层"].firstMatch
        if !advanced.isHittable { app.collectionViews["frame-edit-form"].swipeUp() }
        advanced.tap()
        let match = app.textFields["match-field"]
        let form = app.collectionViews["frame-edit-form"]
        var upward = true
        for _ in 0..<8 {
            if match.exists {
                let frame = match.frame
                if match.isHittable && frame.minY > form.frame.minY + 24 && frame.maxY < form.frame.maxY - 100 { return match }
                upward = frame.midY > form.frame.midY
            } else {
                // A full swipe can recycle this cell above the fixed preview.
                // Recover toward it instead of repeatedly scrolling to the bottom.
                upward.toggle()
            }
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.75 : 0.4))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.5 : 0.65))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(match.exists && match.isHittable, "局号字段应滚动到固定截图与底部工具栏之间")
        return match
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
        let correct = NSPredicate(format: "value == %@", "sample-2")
        expectation(for: correct, evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        capture("04-next-frame")
        app.buttons["保存"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["第 2 帧一键重标"].waitForExistence(timeout: 5))
        app.buttons["第 2 帧一键重标"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(preview.value as? String, "sample-2")
        capture("05-relabel-same-frame")
    }
    func testKeyboardLandscapeAndDarkAppearance() throws {
        let app = launch()
        openFrame(app)
        let match = revealMatchField(app)
        match.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        match.typeText("sample-match")
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        XCTAssertEqual(app.buttons["fixed-frame-preview"].value as? String, "sample-1")
        capture("06-keyboard-fixed-image")
        app.buttons["收起键盘"].tap()
        app.buttons["保存"].tap()
        app.buttons["下一帧"].tap()
        let preview = app.buttons["fixed-frame-preview"]
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        app.buttons["上一帧"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-1"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        let restored = revealMatchField(app)
        XCTAssertEqual(restored.value as? String, "sample-match")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        capture("07-landscape")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        let previousAppearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = previousAppearance }
        XCUIDevice.shared.appearance = .dark
        XCTAssertEqual(XCUIDevice.shared.appearance, .dark)
        let dark = XCUIApplication()
        dark.launchArguments = ["--ui-fixture"]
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
        XCTAssertTrue(app.staticTexts["activity-evidence-status"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["activity-evidence-status"].label.contains("已请求：active"))
        capture("10-activitykit-request-result")
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Activity.request being active doesn't mean WidgetKit has rendered its
        // separate system view yet. Wait for actual compact content before expanding.
        let compactProgress = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "25%")).firstMatch
        XCTAssertTrue(compactProgress.waitForExistence(timeout: 30), "系统紧凑活动应实际显示样例进度")
        capture("10-activitykit-display-sample-home")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).press(forDuration: 1.2)
        let expandedContent = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "展示样例")).firstMatch
        XCTAssertTrue(expandedContent.waitForExistence(timeout: 30), "系统展开活动应实际呈现标题和进度")
        capture("11-activitykit-display-sample-expanded")
        let hierarchy = XCTAttachment(string: springboard.debugDescription)
        hierarchy.name = "ActivityKit-system-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTAssertTrue(expandedContent.isHittable, "系统活动应实际呈现，不能只依据请求结果判定成功")
        // The explicit display sample expires after 60 seconds and is excluded from release builds.
        app.activate()
    }
}
