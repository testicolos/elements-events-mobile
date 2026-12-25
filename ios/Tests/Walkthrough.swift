import XCTest
import UIKit

@MainActor
final class Walkthrough: XCTestCase {
    private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let screen = XCUIScreen.main.screenshot()
        let shot = XCTAttachment(screenshot: screen)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if ["05-Web-resumed", "11-Event-resumed", "28-Profile-resume", "29-Profile-later", "30-Cart-resume"].contains(name) {
            // The native toolbar remains accessible even when WebKit goes
            // black. Require actual page pixels below the toolbar.
            var bytes = [UInt8](repeating: 0, count: 72 * 96)
            let valid = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let raw = screen.image.cgImage,
                      let middle = raw.cropping(to: CGRect(x: 0, y: raw.height / 4,
                          width: raw.width, height: raw.height / 2)),
                      let ctx = CGContext(data: buffer.baseAddress, width: 72, height: 96,
                          bitsPerComponent: 8, bytesPerRow: 72, space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.draw(middle, in: CGRect(x: 0, y: 0, width: 72, height: 96))
                return true
            }
            XCTAssertTrue(valid && bytes.filter { $0 > 38 }.count > 20, "Blank WebKit content in " + name)
        }
    }

    private func resume(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 24), "The device did not foreground the app")
    }

    private func waitForHome(_ app: XCUIApplication) {
        let home = app.buttons["tab.elements"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 14))
        XCTAssertTrue(home.isSelected)
        XCTAssertTrue(app.buttons["elements.all"].firstMatch.waitForExistence(timeout: 8))
    }

    private func openEvents(_ app: XCUIApplication) {
        waitForHome(app)
        app.buttons["Events"].firstMatch.tap()
    }

    func testElementsHome() {
        continueAfterFailure = false
        for ar in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", ar ? "YES" : "NO"]
            app.launch()
            defer { app.terminate() }
            waitForHome(app)
            let lang = ar ? "ar" : "en"
            let home = app.buttons["tab.elements"].firstMatch
            XCTAssertEqual(home.frame.midX, app.frame.midX, accuracy: 3)
            XCTAssertTrue(app.buttons["customer.cart"].firstMatch.exists)
            let all = app.buttons["elements.all"].firstMatch
            XCTAssertEqual(all.label, ar ? "عرض الكل" : "View all")
            capture("39-Elements-\(lang)")
            all.tap()
            let service = app.buttons["elements.service.weddings"].firstMatch
            XCTAssertTrue(service.waitForExistence(timeout: 8))
            capture("40-Services-\(lang)")
            service.tap()
            let close = app.buttons["elements.close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 8))
            capture("41-Detail-\(lang)")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 8))
            app.buttons["elements.reel"].firstMatch.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 8))
            capture("42-Showreel-\(lang)")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 8))
            app.swipeUp()
            capture("43-Story-\(lang)")
            app.buttons[ar ? "الفعاليات" : "Events"].firstMatch.tap()
            XCTAssertTrue(all.waitForNonExistence(timeout: 6))
            home.tap()
            XCTAssertTrue(all.waitForExistence(timeout: 6))
        }
    }

    // Reproduce the production observation without signing a customer in,
    // reserving inventory, or opening an actual checkout.
    func testProfileAndCartContinuity() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO",
                               "-TestMember", "-TestCheckout", "-TestProfile"]
        app.launch()
        defer { app.terminate() }
        openEvents(app)
        let cart = app.buttons["customer.cart"].firstMatch
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["account.menu"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(cart.value as? String, "2")
        capture("27-Two-on-events")
        app.buttons["Saved"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Saved"].firstMatch.waitForExistence(timeout: 10))
        resume(app)
        XCTAssertEqual(cart.value as? String, "2")
        // The process becomes foreground before SpringBoard ends its
        // animation. Do not send a tab tap into that animation.
        Thread.sleep(forTimeInterval: 4)
        let accountAfterResume = app.buttons["Account"].firstMatch
        XCTAssertTrue(accountAfterResume.isHittable)
        accountAfterResume.tap()
        let profile = app.buttons["Profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 20), "Profile missing after reopening Saved and tapping Account")
        profile.tap()
        let active = app.webViews.staticTexts["Session active"].firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 32), "Offline Profile did not render")
        resume(app)
        capture("28-Profile-resume")
        Thread.sleep(forTimeInterval: 9)
        capture("29-Profile-later")
        XCTAssertTrue(active.isHittable)
        XCTAssertEqual(cart.value as? String, "2")
        cart.tap()
        let total = app.webViews.staticTexts["QAR 398"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 24), "The resumed cart did not show the original total")
        resume(app)
        capture("30-Cart-resume")
        XCTAssertTrue(total.isHittable)
        XCTAssertEqual(cart.value as? String, "2")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 20), "Profile missing after reopening Saved and tapping Account")
        app.buttons["Events"].firstMatch.tap()
        XCTAssertEqual(cart.value as? String, "2")
    }

    func testAdminPublishWhileEventsOpen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO", "-TestAdminPublish"]
        app.launch()
        defer { app.terminate() }
        openEvents(app)
        let cards = app.buttons.matching(identifier: "event.details")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "QAR 199")).firstMatch.exists)
        capture("31-Before-publish")
        // Do not tap, switch tabs or relaunch. Wait through a normal interval.
        XCTAssertTrue(cards.element(boundBy: 1).waitForExistence(timeout: 48))
        XCTAssertEqual(cards.count, 2)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Free entry")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sold out")).firstMatch.exists)
        capture("32-After-publish")
    }

    func testBoothDecisions() {
        continueAfterFailure = false
        for accepted in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO", "-TestMember",
                                   accepted ? "-TestAccepted" : "-TestDeclined"]
            app.launch()
            defer { app.terminate() }
            let notice = app.buttons["booth.open"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 12))
            XCTAssertTrue(notice.label.contains(accepted ? "Booth request accepted" : "Booth request declined"))
            capture(accepted ? "33-Booth-accepted" : "34-Booth-declined")
            app.buttons["booth.dismiss"].firstMatch.tap()
            XCTAssertTrue(notice.waitForNonExistence(timeout: 6))
            resume(app)
            XCTAssertFalse(notice.exists)
            Thread.sleep(forTimeInterval: 4)
            XCTAssertFalse(notice.exists, "Capability changes cannot revive a dismissed decision")
            app.buttons["Account"].firstMatch.tap()
            let logout = app.buttons["account.signOut"].firstMatch
            XCTAssertTrue(logout.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["booth.push.toggle"].firstMatch.exists, "No remote opt-in on Simulator")
            logout.tap()
            XCTAssertTrue(logout.waitForNonExistence(timeout: 12))
            app.buttons["Account"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Register"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(notice.exists)
        }
    }

    func testBoothDecisionsArabic() {
        continueAfterFailure = false
        for accepted in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(ar)", "-elements.arabic", "YES", "-TestMember",
                                   accepted ? "-TestAccepted" : "-TestDeclined"]
            app.launch()
            defer { app.terminate() }
            let notice = app.buttons["booth.open"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 12))
            XCTAssertTrue(notice.label.contains(accepted ? "تم قبول طلب الحجز" : "تم رفض طلب الحجز"))
            capture(accepted ? "Booth-accepted-ar" : "Booth-declined-ar")
            app.buttons["booth.dismiss"].firstMatch.tap()
            XCTAssertTrue(notice.waitForNonExistence(timeout: 6))
        }
    }

    private func requireSocialButtons(_ app: XCUIApplication) {
        let apple = app.buttons["auth.apple"].firstMatch
        let google = app.buttons["auth.google"].firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 24), "Missing Apple sign-in")
        XCTAssertTrue(google.waitForExistence(timeout: 10), "Missing Google sign-in")
        XCTAssertTrue(apple.isEnabled && google.isEnabled)
        XCTAssertGreaterThanOrEqual(apple.frame.height, 44)
        XCTAssertGreaterThanOrEqual(google.frame.height, 44)
        XCTAssertGreaterThan(apple.frame.minY, app.frame.midY, "Sign-in options should be in the bottom half")
        XCTAssertGreaterThanOrEqual(google.frame.minY, apple.frame.maxY - 1)
        XCTAssertLessThanOrEqual(google.frame.maxY, app.frame.maxY + 1)
        XCTAssertTrue(apple.isHittable && google.isHittable, "Sign-in options must be reachable")
        let form = app.webViews.firstMatch
        if form.exists {
            XCTAssertLessThanOrEqual(form.frame.maxY, apple.frame.minY + 1, "Do not cover the website form")
        }
    }

    func testLaunchCurtain() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-TestCurtain", "-AppleLanguages", "(en)", "-elements.arabic", "NO"]
        app.launch()
        defer { app.terminate() }
        let curtain = app.descendants(matching: .any).matching(identifier: "launch.curtain").firstMatch
        XCTAssertTrue(curtain.waitForExistence(timeout: 8), "Curtain missing at launch")
        capture("37-Launch")
        XCTAssertTrue(curtain.waitForNonExistence(timeout: 25), "Curtain did not leave")
        waitForHome(app)
        XCTAssertTrue(app.buttons["Account"].firstMatch.waitForExistence(timeout: 15))
        resume(app)
        XCTAssertFalse(curtain.exists)
        capture("38-No-replay")
    }

    func testGuestAndResume() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO"]
        app.launch()
        defer { app.terminate() }
        openEvents(app)
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        _ = app.buttons["Save event"].firstMatch.waitForExistence(timeout: 8)
        capture("01-Catalog")
        account.tap()
        XCTAssertTrue(app.buttons["Register"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["My wallet"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Delete account"].firstMatch.exists)
        requireSocialButtons(app)
        capture("02-Guest")
        app.buttons["Register"].firstMatch.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20))
        requireSocialButtons(app)
        capture("35-Register")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(account.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["account.menu"].exists)
        app.buttons["My tickets"].firstMatch.tap()
        let signIn = app.buttons["Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 16))
        resume(app)
        XCTAssertTrue(signIn.waitForExistence(timeout: 16))
        capture("03-Tickets-resumed")
    }

    func testSignInResume() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-elements.arabic", "NO"]
        app.launch()
        defer { app.terminate() }
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        account.tap()
        let signIn = app.buttons["Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 8))
        signIn.tap()
        _ = app.webViews.firstMatch.waitForExistence(timeout: 10)
        requireSocialButtons(app)
        Thread.sleep(forTimeInterval: 2)
        capture("04-Web-before")
        resume(app)
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10))
        continueAfterFailure = true
        capture("05-Web-resumed")
        Thread.sleep(forTimeInterval: 2)
        capture("15-Web-later")
        continueAfterFailure = false
        XCTAssertTrue(app.webViews.firstMatch.exists)
        let cookies = app.webViews.buttons["Essential only"].firstMatch
        if cookies.exists && cookies.isHittable { cookies.tap() }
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
    }

    func testAccountLanguageRoundTrip() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A language override in process arguments would mask the user's
        // preference and prevent the in-app switch from taking effect.
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate() }
        waitForHome(app)
        let account = app.buttons["Account"].firstMatch
        let switchBack = app.buttons["الإنجليزية"].firstMatch
        if switchBack.waitForExistence(timeout: 2) { switchBack.tap() }
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        let signIn = app.buttons["Sign in"].firstMatch
        let registration = app.buttons["Register"].firstMatch
        XCTAssertTrue(registration.waitForExistence(timeout: 8))
        capture("22-English-initial")
        let initial = registration.frame
        let tab = account.frame
        app.buttons["العربية"].firstMatch.tap()
        XCTAssertTrue(app.buttons["إنشاء حساب"].firstMatch.waitForExistence(timeout: 8))
        requireSocialButtons(app)
        capture("06-Arabic")
        XCTAssertFalse(registration.exists)
        XCTAssertTrue(app.buttons["تسجيل الدخول"].firstMatch.isHittable)
        XCTAssertLessThan(app.buttons["الحساب"].firstMatch.frame.midX, app.frame.midX)
        switchBack.tap()
        XCTAssertTrue(registration.waitForExistence(timeout: 8))
        capture("23-English-restored")
        XCTAssertTrue(signIn.isHittable && registration.isHittable)
        XCTAssertFalse(app.buttons["إنشاء حساب"].firstMatch.exists)
        XCTAssertEqual(account.frame.midX, tab.midX, accuracy: 1)
        XCTAssertEqual(registration.frame.width, initial.width, accuracy: 1)
        XCTAssertEqual(registration.frame.minX, initial.minX, accuracy: 1)
        XCTAssertTrue(app.buttons["Terms and conditions"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Help and contact"].firstMatch.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        XCTAssertTrue(registration.waitForExistence(timeout: 8))
        capture("24-English-relaunch")
    }

    func testMemberFixture() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-TestMember"]
        app.launch()
        defer { app.terminate() }
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        let logout = app.buttons["account.signOut"].firstMatch
        XCTAssertTrue(logout.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["account.menu"].firstMatch.exists)
        let cart = app.buttons["customer.cart"].firstMatch
        XCTAssertEqual(cart.value as? String,"3")
        XCTAssertFalse(app.buttons["auth.apple"].firstMatch.exists)
        XCTAssertFalse(app.buttons["auth.google"].firstMatch.exists)
        capture("07-Fixture-account")
        app.buttons["العربية"].firstMatch.tap()
        XCTAssertTrue(app.buttons["محفظتي"].firstMatch.waitForExistence(timeout: 8))
        capture("25-Member-Arabic")
        app.buttons["الإنجليزية"].firstMatch.tap()
        XCTAssertTrue(app.buttons["My wallet"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Orders and receipts"].firstMatch.exists)
        XCTAssertEqual(logout.label, "Sign out")
        capture("26-Member-English")
        resume(app)
        XCTAssertTrue(logout.waitForExistence(timeout: 8))
        XCTAssertEqual(cart.value as? String,"3")
        app.buttons["My tickets"].firstMatch.tap()
        let calendar = app.buttons["calendar.ticket"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        capture("08-Fixture-booked")
        account.tap()
        logout.tap()
        XCTAssertTrue(logout.waitForNonExistence(timeout: 14))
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
        defer { app.terminate() }
        openEvents(app)
        let event = app.buttons["event.details"].firstMatch
        guard event.waitForExistence(timeout: 22) else {
            capture("Catalog-unavailable")
            throw XCTSkip("Public catalog unavailable or empty")
        }
        event.tap()
        let add = app.buttons["calendar.event"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 50), "Public event metadata did not produce the calendar control")
        capture("10-Event")
        resume(app)
        XCTAssertTrue(add.waitForExistence(timeout: 25), "Add to Calendar unavailable after reopening event")
        continueAfterFailure = true
        capture("11-Event-resumed")
        Thread.sleep(forTimeInterval: 2)
        capture("14-Event-later")
        add.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 30), "Calendar cancel button unavailable")
        capture("12-Calendar-editor")
        cancel.tap()
        let discard = app.buttons["Discard Changes"].firstMatch
        if discard.waitForExistence(timeout: 12) { discard.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 25), "Add to Calendar unavailable after cancellation")
        XCTAssertFalse(app.staticTexts["You already added this event"].exists)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["event.details"].firstMatch.waitForExistence(timeout: 30), "No event card after closing the editor and event page")
    }
}
