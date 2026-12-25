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

# The test page contains no external links or resources. Even if submit
# handling fails the CSP forbids any actual form submission.
source = root / 'ElementsCustomer/EventBrowser.swift'
text = source.read_text()
replace('        return await CheckoutPolicyClient.currentHost()', '''        if fixture {
            return HostedCheckoutPolicy.approvedHost(on: LiveLinks.page("cart/"),
                header: "default-src 'self'; form-action 'self' https://api.skipcash.app/pay/")
        }
        return await CheckoutPolicyClient.currentHost()''')
replace('    private func start() {', r'''    let fixture = ProcessInfo.processInfo.arguments.contains("-TestCheckout")
    private var handoffs = 0
    private var reads = 0
    private var inlinePage: URL?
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
        } else if url.path.contains("payment-return") {
            reads += 1
            if handoffs == 2 {
                body = #"<section data-payment-result="failed"><h1>Payment failed</h1><a href="checkout-fixture://open">Retry payment</a></section>"#
            } else if handoffs == 3 && reads > 1 {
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
            if let page = inlinePage, action.navigationType == .other, action.request.httpMethod == "GET",
               url == page || url.absoluteString == "about:blank" {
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
            url = URL(string: "https://api.skipcash.app/pay/00000000-0000-4000-8000-00000000000\(handoffs)")!
        }''')
replace('        guard response.isForMainFrame else', '''        if fixture { decisionHandler(response.response is HTTPURLResponse ? .cancel : .allow); return }
        guard response.isForMainFrame else''')
replace('                PaymentBrowser(payment: payment, presented: $browser.payment).ignoresSafeArea(edges: .bottom)', '''                if browser.fixture {
                    Spacer()
                    Text("Offline checkout fixture").font(.headline)
                    Text("No funds, card or provider connection.").font(.footnote)
                    Button("Fixture Done") { browser.payment = nil }.buttonStyle(.borderedProminent)
                    Spacer()
                } else {
                    PaymentBrowser(payment: payment, presented: $browser.payment).ignoresSafeArea(edges: .bottom)
                }''')
source.write_text(text)
