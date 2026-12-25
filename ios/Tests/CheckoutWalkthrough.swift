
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
        let close = app.buttons["Close payment"].firstMatch
        let callback = app.webViews.links["Simulate return"].firstMatch
        let cancel = app.buttons["Cancel unpaid checkout"].firstMatch
        let prompts = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@",
            ["Sign in", "Check status", "View status", "Checking payment", "Cancel unpaid checkout"]))
        let wait = app.descendants(matching: .any).matching(identifier: "payment.waiting").firstMatch
        let open = app.webViews.links["Open checkout"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 32), "The offline order did not render its link")
        open.tap()
        XCTAssertTrue(callback.waitForExistence(timeout: 24), "The isolated checkout did not show its offline return")
        XCTAssertTrue(close.isHittable)
        capture("16-Offline-handoff")
        close.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 24))
        capture("17-Offline-cancel")
        cancel.tap()
        XCTAssertTrue(app.webViews.staticTexts["Cart restored"].firstMatch.waitForExistence(timeout: 24))
        capture("18-Offline-restored")
        open.tap()
        XCTAssertTrue(callback.waitForExistence(timeout: 24), "The isolated checkout did not show its offline return")
        callback.tap()
        XCTAssertTrue(app.staticTexts["Payment failed"].firstMatch.waitForExistence(timeout: 24))
        XCTAssertFalse(close.exists)
        XCTAssertFalse(prompts.firstMatch.exists)
        let refusedActions = NSPredicate(format: "label BEGINSWITH[c] 'Retry' OR label BEGINSWITH[c] 'Cancel'")
        XCTAssertFalse(app.buttons.matching(refusedActions).firstMatch.exists)
        XCTAssertFalse(app.links.matching(refusedActions).firstMatch.exists)
        XCTAssertFalse(open.exists)
        capture("19-Offline-failure")
        XCTAssertTrue(app.buttons["result.orders"].firstMatch.exists)
        XCTAssertFalse(app.buttons["result.tickets"].firstMatch.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let leave = app.buttons["result.done"].firstMatch
        leave.tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 24))
        cart.tap()
        XCTAssertTrue(app.webViews.staticTexts["New cart"].firstMatch.waitForExistence(timeout: 24))
        XCTAssertTrue(open.waitForExistence(timeout: 32), "The offline order did not render its link")
        open.tap()
        XCTAssertTrue(callback.waitForExistence(timeout: 24), "The isolated checkout did not show its offline return")
        let started = ProcessInfo.processInfo.systemUptime
        callback.tap()
        XCTAssertTrue(wait.waitForExistence(timeout: 24))
        let message = app.staticTexts["payment.waiting.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 2))
        XCTAssertEqual(message.label, "Please wait while we verify your payment.")
        XCTAssertFalse(prompts.firstMatch.exists)
        capture("20-Offline-wait")
        XCTAssertTrue(app.staticTexts["Payment successful"].firstMatch.waitForExistence(timeout: 32))
        // Four pending responses then one verified paid response. The old
        // backoff would take 35 seconds even for fully local documents.
        let duration = ProcessInfo.processInfo.systemUptime - started
        XCTAssertGreaterThanOrEqual(duration, 3.9)
        XCTAssertLessThan(duration, 20)
        XCTAssertFalse(wait.exists)
        XCTAssertFalse(close.exists)
        XCTAssertFalse(prompts.firstMatch.exists)
        XCTAssertTrue(app.buttons["result.tickets"].firstMatch.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("21-Offline-paid")
        let tickets = app.buttons["result.tickets"].firstMatch
        tickets.tap()
        XCTAssertTrue(app.webViews.staticTexts["Test ticket available"].firstMatch.waitForExistence(timeout: 28))
        XCTAssertFalse(prompts.firstMatch.exists)
        capture("36-Paid-tickets")
        XCTAssertEqual(app.buttons["customer.cart"].firstMatch.value as? String, "0")
    }
}
