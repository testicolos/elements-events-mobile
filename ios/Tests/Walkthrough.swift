import XCTest

@MainActor
final class Walkthrough: XCTestCase {
    private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func resume(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
    }

    func testGuestAndResume() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO"]
        app.launch()
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        _ = app.buttons["Save event"].firstMatch.waitForExistence(timeout: 8)
        capture("01-Catalog")
        account.tap()
        XCTAssertTrue(app.buttons["Register"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["My wallet"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Delete account"].firstMatch.exists)
        capture("02-Guest")
        XCTAssertFalse(app.buttons["account.menu"].exists)
        app.buttons["My tickets"].firstMatch.tap()
        let signIn = app.buttons["Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 8))
        resume(app)
        XCTAssertTrue(signIn.waitForExistence(timeout: 8))
        capture("03-Tickets-resumed")
        signIn.tap()
        _ = app.webViews.firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 4)
        capture("04-Web-before")
        resume(app)
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10))
        capture("05-Web-resumed")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(account.waitForExistence(timeout: 6))
        account.tap()
        app.buttons["العربية"].firstMatch.tap()
        XCTAssertTrue(app.buttons["إنشاء حساب"].firstMatch.waitForExistence(timeout: 6))
        capture("06-Arabic")
    }
}
