import Foundation

@main
struct StateChecks {
    static func main() throws {
        for result in ["failed", "paid", "cancelled", "expired", "refunded", "refund_pending"] {
            precondition(CheckoutPresentation.resolve(result, userClosed: true, alreadyOffered: false) == .finished)
        }
        for result in ["pending", "checking", "canCancel"] {
            precondition(CheckoutPresentation.resolve(result, userClosed: false, alreadyOffered: false) == .wait)
        }
        precondition(CheckoutPresentation.resolve("canCancel", userClosed: true, alreadyOffered: false) == .askBeforeCancelling)
        precondition(CheckoutPresentation.resolve("canCancel", userClosed: true, alreadyOffered: true) == .wait)
        precondition(CheckoutPresentation.resolve(nil, userClosed: false, alreadyOffered: false) == .unavailable)
        precondition(CheckoutPresentation.resolve("success", userClosed: false, alreadyOffered: false) == .unavailable)
        precondition(CheckoutPresentation.interval(0) == 4 && CheckoutPresentation.interval(1000) == 30)
        func quantity(_ json: String) throws -> Int? {
            try JSONDecoder().decode(CartSummary.self, from: Data(json.utf8)).count
        }
        let fixtures: [(String, Int?)] = [
            (#"{"items":[]}"#, 0),
            (#"{"items":[{"quantity":3}]}"#, 3),
            (#"{"items":[{"quantity":12,"table_count":2},{"quantity":3}]}"#, 5),
            (#"{"items":[{"quantity":-1}]}"#, nil),
            (#"{"items":[{"quantity":101}]}"#, 101)
        ]
        for (json, expected) in fixtures {
            let total = try quantity(json)
            precondition(total == expected)
        }
        precondition(CartSummary.guestCount(in: #"<a data-ee-cart-count="8">"#) == 8)
        precondition(CartSummary.guestCount(in: #"<a data-ee-cart-count="unavailable">"#) == nil)
        let cart = LiveLinks.page("cart/")
        let event = LiveLinks.page("evening-1/")
        let hosted = URL(string:"https://api.skipcash.app/pay/4dc38b7f-aaae-4ca7-aa10-3a99924448a1")!
        var browser = BrowserRecovery(initial: event)
        browser.finish(event)
        precondition(browser.safePage == event)
        browser.navigate(cart, get: true)
        browser.finish(cart)
        precondition(browser.safePage == cart)
        browser.navigate(cart, get: false)
        browser.navigate(LiveLinks.page("cart-checkout/5/"), get: true)
        precondition(browser.submission == cart && !browser.mayGoBack)
        precondition(browser.safePage == LiveLinks.page("order-history/"))
        precondition(browser.beginPayment(hosted, approvedHost: "api.skipcash.app", origin: nil))
        precondition(!browser.beginPayment(hosted, approvedHost: "api.skipcash.app", origin: cart))
        browser.navigate(event, get: true)
        let status = browser.safePage
        precondition(status == LiveLinks.paymentStatus(approvedHost: "api.skipcash.app", for: hosted, from: cart))
        precondition(browser.takeReturn() == status && browser.takeReturn() == nil)
        browser.finish(status)
        precondition(browser.beginPayment(hosted, approvedHost: "api.skipcash.app", origin: status))
        precondition(browser.takeReturn() == status)
        browser.navigate(LiveLinks.page("wallet/"), get: false)
        precondition(!browser.beginPayment(hosted, approvedHost: "api.skipcash.app", origin: cart))
        precondition(browser.safePage == LiveLinks.page("wallet/"))
        browser.rejectPayment(from: nil)
        precondition(browser.submission == nil)
        let share = LiveLinks.page("table-share/" + String(repeating:"ab", count:32) + "/")
        precondition(browser.beginPayment(hosted, approvedHost: "api.skipcash.app", origin: share))
        precondition(browser.takeReturn() == share)
        let candidate = PendingCheckout(url: hosted, source: cart, submission: cart, generation: 5)
        precondition(!candidate.canValidate(active: false, generation: 5, submission: cart))
        precondition(candidate.canValidate(active: true, generation: 5, submission: cart))
        precondition(!candidate.canValidate(active: true, generation: 6, submission: cart))
        precondition(!candidate.canValidate(active: true, generation: 5, submission: nil))
        browser.navigate(cart, get: false)
        browser.rejectPayment(from: cart, candidate: hosted)
        precondition(browser.safePage == status && browser.submission == nil && !browser.mayGoBack)
        precondition(browser.takeReturn() == nil && LiveLinks.isCustomerPage(browser.safePage))
        browser.rejectPayment(from: share, candidate: hosted)
        precondition(browser.safePage == share && browser.takeReturn() == nil)
        for bad in ["invalid", "00000000-0000-0000-0000-000000000000",
                    hosted.lastPathComponent + "?success=1", hosted.lastPathComponent + "#paid"] {
            browser.navigate(cart, get: false)
            browser.rejectPayment(from: cart, candidate: URL(string: "https://checkout.example.org/pay/" + bad))
            precondition(browser.safePage == LiveLinks.page("order-history/"))
            precondition(browser.submission == nil && browser.awaitingReturn == nil && !browser.mayGoBack)
        }
        browser.rejectPayment(from: event, candidate: hosted)
        precondition(browser.safePage == LiveLinks.page("order-history/"))
        print("PASS cart units and empty state, safe recovery, duplicate handoff, retry, cancellation return, shared table, no transfer replay")
    }
}
