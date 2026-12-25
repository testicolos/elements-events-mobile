import Foundation

// Elements publishes the enabled gateway in the enforced CSP of its cart.
// Only accept the current server contract, never markup, report-only headers
// or an origin inferred from the link that we are about to open.
enum HostedCheckoutPolicy {
    static func published(on page: URL) -> Bool {
        LiveLinks.isCustomerPage(page) && page.path.range(
            of: #"^/events/(?:cart|(?:cart-checkout|booth-payment)/[1-9][0-9]*|table-share/[a-f0-9]{64})/?$"#,
            options: .regularExpression) != nil
    }

    static func approvedHost(on page: URL, header: String?) -> String? {
        guard published(on: page), let header, header.utf8.count <= 16384,
              !header.contains(","), !header.contains("\r"), !header.contains("\n") else { return nil }
        let policies = header.split(separator: ";").map { directive in
            directive.split(whereSeparator: { $0 == " " || $0 == "\t" })
        }.filter { $0.first?.lowercased() == "form-action" }
        guard policies.count == 1, let action = policies.first, action.count == 3,
              action[1] == "'self'", let target = URLComponents(string: String(action[2])),
              let host = target.host, String(action[2]) == "https://" + host + "/pay/",
              // Security allowlist only. Never construct a payment from this
              // name or accept an inactive, test or unrelated destination.
              host == "api.skipcash.app" else { return nil }
        return host
    }
}

enum LiveLinks {
    static let root = URL(string: "https://elements.com.qa/events/")!

    static func page(_ path: String) -> URL {
        root.appendingPathComponent(path)
    }

    static func localized(_ url: URL, arabic: Bool) -> URL {
        // Only the customer deletion form is allowed under /api by isCustomerPage.
        guard isCustomerPage(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var query = (parts.queryItems ?? []).filter { $0.name != "lang" }
        query.append(URLQueryItem(name: "lang", value: arabic ? "ar" : "en"))
        parts.queryItems = query
        return parts.url ?? url
    }

    private static func trusted(_ url: URL, host: String) -> URLComponents? {
        guard let parts = validatedHTTPS(url), parts.host == host else { return nil }
        return parts
    }

    private static func validatedHTTPS(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port == nil, !parts.percentEncodedPath.contains("%"),
              !parts.path.contains("//"), !parts.path.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return parts
    }

    static func isCustomerPage(_ url: URL) -> Bool {
        guard let path = trusted(url, host: "elements.com.qa")?.path,
              path == "/events" || path.hasPrefix("/events/") else { return false }
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if clean == "events/api/mobile/v1/account-deletion" { return true }
        if ["table-share", "table-split", "table-return", "wallet"].contains(where: {
            clean == "events/" + $0 || clean.hasPrefix("events/" + $0 + "/")
        }) {
            return path.range(of: #"^/events/(?:table-share/[a-f0-9]{64}|table-split/[1-9][0-9]*|table-return/[a-f0-9]{32}|wallet)/?$"#,
                              options: .regularExpression) != nil
        }
        return !["admin", "api", "webhooks", "event-check-in", "test-mail", "ticket-allocations",
                 "sign-in/google", "sign-in/apple"].contains { clean == "events/" + $0 || clean.hasPrefix("events/" + $0 + "/") }
    }

    static func isCatalog(_ url: URL) -> Bool {
        isCustomerPage(url) && ["/events", "/events/"].contains(url.path)
    }

    // An invitation is a bearer link. Only a complete Elements share link can be
    // opened from outside the app, never an organizer, gateway or return URL.
    static func invitation(_ value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^https://elements\.com\.qa/events/table-share/[a-f0-9]{64}/?(?:\?lang=(?:en|ar))?$"#,
                         options: .regularExpression) != nil,
              let url = URL(string: text), isCustomerPage(url) else { return nil }
        return url
    }

    static func isShareMessage(_ url: URL, from page: URL?) -> Bool {
        guard let page, isCustomerPage(page), page.path.hasPrefix("/events/table-split/"),
              let parts = trusted(url, host: "wa.me"), parts.path == "/", parts.fragment == nil,
              let items = parts.queryItems, items.count == 1, items[0].name == "text",
              let message = items[0].value, let line = message.split(separator: "\n").last else { return false }
        return invitation(String(line)) != nil
    }

    // A fresh GET can recover status without replaying a transfer or checkout.
    static func recoveryPage(for page: URL) -> URL {
        if isCustomerPage(page) {
            if page.path == "/events/wallet" || page.path == "/events/wallet/" { return self.page("wallet/") }
            if page.path.hasPrefix("/events/table-share/") || page.path.hasPrefix("/events/table-split/") {
                let path = String(page.path.dropFirst("/events/".count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return self.page(path + "/")
            }
        }
        return self.page("order-history/")
    }

    // The server returns an exact hosted payment URL. Never derive a payment
    // result from a success string, external redirect, or Safari dismissal.
    static func paymentStatus(approvedHost: String, for url: URL, from page: URL?) -> URL? {
        guard trusted(url, host: approvedHost) != nil,
              url.absoluteString == "https://" + approvedHost + url.path else { return nil }
        return checkoutRecoveryPage(for: url, from: page)
    }

    // Unverified redirects can supply only a well-formed reference for a
    // same-site status GET. Only paymentStatus may authorize a hosted sheet.
    static func checkoutRecoveryPage(for url: URL, from page: URL?) -> URL? {
        // A direct cart POST stays on /cart/. A declined card can retry from /payment-return/.
        guard let page, isCustomerPage(page),
              page.path.range(of: #"^/events/(?:cart|payment-return|table-share/[a-f0-9]{64}|(?:cart-checkout|booth-payment|event-checkout)/[1-9][0-9]*)/?$"#,
                              options: .regularExpression) != nil,
              let parts = validatedHTTPS(url), parts.query == nil, parts.fragment == nil,
              parts.path.hasPrefix("/pay/") else { return nil }
        let id = String(parts.path.dropFirst(5))
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id.lowercased(),
              id != "00000000-0000-0000-0000-000000000000" else { return nil }
        // A table contribution has no ordinary order receipt. Reopening this
        // share makes Elements verify its own provider reference for this payer.
        if page.path.hasPrefix("/events/table-share/") { return recoveryPage(for: page) }
        return URL(string: "https://elements.com.qa/events/payment-return/?id=" + id)
    }

    // A top-level return is only a wake-up signal. A declined card can
    // have a different UUID. Never forward the callback's query, status,
    // amount, account, URL or fragment to the authenticated customer view.
    static func endsHostedCheckout(_ target: URL, awaiting original: URL, topLevel: Bool) -> Bool {
        guard topLevel, let parts = trusted(target, host: "elements.com.qa"),
              parts.fragment == nil, isCustomerPage(original) else { return false }
        if returnID(original) != nil {
            return ["/events/payment-return/", "/events/payment-return"].contains(parts.path)
        }
        return original.path.hasPrefix("/events/table-share/") &&
            parts.path.range(of: #"^/events/table-return/[a-f0-9]{32}/?$"#, options: .regularExpression) != nil
    }

    // Only an Elements status page for the exact dismissed attempt may
    // trigger the native cancellation prompt. Keep the web controls intact.
    static func returnID(_ url: URL) -> UUID? {
        guard isCustomerPage(url), ["/events/payment-return", "/events/payment-return/"].contains(url.path),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, let query = parts.queryItems,
              query.allSatisfy({ $0.name == "id" || $0.name == "lang" }) else { return nil }
        let ids = query.filter { $0.name == "id" }
        guard ids.count == 1, let value = ids.first?.value,
              let id = UUID(uuidString: value), id.uuidString.lowercased() == value.lowercased(),
              value != "00000000-0000-0000-0000-000000000000" else { return nil }
        return id
    }

    static func external(_ url: URL) -> Bool {
        if trusted(url, host: "elements.com.qa") != nil {
            return ["/", "/privacy-policy", "/terms", "/get-in-touch", "/ar"].contains(url.path)
        }
        if trusted(url, host: "www.google.com") != nil {
            return url.path == "/maps/search" || url.path == "/maps/search/"
        }
        return ["tel:+97477771143", "mailto:info@elements.com.qa", "https://wa.me/97470544405"].contains(url.absoluteString)
    }
}
