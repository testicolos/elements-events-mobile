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

// Only the first-party result document for this exact hosted attempt
// may drive the native screen. An unrelated order in history stays on web.
enum PaymentOutcome: String, Equatable, Sendable {
    case paid, received, failed, cancelled, expired, refunded
    case refundPending = "refund_pending"

    static func verified(_ state: String?, original: UUID?, document: URL) -> PaymentOutcome? {
        guard let original, LiveLinks.returnID(document) == original, let state else { return nil }
        return PaymentOutcome(rawValue: state)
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
        // A review must display the server's instructions, never a success badge.
        case "review", "failed", "paid", "received", "cancelled", "expired", "refunded", "refund_pending": return .finished
        default: return .unavailable
        }
    }

    // Start at most one authenticated status GET per second. Slow requests
    // finish before another can start, with no backlog of missed polls.
    static func pollDelay(elapsed: Duration) -> Duration {
        max(.zero, .seconds(1) - elapsed)
    }
}

// Read only the current booth list's server-rendered row attributes. The
// unread marker distinguishes a staff decision from payment status alone.
struct BoothDecisions: Equatable, Sendable {
    let accepted: Set<Int>
    let declined: Set<Int>

    static func read(_ html: String) -> BoothDecisions {
        let empty = BoothDecisions(accepted: [], declined: [])
        guard html.utf8.count <= 2_000_000 else { return empty }
        let inert = #"(?is)<!--.*?(?:-->|\z)|<(script|style|template|textarea)\b.*?(?:</\1\s*>|\z)"#
        let text = html.replacingOccurrences(of: inert, with: " ", options: .regularExpression) as NSString
        // Capture the order even on a seen or malformed row. Any repeated
        // order is ambiguous. Only an exact, matching marker supplies a state.
        let pattern = #"<li class="ee-card ee-order ee-order-history__order" data-order-id="([1-9][0-9]{0,18})"(?: data-booth-status="([a-z-]{1,32})" data-ee-approval-id="\1">|[^<>]{0,192}>)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return empty }
        let rows = expression.matches(in: text as String, range: NSRange(location: 0, length: text.length))
        guard rows.count <= 25 else { return empty }
        var seen = Set<Int>()
        var accepted = Set<Int>()
        var declined = Set<Int>()
        for row in rows {
            guard let id = Int(text.substring(with: row.range(at: 1))) else { continue }
            guard seen.insert(id).inserted else {
                accepted.remove(id)
                declined.remove(id)
                continue
            }
            let status = row.range(at: 2)
            guard status.location != NSNotFound else { continue }
            switch text.substring(with: status) {
            case "approved", "awaiting-payment", "checking-payment", "paid": accepted.insert(id)
            case "declined", "rejected": declined.insert(id)
            default: break
            }
        }
        return BoothDecisions(accepted: accepted, declined: declined)
    }
}

// The stored preference is a one-way session digest. A pending removal
// must never turn back into consent if the user changes iOS Settings.
enum BoothRegistration: Equatable {
    case none, wait, register, remove

    // Keep the three-field wire format used by the existing iPhone app.
    struct Request: Encodable {
        let token: String
        let language: String
        let enabled: Bool

        init(token: String, arabic: Bool, enabled: Bool) {
            self.token = token
            self.language = arabic ? "ar" : "en"
            self.enabled = enabled
        }
    }

    // A colon cannot occur in a base64 session digest.
    static func removal(_ key: String) -> String { "remove:" + key }
    static func removing(_ value: String?) -> Bool { value?.hasPrefix("remove:") == true }

    static func resolve(_ stored: String?, key: String, authorized: Bool, available: Bool) -> Self {
        if stored == removal(key) { return .remove }
        guard stored == key else { return .none }
        guard authorized else { return .remove }
        return available ? .register : .wait
    }
}

// A notification may arrive before the session is restored. Consume it once,
// only after a fresh authenticated inbox read for that same opt-in.
struct BoothTaps {
    private var pending: String?
    private var recent: [String] = []

    mutating func receive(id: String, consent: String?) -> Bool {
        guard let consent, !consent.isEmpty, !BoothRegistration.removing(consent),
              !id.isEmpty, !recent.contains(id) else { return false }
        if recent.count >= 32 { recent.removeFirst() }
        recent.append(id)
        pending = consent
        return true
    }

    mutating func consume(for consent: String?) -> Bool {
        defer { pending = nil }
        return pending != nil && pending == consent
    }
}

struct BoothDismissal {
    let count: Int
    let decisions: BoothDecisions?

    func covers(count: Int, decisions: BoothDecisions?) -> Bool {
        // A change in worker availability or a temporary details outage is
        // not a new decision. Different known order IDs always surface.
        self.count == count && (decisions == nil || self.decisions == decisions)
    }
}
