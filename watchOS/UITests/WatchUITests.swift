import XCTest

final class WatchUITests: XCTestCase {
    @MainActor func testPrivacyInSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "settings"]
        app.launch()
        let link = app.buttons["隐私政策"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "连接与登录")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor func testReviewAfterScrolling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "review"]
        app.launch()
        let approve = app.buttons["批准交付"]
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        app.swipeUp()
        approve.tap()
        let confirm = app.buttons["确认批准交付"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCTAssertTrue(confirm.isHittable)
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Review confirmation"
        preview.lifetime = .keepAlways
        add(preview)
        app.buttons["取消"].tap()
        XCTAssertTrue(approve.waitForExistence(timeout: 4))
        app.buttons["拒绝"].tap()
        XCTAssertTrue(app.buttons["确认拒绝"].waitForExistence(timeout: 4))
        app.buttons["取消"].tap()
        approve.tap()
        confirm.tap()
        XCTAssertTrue(app.staticTexts["预览模式，未向服务器发送。"].waitForExistence(timeout: 5))
    }
}
