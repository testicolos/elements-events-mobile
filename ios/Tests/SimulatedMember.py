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
replace('        let cookies = await webCookies()\n        return cookies.sorted', '''        if ProcessInfo.processInfo.arguments.contains("-TestMember") {
            return name == "ee_ticketing_session" ? fakeSession : nil
        }
        let cookies = await webCookies()
        return cookies.sorted''')
replace('        var request = input', r'''        if ProcessInfo.processInfo.arguments.contains("-TestMember") {
            let url = input.url!
            let json: String
            switch (input.httpMethod ?? "",url.path) {
            case ("GET","/events/api/mobile/v1/cart"):
                json = #"{"items":[{"quantity":2},{"quantity":6,"table_count":1}]}"#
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
