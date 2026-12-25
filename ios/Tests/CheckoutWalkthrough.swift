
// Appended to Walkthrough.swift only in the disposable UI test copy.
extension Walkthrough {
    func testOfflineCheckout() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO", "-TestMember", "-TestCheckout"]
        app.launch()
        defer { app.terminate() }
        let cart = app.buttons["customer.cart"].firstMatch
        XCTAssertTrue(cart.waitForExistence(timeout: 10))
        cart.tap()
        let done = app.buttons["Fixture Done"].firstMatch
        let open = app.webViews.links["Open checkout"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        capture("16-Offline-handoff")
        done.tap()
        let cancel = app.buttons["Cancel unpaid checkout"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        capture("17-Offline-cancel")
        cancel.tap()
        XCTAssertTrue(app.webViews.staticTexts["Cart restored"].firstMatch.waitForExistence(timeout: 8))
        capture("18-Offline-restored")
        open.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        let retry = app.webViews.links["Retry payment"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        capture("19-Offline-failure")
        retry.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        let view = app.buttons["View status"].firstMatch
        XCTAssertTrue(view.waitForExistence(timeout: 8))
        view.tap()
        capture("20-Offline-checking")
        XCTAssertTrue(app.webViews.staticTexts["Payment successful"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(cancel.exists)
        capture("21-Offline-paid")
        XCTAssertEqual(app.buttons["customer.cart"].firstMatch.value as? String, "0")
    }
}
