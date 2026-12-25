import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MobileGoogle.php owns the OAuth state, browser binding, nonce, Google PKCE
// and account lookup. The callback has no bearer material and proves nothing.
enum GoogleContract {
    static let callbackScheme = "elements-experience"
    static let api = "https://elements.com.qa/events/api/mobile/v1/google/"

    static func accepts(_ url: URL?) -> Bool {
        url?.absoluteString == callbackScheme + "://google-return"
    }

    static func token(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    struct Start: Decodable {
        let handle: String
        let start_url: String
        let expires_in: Int

        var destination: URL? {
            guard GoogleContract.token(handle), (1...600).contains(expires_in),
                  start_url == GoogleContract.api + "begin?handle=" + handle else { return nil }
            return URL(string: start_url)
        }
    }

    struct Finish: Decodable {
        struct Account: Decodable { let role: String }
        let status: String
        let account: Account?
        var confirmed: Bool { status == "signed_in" && account?.role == "customer" }
    }

    static func validCookie(_ cookie: HTTPCookie, name: String) -> Bool {
        cookie.name == name && cookie.domain == "elements.com.qa" && cookie.path == "/events/"
            && cookie.isSecure && cookie.isHTTPOnly && token(cookie.value)
            && (cookie.expiresDate ?? .distantPast) > Date()
    }

    static func sessions(_ cookies: [HTTPCookie]) -> [HTTPCookie] {
        cookies.filter {
            $0.name == "ee_ticketing_session" && ["elements.com.qa", ".elements.com.qa"].contains($0.domain)
                && ["/", "/events", "/events/"].contains($0.path) && ($0.expiresDate ?? .distantFuture) > Date()
        }
    }

    static func canInstall(over cookies: [HTTPCookie], replacing stale: String?) -> Bool {
        let existing = sessions(cookies)
        if existing.isEmpty { return true }
        guard existing.count == 1, let stale, let old = existing.first else { return false }
        return validCookie(old, name: "ee_ticketing_session") && old.value == stale
    }
}

#if os(iOS)
import AuthenticationServices
import CryptoKit
import SwiftUI
import WebKit

private enum GoogleProblem: Error {
    case existing, unavailable, invalidDetails

    func message(_ ar: Bool) -> String {
        switch self {
        case .existing:
            ar ? "هذا البريد مرتبط بحساب حالي. سجّل الدخول بكلمة المرور واربط جوجل من ملفك الشخصي على الموقع."
               : "This email already has an account. Sign in with your password and link Google from your profile on the website."
        case .invalidDetails:
            ar ? "تحقق من الاسم والعمر والجنس ورقم الجوال." : "Check your name, age, gender and mobile number."
        case .unavailable:
            ar ? "تعذّر تسجيل الدخول باستخدام جوجل. أعد المحاولة أو استخدم بريدك الإلكتروني."
               : "Couldn’t complete Google sign-in. Try again or use your email."
        }
    }
}

private final class GoogleAPI: NSObject, URLSessionTaskDelegate {
    private struct Failure: Decodable { let code: String }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    // Revocation can precede cookie expiry. Never replace an unverified
    // existing session on a network failure or if another login has won.
    static func isRevoked(_ cookie: HTTPCookie) async throws -> Bool {
        guard GoogleContract.validCookie(cookie, name: "ee_ticketing_session") else { return false }
        let url = URL(string: "https://elements.com.qa/events/api/mobile/v1/account")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(cookie.name)=\(cookie.value)", forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let client = URLSession(configuration: config, delegate: GoogleAPI(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.mimeType == "application/json",
              http.statusCode == 401, data.count <= 32768 else { return false }
        return try JSONDecoder().decode(Failure.self, from: data).code == "sign_in_required"
    }

    // A fresh, isolated cookie jar preserves both Set-Cookie headers on finish.
    // Neither the website's cookies nor Google credentials are sent to /start.
    static func post<T: Decodable>(_ type: T.Type, path: String, fields: [String: String]) async throws
        -> (T, [HTTPCookie]) {
        guard ["start", "finish"].contains(path), let url = URL(string: GoogleContract.api + path) else {
            throw GoogleProblem.unavailable
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(fields)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieAcceptPolicy = .always
        let client = URLSession(configuration: config, delegate: GoogleAPI(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.mimeType == "application/json",
              data.count <= 32768 else { throw GoogleProblem.unavailable }
        guard http.statusCode == 200 else {
            switch try? JSONDecoder().decode(Failure.self, from: data).code {
            case "google_existing": throw GoogleProblem.existing
            case "invalid_phone", "invalid_name", "customer_detail_invalid": throw GoogleProblem.invalidDetails
            default: throw GoogleProblem.unavailable
            }
        }
        return (try JSONDecoder().decode(type, from: data), client.configuration.httpCookieStorage?.cookies(for: url) ?? [])
    }
}

@MainActor
private final class GoogleFlow: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var busy = false
    @Published var needsProfile = false
    @Published var problem: GoogleProblem?
    private var session: ASWebAuthenticationSession?
    private weak var anchor: UIWindow?
    private var operation: Task<Void, Never>?
    private var proof: [String: String] = [:]
    private var revokedSession: String?
    private var validUntil = Date.distantPast
    private var attempt = UUID()
    private var signedIn: ((Bool) -> Void)?
    private weak var browser: WKWebView?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    func cancel() {
        attempt = UUID()
        operation?.cancel()
        operation = nil
        session?.cancel()
        session = nil
        signedIn = nil
        proof.removeAll()
        revokedSession = nil
        validUntil = .distantPast
        busy = false
        needsProfile = false
        problem = nil
    }

    func start(_ view: WKWebView, success: @escaping (Bool) -> Void) {
        guard !busy, let window = view.window else { return }
        cancel()
        anchor = window
        browser = view
        signedIn = success
        busy = true
        let id = attempt
        operation = Task { [weak self] in
            do {
                let active = GoogleContract.sessions(try await view.configuration.websiteDataStore.httpCookieStore.elementsCookies())
                if let existing = active.first {
                    guard active.count == 1, try await GoogleAPI.isRevoked(existing) else { throw GoogleProblem.unavailable }
                    guard id == self?.attempt else { return }
                    self?.revokedSession = existing.value
                }
                try Task.checkCancellation()
                // PHP requires SHA256 of the 64-character lowercase verifier.
                let key = SymmetricKey(size: .bits256)
                let verifier = key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
                let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
                let (reply, _) = try await GoogleAPI.post(GoogleContract.Start.self, path: "start",
                                                          fields: ["challenge": challenge])
                guard let self, id == self.attempt else { return }
                guard let target = reply.destination, self.anchor != nil else { throw GoogleProblem.unavailable }
                self.proof = ["handle": reply.handle, "verifier": verifier]
                self.validUntil = Date().addingTimeInterval(TimeInterval(reply.expires_in))
                let auth = ASWebAuthenticationSession(url: target, callbackURLScheme: GoogleContract.callbackScheme) {
                    [weak self] callback, error in
                    Task { @MainActor [weak self] in
                        guard let self, self.attempt == id else { return }
                        self.session = nil
                        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                            self.cancel()
                        } else if error == nil && GoogleContract.accepts(callback) {
                            self.finish()
                        } else {
                            self.fail(.unavailable)
                        }
                    }
                }
                auth.presentationContextProvider = self
                auth.prefersEphemeralWebBrowserSession = true
                self.session = auth
                guard auth.start() else { throw GoogleProblem.unavailable }
            } catch {
                guard let self, id == self.attempt else { return }
                self.fail(.unavailable)
            }
        }
    }

    private func fail(_ issue: GoogleProblem) {
        if case .invalidDetails = issue, needsProfile {
            busy = false
        } else {
            cancel()
        }
        problem = issue
    }

    func finish(profile: [String: String] = [:]) {
        guard validUntil > Date(), !proof.isEmpty, session == nil, profile.isEmpty || !busy else {
            fail(.unavailable)
            return
        }
        busy = true
        problem = nil
        let fields = proof.merging(profile) { saved, _ in saved }
        let id = attempt
        operation = Task { [weak self] in
            do {
                let (reply, cookies) = try await GoogleAPI.post(GoogleContract.Finish.self, path: "finish", fields: fields)
                guard let self, id == self.attempt, let view = self.browser else { return }
                if reply.status == "needs_profile", profile.isEmpty {
                    // The provider callback gives the verified profile a fresh
                    // 10-minute window. The server enforces the exact expiry.
                    self.validUntil = Date().addingTimeInterval(600)
                    self.busy = false
                    self.needsProfile = true
                    return
                }
                guard reply.confirmed, let url = view.url, LiveLinks.isCustomerPage(url),
                      ["/events/sign-in", "/events/register"].contains(url.path),
                      let csrf = cookies.first(where: { GoogleContract.validCookie($0, name: "ee_ticketing_csrf") }),
                      let login = cookies.first(where: { GoogleContract.validCookie($0, name: "ee_ticketing_session") })
                else { throw GoogleProblem.unavailable }
                let store = view.configuration.websiteDataStore.httpCookieStore
                let current = try await store.elementsCookies()
                guard self.attempt == id, !view.isLoading, view.url == url,
                      GoogleContract.canInstall(over: current, replacing: self.revokedSession)
                else { throw GoogleProblem.unavailable }
                let cart = current.contains { GoogleContract.validCookie($0, name: "ee_ticketing_guest_cart") }
                let next = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "next" }
                let returnToCart = cart || next?.value == "/cart/" || next?.value == "/cart"
                let success = self.signedIn
                try await store.installElementsCookie(csrf)
                let latest = try await store.elementsCookies()
                guard self.attempt == id, !view.isLoading, view.url == url,
                      latest.contains(where: { $0.name == csrf.name && $0.value == csrf.value }),
                      GoogleContract.canInstall(over: latest, replacing: self.revokedSession)
                else { throw GoogleProblem.unavailable }
                try await store.installElementsCookie(login)
                let installed = try await store.elementsCookies()
                guard installed.contains(where: { $0.name == login.name && $0.value == login.value &&
                    GoogleContract.validCookie($0, name: login.name) }) else { throw GoogleProblem.unavailable }
                self.cancel()
                success?(returnToCart)
            } catch {
                guard let self, id == self.attempt else { return }
                self.fail(error as? GoogleProblem ?? .unavailable)
            }
        }
    }
}

struct AuthOptions: View {
    let browser: WKWebView
    let arabic: Bool
    let didSignIn: (Bool) -> Void
    @StateObject private var flow = GoogleFlow()

    var body: some View {
        // Guideline 4.8. The production email signup currently requires more
        // than a name and email. Expose social login only alongside a verified
        // equivalent service. Debug builds exercise the production API contract.
        #if DEBUG || ELEMENTS_LOGIN_4_8_VERIFIED
        if let url = browser.url, LiveLinks.isCustomerPage(url),
           ["/events/sign-in", "/events/register"].contains(url.path) {
            VStack(spacing: 8) {
                Button {
                    flow.start(browser, success: didSignIn)
                } label: {
                    HStack(spacing: 12) {
                        if flow.busy {
                            ProgressView().tint(.black)
                        } else {
                            AsyncImage(url: LiveLinks.page("assets/google-g.png")) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Color.clear }
                            .frame(width: 18, height: 18).accessibilityHidden(true)
                        }
                        Text(arabic ? "تسجيل الدخول باستخدام جوجل" : "Sign in with Google")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(Color(white: 0.12))
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(flow.busy)
                .accessibilityIdentifier("auth.google")
                if let problem = flow.problem, !flow.needsProfile {
                    Text(problem.message(arabic)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .onDisappear { flow.cancel() }
            .sheet(isPresented: $flow.needsProfile, onDismiss: { flow.cancel() }) {
                GoogleProfile(flow: flow, arabic: arabic)
            }
        }
        #else
        EmptyView()
        #endif
    }
}

private struct GoogleProfile: View {
    @ObservedObject var flow: GoogleFlow
    let arabic: Bool
    @State private var first = ""
    @State private var last = ""
    @State private var age = ""
    @State private var gender = ""
    @State private var phone = ""

    private var years: Int {
        guard age.allSatisfy(\.isWholeNumber) else { return 0 }
        return Int(age.compactMap(\.wholeNumberValue).map(String.init).joined()) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(arabic ? "الاسم الأول" : "First name", text: $first).textContentType(.givenName)
                TextField(arabic ? "اسم العائلة" : "Last name", text: $last).textContentType(.familyName)
                TextField(arabic ? "رقم الجوال مع رمز الدولة" : "Mobile with country code", text: $phone)
                    .keyboardType(.phonePad).textContentType(.telephoneNumber)
                TextField(arabic ? "العمر (١٨ عامًا أو أكثر)" : "Age (18 or older)", text: $age).keyboardType(.numberPad)
                Picker(arabic ? "الجنس" : "Gender", selection: $gender) {
                    Text(arabic ? "اختر" : "Select").tag("")
                    Text(arabic ? "ذكر" : "Male").tag("male")
                    Text(arabic ? "أنثى" : "Female").tag("female")
                }
                if let problem = flow.problem { Text(problem.message(arabic)).foregroundStyle(Color.accentColor) }
                Button(arabic ? "إنشاء حساب" : "Create account") {
                    flow.finish(profile: ["first_name": first, "last_name": last, "age": String(years),
                                          "sex": gender, "phone": phone, "phone_country": "QA"])
                }
                .disabled(first.isEmpty || last.isEmpty || gender.isEmpty || phone.isEmpty || years < 18)
                if flow.busy { ProgressView() }
            }
            .privacySensitive()
            .navigationTitle(arabic ? "إكمال التسجيل" : "Complete registration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(arabic ? "إلغاء" : "Cancel", action: flow.cancel)
                }
            }
            .disabled(flow.busy)
        }
        .interactiveDismissDisabled(flow.busy)
        .modifier(PrivacyCover(enabled: true))
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }
}
#endif
