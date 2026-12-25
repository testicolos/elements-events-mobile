import SwiftUI
import WebKit

// A retry or return page may lack the cart CSP. Read just the live cart
// headers without sharing a session, following redirects or posting an order.
private final class CheckoutPolicyClient: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func currentHost() async -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 8
        let client = URLSession(configuration: config, delegate: CheckoutPolicyClient(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let url = LiveLinks.page("cart/")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await client.data(for: request),
              let http = response as? HTTPURLResponse, http.url == url,
              [200, 302, 303].contains(http.statusCode) else { return nil }
        return HostedCheckoutPolicy.approvedHost(on: url, header: http.value(forHTTPHeaderField: "Content-Security-Policy"))
    }
}

private struct HostedPayment: Identifiable {
    let id = UUID()
    let url: URL
    let status: URL
}

@MainActor
private final class CustomerMessage: NSObject, WKScriptMessageHandler {
    weak var session: CustomerSession?
    weak var browser: EventBrowser?
    weak var view: WKWebView?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === view,
              message.frameInfo.securityOrigin.protocol == "https",
              message.frameInfo.securityOrigin.host == "elements.com.qa",
              let page = message.frameInfo.request.url, LiveLinks.isCustomerPage(page),
              page.path == view?.url?.path else { return }
        if message.name == "elementsReady", page == view?.url, let kind = message.body as? String {
            browser?.documentReady(kind, at: page)
        } else if message.name == "elementsCart", let count = message.body as? Int {
            session?.observeCart(count)
        }
    }
}

@MainActor
private final class EventBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let view: WKWebView
    @Published var payment: HostedPayment?
    @Published var catalogRequested = false
    @Published private(set) var busy = false
    @Published private(set) var back = false
    @Published private(set) var failed = false
    @Published private(set) var pageRevision = 0
    @Published private(set) var eventReady = false
    private(set) var documentRevision = 0
    @Published var offerCancellation = false
    @Published private(set) var waitingForResult = false
    @Published private(set) var outcome: PaymentOutcome?
    private var activePayment: UUID?
    private var userClosedCheckout = false
    private var blockedAttempt: UUID?
    private var recovery: BrowserRecovery
    private let initial: URL
    private let arabic: Bool
    private var generation = 0
    private var foreground = true
    private var terminated = false
    private var recoveryCount = 0
    private var check: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var statusStarted: ContinuousClock.Instant?
    private var policyCheck: Task<Void, Never>?
    private var pendingCheckout: PendingCheckout?
    private var checkoutPolicy: (page: URL, host: String, received: Date)?
    private var returnedAttempt: UUID?
    private var offeredAttempt: UUID?
    private var restoreOffset: CGPoint?

    init(initial: URL, arabic: Bool, session: CustomerSession) {
        self.initial = initial
        self.arabic = arabic
        recovery = BrowserRecovery(initial: initial)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKHTTPCookieStore.customerData
        config.allowsInlineMediaPlayback = true
        config.applicationNameForUserAgent = "ElementsCustomer/1.0.1"
        let bridge = CustomerMessage()
        bridge.session = session
        config.userContentController.add(bridge, contentWorld: .defaultClient, name: "elementsReady")
        config.userContentController.add(bridge, contentWorld: .defaultClient, name: "elementsCart")
        if let resource = Bundle.main.url(forResource: "CustomerBridge", withExtension: "js"),
           let script = try? String(contentsOf: resource, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                                                     forMainFrameOnly: true, in: .defaultClient))
        }
        if let resource = Bundle.main.url(forResource: "CustomerLanguage", withExtension: "js"),
           let script = try? String(contentsOf: resource, encoding: .utf8) {
            let source = "(function(arabic) {\n" + script + "\n})(\(arabic ? "true" : "false"));"
            config.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                                                     forMainFrameOnly: true, in: .defaultClient))
        }
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        bridge.view = view
        bridge.browser = self
        view.navigationDelegate = self
        view.isOpaque = true
        view.backgroundColor = .black
        view.underPageBackgroundColor = .black
        view.allowsLinkPreview = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        load(initial)
    }

    private func approvedCheckoutHost() async -> String? {
        if let source = pendingCheckout?.source, let policy = checkoutPolicy,
           policy.page.path == source.path, Date().timeIntervalSince(policy.received) < 60 {
            return policy.host
        }
        return await CheckoutPolicyClient.currentHost()
    }

    private func start() {
        policyCheck?.cancel()
        pendingCheckout = nil
        policyCheck = nil
        generation &+= 1
        check?.cancel()
        poll?.cancel()
        busy = true
        failed = false
        timeout?.cancel()
        let token = generation
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(35))
            guard !Task.isCancelled, let self, self.busy, self.generation == token,
                  self.foreground, self.recovery.awaitingReturn == nil else { return }
            // Keep a complete public event document (and any open Calendar
            // sheet) usable if only its media is still loading.
            if self.eventReady && !self.waitingForResult && self.pendingCheckout == nil {
                self.end()
                return
            }
            self.view.stopLoading()
            self.end(failure: true)
        }
    }

    func load(_ url: URL) {
        guard LiveLinks.isCustomerPage(url), recovery.awaitingReturn == nil else { return }
        if let returnedAttempt, LiveLinks.returnID(url) != returnedAttempt { clearPaymentReturn() }
        recovery.finish(nil)
        recovery.navigate(url, get: true)
        start()
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
    }

    func retry() {
        recoveryCount = 0
        load(LiveLinks.localized(recovery.safePage, arabic: arabic))
    }

    func didAuthenticate(resumeCart: Bool) {
        // Let the authenticated site merge a guest selection into the customer's cart.
        let destination = resumeCart ? URL(string: "https://elements.com.qa/events/sign-in/?next=%2Fcart%2F")! : ["/events/sign-in","/events/register"].contains(initial.path)
            ? LiveLinks.page("profile/") : initial
        recovery.reset(to: destination)
        load(LiveLinks.localized(destination, arabic: arabic))
    }

    func previous() {
        if !busy, recovery.mayGoBack, let url = view.backForwardList.backItem?.url,
           LiveLinks.isCustomerPage(url) { view.goBack() }
    }

    func finishPayment(_ id: UUID, returned: Bool) {
        // Stale popups and late delegate callbacks cannot dismiss a newer checkout.
        guard let open = payment, open.id == id, recovery.awaitingReturn == open.status else { return }
        userClosedCheckout = !returned
        waitingForResult = LiveLinks.returnID(open.status) != nil
        payment = nil
    }

    func refreshPayment() {
        guard let status = recovery.takeReturn() else { return }
        terminated = false
        returnedAttempt = LiveLinks.returnID(status)
        activePayment = returnedAttempt
        offeredAttempt = nil
        offerCancellation = false
        load(LiveLinks.localized(status, arabic: arabic))
    }

    func leaveResult(for destination: URL) {
        guard destination == LiveLinks.page("order-history/") || destination == LiveLinks.page("my-tickets/") else { return }
        clearPaymentReturn()
        outcome = nil
        recovery.reset(to: destination)
        load(LiveLinks.localized(destination, arabic: arabic))
    }

    private func end(failure: Bool = false) {
        timeout?.cancel()
        busy = false
        back = recovery.mayGoBack && view.canGoBack
        failed = failure
    }

    private func validateCheckout() {
        guard foreground, policyCheck == nil, let candidate = pendingCheckout else { return }
        guard candidate.canValidate(active: foreground, generation: generation, submission: recovery.submission) else {
            pendingCheckout = nil
            end(failure: true)
            return
        }
        policyCheck = Task { [weak self] in
            guard !Task.isCancelled, self?.foreground == true else { return }
            let approved = await self?.approvedCheckoutHost()
            guard !Task.isCancelled, let self, self.pendingCheckout == candidate else { return }
            self.policyCheck = nil
            guard self.foreground else { return }
            self.pendingCheckout = nil
            guard candidate.canValidate(active: self.foreground, generation: self.generation,
                                        submission: self.recovery.submission),
                  self.payment == nil, self.recovery.awaitingReturn == nil else {
                self.end(failure: true)
                return
            }
            guard let approved, self.recovery.beginPayment(candidate.url, approvedHost: approved,
                                                            origin: candidate.source) else {
                // A host mismatch goes back to order history. An unavailable
                // policy can offer a fresh authenticated Elements status GET.
                self.recovery.rejectPayment(from: candidate.source, candidate: approved == nil ? candidate.url : nil)
                self.end(failure: true)
                return
            }
            self.end()
            guard let status = self.recovery.awaitingReturn else { return }
            self.userClosedCheckout = false
            self.payment = HostedPayment(url: candidate.url, status: status)
        }
    }

    func stopIfDismissed() {
        guard payment == nil, recovery.awaitingReturn == nil else { return }
        foreground = false
        poll?.cancel()
        check?.cancel()
        timeout?.cancel()
        policyCheck?.cancel()
    }

    func sceneChanged(active: Bool) {
        let returning = !foreground && active
        foreground = active
        check?.cancel()
        guard active else {
            poll?.cancel()
            checkoutPolicy = nil
            // Keep the unapproved candidate in memory only. Fetch fresh
            // policy on resume, never present checkout while inactive.
            policyCheck?.cancel()
            policyCheck = nil
            restoreOffset = view.scrollView.contentOffset
            return
        }
        if outcome != nil { return }
        if pendingCheckout != nil { validateCheckout(); return }
        guard policyCheck == nil, recovery.awaitingReturn == nil, !failed else { return }
        if terminated { recover(); return }
        if returning, let host = view.superview as? BrowserSurface {
            host.resume(view)
        }
        if busy && view.isLoading { start(); return }
        // Only a missing/dead document warrants a GET. Preserve form state,
        // scroll offset and JS heap on an ordinary foreground transition.
        let token = generation
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self, self.foreground, self.generation == token,
                  self.recovery.awaitingReturn == nil, !self.view.isLoading else { return }
            self.recover()
        }
        check = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, self.generation == token, !self.view.isLoading else { return }
            let healthy = try? await self.view.evaluateJavaScript(
                """
                (() => {
                  if (location.origin !== 'https://elements.com.qa' || !document.body) return false;
                  const root = document.documentElement;
                  root.classList.remove('ee-page-loading', 'ee-page-ready');
                  const main = document.querySelector('main.ee-main') || document.body;
                  const style = getComputedStyle(document.body);
                  const rect = main.getBoundingClientRect();
                  return !!(main.childElementCount && rect.width && rect.height &&
                    style.visibility !== 'hidden' && style.display !== 'none' && Number(style.opacity) > 0);
                })()
                """,
                in: nil, contentWorld: .defaultClient) as? Bool
            guard !Task.isCancelled, self.foreground, self.generation == token,
                  self.recovery.awaitingReturn == nil, !self.view.isLoading else { return }
            if healthy != true || self.view.url == nil { self.recover() }
            else {
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
                self.view.setNeedsDisplay()
                self.end()
                self.checkPaymentResult()
            }
        }
    }

    private func recover() {
        guard foreground, recovery.awaitingReturn == nil else { return }
        terminated = false
        guard recoveryCount < 2 else { end(failure: true); return }
        recoveryCount += 1
        let target = LiveLinks.localized(recovery.safePage, arabic: arabic)
        recovery.reset(to: target)
        load(target)
    }

    func documentReady(_ kind: String, at page: URL) {
        guard busy, !failed, !terminated, pendingCheckout == nil, payment == nil,
              recovery.awaitingReturn == nil, page == view.url else { return }
        if kind == "event", !waitingForResult, LiveLinks.returnID(page) == nil {
            eventReady = true
        } else if kind == "result", waitingForResult, let original = activePayment,
                  returnedAttempt == original, LiveLinks.returnID(page) == original {
            checkPaymentResult(early: true)
        }
    }

    private func checkPaymentResult(early: Bool = false) {
        guard foreground, (!busy || early), recovery.awaitingReturn == nil else { return }
        guard let url = view.url, let attempt = returnedAttempt, LiveLinks.returnID(url) == attempt else {
            clearPaymentReturn()
            return
        }
        let token = generation
        poll?.cancel()
        poll = Task { [weak self] in
            guard let self else { return }
            let script = """
                (() => {
                  const result = document.querySelector('main [data-payment-result]');
                  if (!result) return '';
                  if (['checking','pending'].includes(result.dataset.paymentResult) &&
                      result.querySelector('form[data-ee-checkout-cancel]')) return 'canCancel';
                  // Some older site responses offered actions on a decline.
                  // Never allow the failed attempt to reopen or restore items.
                  if (result.dataset.paymentResult === 'failed') {
                    result.querySelectorAll('[data-payment-retry],form[data-ee-checkout-cancel]').forEach(el => el.remove());
                  }
                  // A confirmed charge with tickets still being prepared
                  // is a receipt, not a claim that admission is ready.
                  if (result.dataset.paymentResult === 'paid') {
                    const heading = result.querySelector('h1')?.textContent?.trim();
                    if (heading !== 'Payment successful' && heading !== 'تم الدفع بنجاح') return 'received';
                  }
                  return result.dataset.paymentResult;
                })()
                """
            let state = try? await self.view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String
            guard !Task.isCancelled, self.generation == token, self.foreground, !self.offerCancellation,
                  self.view.url == url, self.returnedAttempt == attempt else { return }
            let decision = CheckoutPresentation.resolve(state, userClosed: self.userClosedCheckout,
                                                        alreadyOffered: self.offeredAttempt == attempt)
            // An early read can only show a final result. Wait for normal
            // navigation completion before polling or offering cancellation.
            if early && decision != .finished { return }
            switch decision {
            case .askBeforeCancelling:
                self.offeredAttempt = attempt
                self.offerCancellation = true
            case .wait:
                self.waitingForResult = true
                let elapsed = self.statusStarted?.duration(to: .now) ?? .zero
                do { try await Task.sleep(for: CheckoutPresentation.pollDelay(elapsed: elapsed)) }
                catch { return }
                guard !Task.isCancelled, self.foreground, self.generation == token, !self.failed,
                      self.waitingForResult, !self.offerCancellation, self.payment == nil,
                      self.returnedAttempt == attempt, self.view.url == url, !self.busy else { return }
                self.load(url)
            case .finished:
                if early { self.end() }
                if state == "failed" { self.blockedAttempt = attempt }
                self.outcome = PaymentOutcome.verified(state, original: self.activePayment, document: url)
                self.clearPaymentReturn()
            case .unavailable:
                // An unavailable response is neither an approval nor a decline.
                self.end(failure: true)
            }
        }
    }

    private func clearPaymentReturn() {
        activePayment = nil
        waitingForResult = false
        userClosedCheckout = false
        poll?.cancel()
        statusStarted = nil
        returnedAttempt = nil
        offeredAttempt = nil
        offerCancellation = false
    }

    func keepReservation() {
        offerCancellation = false
        checkPaymentResult()
    }

    func cancelUnpaid() {
        guard let page = view.url, let attempt = offeredAttempt, returnedAttempt == attempt,
              LiveLinks.returnID(page) == attempt, foreground, !view.isLoading,
              recovery.awaitingReturn == nil, !busy else { return }
        clearPaymentReturn()
        // Use only the authenticated, CSRF-bound form that Elements offers
        // after checking this attempt. The server rechecks before release.
        let script = #"""
          (() => {
            const current = new URL(location.href);
            const ids = current.searchParams.getAll('id');
            if (ids.length !== 1 || ids[0].toUpperCase() !== '\#(attempt.uuidString)' ||
                current.searchParams.has('paymentId')) return;
            const result = document.querySelector('main [data-payment-result]');
            if (!['checking','pending'].includes(result?.dataset.paymentResult)) return;
            const form = result.querySelector('form[data-ee-checkout-cancel]');
            if (!form || form.method !== 'post' || !form.elements.csrf?.value || form.elements.outcome?.value !== 'cancel') return;
            const url = new URL(form.action);
            if (url.origin === location.origin && /^\/events\/cart-checkout\/[1-9][0-9]*\/?$/.test(url.pathname))
              form.requestSubmit();
          })()
          """#
        view.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let main = action.targetFrame?.isMainFrame ?? true
        let get = action.request.httpMethod == "GET"
        let clicked = action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        if main, let attempt = blockedAttempt, let from = webView.url, LiveLinks.returnID(from) == attempt,
           !get || url.path.hasPrefix("/pay/") || url.path.hasPrefix("/events/cart-checkout/") ||
            url.path.hasPrefix("/events/booth-payment/") {
            decisionHandler(.cancel)
            return
        }
        if !main {
            let map = url.scheme == "https" && ["www.google.com", "maps.google.com"].contains(url.host ?? "")
                      && url.path.hasPrefix("/maps/")
            decisionHandler(map || LiveLinks.isCustomerPage(url) || url.absoluteString == "about:blank" ? .allow : .cancel)
            return
        }
        guard LiveLinks.isCustomerPage(url) else {
            let frameURL = action.sourceFrame.request.url.flatMap { LiveLinks.isCustomerPage($0) ? $0 : nil }
            let source = recovery.submission ?? frameURL ?? webView.url
            decisionHandler(.cancel)
            if clicked && get && (LiveLinks.external(url) || LiveLinks.isShareMessage(url, from: webView.url)) {
                UIApplication.shared.open(url)
                return
            }
            guard get, action.sourceFrame.isMainFrame, payment == nil,
                  recovery.awaitingReturn == nil, pendingCheckout == nil, policyCheck == nil, url.scheme == "https",
                  url.path.hasPrefix("/pay/"), let source, LiveLinks.isCustomerPage(source) else { return }
            guard LiveLinks.checkoutRecoveryPage(for: url, from: source) != nil else {
                recovery.rejectPayment(from: source)
                end(failure: true)
                return
            }
            pendingCheckout = PendingCheckout(url: url, source: source, submission: recovery.submission,
                                              generation: generation)
            busy = true
            check?.cancel()
            poll?.cancel()
            timeout?.cancel()
            validateCheckout()
            return
        }
        guard recovery.awaitingReturn == nil, pendingCheckout == nil, policyCheck == nil else { decisionHandler(.cancel); return }
        if get, let incoming = LiveLinks.returnID(url), returnedAttempt == nil {
            // Also guard a result opened from the cart or order history.
            returnedAttempt = incoming
            userClosedCheckout = false
            waitingForResult = true
        }
        if get && LiveLinks.isCatalog(url) && (clicked || action.navigationType == .other) {
            decisionHandler(.cancel)
            // Never let a landing-page redirect drop an active return onto Events.
            if waitingForResult && activePayment != nil {
                end(failure: true)
                return
            }
            catalogRequested = true
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if clicked && get { load(url) }
            return
        }
        // Preserve the originating form's path through a hosted 303 redirect.
        // A retry always opens a GET, never a POST with a transfer or card amount.
        if !get {
            if recovery.submission != nil && action.navigationType == .formSubmitted {
                decisionHandler(.cancel)
                return
            }
            back = false
            clearPaymentReturn()
        } else if let attempt = returnedAttempt, LiveLinks.returnID(url) != attempt {
            clearPaymentReturn()
        }
        recovery.navigate(url, get: get)
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { decisionHandler(.allow); return }
        guard let http = response.response as? HTTPURLResponse, let url = http.url,
              LiveLinks.isCustomerPage(url), response.canShowMIMEType, http.statusCode < 500 else {
            end(failure: true)
            decisionHandler(.cancel)
            return
        }
        checkoutPolicy = nil
        if http.statusCode == 200, let host = HostedCheckoutPolicy.approvedHost(
            on: url, header: http.value(forHTTPHeaderField: "Content-Security-Policy")) {
            checkoutPolicy = (url, host, Date())
        }
        // Keep the server's form validation and customer-facing 4xx messages visible.
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if returnedAttempt != nil { statusStarted = .now }
        documentRevision &+= 1
        eventReady = false
        start()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard pendingCheckout == nil else { return }
        recovery.finish(webView.url)
        if recoveryCount > 0, let point = restoreOffset {
            webView.scrollView.setContentOffset(point, animated: false)
        }
        restoreOffset = nil
        recoveryCount = 0
        // The status document already queried the gateway. Don't refetch
        // the customer, cart and account for every pending poll.
        if !waitingForResult { pageRevision &+= 1 }
        end()
        checkPaymentResult()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        checkoutPolicy = nil
        policyCheck?.cancel()
        policyCheck = nil
        if let candidate = pendingCheckout {
            recovery.rejectPayment(from: candidate.source, candidate: candidate.url)
            pendingCheckout = nil
        }
        terminated = true
        generation &+= 1
        timeout?.cancel()
        poll?.cancel()
        recover()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard pendingCheckout == nil else { return }
        if (error as? URLError)?.code != .cancelled && (error as NSError).code != 102 { end(failure: true) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard pendingCheckout == nil else { return }
        if (error as? URLError)?.code != .cancelled { end(failure: true) }
    }
}

// WebKit can retain a live, responsive document but leave its remote layer
// black after the app switcher. Reattach that very same instance. This keeps
// the JS context, navigation history and form values without another request.
private final class BrowserSurface: UIView {
    func attach(_ web: WKWebView) {
        web.frame = bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(web)
    }

    func resume(_ web: WKWebView) {
        guard window != nil, web.superview === self else { return }
        let offset = web.scrollView.contentOffset
        UIView.performWithoutAnimation {
            web.removeFromSuperview()
            attach(web)
            web.setNeedsLayout()
            web.layoutIfNeeded()
            web.scrollView.setContentOffset(offset, animated: false)
            web.setNeedsDisplay()
        }
    }
}

private struct WebContent: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> BrowserSurface {
        let host = BrowserSurface()
        host.attach(view)
        return host
    }
    let covered: Bool
    func updateUIView(_ uiView: BrowserSurface, context: Context) {
        // WKWebView publishes a separate accessibility tree. A native
        // overlay must conceal both trees without destroying the session.
        uiView.accessibilityElementsHidden = covered
        view.accessibilityElementsHidden = covered
        uiView.isHidden = covered
    }
}

// SkipCash and issuer pages never receive the customer cookie jar, the
// app's script bridge, or injected JavaScript. Only the existing customer
// WKWebView can request the signed-in result from Elements.
private struct PaymentBrowser: UIViewRepresentable {
    let payment: HostedPayment
    @Binding var host: String
    let finish: (UUID, Bool) -> Void

    func makeCoordinator() -> CheckoutNavigation {
        CheckoutNavigation(payment: payment, host: $host, finish: finish)
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = context.coordinator.attach(to: container, configuration: config)
        web.load(URLRequest(url: payment.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        return container
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
    static func dismantleUIView(_ uiView: UIView, coordinator: CheckoutNavigation) {
        coordinator.stop()
    }
}

@MainActor
private final class CheckoutNavigation: NSObject, WKNavigationDelegate, WKUIDelegate {
    let payment: HostedPayment
    private let host: Binding<String>
    private let finish: (UUID, Bool) -> Void
    private var windows = [WKWebView]()
    private var finished = false

    init(payment: HostedPayment, host: Binding<String>, finish: @escaping (UUID, Bool) -> Void) {
        self.payment = payment
        self.host = host
        self.finish = finish
    }

    func attach(to container: UIView, configuration: WKWebViewConfiguration) -> WKWebView {
        let web = WKWebView(frame: container.bounds, configuration: configuration)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        windows.append(web)
        container.addSubview(web)
        return web
    }

    func stop() {
        finished = true
        for web in windows {
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.stopLoading()
            web.removeFromSuperview()
        }
        windows.removeAll()
    }

    private func complete(returned: Bool = true) {
        guard !finished else { return }
        finished = true
        finish(payment.id, returned)
    }

    private func allowed(_ url: URL) -> Bool {
        if url.absoluteString == "about:blank" { return true }
        guard let p = URLComponents(url: url, resolvingAgainstBaseURL: false),
              p.scheme == "https", let name = p.host?.lowercased(), !name.isEmpty,
              p.user == nil, p.password == nil, p.port == nil || p.port == 443 else { return false }
        // No account or website navigation inside the isolated gateway.
        return name != "elements.com.qa" && !name.hasSuffix(".elements.com.qa")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !finished, let target = action.request.url else { decisionHandler(.cancel); return }
        let top = action.targetFrame?.isMainFrame ?? action.sourceFrame.isMainFrame
        if LiveLinks.endsHostedCheckout(target, awaiting: payment.status, topLevel: top) {
            decisionHandler(.cancel)
            complete()
            return
        }
        // Bank and 3DS pages may open a secure popup.
        decisionHandler(allowed(target) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard !finished, let target = response.response.url else { decisionHandler(.cancel); return }
        if LiveLinks.endsHostedCheckout(target, awaiting: payment.status, topLevel: response.isForMainFrame) {
            decisionHandler(.cancel)
            complete()
            return
        }
        decisionHandler(allowed(target) && response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if !finished, windows.last === webView, let name = webView.url?.host { host.wrappedValue = name }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !finished, action.targetFrame == nil, let url = action.request.url,
              let container = webView.superview, windows.count < 3 else { return nil }
        if LiveLinks.endsHostedCheckout(url, awaiting: payment.status, topLevel: action.sourceFrame.isMainFrame) {
            complete()
            return nil
        }
        guard allowed(url) else { return nil }
        return attach(to: container, configuration: configuration)
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard !finished else { return }
        if webView === windows.first { complete(returned: false); return }
        windows.removeAll { $0 === webView }
        webView.removeFromSuperview()
        host.wrappedValue = windows.last?.url?.host ?? payment.url.host ?? ""
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { complete(returned: false) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled && (error as NSError).code != 102 { complete(returned: false) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { complete(returned: false) }
    }
}

private struct CheckoutSheet: View {
    let payment: HostedPayment
    let arabic: Bool
    let finish: (UUID, Bool) -> Void
    @State private var host = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { finish(payment.id, false) } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel(arabic ? "إغلاق الدفع" : "Close payment")
                Spacer(minLength: 0)
                Text(host.isEmpty ? payment.url.host ?? "" : host)
                    .font(.footnote.weight(.medium)).lineLimit(1).truncationMode(.head)
                    .environment(\.layoutDirection, .leftToRight)
                Spacer(minLength: 44)
            }.foregroundStyle(.white).padding(.horizontal, 6)
            Divider()
            PaymentBrowser(payment: payment, host: $host, finish: finish)
                .ignoresSafeArea(edges: .bottom)
        }.background(.black).interactiveDismissDisabled()
    }
}


struct WebScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var browser: EventBrowser
    @State private var authenticating = false
    @State private var initialChoice: SignInProvider?
    @ObservedObject var session: CustomerSession
    let arabic: Bool
    let showEvents: () -> Void

    init(initial: URL, arabic: Bool, session: CustomerSession, choice: SignInProvider? = nil, showEvents: @escaping () -> Void) {
        _initialChoice = State(initialValue: choice)
        _browser = StateObject(wrappedValue: EventBrowser(initial: initial, arabic: arabic, session: session))
        self.session = session
        self.arabic = arabic
        self.showEvents = showEvents
    }

    private var showingResult: Bool {
        browser.outcome != nil || (browser.waitingForResult && !browser.failed)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel(arabic ? "إغلاق" : "Close")
                if browser.back && !browser.waitingForResult {
                    Button { browser.previous() } label: {
                        Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                    }.accessibilityLabel(arabic ? "رجوع" : "Back")
                }
                Spacer(minLength: 0)
                if browser.busy { ProgressView().controlSize(.small) }
                Text(arabic ? "إليمنتس" : "Elements").font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                if !browser.waitingForResult && (!browser.busy || browser.eventReady) && !browser.failed {
                    EventCalendarButton(webView: browser.view, arabic: arabic)
                        .id(browser.documentRevision)
                }
                CartButton(session: session, arabic: arabic) {
                    browser.load(LiveLinks.localized(LiveLinks.page("cart/"), arabic: arabic))
                }.disabled(browser.busy || browser.waitingForResult)
                CustomerMenu(session: session, arabic: arabic, open: { destination in
                    browser.load(LiveLinks.localized(destination, arabic: arabic))
                }) {
                    showEvents()
                    dismiss()
                }.disabled(browser.busy || browser.waitingForResult)
            }.tint(.white).padding(.horizontal, 6).disabled(authenticating)
            Divider()
            if browser.failed {
                ContentUnavailableView {
                    Label(arabic ? "تعذر فتح الصفحة" : "Page unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(arabic ? "تحقق من الاتصال وسجلّ المعاملات قبل إعادة الدفع أو التحويل." : "Check your connection and transaction history before trying a payment or transfer again.")
                } actions: {
                    Button(arabic ? "حاول مجدداً" : "Try again", action: browser.retry).buttonStyle(.borderedProminent)
                    Button(arabic ? "الطلبات" : "Order history") { browser.load(LiveLinks.localized(LiveLinks.page("order-history/"), arabic: arabic)) }
                }
            } else {
                WebContent(view: browser.view, covered: showingResult)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(browser.waitingForResult || authenticating)
                    .allowsHitTesting(!browser.waitingForResult && !authenticating)
                    .overlay {
                        if !browser.waitingForResult && browser.busy && browser.view.url == nil {
                            ProgressView(arabic ? "جارٍ التحميل" : "Loading").padding(24)
                        }
                    }
            }
            // Keep providers below the flexible, scrolling form. The stack
            // accounts for the keyboard and the home indicator on its own.
            if !browser.waitingForResult && !browser.busy && !browser.failed && (!session.signedIn || authenticating) {
                AuthOptions(browser: browser.view, arabic: arabic, authenticating: $authenticating, initialChoice: $initialChoice, didSignIn: { resumeCart in
                    browser.didAuthenticate(resumeCart: resumeCart)
                    Task { await session.refresh() }
                })
                .id(browser.pageRevision)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            }
        }
        .background(.black)
        .accessibilityHidden(showingResult)
        .allowsHitTesting(!showingResult)
        .overlay {
            // Keep the authenticated browser alive underneath the native page.
            // Only Done closes the customer screen. Orders and My tickets keep
            // using this same persistent session without a new sign-in.
            if let outcome = browser.outcome {
                PaymentOutcomeView(outcome: outcome, arabic: arabic, tickets: {
                    browser.leaveResult(for: LiveLinks.page("my-tickets/"))
                }, orders: {
                    browser.leaveResult(for: LiveLinks.page("order-history/"))
                }, done: { dismiss() })
            } else if showingResult {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 18) {
                        ProgressView().tint(.white).controlSize(.large)
                            .accessibilityIdentifier("payment.waiting")
                        Text(arabic ? "يرجى الانتظار بينما نتحقق من عملية الدفع."
                                    : "Please wait while we verify your payment.")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("payment.waiting.message")
                    }
                    .padding(.horizontal, 28)
                    VStack {
                        Spacer()
                        Button(arabic ? "عرض الطلبات" : "View orders") {
                            browser.leaveResult(for: LiveLinks.page("order-history/"))
                        }.frame(minHeight: 48)
                    }
                }
            }
        }
        .interactiveDismissDisabled(showingResult)
        .onChange(of: session.identity) {
            // An outcome belongs only to the account that checked out.
            if showingResult { dismiss() }
        }
        .disabled(session.signingOut)
        .allowsHitTesting(!session.signingOut)
        .task(id: browser.pageRevision) {
            if browser.pageRevision > 0 { await session.refresh() }
        }
        .onChange(of: browser.outcome) { _, result in
            if result != nil { Task { await session.refresh() } }
        }
        .modifier(PrivacyCover(enabled: true))
        .onChange(of: phase, initial: true) { _, value in
            browser.sceneChanged(active: value == .active)
            if value == .active { Task { await session.refresh() } }
        }
        .alert(arabic ? "العودة إلى السلة؟" : "Return to cart?", isPresented: $browser.offerCancellation) {
            Button(arabic ? "إلغاء الطلب غير المدفوع" : "Cancel unpaid checkout", role: .destructive) { browser.cancelUnpaid() }
            Button(arabic ? "الاحتفاظ بالحجز" : "Keep reservation", role: .cancel) { browser.keepReservation() }
        } message: {
            Text(arabic ? "سنتحقق من الدفع مجدداً قبل إلغاء الطلب." : "Elements will recheck payment before releasing the reservation.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if phase == .active { browser.sceneChanged(active: true) }
        }
        .onChange(of: browser.catalogRequested) { _, requested in
            if requested { showEvents(); dismiss() }
        }
        .onDisappear { browser.stopIfDismissed() }
        .fullScreenCover(item: $browser.payment, onDismiss: browser.refreshPayment) { payment in
            CheckoutSheet(payment: payment, arabic: arabic, finish: browser.finishPayment)
        }
    }
}
