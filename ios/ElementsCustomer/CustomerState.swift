import Foundation

// Only the inventory units used by the site's cart icon. A table is a unit,
// independently of how many guests are admitted on its tickets.
struct CartSummary: Decodable {
    struct Item: Decodable {
        let quantity: Int
        let table_count: Int?
    }
    let items: [Item]
    var count: Int? {
        var total = 0
        for line in items {
            let value = line.table_count ?? line.quantity
            guard value >= 0, value <= 1_000_000 - total else { return nil }
            total += value
        }
        return total
    }

    static func guestCount(in html: String) -> Int? {
        guard let range = html.range(of: #"data-ee-cart-count="[0-9]{1,7}""#, options: .regularExpression) else { return nil }
        return Int(html[range].filter(\.isNumber))
    }
}

struct PendingCheckout: Equatable {
    let url: URL
    let source: URL
    let submission: URL?
    let generation: Int

    func canValidate(active: Bool, generation: Int, submission: URL?) -> Bool {
        active && generation == self.generation && submission == self.submission
    }
}

struct BrowserRecovery {
    private(set) var safePage: URL
    private(set) var submission: URL?
    private(set) var awaitingReturn: URL?
    private(set) var mayGoBack = true

    init(initial: URL) { safePage = initial }

    mutating func navigate(_ url: URL, get: Bool) {
        guard LiveLinks.isCustomerPage(url), awaitingReturn == nil else { return }
        if !get {
            submission = url
            mayGoBack = false
            safePage = LiveLinks.recoveryPage(for: url)
        } else if submission == nil {
            safePage = url
        }
    }

    mutating func finish(_ url: URL?) {
        defer { submission = nil }
        guard awaitingReturn == nil, let url, LiveLinks.isCustomerPage(url) else { return }
        // A redirect may commit a safe GET. Never restore a posted document
        // by submitting it again, even if the back-forward cache offers it.
        if submission == nil || url.path != submission?.path { safePage = url }
    }

    mutating func beginPayment(_ url: URL, approvedHost: String, origin: URL?) -> Bool {
        guard awaitingReturn == nil,
              let status = LiveLinks.paymentStatus(approvedHost: approvedHost, for: url, from: submission ?? origin) else { return false }
        awaitingReturn = status
        safePage = status
        submission = nil
        mayGoBack = false
        return true
    }

    mutating func takeReturn() -> URL? {
        defer { awaitingReturn = nil }
        return awaitingReturn
    }

    mutating func reset(to page: URL) {
        guard awaitingReturn == nil, LiveLinks.isCustomerPage(page) else { return }
        submission = nil
        safePage = page
        mayGoBack = false
    }

    mutating func rejectPayment(from origin: URL?, candidate: URL? = nil) {
        guard awaitingReturn == nil else { return }
        let source = submission ?? origin ?? LiveLinks.root
        let status = candidate.flatMap { LiveLinks.checkoutRecoveryPage(for: $0, from: source) }
        reset(to: status ?? LiveLinks.recoveryPage(for: source))
    }
}

// A gateway redirect never supplies proof. The state comes from the
// authenticated Elements result document for the original attempt.
enum CheckoutPresentation: Equatable {
    case wait, askBeforeCancelling, finished, unavailable

    static func resolve(_ state: String?, userClosed: Bool, alreadyOffered: Bool) -> Self {
        switch state {
        case "canCancel" where userClosed && !alreadyOffered: return .askBeforeCancelling
        case "checking", "pending", "canCancel": return .wait
        case "failed", "paid", "cancelled", "expired", "refunded", "refund_pending": return .finished
        default: return .unavailable
        }
    }

    static func interval(_ index: Int) -> Int {
        [4, 6, 10, 15, 20, 30][min(max(index, 0), 5)]
    }
}
