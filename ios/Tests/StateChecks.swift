import Foundation

@main
struct StateChecks {
    static func main() throws {
        for result in ["review", "failed", "paid", "cancelled", "expired", "refunded", "refund_pending"] {
            precondition(CheckoutPresentation.resolve(result, userClosed: true, alreadyOffered: false) == .finished)
        }
        for result in ["pending", "checking", "canCancel"] {
            precondition(CheckoutPresentation.resolve(result, userClosed: false, alreadyOffered: false) == .wait)
        }
        precondition(CheckoutPresentation.resolve("canCancel", userClosed: true, alreadyOffered: false) == .askBeforeCancelling)
        precondition(CheckoutPresentation.resolve("canCancel", userClosed: true, alreadyOffered: true) == .wait)
        precondition(CheckoutPresentation.resolve(nil, userClosed: false, alreadyOffered: false) == .unavailable)
        precondition(CheckoutPresentation.resolve("success", userClosed: false, alreadyOffered: false) == .unavailable)
        precondition(CheckoutPresentation.pollDelay(elapsed: .zero) == .seconds(1))
        precondition(CheckoutPresentation.pollDelay(elapsed: .milliseconds(350)) == .milliseconds(650))
        precondition(CheckoutPresentation.pollDelay(elapsed: .seconds(2)) == .zero)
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
        checkBoothDecisions()
        try checkBoothNotifications()
        let original = UUID()
        let document = URL(string: "https://elements.com.qa/events/payment-return/?id=" + original.uuidString)!
        for name in ["paid","failed","received","cancelled","expired","refunded","refund_pending"] {
            precondition(PaymentOutcome.verified(name, original: original, document: document)?.rawValue == name)
            precondition(PaymentOutcome.verified(name, original: UUID(), document: document) == nil)
            precondition(PaymentOutcome.verified(name, original: nil, document: document) == nil)
        }
        for invalid in ["pending", "checking", "review", "success", "unknown", "canCancel", ""] {
            precondition(PaymentOutcome.verified(invalid, original: original, document: document) == nil)
        }
        let forged = URL(string: document.absoluteString + "&status=paid")!
        precondition(PaymentOutcome.verified("paid", original: original, document: forged) == nil)
        precondition(PaymentOutcome.verified("paid", original: original, document: LiveLinks.page("sign-in/")) == nil)
        print("PASS native results require the stored attempt and a verified Elements result")
    }
}

private extension StateChecks {
    static func checkBoothNotifications() throws {
        let fixture = String(repeating: "a0", count: 32)
        for arabic in [false, true] {
            for enabled in [false, true] {
                let request = BoothRegistration.Request(token: fixture, arabic: arabic, enabled: enabled)
                let body = try JSONEncoder().encode(request)
                let parsed = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                precondition(parsed?.count == 3)
                precondition(parsed?["token"] as? String == fixture)
                precondition(parsed?["language"] as? String == (arabic ? "ar" : "en"))
                precondition(parsed?["enabled"] as? Bool == enabled)
            }
        }
        let member = "customer-A"
        let other = "customer-B"
        let removal = BoothRegistration.removal(member)
        for permission in [false, true] {
            for available in [false, true] {
                for saved in [nil, "", other, BoothRegistration.removal(other)] as [String?] {
                    precondition(BoothRegistration.resolve(saved, key: member,
                                                          authorized: permission, available: available) == .none)
                }
                precondition(BoothRegistration.resolve(removal, key: member,
                                                      authorized: permission, available: available) == .remove)
                let expected: BoothRegistration = !permission ? .remove : (available ? .register : .wait)
                precondition(BoothRegistration.resolve(member, key: member,
                                                      authorized: permission, available: available) == expected)
            }
        }
        var taps = BoothTaps()
        precondition(!taps.receive(id: "1", consent: nil))
        precondition(!taps.receive(id: "1", consent: removal))
        precondition(!taps.receive(id: "", consent: member))
        precondition(taps.receive(id: "1", consent: member))
        precondition(!taps.receive(id: "1", consent: member))
        precondition(taps.consume(for: member))
        precondition(!taps.consume(for: member))
        precondition(!taps.receive(id: "1", consent: member))
        precondition(taps.receive(id: "2", consent: member))
        precondition(!taps.consume(for: other))
        precondition(!taps.consume(for: member))
        precondition(taps.receive(id: "3", consent: member))
        precondition(!taps.consume(for: nil))
        precondition(!taps.consume(for: member))
        let accepted = BoothDecisions(accepted: [1], declined: [])
        let dismissed = BoothDismissal(count: 1, decisions: accepted)
        precondition(dismissed.covers(count: 1, decisions: accepted))
        precondition(dismissed.covers(count: 1, decisions: nil))
        precondition(!dismissed.covers(count: 1, decisions: BoothDecisions(accepted: [2], declined: [])))
        precondition(!dismissed.covers(count: 1, decisions: BoothDecisions(accepted: [], declined: [1])))
        precondition(!dismissed.covers(count: 2, decisions: nil))
        print("PASS booth permission, opt-out, capability, account, tap and dismissal policy")
    }

    static func checkBoothDecisions() {
        func row(_ id: String, _ status: String, marker: String? = nil) -> String {
            let unread = marker.map { " data-ee-approval-id=\"\($0)\"" } ?? ""
            return #"<li class="ee-card ee-order ee-order-history__order" data-order-id="\#(id)" data-booth-status="\#(status)"\#(unread)><div>طلبات الحجز</div></li>"#
        }
        let empty = BoothDecisions(accepted: [], declined: [])
        let states = ["approved", "awaiting-payment", "checking-payment", "paid", "declined", "rejected"]
        let mixed = states.enumerated().map { index, state in
            let id = String(index + 1)
            return row(id, state, marker: id)
        }.joined(separator: "\n")
        precondition(BoothDecisions.read("<ul>\(mixed)</ul>") ==
            BoothDecisions(accepted: [1, 2, 3, 4], declined: [5, 6]))
        for status in states {
            precondition(BoothDecisions.read(row("7", status)) == empty)
            precondition(BoothDecisions.read(row("7", status, marker: "77")) == empty)
        }
        for status in ["payment-declined", "failed", "expired", "payment-expired", "pending-payment",
                       "pending-approval", "pending-verification", "checking", "cancelled", "APPROVED", ""] {
            precondition(BoothDecisions.read(row("8", status, marker: "8")) == empty)
        }
        for id in ["", "0", "-1", "01", "1a", "1 2", "9223372036854775808"] {
            precondition(BoothDecisions.read(row(id, "approved", marker: id)) == empty)
        }
        let approved = row("62", "approved", marker: "62")
        let rejected = row("62", "rejected", marker: "62")
        let other = row("90", "rejected", marker: "90")
        for duplicate in [approved, rejected, row("62", "paid"), row("62", "declined", marker: "6")] {
            precondition(BoothDecisions.read(approved + other + duplicate) ==
                BoothDecisions(accepted: [], declined: [90]))
        }
        for invalid in [
            approved.replacingOccurrences(of: "<li ", with: "<section "),
            approved.replacingOccurrences(of: "ee-order-history__order", with: "unrelated"),
            approved.replacingOccurrences(of: "data-order-id=", with: "data-order-id=\"62\" data-order-id="),
            rejected.replacingOccurrences(of: "data-ee-approval-id=", with: "data-ee-approval-id=\"62\" data-ee-approval-id="),
            approved.replacingOccurrences(of: "data-booth-status=", with: "data-booth-status=\"rejected\" data-booth-status="),
            approved.replacingOccurrences(of: " data-ee-approval-id=", with: "><span data-ee-approval-id="),
            "<!--\(approved)--><script>\(rejected)</script><template>\(other)</template>",
            String(repeating: "x", count: 2_000_001) + approved,
            (1...26).map { row(String($0), "approved", marker: String($0)) }.joined()
        ] {
            precondition(BoothDecisions.read(invalid) == empty)
        }
        print("PASS unread booth decisions, matched IDs, status variants, duplicate and malformed rows, payment-only exclusions")
    }
}
