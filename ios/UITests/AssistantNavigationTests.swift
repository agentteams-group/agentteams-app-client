import XCTest

final class AssistantNavigationTests: XCTestCase {
    @MainActor
    func testAssistantContextAndEdgeBack() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_LIVE_UI"] == "1",
                          "Requires a signed-in test account. Opening the room marks messages read.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "AgentTeams 助手")).firstMatch
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        capture("assistants")
        assistant.tap()
        let context = app.buttons["会话上下文"]
        XCTAssertTrue(context.waitForExistence(timeout:10))
        capture("conversation")
        context.tap()
        let interval = app.textFields["分钟"]
        XCTAssertTrue(interval.waitForExistence(timeout:10))
        let initial = interval.value as? String
        XCTAssertFalse(initial?.isEmpty ?? true)
        app.buttons["重新读取"].tap()
        XCTAssertTrue(app.buttons["保存"].wait(for:\.isEnabled,toEqual:true,timeout:10))
        XCTAssertEqual(interval.value as? String,initial)
        capture("context")
        if let file = ProcessInfo.processInfo.environment["AT_IOS_LIVE_IMAGE"], !file.isEmpty {
            let image = app.cells.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",file)).firstMatch
            XCTAssertTrue(image.waitForExistence(timeout:5))
            image.tap()
            XCTAssertTrue(app.buttons["下载或分享"].waitForExistence(timeout:10))
            capture("image")
            edgeBack(app)
            XCTAssertTrue(interval.waitForExistence(timeout:5))
        }
        app.buttons["返回会话"].tap()
        XCTAssertTrue(context.wait(for:\.isHittable,toEqual:true,timeout:5))
        let composer = app.textFields["chat.composer"]
        let center = composer.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.withOffset(CGVector(dx:0,dy:21)).tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout:5))
        XCTAssertTrue(composer.isHittable)
        if app.frame.intersection(keyboard.frame).height > 100 {
            XCTAssertLessThanOrEqual(composer.frame.maxY,keyboard.frame.minY)
            capture("keyboard")
        } else {
            capture("focus")
        }
        edgeBack(app)
        XCTAssertTrue(assistant.waitForExistence(timeout:8))
        XCTAssertTrue(assistant.isHittable)
        XCTAssertFalse(keyboard.exists)
        capture("back")
    }

    private func edgeBack(_ app: XCUIApplication) {
        let left = app.coordinate(withNormalizedOffset:CGVector(dx:0.005,dy:0.55))
        let right = app.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.55))
        left.press(forDuration:0.05,thenDragTo:right)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
