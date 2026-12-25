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
        XCTAssertTrue(app.webViews.firstMatch.exists)
        let email = app.webViews.textFields.firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 6) && email.isHittable)
        // Only type a synthetic fragment. Never post a live login.
        email.tap()
        email.typeText("test")
        resume(app)
        XCTAssertEqual(email.value as? String, "test")
        capture("13-Retained-input")
        XCTAssertTrue(app.buttons["auth.google"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(account.waitForExistence(timeout: 6))
        account.tap()
        // Process arguments override defaults, including writes made by
        // the language switch. Relaunch using the device language alone.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        app.buttons["العربية"].firstMatch.tap()
        XCTAssertTrue(app.buttons["إنشاء حساب"].firstMatch.waitForExistence(timeout: 6))
        capture("06-Arabic")
    }

    func testMemberFixture() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO", "-TestMember"]
        app.launch()
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        let logout = app.buttons["account.signOut"].firstMatch
        XCTAssertTrue(logout.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["account.menu"].firstMatch.exists)
        let cart = app.buttons["customer.cart"].firstMatch
        XCTAssertEqual(cart.value as? String,"3")
        capture("07-Fixture-account")
        resume(app)
        XCTAssertTrue(logout.waitForExistence(timeout: 8))
        XCTAssertEqual(cart.value as? String,"3")
        app.buttons["My tickets"].firstMatch.tap()
        let calendar = app.buttons["calendar.ticket"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        capture("08-Fixture-booked")
        account.tap()
        logout.tap()
        XCTAssertTrue(app.buttons["Events"].firstMatch.waitForExistence(timeout: 5))
        account.tap()
        XCTAssertTrue(app.buttons["Register"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(logout.exists)
        XCTAssertFalse(app.buttons["account.menu"].exists)
        XCTAssertEqual(cart.value as? String,"0")
        capture("09-Fixture-logout")
    }

    func testEventAndCalendar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO"]
        app.launch()
        let event = app.buttons["event.details"].firstMatch
        guard event.waitForExistence(timeout: 22) else {
            capture("Catalog-unavailable")
            throw XCTSkip("Public catalog unavailable or empty")
        }
        event.tap()
        let add = app.buttons["calendar.event"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 22))
        capture("10-Event")
        resume(app)
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        capture("11-Event-resumed")
        add.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 12))
        capture("12-Calendar-editor")
        cancel.tap()
        let discard = app.buttons["Discard Changes"].firstMatch
        if discard.waitForExistence(timeout: 2) { discard.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["You already added this event"].exists)
    }
}
