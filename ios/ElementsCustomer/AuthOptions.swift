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

enum SignInProvider: String, Sendable {
    case google, apple
    var api: String {
        switch self {
        case .google: GoogleContract.api
        case .apple: "https://elements.com.qa/events/api/mobile/v1/apple/"
        }
    }

    static func loginPage(_ url: URL) -> Bool {
        guard LiveLinks.isCustomerPage(url) else { return false }
        return ["/events/sign-in", "/events/sign-in/", "/events/register", "/events/register/"].contains(url.path)
    }
}

struct AppleStart: Decodable {
    let handle, nonce: String
    let expires_in: Int

    var valid: Bool {
        GoogleContract.token(handle) && GoogleContract.token(nonce) && handle != nonce && (1...600).contains(expires_in)
    }

    static func accepts(state: String?, expected: String, identity: String?, code: String?) -> Bool {
        guard GoogleContract.token(expected), state == expected, let identity, let code,
              (1...16384).contains(identity.utf8.count), (1...4096).contains(code.utf8.count) else { return false }
        // Only the server verifies the Apple assertion and redeems the code.
        return !identity.contains(where: { $0.isWhitespace }) && !code.contains(where: { $0.isWhitespace })
    }
}

#if os(iOS)
import AuthenticationServices
import CryptoKit
import SwiftUI
import WebKit

private enum SignInProblem: Error {
    case existing, unavailable, invalidDetails, appleUnavailable, appleExisting

    func message(_ ar: Bool) -> String {
        switch self {
        case .appleExisting:
            ar ? "يوجد حساب بهذا البريد. سجّل الدخول بالطريقة الأصلية لحماية حسابك."
               : "An account already uses this email. Sign in using your original method."
        case .appleUnavailable:
            ar ? "تعذّر تسجيل الدخول باستخدام Apple. استخدم جوجل أو البريد الإلكتروني."
               : "Apple sign-in is unavailable. Use Google or your email."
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

private final class SignInAPI: NSObject, URLSessionTaskDelegate {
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
        let client = URLSession(configuration: config, delegate: SignInAPI(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.mimeType == "application/json",
              http.statusCode == 401, data.count <= 32768 else { return false }
        return try JSONDecoder().decode(Failure.self, from: data).code == "sign_in_required"
    }

    // A fresh, isolated cookie jar preserves both Set-Cookie headers on finish.
    // Neither the website's cookies nor Google credentials are sent to /start.
    static func post<T: Decodable>(_ type: T.Type, provider: SignInProvider, path: String, fields: [String: String]) async throws
        -> (T, [HTTPCookie]) {
        guard ["start", "finish"].contains(path), let url = URL(string: provider.api + path) else {
            throw SignInProblem.unavailable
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
        let client = URLSession(configuration: config, delegate: SignInAPI(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.mimeType == "application/json",
              data.count <= 32768 else { throw SignInProblem.unavailable }
        guard http.statusCode == 200 else {
            switch try? JSONDecoder().decode(Failure.self, from: data).code {
            case "apple_existing": throw SignInProblem.appleExisting
            case "apple_failed", "apple_expired", "apple_unavailable": throw SignInProblem.appleUnavailable
            case "google_existing": throw SignInProblem.existing
            case "invalid_phone", "invalid_name", "customer_detail_invalid": throw SignInProblem.invalidDetails
            default: throw SignInProblem.unavailable
            }
        }
        return (try JSONDecoder().decode(type, from: data), client.configuration.httpCookieStorage?.cookies(for: url) ?? [])
    }
}

@MainActor
private final class SignInFlow: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding,
                                  ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var appleController: ASAuthorizationController?
    private var appleState: String?
    private var startedOn: URL?
    private(set) var givenName = ""
    private(set) var familyName = ""
    private(set) var provider: SignInProvider = .google
    @Published private(set) var busy = false
    @Published var needsProfile = false
    @Published var problem: SignInProblem?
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

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    private func authorizeApple(_ start: AppleStart, verifier: String) throws {
        guard start.valid, anchor != nil, browser?.url == startedOn else { throw SignInProblem.appleUnavailable }
        proof = ["handle": start.handle, "verifier": verifier]
        validUntil = Date().addingTimeInterval(TimeInterval(start.expires_in))
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = start.nonce
        request.state = start.handle
        appleState = start.handle
        let controller = ASAuthorizationController(authorizationRequests: [request])
        appleController = controller
        controller.delegate = self
        controller.presentationContextProvider = self
        controller.performRequests()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === appleController else { return }
        appleController = nil
        guard provider == .apple, let state = appleState, browser?.url == startedOn,
              let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = apple.identityToken, let codeData = apple.authorizationCode,
              let token = String(data: tokenData, encoding: .utf8), let code = String(data: codeData, encoding: .utf8),
              AppleStart.accepts(state: apple.state, expected: state, identity: token, code: code) else {
            fail(.appleUnavailable)
            return
        }
        appleState = nil
        givenName = apple.fullName?.givenName ?? ""
        familyName = apple.fullName?.familyName ?? ""
        finish(appleProof: ["identity_token": token, "authorization_code": code])
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === appleController else { return }
        appleController = nil
        if (error as? ASAuthorizationError)?.code == .canceled { cancel() }
        else { fail(.appleUnavailable) }
    }

    func cancel() {
        attempt = UUID()
        operation?.cancel()
        operation = nil
        appleController?.delegate = nil
        appleController?.cancel()
        appleController = nil
        appleState = nil
        startedOn = nil
        givenName = ""
        familyName = ""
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

    func start(_ kind: SignInProvider, in view: WKWebView, success: @escaping (Bool) -> Void) {
        guard !busy, let window = view.window, !view.isLoading,
              let page = view.url, SignInProvider.loginPage(page) else { return }
        cancel()
        view.endEditing(true)
        provider = kind
        startedOn = page
        anchor = window
        browser = view
        signedIn = success
        busy = true
        let id = attempt
        operation = Task { [weak self] in
            do {
                let active = GoogleContract.sessions(try await view.configuration.websiteDataStore.httpCookieStore.elementsCookies())
                if let existing = active.first {
                    guard active.count == 1, try await SignInAPI.isRevoked(existing) else { throw SignInProblem.unavailable }
                    guard id == self?.attempt else { return }
                    self?.revokedSession = existing.value
                }
                try Task.checkCancellation()
                // PHP requires SHA256 of the 64-character lowercase verifier.
                let key = SymmetricKey(size: .bits256)
                let verifier = key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
                let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
                if kind == .apple {
                    let (reply, _) = try await SignInAPI.post(AppleStart.self, provider: .apple, path: "start",
                                                            fields: ["challenge": challenge])
                    guard let self, self.attempt == id, !Task.isCancelled else { return }
                    try self.authorizeApple(reply, verifier: verifier)
                    return
                }
                let (reply, _) = try await SignInAPI.post(GoogleContract.Start.self, provider: .google, path: "start",
                                                          fields: ["challenge": challenge])
                guard let self, id == self.attempt else { return }
                guard let target = reply.destination, self.anchor != nil, view.url == page else { throw SignInProblem.unavailable }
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
                guard auth.start() else { throw SignInProblem.unavailable }
            } catch {
                guard let self, id == self.attempt else { return }
                self.fail(.unavailable)
            }
        }
    }

    private func fail(_ issue: SignInProblem) {
        if case .invalidDetails = issue, needsProfile {
            busy = false
        } else {
            cancel()
        }
        if provider == .apple, case .unavailable = issue { problem = .appleUnavailable }
        else { problem = issue }
    }

    func finish(profile: [String: String] = [:], appleProof: [String: String] = [:]) {
        guard validUntil > Date(), !proof.isEmpty, session == nil, profile.isEmpty || !busy else {
            fail(.unavailable)
            return
        }
        busy = true
        problem = nil
        // A one-time code must never be stored in profile continuation state.
        let fields = proof.merging(profile) { saved, _ in saved }.merging(appleProof) { saved, _ in saved }
        let selected = provider
        let id = attempt
        operation = Task { [weak self] in
            do {
                let (reply, cookies) = try await SignInAPI.post(GoogleContract.Finish.self, provider: selected, path: "finish", fields: fields)
                guard let self, id == self.attempt, let view = self.browser else { return }
                if reply.status == "needs_profile", profile.isEmpty {
                    // The provider callback gives the verified profile a fresh
                    // 10-minute window. The server enforces the exact expiry.
                    self.validUntil = Date().addingTimeInterval(600)
                    self.busy = false
                    self.needsProfile = true
                    return
                }
                guard reply.confirmed, let url = view.url, self.startedOn == url, SignInProvider.loginPage(url),
                      let csrf = cookies.first(where: { GoogleContract.validCookie($0, name: "ee_ticketing_csrf") }),
                      let login = cookies.first(where: { GoogleContract.validCookie($0, name: "ee_ticketing_session") })
                else { throw SignInProblem.unavailable }
                let store = view.configuration.websiteDataStore.httpCookieStore
                let current = try await store.elementsCookies()
                guard self.attempt == id, !view.isLoading, view.url == url,
                      GoogleContract.canInstall(over: current, replacing: self.revokedSession)
                else { throw SignInProblem.unavailable }
                let cart = current.contains { GoogleContract.validCookie($0, name: "ee_ticketing_guest_cart") }
                let next = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "next" }
                let returnToCart = cart || next?.value == "/cart/" || next?.value == "/cart"
                let success = self.signedIn
                try await store.installElementsCookie(csrf)
                let latest = try await store.elementsCookies()
                guard self.attempt == id, !view.isLoading, view.url == url,
                      latest.contains(where: { $0.name == csrf.name && $0.value == csrf.value }),
                      GoogleContract.canInstall(over: latest, replacing: self.revokedSession)
                else { throw SignInProblem.unavailable }
                try await store.installElementsCookie(login)
                let installed = try await store.elementsCookies()
                guard self.attempt == id, !Task.isCancelled, !view.isLoading, view.url == url,
                      GoogleContract.sessions(installed).count == 1, installed.contains(where: { $0.name == login.name && $0.value == login.value &&
                    GoogleContract.validCookie($0, name: login.name) }) else { throw SignInProblem.unavailable }
                self.cancel()
                success?(returnToCart)
            } catch {
                guard let self, id == self.attempt else { return }
                self.fail(error as? SignInProblem ?? .unavailable)
            }
        }
    }
}

// Use Apple's system-provided mark, label and minimum hit area. Request
// the single-use challenge before presenting the authorization sheet.
private struct AppleSignInButton: UIViewRepresentable {
    let arabic: Bool
    let action: () -> Void

    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func performSignIn() { action() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action) }
    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: .signIn, authorizationButtonStyle: .white)
        button.cornerRadius = 8
        button.isAccessibilityElement = true
        button.accessibilityTraits.insert(.button)
        button.addTarget(context.coordinator, action: #selector(Coordinator.performSignIn), for: .touchUpInside)
        button.accessibilityIdentifier = "auth.apple"
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 270, height: 46)
    }
    func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
        button.semanticContentAttribute = arabic ? .forceRightToLeft : .forceLeftToRight
        button.accessibilityLabel = arabic ? "تسجيل الدخول باستخدام Apple" : "Sign in with Apple"
        button.isEnabled = context.environment.isEnabled
    }
}

struct SignInChoices: View {
    let arabic: Bool
    let choose: (SignInProvider) -> Void

    var body: some View {
        VStack(spacing: 8) {
            AppleSignInButton(arabic: arabic) {
                choose(.apple)
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .accessibilityIdentifier("auth.apple")
            Button {
                choose(.google)
            } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: LiveLinks.page("assets/google-g.png")) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Color.clear }
                    .frame(width: 18, height: 18).accessibilityHidden(true)
                    Text(arabic ? "تسجيل الدخول باستخدام جوجل" : "Sign in with Google")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(Color(white: 0.12))
                .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 46)
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("auth.google")
        }
        .buttonStyle(.plain)
    }
}

struct AuthOptions: View {
    let browser: WKWebView
    let arabic: Bool
    @Binding var authenticating: Bool
    @Binding var initialChoice: SignInProvider?
    let didSignIn: (Bool) -> Void
    @StateObject private var flow = SignInFlow()

    var body: some View {
        if let url = browser.url, SignInProvider.loginPage(url) {
            VStack(spacing: 8) {
                SignInChoices(arabic: arabic) { provider in
                    initialChoice = nil
                    flow.start(provider, in: browser, success: didSignIn)
                }.disabled(flow.busy)
                if flow.busy && !flow.needsProfile { ProgressView().tint(.white) }
                if let problem = flow.problem, !flow.needsProfile {
                    Text(problem.message(arabic)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .task(id: url) {
                // Account shortcuts open the same protected sign-in page
                // and consume a single user choice once WebKit is attached.
                guard let selected = initialChoice else { return }
                for _ in 0..<30 {
                    guard !Task.isCancelled, browser.url == url, initialChoice == selected else { return }
                    if !browser.isLoading, browser.window != nil {
                        initialChoice = nil
                        flow.start(selected, in: browser, success: didSignIn)
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                initialChoice = nil
            }
            .onChange(of: flow.busy) { authenticating = flow.busy }
            .onDisappear { authenticating = false; flow.cancel() }
            .sheet(isPresented: $flow.needsProfile, onDismiss: { if flow.problem == nil { flow.cancel() } }) {
                SignInProfile(flow: flow, arabic: arabic)
            }
        }
    }
}

private struct SignInProfile: View {
    @ObservedObject var flow: SignInFlow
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
                Text(arabic
                    ? "تطلب إليمنتس هذه البيانات لإنشاء حساب تذاكر جديد. يمكنك استخدام عنوان البريد المخفي الذي توفره Apple."
                    : "Elements requires these details for a new ticketing account. You can keep your Apple relay email.")
                    .font(.footnote).foregroundStyle(.secondary)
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
        .onAppear {
            if first.isEmpty { first = flow.givenName }
            if last.isEmpty { last = flow.familyName }
        }
        .interactiveDismissDisabled(flow.busy)
        .modifier(PrivacyCover(enabled: true))
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }
}
#endif
