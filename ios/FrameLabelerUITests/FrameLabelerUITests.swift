import XCTest

final class FrameLabelerUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let appearance = XCUIDevice.shared.appearance
        // Teardown blocks run in reverse order, so the fixture app stops before
        // restoring system appearance. A following test never owns its cleanup.
        addTeardownBlock {
            if XCUIDevice.shared.orientation != .portrait {
                XCUIDevice.shared.orientation = .portrait
            }
            if XCUIDevice.shared.appearance != appearance {
                XCUIDevice.shared.appearance = appearance
            }
        }
    }
    private func stop(_ app: XCUIApplication) {
        if app.state != .notRunning { app.terminate() }
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "测试结束后 App 必须完全退出")
    }
    private func launch(large: Bool = false, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-fixture"] + extraArguments
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        addTeardownBlock { self.stop(app) }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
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
        let scene = app.buttons["open-scene"]
        if !scene.isHittable { app.collectionViews["frame-edit-form"].swipeDown() }
        scene.tap()
        let match = app.textFields["match-field"]
        XCTAssertTrue(match.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["sheet-frame-preview"].isHittable)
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
        app.buttons["complete-frame"].tap()
        XCTAssertTrue(app.buttons["第 2 帧一键重标"].waitForExistence(timeout: 5))
        app.buttons["第 2 帧一键重标"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(preview.value as? String, "sample-2")
        capture("05-relabel-same-frame")
    }
    func testKeyboardAndLandscape() throws {
        let app = launch()
        openFrame(app)
        let match = revealMatchField(app)
        match.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        match.typeText("sample-match")
        XCTAssertTrue(app.buttons["sheet-frame-preview"].isHittable)
        XCTAssertEqual(app.buttons["sheet-frame-preview"].value as? String, "sample-1")
        capture("06-keyboard-fixed-image")
        app.buttons["收起键盘"].tap()
        app.buttons["save-annotation-sheet"].tap()
        app.buttons["complete-frame"].tap()
        let preview = app.buttons["fixed-frame-preview"]
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        app.buttons["上一帧"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-1"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        let restored = revealMatchField(app)
        XCTAssertEqual(restored.value as? String, "sample-match")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["sheet-frame-preview"].isHittable)
        capture("07-landscape")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["cancel-annotation-sheet"].tap()
    }

    func testVisualDarkAppearance() throws {
        // Keep the appearance launch independent of the keyboard/rotation flow,
        // which reached the per-test deadline on the shared Simulator runner.
        XCUIDevice.shared.appearance = .dark
        XCTAssertEqual(XCUIDevice.shared.appearance, .dark)
        let app = launch(extraArguments: ["--ui-dark-appearance"])
        openFrame(app)
        XCTAssertEqual(app.buttons["complete-frame"].value as? String, "dark")
        capture("08-dark")
    }
    func testSingleTapCompletionWithoutKeyboard() throws {
        let app = launch()
        openFrame(app)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let done = app.buttons["complete-frame"]
        XCTAssertEqual(done.label, "完成")
        capture("12-complete-text-only")
        let dimensions = XCTAttachment(string: "Done actual frame: \(done.frame)\n" + app.debugDescription)
        dimensions.name = "Completion-native-control-frame"
        dimensions.lifetime = .keepAlways
        add(dimensions)
        XCTAssertGreaterThanOrEqual(done.frame.width, 44)
        XCTAssertGreaterThanOrEqual(done.frame.height, 44)
        done.tap()
        let preview = app.buttons["fixed-frame-preview"]
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        capture("13-complete-next-without-keyboard")
        XCTAssertFalse(app.buttons["第 1 帧一键重标"].exists)
        app.buttons["complete-frame"].tap()
        XCTAssertTrue(app.navigationBars["帧列表"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["第 1 帧一键重标"].exists)
        XCTAssertTrue(app.buttons["第 2 帧一键重标"].exists)
        capture("14-complete-last-frame-list")
        app.buttons["第 1 帧一键重标"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(preview.value as? String, "sample-1")
    }

    func testSingleTapCompletionWithKeyboard() throws {
        let app = launch()
        openFrame(app)
        let match = revealMatchField(app)
        match.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        match.typeText("latest-first")
        capture("15-complete-keyboard-latest-input")
        // One actual tap, without dismissing the keyboard or retrying the action.
        app.buttons["complete-sheet-keyboard"].tap()
        let preview = app.buttons["fixed-frame-preview"]
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        capture("16-complete-next-with-keyboard")
        let second = revealMatchField(app)
        XCTAssertNotEqual(second.value as? String, "latest-first")
        second.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        second.typeText("latest-second")
        app.buttons["complete-sheet-keyboard"].tap()
        XCTAssertTrue(app.navigationBars["帧列表"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["第 1 帧一键重标"].exists)
        XCTAssertTrue(app.buttons["第 2 帧一键重标"].exists)
        app.buttons["第 1 帧一键重标"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(preview.value as? String, "sample-1")
        XCTAssertEqual(revealMatchField(app).value as? String, "latest-first")
        capture("17-complete-first-saved-value")
        app.buttons["cancel-annotation-sheet"].tap()
        app.buttons["下一帧"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(revealMatchField(app).value as? String, "latest-second")
        capture("18-complete-second-saved-value")
    }

    func testCompletionSaveFailureKeepsInput() throws {
        let app = launch(extraArguments: ["--ui-save-failure"])
        openFrame(app)
        let match = revealMatchField(app)
        match.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        match.typeText("keep-on-failure")
        app.buttons["complete-sheet-keyboard"].tap()
        XCTAssertTrue(app.alerts["操作未完成"].waitForExistence(timeout: 8))
        capture("19-complete-save-failure")
        app.alerts.buttons["好"].tap()
        XCTAssertEqual(app.buttons["sheet-frame-preview"].value as? String, "sample-1")
        XCTAssertEqual(app.textFields["match-field"].value as? String, "keep-on-failure")
    }

    func testAccessibilityTextSize() throws {
        let app = launch(large: true)
        openFrame(app)
        XCTAssertTrue(app.buttons["fixed-frame-preview"].isHittable)
        capture("09-accessibility-largest-text")
        openObservations(app)
        XCTAssertTrue(app.buttons["sheet-frame-preview"].isHittable)
        XCTAssertTrue(app.buttons["state-hud_gold"].waitForExistence(timeout: 8))
        capture("24-sheet-accessibility-largest-text")
    }

    private func openObservations(_ app: XCUIApplication, group: Int = 0) {
        let button = app.buttons["open-observations-\(group)"]
        if !button.isHittable { app.collectionViews["frame-edit-form"].swipeUp() }
        button.tap()
        XCTAssertTrue(app.buttons["sheet-frame-preview"].waitForExistence(timeout: 8))
    }
    private func selectState(_ app: XCUIApplication, _ state: String, field: String = "hud_gold") {
        let picker = app.buttons["state-" + field]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.tap()
        app.buttons[state].firstMatch.tap()
    }
    private func stateText(_ app: XCUIApplication, field: String = "hud_gold") -> String {
        let element = app.buttons["state-" + field]
        return element.label + " " + (element.value as? String ?? "")
    }
    func testOptionalGoldStatesAndCancel() throws {
        let app = launch()
        openFrame(app)
        openObservations(app)
        XCTAssertFalse(app.textFields["value-hud_gold"].exists)
        XCTAssertFalse(app.staticTexts["归属"].exists)
        XCTAssertFalse(app.staticTexts["区域可见性"].exists)
        capture("20-sheet-optional-unmarked")
        selectState(app, "可确认")
        let value = app.textFields["value-hud_gold"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap(); value.typeText("0")
        XCTAssertTrue(app.buttons["save-annotation-sheet"].isEnabled)
        XCTAssertTrue(app.buttons["sheet-frame-preview"].isHittable)
        capture("21-sheet-gold-confirmed-zero")
        app.buttons["收起键盘"].tap()
        selectState(app, "不可见")
        XCTAssertFalse(value.exists)
        capture("22-sheet-gold-invisible")
        app.buttons["save-annotation-sheet"].tap()
        openObservations(app)
        XCTAssertTrue(stateText(app).contains("不可见"))
        selectState(app, "可确认")
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap(); value.typeText("42")
        app.buttons["cancel-annotation-sheet"].tap()
        openObservations(app)
        XCTAssertFalse(value.exists)
        XCTAssertTrue(stateText(app).contains("不可见"))
        capture("23-sheet-cancel-retains-saved-state")
    }
    func testOptionalGoldFrameIsolationAndUnmark() throws {
        let app = launch()
        openFrame(app)
        openObservations(app)
        selectState(app, "可确认")
        let value = app.textFields["value-hud_gold"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap(); value.typeText("42")
        app.buttons["complete-sheet-keyboard"].tap()
        let preview = app.buttons["fixed-frame-preview"]
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        openObservations(app)
        XCTAssertFalse(value.exists)
        XCTAssertEqual(app.buttons["sheet-frame-preview"].value as? String, "sample-2")
        app.buttons["cancel-annotation-sheet"].tap()
        app.buttons["上一帧"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-1"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        openObservations(app)
        XCTAssertEqual(value.value as? String, "42")
        selectState(app, "未标")
        XCTAssertFalse(value.exists)
        app.buttons["save-annotation-sheet"].tap()
        app.buttons["complete-frame"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-2"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        app.buttons["上一帧"].tap()
        expectation(for: NSPredicate(format: "value == %@", "sample-1"), evaluatedWith: preview)
        waitForExpectations(timeout: 10)
        openObservations(app)
        XCTAssertFalse(value.exists)
        XCTAssertTrue(stateText(app).contains("未标"))
        capture("25-sheet-unmark-clears-only-current-field")
    }
    func testUnitAndItemSheets() throws {
        let app = launch()
        openFrame(app)
        app.buttons["open-units"].tap()
        XCTAssertTrue(app.buttons["sheet-frame-preview"].waitForExistence(timeout: 8))
        app.buttons["unit-board-0"].tap()
        app.buttons["明确为空"].tap()
        app.buttons["save-annotation-sheet"].tap()
        openObservations(app, group: 1)
        selectState(app, "可确认", field: "unit_item")
        let position = app.textFields["position-unit_item"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        position.tap(); position.typeText("board:1,2/item:1")
        let value = app.textFields["value-unit_item"]
        value.tap(); value.typeText("test-item")
        app.buttons["收起键盘"].tap()
        capture("26-sheet-item-position-and-value")
        app.buttons["save-annotation-sheet"].tap()
        openObservations(app, group: 1)
        XCTAssertEqual(position.value as? String, "board:1,2/item:1")
        XCTAssertEqual(value.value as? String, "test-item")
        app.buttons["cancel-annotation-sheet"].tap()
        app.buttons["open-units"].tap()
        XCTAssertTrue((app.buttons["unit-board-0"].label + (app.buttons["unit-board-0"].value as? String ?? "")).contains("明确为空"))
        capture("27-sheet-unit-slot-preserved")
    }
    func testLiveActivityDisplaySample() throws {
        let app = launch(extraArguments: ["--ui-activity-sample"])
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
