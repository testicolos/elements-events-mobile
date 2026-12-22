import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins

private struct MemberTicket: Decodable, Identifiable {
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
final class CustomerSession: ObservableObject {
    @Published private(set) var signedIn = false
    @Published private(set) var signingOut = false

    func refresh() async {
        let present = await TicketTransport.sessionCookie() != nil
        if !Task.isCancelled && !signingOut { signedIn = present }
    }

    func signOut() async throws {
        guard !signingOut else { throw TicketProblem.unavailable }
        signingOut = true
        defer { signingOut = false }
        try await TicketTransport.signOut()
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
    private static func webCookies() async -> [HTTPCookie] {
        let store = WKWebsiteDataStore.default().httpCookieStore
        return await withCheckedContinuation { continuation in
            store.getAllCookies { continuation.resume(returning: $0) }
        }
    }

    @MainActor
    static func sessionCookie() async -> HTTPCookie? {
        let cookies = await webCookies()
        return cookies.first(where: {
            $0.name == "ee_ticketing_session" && $0.domain == "elements.com.qa"
                && ["/events/", "/events", "/"].contains($0.path) && $0.isSecure && $0.isHTTPOnly
                && ($0.expiresDate ?? .distantFuture) > Date()
                && $0.value.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil
        })
    }

    private struct LogoutResponse: Decodable {
        let success: Bool?
        let code: String?
    }

    @MainActor
    static func signOut() async throws {
        guard let cookie = await sessionCookie() else { return }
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
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await webCookies()
        let scoped = cookies.filter { $0.domain == cookie.domain && $0.path == cookie.path && $0.isSecure && $0.isHTTPOnly }
        guard !scoped.contains(where: { $0.name == cookie.name && $0.value != cookie.value }) else {
            throw TicketProblem.unavailable
        }
        for item in scoped where item.name == cookie.name || item.name == "ee_ticketing_csrf" {
            await store.delete(item)
        }
    }

    @MainActor
    static func fetch<T: Decodable>(_ result: T.Type, ticket: Int? = nil, arabic: Bool = false) async throws -> T {
        guard let cookie = await sessionCookie() else { throw TicketProblem.signIn }
        let suffix = ticket.map { "/\($0)/qr" } ?? (arabic ? "?lang=ar" : "")
        let url = URL(string: "https://elements.com.qa/events/api/mobile/v1/tickets" + suffix)!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, http) = try await send(request, cookie: cookie)
        if http.statusCode == 401 { throw TicketProblem.signIn }
        guard http.statusCode == 200 else { throw TicketProblem.unavailable }
        return try JSONDecoder().decode(result, from: data)
    }

    @MainActor
    private static func send(_ input: URLRequest, cookie: HTTPCookie) async throws -> (Data, HTTPURLResponse) {
        var request = input
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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
              http.mimeType == "application/json" else { throw TicketProblem.unavailable }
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
    let onOpen: (URL) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var tickets: [MemberTicket]?
    @State private var problem: TicketProblem?
    @State private var selected: MemberTicket?
    @State private var destination: URL?
    @State private var reload = UUID()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if phase != .active {
                    Color.clear
                } else if let problem {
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
                            Button(arabic ? "إعادة المحاولة" : "Try again") { reload = UUID() }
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
        .refreshable { await load() }
        .task(id: reload) { await load() }
        .onChange(of: arabic) { tickets = nil; reload = UUID() }
        .onChange(of: phase) { _, state in
            if state == .active { reload = UUID() } else { tickets = nil }
        }
        .sheet(item: $selected, onDismiss: {
            if let destination {
                self.destination = nil
                onOpen(destination)
            } else { reload = UUID() }
        }) { ticket in
            AdmissionPass(ticket: ticket, arabic: arabic) { url in
                destination = url
                selected = nil
            }
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .tint(Color(red: 1, green: 0.282, blue: 0.302))
    }

    @MainActor private func load() async {
        guard phase == .active else { return }
        problem = nil
        do {
            let result = try await TicketTransport.fetch(TicketListResponse.self, arabic: arabic)
            guard phase == .active, !Task.isCancelled else { return }
            tickets = result.tickets.filter { $0.id > 0 }
        } catch {
            guard !Task.isCancelled else { return }
            tickets = nil
            problem = error as? TicketProblem ?? .unavailable
        }
    }
}

private struct AdmissionPass: View {
    let ticket: MemberTicket
    let arabic: Bool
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
                notice = arabic ? "تعذّر التحقق من التذكرة. افتح تفاصيل التذكرة أو أعد المحاولة." : "Unable to verify this ticket. Open ticket details or try again."
                return
            }
        }
    }
}
