import SwiftUI
import CryptoKit
import UserNotifications
import WebKit
import CoreImage.CIFilterBuiltins

// A stopped WebKit network process must not leave tickets spinning or the
// whole app disabled during sign out. Missing responses are not empty jars.
// A late completion after a timeout is ignored on the same actor.
@MainActor
private final class CookieOperation<Value> {
    private var continuation: CheckedContinuation<Value, Error>?

    func run(_ start: (@escaping (Value) -> Void) -> Void) async throws -> Value {
        try await withCheckedThrowingContinuation { done in
            continuation = done
            let deadline = Task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { self.finish(.failure(TicketProblem.unavailable)) }
            }
            start { value in
                deadline.cancel()
                self.finish(.success(value))
            }
        }
    }

    private func finish(_ result: Result<Value, Error>) {
        let done = continuation
        continuation = nil
        done?.resume(with: result)
    }
}

// WebKit's completion handlers are optional. Explicitly wait for the store's
// callback rather than returning as soon as a write or deletion is queued.
extension WKHTTPCookieStore {
    // Keep a single owner for the observed cookie store, even before the first
    // booking page opens and while a web sheet is being dismissed.
    @MainActor static let customerData = WKWebsiteDataStore.default()
    @MainActor static let customer = customerData.httpCookieStore

    @MainActor func elementsCookies() async throws -> [HTTPCookie] {
        try await CookieOperation<[HTTPCookie]>().run { reply in getAllCookies { reply($0) } }
    }

    @MainActor func installElementsCookie(_ cookie: HTTPCookie) async throws {
        try await CookieOperation<Void>().run { reply in setCookie(cookie) { reply(()) } }
    }
}

private struct MemberTicket: Decodable, Identifiable, Equatable {
    let id: Int
    let title, name, date, venue, status: String

    var details: URL { URL(string: "https://elements.com.qa/events/my-tickets/\(id)")! }

    func dateText(_ arabic: Bool) -> String {
        guard arabic, date.hasSuffix(" Doha time") else { return date }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Asia/Qatar")
        format.dateFormat = "d MMMM yyyy, h:mm a 'Doha time'"
        guard let value = format.date(from: date) else { return date }
        format.locale = Locale(identifier: "ar_QA")
        format.dateFormat = "d MMMM yyyy، h:mm a"
        return format.string(from: value) + " بتوقيت الدوحة"
    }
}

private struct TicketListResponse: Decodable {
    let tickets: [MemberTicket]
}

private struct AdmissionResponse: Decodable {
    let id: Int
    let status: String
    let payload: String?
    let remaining: Int

    // Encode the server-issued pass exactly. The app never creates or signs a ticket.
    func symbol() -> CGImage? {
        guard status == "ready", remaining > 0, let payload,
              payload.hasPrefix("ee3.\(id)."),
              payload.range(of: #"\Aee3\.[1-9][0-9]{0,18}\.[a-f0-9]{32}\z"#,
                            options: .regularExpression) != nil else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(payload.utf8)
        generator.correctionLevel = "M"
        guard let output = generator.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

private enum TicketProblem: Error {
    case signIn, unavailable
}

@MainActor
final class CustomerSession: NSObject, ObservableObject, WKHTTPCookieStoreObserver {
    @Published private(set) var signedIn = false
    @Published private(set) var signingOut = false
    @Published private(set) var cartCount = 0
    private var revision = 0
    private var cartRevision = 0
    @Published private(set) var booths = BoothInbox()
    @Published private(set) var identity = UUID()
    private var verifiedSession: String? {
        didSet {
            guard oldValue != verifiedSession else { return }
            if oldValue != nil { clearBoothRegistration() }
            identity = UUID()
            booths = BoothInbox()
        }
    }

    private func clearBoothRegistration() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UserDefaults.standard.removeObject(forKey: BoothPush.preference)
        if BoothPush.configured { UIApplication.shared.unregisterForRemoteNotifications() }
    }

    private func reconcileStoredConsent() {
        // On a cold launch oldValue is nil, even if WebKit has replaced or
        // expired the previous login. Do not transfer that login's preference.
        guard let stored = UserDefaults.standard.string(forKey: BoothPush.preference) else { return }
        if let key = boothConsentKey, stored == key || stored == BoothRegistration.removal(key) { return }
        clearBoothRegistration()
    }

    // Remember explicit push consent across launches of this session only.
    // Do not persist a session cookie or an APNs token in app preferences.
    var boothConsentKey: String? {
        guard signedIn, !signingOut, let verifiedSession else { return nil }
        return Data(SHA256.hash(data: Data(("booth-opt-in/" + verifiedSession).utf8))).base64EncodedString()
    }

    @discardableResult
    func refreshBooths() async -> Bool {
        guard let expected = verifiedSession, signedIn, !signingOut else { return false }
        let account = identity
        do {
            guard let cookie = try await TicketTransport.sessionCookie(), cookie.value == expected else { return false }
            let inbox = try await TicketTransport.boothInbox(cookie)
            let current = try await TicketTransport.sessionCookie()
            guard !Task.isCancelled, account == identity, signedIn, !signingOut,
                  current?.value == expected else { return false }
            if booths != inbox { booths = inbox }
            return true
        } catch TicketProblem.signIn {
            guard account == identity, !Task.isCancelled else { return false }
            booths = BoothInbox()
        } catch { /* A transient error is not an acknowledgement. */ }
        return false
    }

    func registerBoothAlerts(token: String, arabic: Bool, enabled: Bool, account: UUID) async throws {
        guard signedIn, !signingOut, (booths.pushAvailable || !enabled),
              let cookie = try await TicketTransport.sessionCookie(), identity == account,
              cookie.value == verifiedSession, !signingOut else { throw TicketProblem.signIn }
        try Task.checkCancellation()
        try await TicketTransport.registerBoothAlerts(cookie, token: token, arabic: arabic, enabled: enabled)
        let current = try await TicketTransport.sessionCookie()
        guard current?.value == cookie.value, identity == account, !signingOut else { throw TicketProblem.signIn }
    }
    private var observerTask: Task<Void, Never>?
    // Start WebKit's networking process for a cold launch into native
    // tickets. Never navigate, fetch a page or send a cookie here.
    private var bootstrap: WKWebView?

    override init() {
        super.init()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKHTTPCookieStore.customerData
        bootstrap = WKWebView(frame: .zero, configuration: config)
        WKHTTPCookieStore.customer.add(self)
        WKHTTPCookieStore.customer.getAllCookies { [weak self] _ in self?.bootstrap = nil }
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            guard let self, !self.signingOut else { return }
            self.observerTask?.cancel()
            self.observerTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { await self?.refresh() }
            }
        }
    }

    func observeCart(_ value: Int) {
        guard !signingOut, (0...1_000_000).contains(value) else { return }
        cartRevision &+= 1
        cartCount = value
    }

    func refresh() async {
        guard !signingOut else { return }
        revision &+= 1
        let current = revision
        let badge = cartRevision
        let cookie: HTTPCookie?
        do { cookie = try await TicketTransport.sessionCookie() }
        catch { return }
        guard current == revision, !Task.isCancelled else { return }
        if cookie?.value != verifiedSession {
            signedIn = false
            verifiedSession = nil
        }
        if let cookie {
            do {
                let count = try await TicketTransport.cartCount(cookie)
                let latest = try await TicketTransport.sessionCookie()
                guard current == revision, !Task.isCancelled, latest?.value == cookie.value else { return }
                verifiedSession = cookie.value
                signedIn = true
                reconcileStoredConsent()
                if let count, badge == cartRevision { cartCount = count }
                return
            } catch TicketProblem.signIn {
                guard current == revision, !Task.isCancelled else { return }
                signedIn = false
                verifiedSession = nil
            } catch {
                // Network failure does not prove the account has logged out.
                return
            }
        } else {
            signedIn = false
        }
        reconcileStoredConsent()
        let guestCount = try? await TicketTransport.guestCart()
        guard current == revision, !Task.isCancelled, badge == cartRevision else { return }
        if let guestCount { cartCount = guestCount }
    }

    func signOut(push: BoothPush, arabic: Bool) async throws {
        guard !signingOut else { throw TicketProblem.unavailable }
        let account = identity
        let token = push.tokenForSignOut(key: boothConsentKey)
        signingOut = true
        observerTask?.cancel()
        revision &+= 1
        defer { signingOut = false }
        if let cookie = try await TicketTransport.sessionCookie() {
            guard cookie.value == verifiedSession, account == identity else { throw TicketProblem.signIn }
            // Never wait on the notification service to log out. Server logout
            // must also remove this session's binding, including concurrent writes.
            if let token {
                Task { @MainActor in
                    try? await TicketTransport.registerBoothAlerts(cookie, token: token, arabic: arabic, enabled: false)
                    if account == self.identity { push.invalidateRegistration() }
                }
            }
            try await TicketTransport.signOut(cookie)
        }
        verifiedSession = nil
        cartCount = 0
        signedIn = false
    }
}

// No redirects, shared cookie jar, credentials, disk cache, or URL input from web content.
private final class TicketTransport: NSObject, URLSessionTaskDelegate {
    static let web = URL(string: "https://elements.com.qa/events/my-tickets/")!
    static let orders = URL(string: "https://elements.com.qa/events/order-history/")!

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    @MainActor
    private static func webCookies() async throws -> [HTTPCookie] {
        try await WKHTTPCookieStore.customer.elementsCookies()
    }

    @MainActor
    static func sessionCookie(named name: String = "ee_ticketing_session") async throws -> HTTPCookie? {
        let cookies = try await webCookies()
        return cookies.sorted { $0.path.count > $1.path.count }.first(where: {
            $0.name == name && ["elements.com.qa", ".elements.com.qa"].contains($0.domain.lowercased())
                && ["/events/", "/events", "/"].contains($0.path) && $0.isSecure && $0.isHTTPOnly
                && ($0.expiresDate ?? .distantFuture) > Date()
                && $0.value.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil
        })
    }

    private struct AccountResponse: Decodable {
        struct Account: Decodable { let role: String }
        let account: Account
    }

    // /cart is authenticated and customer-only. If a cart quote cannot be
    // computed (e.g. sold out), check the account independently.
    @MainActor
    static func cartCount(_ cookie: HTTPCookie) async throws -> Int? {
        let cart = URLRequest(url: LiveLinks.page("api/mobile/v1/cart"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, http) = try await send(cart, cookie: cookie)
        if [401,403].contains(http.statusCode) { throw TicketProblem.signIn }
        if http.statusCode == 200, let summary = try? JSONDecoder().decode(CartSummary.self, from: data) {
            return summary.count
        }
        let account = URLRequest(url: LiveLinks.page("api/mobile/v1/account"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (details, response) = try await send(account, cookie: cookie)
        if [401,403].contains(response.statusCode) { throw TicketProblem.signIn }
        guard response.statusCode == 200 else { throw TicketProblem.unavailable }
        let role = try JSONDecoder().decode(AccountResponse.self, from: details).account.role
        guard role == "customer" else { throw TicketProblem.signIn }
        return nil
    }

    @MainActor
    static func guestCart() async throws -> Int {
        guard let cookie = try await sessionCookie(named: "ee_ticketing_guest_cart") else { return 0 }
        let request = URLRequest(url: LiveLinks.root, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await send(request, cookie: cookie, mime: "text/html")
        guard response.statusCode == 200, data.count <= 4_000_000,
              let count = CartSummary.guestCount(in: String(decoding: data, as: UTF8.self)) else { throw TicketProblem.unavailable }
        return count
    }

    private struct ApprovalCount: Decodable {
        let unread: Int
        let push_available: Bool?
    }

    @MainActor
    static func boothInbox(_ cookie: HTTPCookie) async throws -> BoothInbox {
        let url = URL(string: "https://elements.com.qa/events/api/booth-approvals/?ios=1")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, http) = try await send(request, cookie: cookie)
        try Task.checkCancellation()
        if [401, 403].contains(http.statusCode) { throw TicketProblem.signIn }
        guard http.statusCode == 200, data.count <= 8192 else { throw TicketProblem.unavailable }
        let count = try JSONDecoder().decode(ApprovalCount.self, from: data)
        guard (0...1_000_000).contains(count.unread) else { throw TicketProblem.unavailable }
        var inbox = BoothInbox(count: count.unread, pushAvailable: count.push_available == true)
        guard count.unread > 0 else { return inbox }
        // The mobile checkout API also calls a failed card "declined".
        // Only the authenticated list marks unread staff reviews. Read text,
        // without running its acknowledgement script or sending a seen POST.
        let list = URLRequest(url: LiveLinks.page("booth-requests/"),
                              cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // Preserve the private unread signal if the details are unavailable.
        guard let (page, response) = try? await send(list, cookie: cookie, mime: "text/html") else {
            try Task.checkCancellation()
            return inbox
        }
        try Task.checkCancellation()
        if [401, 403].contains(response.statusCode) { throw TicketProblem.signIn }
        if response.statusCode == 200, page.count <= 2_000_000, let text = String(data: page, encoding: .utf8) {
            let decisions = BoothDecisions.read(text)
            if decisions.accepted.count + decisions.declined.count == count.unread {
                inbox.decisions = decisions
            }
        }
        return inbox
    }

    private struct RegistrationReply: Decodable { let success: Bool }

    @MainActor
    static func registerBoothAlerts(_ cookie: HTTPCookie, token: String, arabic: Bool, enabled: Bool) async throws {
        let url = LiveLinks.page("api/mobile/v1/booth-notifications")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Elements-Booth")
        let body = BoothRegistration.Request(token: token, arabic: arabic, enabled: enabled)
        request.httpBody = try JSONEncoder().encode(body)
        let (data, http) = try await send(request, cookie: cookie)
        guard http.statusCode == 200, data.count <= 8192,
              try JSONDecoder().decode(RegistrationReply.self, from: data).success else { throw TicketProblem.unavailable }
    }

    private struct LogoutResponse: Decodable {
        let success: Bool?
        let code: String?
    }

    @MainActor
    static func signOut(_ cookie: HTTPCookie) async throws {
        let url = LiveLinks.page("api/mobile/v1/logout")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        let (data, http) = try await send(request, cookie: cookie)
        let reply = try JSONDecoder().decode(LogoutResponse.self, from: data)
        guard (http.statusCode == 200 && reply.success == true)
            || (http.statusCode == 401 && reply.code == "sign_in_required") else { throw TicketProblem.unavailable }

        // The ephemeral request cannot apply the server's cookie expiry to WebKit.
        // Never erase a newer sign-in or the user's language and consent choices.
        let store = WKHTTPCookieStore.customer
        // The server already revoked this session. A stalled local cleanup
        // must not keep private views on screen or affect another identity.
        guard let cookies = try? await webCookies() else { return }
        let scoped = cookies.filter { $0.domain == cookie.domain && $0.path == cookie.path && $0.isSecure && $0.isHTTPOnly }
        guard !scoped.contains(where: { $0.name == cookie.name && $0.value != cookie.value }) else {
            throw TicketProblem.unavailable
        }
        guard scoped.contains(where: { $0.name == cookie.name && $0.value == cookie.value }) else { return }
        for item in scoped where item.name == cookie.name || item.name == "ee_ticketing_csrf" {
            try? await CookieOperation<Void>().run { reply in store.delete(item) { reply(()) } }
        }
    }

    @MainActor
    static func fetch<T: Decodable>(_ result: T.Type, ticket: Int? = nil, arabic: Bool = false) async throws -> T {
        guard let cookie = try await sessionCookie() else { throw TicketProblem.signIn }
        try Task.checkCancellation()
        let suffix = ticket.map { "/\($0)/qr" } ?? (arabic ? "?lang=ar" : "")
        let url = URL(string: "https://elements.com.qa/events/api/mobile/v1/tickets" + suffix)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        let (data, http) = try await send(request, cookie: cookie)
        try Task.checkCancellation()
        if [401, 403].contains(http.statusCode) { throw TicketProblem.signIn }
        guard http.statusCode == 200 else { throw TicketProblem.unavailable }
        // A successful response might belong to the previous account.
        guard try await sessionCookie()?.value == cookie.value else { throw TicketProblem.signIn }
        try Task.checkCancellation()
        return try JSONDecoder().decode(result, from: data)
    }

    @MainActor
    private static func send(_ input: URLRequest, cookie: HTTPCookie, mime: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        var request = input
        request.setValue(mime, forHTTPHeaderField: "Accept")
        request.setValue("\(cookie.name)=\(cookie.value)", forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: TicketTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == input.url,
              http.mimeType == mime else { throw TicketProblem.unavailable }
        return (data, http)
    }
}

private func ticketState(_ status: String, _ arabic: Bool) -> String {
    switch status {
    case "ready": return arabic ? "صالحة للدخول" : "Ready for entry"
    case "used": return arabic ? "مستخدمة" : "Used"
    case "cancelled": return arabic ? "ملغاة" : "Cancelled"
    default: return arabic ? "غير متاحة" : "Unavailable"
    }
}

struct TicketsView: View {
    let arabic: Bool
    let visible: Bool
    let onOpen: (URL) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var tickets: [MemberTicket]?
    @State private var problem: TicketProblem?
    @State private var selected: MemberTicket?
    @State private var destination: URL?
    @State private var refreshTask: Task<Void, Never>?

    private var canRefresh: Bool {
        visible && phase == .active && selected == nil && destination == nil
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if let problem {
                    let guest = problem == .signIn
                    ContentUnavailableView {
                        Label(guest ? (arabic ? "تذاكري" : "My tickets") : (arabic ? "تعذّر تحميل التذاكر" : "Tickets unavailable"),
                              systemImage: guest ? "ticket" : "wifi.exclamationmark")
                    } description: {
                        Text(guest ? (arabic ? "سجّل الدخول لعرض تذاكرك ورموز الدخول." : "Sign in to see your tickets and entry codes.")
                             : (arabic ? "تحقق من الاتصال أو افتح تذاكرك على الموقع." : "Check your connection or open your tickets on the website."))
                    } actions: {
                        Button(guest ? (arabic ? "تسجيل الدخول" : "Sign in") : (arabic ? "فتح تذاكري" : "Open my tickets")) {
                            onOpen(TicketTransport.web)
                        }.buttonStyle(.borderedProminent)
                        if !guest {
                            Button(arabic ? "إعادة المحاولة" : "Try again") { refresh() }
                        }
                    }.padding(.top, 48)
                } else if let tickets {
                    if tickets.isEmpty {
                        ContentUnavailableView {
                            Label(arabic ? "لا توجد تذاكر بعد" : "No tickets yet", systemImage: "ticket")
                        } description: {
                            Text(arabic ? "ستظهر تذاكرك هنا بعد تأكيد الحجز." : "Your tickets will appear here when your booking is confirmed.")
                        } actions: {
                            Button(arabic ? "استكشف الفعاليات" : "Browse events") {
                                onOpen(URL(string: "https://elements.com.qa/events/")!)
                            }.buttonStyle(.borderedProminent)
                        }.padding(.top, 48)
                    }
                    ForEach(tickets) { ticket in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(ticketState(ticket.status, arabic))
                                    .foregroundStyle(ticket.status == "ready" ? Color.mint : Color.secondary)
                                Spacer()
                                Text("#\(ticket.id)").monospacedDigit()
                            }.font(.caption.bold())
                            Text(ticket.title).font(.title3.bold())
                            Text(ticket.name).font(.headline)
                            Label(ticket.dateText(arabic), systemImage: "calendar")
                            Label(ticket.venue, systemImage: "mappin.and.ellipse")
                            Divider()
                            if ticket.status == "ready" {
                                Button { selected = ticket } label: {
                                    Label(arabic ? "عرض رمز الدخول" : "Show entry QR", systemImage: "qrcode")
                                        .frame(maxWidth: .infinity, minHeight: 32)
                                }.buttonStyle(.borderedProminent)
                                CalendarAction(arabic: arabic, compact: false) {
                                    await CalendarEvent.booked(title: ticket.title, venue: ticket.venue,
                                                               date: ticket.date, arabic: arabic)
                                }
                            }
                            Button(arabic ? "تفاصيل التذكرة والاسترداد" : "Ticket details and refunds") {
                                onOpen(ticket.details)
                            }.frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .font(.subheadline)
                        .padding(18)
                        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22))
                    }
                    Button { onOpen(TicketTransport.orders) } label: {
                        Label(arabic ? "الطلبات والإيصالات" : "Orders and receipts", systemImage: "receipt")
                            .frame(minHeight: 44)
                    }
                } else {
                    ProgressView().padding(.top, 80)
                }
            }.padding()
        }
        .privacySensitive()
        .refreshable { await refresh()?.value }
        .onChange(of: canRefresh, initial: true) { _, _ in refresh() }
        .onChange(of: arabic) { tickets = nil; refresh() }
        .onDisappear { stopRefreshing() }
        .sheet(item: $selected, onDismiss: {
            if let destination {
                self.destination = nil
                onOpen(destination)
            }
        }) { ticket in
            AdmissionPass(ticket: ticket, arabic: arabic, sessionExpired: {
                tickets = nil
                problem = .signIn
                selected = nil
            }) { url in
                destination = url
                selected = nil
            }
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .tint(Color(red: 1, green: 0.282, blue: 0.302))
    }

    @MainActor private func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    // One owner for the current request or its next wake-up. Pulling to
    // refresh supersedes both and waits only for the new request.
    @MainActor @discardableResult private func refresh() -> Task<Void, Never>? {
        stopRefreshing()
        guard canRefresh else { return nil }
        let request = Task { @MainActor in
            guard !Task.isCancelled else { return }
            do {
                let result = try await TicketTransport.fetch(TicketListResponse.self, arabic: arabic)
                guard !Task.isCancelled, canRefresh else { return }
                let list = result.tickets.filter { $0.id > 0 }
                if tickets != list { tickets = list }
                if problem != nil { problem = nil }
            } catch {
                guard !Task.isCancelled, canRefresh else { return }
                let issue = error as? TicketProblem ?? .unavailable
                if tickets != nil { tickets = nil }
                if problem != issue { problem = issue }
                if issue == .signIn {
                    refreshTask = nil
                    return
                }
            }
            refreshTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard !Task.isCancelled, canRefresh else { return }
                refreshTask = nil
                refresh()
            }
        }
        refreshTask = request
        return request
    }
}

private struct AdmissionPass: View {
    let ticket: MemberTicket
    let arabic: Bool
    let sessionExpired: () -> Void
    let open: (URL) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var remaining = 0
    @State private var notice: String?
    @State private var reload = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                if phase == .active {
                    VStack(spacing: 14) {
                        Text(ticket.title).font(.title2.bold())
                        Text(ticket.name).font(.headline)
                        Text(ticket.dateText(arabic)).foregroundStyle(.secondary)
                        if let image {
                            Image(decorative: image, scale: 1)
                                .interpolation(.none).resizable().scaledToFit()
                                .padding(32).background(.white, in: RoundedRectangle(cornerRadius: 18))
                                .frame(maxWidth: 356)
                                .environment(\.layoutDirection, .leftToRight)
                                .accessibilityLabel(arabic ? "رمز الدخول" : "Ticket QR code")
                            Text(arabic ? "عدد مرات الدخول المتبقية: \(remaining)" : "Admissions remaining: \(remaining)")
                                .font(.headline)
                        } else if let notice {
                            Text(notice)
                            Button(arabic ? "تحديث" : "Refresh") { reload = UUID() }.buttonStyle(.bordered)
                        } else {
                            ProgressView().frame(height: 180)
                        }
                        Button(arabic ? "تفاصيل التذكرة" : "Open ticket details") { open(ticket.details) }
                            .frame(minHeight: 44)
                    }
                    .multilineTextAlignment(.center)
                    .padding(22)
                }
            }
            .navigationTitle(arabic ? "تذكرة رقم \(ticket.id)" : "Ticket #\(ticket.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(arabic ? "تم" : "Done") { dismiss() }
                }
            }
        }
        .privacySensitive()
        .modifier(PrivacyCover(enabled: true))
        .preferredColorScheme(.dark)
        .task(id: reload) { await checkAdmission() }
        .onChange(of: phase) {
            image = nil
            notice = nil
            reload = UUID()
        }
        .onDisappear { image = nil }
    }

    @MainActor private func checkAdmission() async {
        notice = nil
        while phase == .active && !Task.isCancelled {
            do {
                let pass = try await TicketTransport.fetch(AdmissionResponse.self, ticket: ticket.id)
                guard phase == .active, !Task.isCancelled else { return }
                guard pass.id == ticket.id else { throw TicketProblem.unavailable }
                guard pass.status == "ready" else {
                    image = nil
                    notice = ticketState(pass.status, arabic)
                    return
                }
                guard let symbol = pass.symbol() else { throw TicketProblem.unavailable }
                image = symbol
                remaining = pass.remaining
                try await Task.sleep(for: .seconds(20))
            } catch {
                guard !Task.isCancelled else { return }
                image = nil
                if error as? TicketProblem == .signIn {
                    sessionExpired()
                    return
                }
                notice = arabic ? "تعذّر التحقق من التذكرة. افتح تفاصيل التذكرة أو أعد المحاولة." : "Unable to verify this ticket. Open ticket details or try again."
                return
            }
        }
    }
}
