import Foundation

@main
struct LinkChecks {
    static func main() {
        let cart = LiveLinks.page("cart-checkout/43/")
        let id = "ea7fc0ac-03d0-4204-8b7c-244d45ff10ae"
        let pay = "https://api.skipcash.app/pay/" + id
        let expected = "https://elements.com.qa/events/payment-return/?id=" + id
        let hosted = URL(string: pay)!
        let token = String(repeating: "ab12", count: 16)
        let share = LiveLinks.page("table-share/" + token + "/")
        let owner = LiveLinks.page("table-split/43/")
        let wallet = LiveLinks.page("wallet/")
        let callback = LiveLinks.page("table-return/" + String(token.prefix(32)) + "/")
        for page in [owner, wallet, callback] {
            precondition(LiveLinks.isCustomerPage(page))
            precondition(LiveLinks.invitation(page.absoluteString) == nil)
            precondition(LiveLinks.paymentStatus(for: hosted, from: page) == nil)
        }
        for page in [share, LiveLinks.localized(share, arabic: true), LiveLinks.localized(share, arabic: false)] {
            precondition(LiveLinks.invitation("  " + page.absoluteString + "\n") == page)
            precondition(LiveLinks.paymentStatus(for: hosted, from: page) == share)
        }
        precondition(LiveLinks.recoveryPage(for: LiveLinks.localized(owner, arabic: true)) == owner)
        precondition(LiveLinks.recoveryPage(for: LiveLinks.localized(wallet, arabic: true)) == wallet)
        precondition(LiveLinks.recoveryPage(for: cart) == LiveLinks.page("order-history/"))
        for path in ["table-share/", "table-share/" + token.uppercased(), "table-share/" + token + "a/",
                     "table-split/0", "table-split/1/edit", "table-return/" + token, "wallet/transfer"] {
            precondition(!LiveLinks.isCustomerPage(LiveLinks.page(path)))
        }
        for value in [share.absoluteString + "?next=https://example.org/", share.absoluteString + "#pay",
                      "http://elements.com.qa/events/table-share/" + token,
                      "https://user@elements.com.qa/events/table-share/" + token,
                      "https://elements.com.qa.example.org/events/table-share/" + token] {
            precondition(LiveLinks.invitation(value) == nil)
        }
        var whatsapp = URLComponents(string: "https://wa.me/")!
        whatsapp.queryItems = [URLQueryItem(name: "text", value: "حصتك\n" + share.absoluteString)]
        precondition(LiveLinks.isShareMessage(whatsapp.url!, from: owner))
        precondition(!LiveLinks.isShareMessage(whatsapp.url!, from: share))
        precondition(!LiveLinks.isShareMessage(whatsapp.url!, from: nil))
        whatsapp.queryItems = [URLQueryItem(name: "text", value: "https://example.org/")]
        precondition(!LiveLinks.isShareMessage(whatsapp.url!, from: owner))
        let retry = "payment-return/?id=665f1ffa-89a7-481e-bdb6-f2f4f7bb031c&lang=ar"
        for path in ["cart", "cart/", "cart/?back=%2Fevents%2F&lang=ar",
                     "payment-return", "payment-return/", retry,
                     "cart-checkout/43/", "booth-payment/22/", "event-checkout/1?lang=en"] {
            let page = URL(string: LiveLinks.root.absoluteString + path)!
            precondition(LiveLinks.paymentStatus(for: hosted, from: page)?.absoluteString == expected)
        }
        precondition(LiveLinks.paymentStatus(for: hosted, from: nil) == nil)
        for path in ["", "profile/", "booth-requests/", "cart/1", "cart-extra", "cart//",
                     "payment-return/1", "payment-returned", "cart-checkout/0", "booth-payment/22/edit",
                     "event-checkout/", "order-history/?next=/events/cart/"] {
            let page = URL(string: LiveLinks.root.absoluteString + path)!
            precondition(LiveLinks.paymentStatus(for: hosted, from: page) == nil)
        }
        for bad in ["http://elements.com.qa/events/cart/", "https://elements.com.qa.example.org/events/cart/",
                    "https://user@elements.com.qa/events/payment-return/", "https://elements.com.qa/events/c%61rt/"] {
            precondition(LiveLinks.paymentStatus(for: hosted, from: URL(string: bad)!) == nil)
        }
        for bad in [pay + "?return=other", pay + "#pay", pay + "/", pay + "x",
                    "https://api.skipcash.app/pay/00000000-0000-0000-0000-000000000000",
                    "https://skipcashtest.azurewebsites.net/pay/" + id, "http://api.skipcash.app/pay/" + id,
                    "https://api.skipcash.app.example.org/pay/" + id, "https://user@api.skipcash.app/pay/" + id] {
            precondition(LiveLinks.paymentStatus(for: URL(string: bad)!, from: cart) == nil)
            precondition(LiveLinks.paymentStatus(for: URL(string: bad)!, from: share) == nil)
            precondition(LiveLinks.paymentStatus(for: URL(string: bad)!, from: LiveLinks.page("cart/")) == nil)
        }
        for path in ["my-tickets/1", "profile/", "sign-in/", "a-show/tickets", "api/mobile/v1/account-deletion"] {
            precondition(LiveLinks.isCustomerPage(LiveLinks.page(path)))
        }
        for path in ["admin/", "api/mobile/v1/admin/login", "sign-in/google/", "event-check-in/"] {
            precondition(!LiveLinks.isCustomerPage(LiveLinks.page(path)))
        }
        for bad in ["https://elements.com.qa.example.org/events/", "https://elements.com.qa:8080/events/",
                    "https://user@elements.com.qa/events/", "https://elements.com.qa/events/%2e%2e/admin"] {
            precondition(!LiveLinks.isCustomerPage(URL(string: bad)!))
        }
        precondition(LiveLinks.localized(cart, arabic: true).query == "lang=ar")
        precondition(LiveLinks.external(URL(string: "https://www.google.com/maps/search/?api=1&query=Doha")!))
        let form = LiveLinks.page("api/mobile/v1/account-deletion")
        let ar = LiveLinks.localized(form, arabic: true)
        precondition(ar.query == "lang=ar" && LiveLinks.localized(ar, arabic: false).query == "lang=en")
        let api = LiveLinks.page("api/mobile/v1/tickets")
        precondition(LiveLinks.localized(api, arabic: true) == api)
        print("PASS customer routes, wallet, table links, sharing and hosted payment handoff")
    }
}
