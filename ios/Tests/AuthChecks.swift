import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct AuthChecks {
    static func main() throws {
        let handle = String(repeating: "ab", count: 32)
        let start = GoogleContract.api + "begin?handle=" + handle
        func initial(_ url: String, _ duration: Int = 600) -> URL? {
            GoogleContract.Start(handle: handle, start_url: url, expires_in: duration).destination
        }
        precondition(initial(start)?.absoluteString == start)
        precondition(initial(start, 0) == nil && initial(start, 601) == nil)
        precondition(initial(start + "&next=cart") == nil)
        precondition(initial(start.replacingOccurrences(of: "https:", with: "http:")) == nil)
        precondition(initial(start.replacingOccurrences(of: "elements.com.qa", with: "example.invalid")) == nil)
        precondition(initial(start.replacingOccurrences(of: handle, with: String(repeating: "c", count: 64))) == nil)
        precondition(!GoogleContract.token(handle.uppercased()) && !GoogleContract.token(handle + "f"))
        precondition(GoogleContract.accepts(URL(string: "elements-experience://google-return")))
        for callback in ["elements-experience://google-return?status=signed_in",
                         "elements-experience://google-return#signed_in", "elements-experience://other",
                         "elements-experience://google-return/extra", "https://google-return"] {
            precondition(!GoogleContract.accepts(URL(string: callback)))
        }
        precondition(!GoogleContract.accepts(nil))
        func confirmed(_ raw: String) throws -> Bool {
            try JSONDecoder().decode(GoogleContract.Finish.self, from: Data(raw.utf8)).confirmed
        }
        let responses: [(String, Bool)] = [
            (#"{"status":"pending"}"#, false), (#"{"status":"needs_profile"}"#, false),
            (#"{"status":"signed_in"}"#, false), (#"{"status":"signed_in","account":{"role":"host"}}"#, false),
            (#"{"status":"signed_in","account":{"role":"customer"}}"#, true)
        ]
        for (response, expected) in responses {
            let actual = try confirmed(response)
            precondition(actual == expected)
        }
        let url = URL(string: GoogleContract.api + "finish")!
        let name = "ee_ticketing_session"
        let expiry = "Expires=Thu, 01 Jan 2037 00:00:00 GMT; "
        let cookie = "\(name)=\(handle); Path=/events/; Secure; HttpOnly; \(expiry)SameSite=Lax"
        func valid(_ value: String) -> Bool {
            HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: url)
                .contains { GoogleContract.validCookie($0, name: name) }
        }
        precondition(valid(cookie))
        for attribute in ["Secure; ", "HttpOnly; ", expiry] {
            precondition(!valid(cookie.replacingOccurrences(of: attribute, with: "")))
        }
        precondition(!valid(cookie.replacingOccurrences(of: "Path=/events/", with: "Path=/")))
        precondition(!valid(cookie.replacingOccurrences(of: name, with: "ee_ticketing_guest_cart")))
        let previous = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": cookie], for: url)
        let newer = HTTPCookie.cookies(withResponseHeaderFields:
            ["Set-Cookie": cookie.replacingOccurrences(of: handle, with: String(repeating: "d", count: 64))], for: url)
        precondition(GoogleContract.canInstall(over: [], replacing: nil))
        precondition(GoogleContract.canInstall(over: previous, replacing: handle))
        precondition(!GoogleContract.canInstall(over: previous, replacing: nil))
        precondition(!GoogleContract.canInstall(over: newer, replacing: handle))
        precondition(!GoogleContract.canInstall(over: previous + newer, replacing: handle))
        print("OAuth start, strict callback, verified role, protected cookie and stale-session checks passed.")
    }
}
