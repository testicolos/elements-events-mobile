"""Only used in the temporary test copy after compiling both deliverables."""
from pathlib import Path
import os
root = Path.cwd()
if root != Path(os.environ["ELEMENTS_TEMP_PROJECT"]).resolve():
    raise SystemExit('This fixture is for the disposable test project only')
source = root / 'ElementsCustomer/Tickets.swift'
text = source.read_text()
def replace(old, new):
    global text
    assert text.count(old) == 1, old
    text = text.replace(old, new)

replace('    static let web = URL(', '''    // The synthetic cookie is never installed into WKWebView or sent over the network.
    @MainActor private static var member = ProcessInfo.processInfo.arguments.contains("-TestMember")
    @MainActor private static var fixtureBoothReads = 0
    @MainActor private static var fakeSession: HTTPCookie? {
        guard member else { return nil }
        let value = String(repeating: "0", count: 64)
        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie":
            "ee_ticketing_session=\\(value); Path=/events/; Secure; HttpOnly; Max-Age=600"],
            for: LiveLinks.root).first
    }
    static let web = URL(''')
cookie_read = ('try ' if 'let cookies = try await webCookies()\n        return cookies.sorted' in text else '') + 'await webCookies()'
replace('        let cookies = ' + cookie_read + '\n        return cookies.sorted', '''        if ProcessInfo.processInfo.arguments.contains("-TestMember") {
            return name == "ee_ticketing_session" ? fakeSession : nil
        }
        let cookies = ''' + cookie_read + '''
        return cookies.sorted''')
replace('        var request = input', r'''        if ProcessInfo.processInfo.arguments.contains("-TestMember") {
            let url = input.url!
            let json: String
            switch (input.httpMethod ?? "",url.path) {
            case ("GET","/events/api/booth-approvals"), ("GET","/events/api/booth-approvals/"):
                let test = ProcessInfo.processInfo.arguments
                let unread = test.contains("-TestAccepted") || test.contains("-TestDeclined")
                // The service can go offline between dismissal and resume.
                // Simulator builds must never call APNs even when it is ready.
                fixtureBoothReads += 1
                if unread {
                    if fixtureBoothReads.isMultiple(of: 2) {
                        json = #"{"unread":1,"push_available":false}"#
                    } else {
                        json = #"{"unread":1,"push_available":true}"#
                    }
                } else { json = #"{"unread":0}"# }
            case ("GET","/events/booth-requests"), ("GET","/events/booth-requests/"):
                let state = ProcessInfo.processInfo.arguments.contains("-TestAccepted") ? "awaiting-payment" : "declined"
                json = #"<li class="ee-card ee-order ee-order-history__order" data-order-id="15" data-booth-status="\#(state)" data-ee-approval-id="15"></li>"#
            case ("GET","/events/api/mobile/v1/cart"):
                if ProcessInfo.processInfo.arguments.contains("-TestProfile") {
                    json = #"{"items":[{"quantity":2}]}"#
                } else if ProcessInfo.processInfo.arguments.contains("-TestCheckout") && UserDefaults.standard.bool(forKey: "fixture.paymentConfirmed") {
                    json = #"{"items":[]}"#
                } else {
                    json = #"{"items":[{"quantity":2},{"quantity":6,"table_count":1}]}"#
                }
            case ("GET","/events/api/mobile/v1/tickets"):
                json = #"{"tickets":[{"id":101,"title":"Doha evening","name":"General admission","date":"29 January 2027, 7:00 pm Doha time","venue":"Doha","status":"ready"}]}"#
            case ("POST","/events/api/mobile/v1/logout"):
                member = false
                json = #"{"success":true}"#
            default: throw TicketProblem.unavailable
            }
            return (Data(json.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        var request = input''')
source.write_text(text)

# Inline pages have no external resources. The hosted callback is a
# navigation intercepted by the real delegate with a deny-all fallback.
source = root / 'ElementsCustomer/EventBrowser.swift'
text = source.read_text()
replace('        return await CheckoutPolicyClient.currentHost()', '''        if fixture {
            return HostedCheckoutPolicy.approvedHost(on: LiveLinks.page("cart/"),
                header: "default-src 'self'; form-action 'self' https://api.skipcash.app/pay/")
        }
        return await CheckoutPolicyClient.currentHost()''')
replace('    private func start() {', r'''    let fixture = ProcessInfo.processInfo.arguments.contains("-TestCheckout")
    // Only this disposable app process remembers a failure across closing
    // the web screen and opening a fresh cart. Each test launches anew.
    private static var fixtureDeclined = false
    private var handoffs = 0
    private var reads = 0
    private var inlinePage: URL?
    private var fixturePaymentURL: URL {
        URL(string: "https://api.skipcash.app/pay/00000000-0000-4000-8000-00000000000\(handoffs)")!
    }
    private func renderFixture(_ url: URL) {
        if handoffs == 0 { UserDefaults.standard.removeObject(forKey: "fixture.paymentConfirmed") }
        let body: String
        if ProcessInfo.processInfo.arguments.contains("-TestProfile") {
            switch url.path {
            case "/events/profile":
                body = "<section style='margin-top:110px'><h1>My Profile</h1><p>Test member</p><p>Session active</p></section>"
            case "/events/cart":
                body = "<section style='margin-top:110px'><h1>Cart</h1><p>General Admission</p><p>2 × QAR 199</p><h2>QAR 398</h2></section>"
            default:
                body = "<h1>Unexpected route</h1>"
            }
        } else if url.path.contains("my-tickets"), handoffs == 3, UserDefaults.standard.bool(forKey: "fixture.paymentConfirmed") {
            body = "<h1>My tickets</h1><p>Test ticket available</p>"
        } else if url.path.contains("payment-return") {
            reads += 1
            if LiveLinks.returnID(url) != UUID(uuidString: fixturePaymentURL.lastPathComponent) {
                body = "<h1>Unexpected payment identity</h1>"
            } else if handoffs == 2 {
                Self.fixtureDeclined = true
                body = #"<section data-payment-result="failed"><h1>Payment failed</h1><a data-payment-retry href="checkout-fixture://open">Retry payment</a><form data-ee-checkout-cancel><button>Cancel unpaid checkout</button></form></section>"#
            } else if handoffs == 3 && reads > 4 {
                UserDefaults.standard.set(true, forKey: "fixture.paymentConfirmed")
                body = #"<section data-payment-result="paid"><h1>Payment successful</h1><p>One test ticket issued.</p></section>"#
            } else {
                body = """
                <section data-payment-result="checking"><h1>Checking payment</h1>
                <form method="post" action="/events/cart-checkout/1" data-ee-checkout-cancel
                  onsubmit="event.preventDefault();location.href='checkout-fixture://restored'">
                  <input type="hidden" name="outcome" value="cancel">
                  <input type="hidden" name="csrf" value="fixture">
                  <button>Return to cart</button>
                </form></section>
                """
            }
        } else if Self.fixtureDeclined && url.path == "/events/cart" {
            handoffs = 2
            body = "<h1>New cart</h1><p>Doha matinee</p><a href='checkout-fixture://open'>Open checkout</a>"
        } else {
            body = "<h1>" + (handoffs == 0 ? "Cart" : "Cart restored") + "</h1><p>Doha evening</p><a href='checkout-fixture://open'>Open checkout</a>"
        }
        inlinePage = url
        view.loadHTMLString("""
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
            <style>body{font:18px -apple-system;background:#121212;color:white;padding:24px}small{color:#bbb}a,button{display:block;color:white;background:#ba202c;padding:14px;border-radius:10px;text-align:center;font-size:17px;border:none}</style>
            <main class="ee-main"><small>OFFLINE TEST • No payment</small>\(body)</main>
            """, baseURL: url)
    }

    private func start() {''')
replace('        view.load(URLRequest(url: url,', '''        if fixture { renderFixture(url); return }
        view.load(URLRequest(url: url,''')
replace('        guard let url = action.request.url else { decisionHandler(.cancel); return }', r'''        guard var url = action.request.url else { decisionHandler(.cancel); return }
        if fixture {
            if let page = inlinePage, action.navigationType == .other,
               url.absoluteString == page.absoluteString || url.absoluteString == "about:blank" {
                inlinePage = nil
                decisionHandler(.allow) // WKWebView.loadHTMLString, no URLRequest
                return
            }
            if url.absoluteString == "checkout-fixture://restored", handoffs == 1 {
                decisionHandler(.cancel)
                Task { @MainActor in self.load(LiveLinks.page("cart/")) }
                return
            }
            guard url.absoluteString == "checkout-fixture://open", handoffs < 3 else {
                decisionHandler(.cancel)
                return
            }
            handoffs += 1
            reads = 0
            // Only a Swift value used by the real policy below. The WK request
            // always uses the non-network test scheme and is cancelled.
            url = fixturePaymentURL
        }''')
replace('        guard response.isForMainFrame else', '''        if fixture {
            // WebKit can wrap loadHTMLString(baseURL: https) in an HTTP
            // response. Restrict the synthetic document by type and URL.
            // The action delegate above rejects external navigation.
            guard let page = response.response.url, response.canShowMIMEType,
                  response.response.mimeType == "text/html",
                  LiveLinks.isCustomerPage(page) || page.absoluteString == "about:blank" else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
            return
        }
        guard response.isForMainFrame else''')
# Exercise the real isolated browser and callback policy. A different ID
# and a forged success flag must never select the attempt or the result.
load = '        web.load(URLRequest(url: payment.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))'
replace(load, '''        if ProcessInfo.processInfo.arguments.contains("-TestCheckout") {
            web.loadHTMLString("""
                <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'; style-src 'unsafe-inline'">
                <style>body{font:18px -apple-system;background:#121212;color:white;padding:24px}small{color:#bbb}a{display:block;color:white;background:#ba202c;padding:14px;border-radius:10px;text-align:center}</style>
                <main><small>OFFLINE TEST • No payment</small><h1>Hosted checkout</h1>
                <p>No card or provider connection.</p>
                <a href="https://elements.com.qa/events/payment-return/?paymentId=00000000-0000-4000-8000-000000000099&amp;status=success">Simulate return</a></main>
                """, baseURL: nil)
        } else {
    ''' + load + '''
        }''')
marker = '        // Bank and 3DS pages may open a secure popup.'
replace(marker, '''        if ProcessInfo.processInfo.arguments.contains("-TestCheckout") {
            decisionHandler(target.absoluteString == "about:blank" ? .allow : .cancel)
            return
        }
''' + marker)
source.write_text(text)


# Substitute the catalogue response in the disposable UI test copy only.
# Exercise the real scheduling, parser and view with the production interval.
source = root / 'ElementsCustomer/Catalog.swift'
text = source.read_text()
marker = '    @MainActor private func refresh(automatic: Bool = false) async {'
replace(marker, '''    @State private var sampleReads = 0

    @MainActor private func readCatalog() async throws -> [CatalogEvent] {
        guard ProcessInfo.processInfo.arguments.contains("-TestAdminPublish") else {
            return try await CatalogPage.load(arabic: arabic)
        }
        sampleReads += 1
        let current = #"<article class="ee-event-card"><a href="/events/example-one"><time datetime="2028-02-02T19:00:00+03:00"></time><h3 class="ee-event-card__title">Evening concert</h3><span class="ee-event-card__price">QAR 199</span></a></article>"#
        let added = #"<article class="ee-event-card"><a href="/events/example-two"><time datetime="2028-02-01T18:00:00+03:00"></time><h3 class="ee-event-card__title">New exhibition</h3><span class="ee-event-card__price">Free entry</span></a></article>"#
        let response = sampleReads == 1 ? current : added + current.replacingOccurrences(of: "QAR 199", with: "Sold out")
        return try await CatalogPage.load(arabic: arabic) { _ in response }
    }

''' + marker)
replace('            let fresh = try await CatalogPage.load(arabic: arabic)',
        '            let fresh = try await readCatalog()')
source.write_text(text)


# Hold the initial artwork in the disposable simulator copy for a capture.
# The release build uses the normal 650ms hold and contains no argument.
source = root / 'ElementsCustomer/LaunchCurtain.swift'
text = source.read_text()
replace('try await Task.sleep(for: .milliseconds(650))',
        'try await Task.sleep(for: .milliseconds(ProcessInfo.processInfo.arguments.contains("-TestCurtain") ? 12500 : 650))')
source.write_text(text)
