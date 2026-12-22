import SwiftUI
import SafariServices
import WebKit

private struct HostedPayment: Identifiable {
    let id = UUID()
    let url: URL
}

@MainActor
private final class EventBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let view: WKWebView
    @Published var payment: HostedPayment?
    @Published var catalogRequested = false
    @Published private(set) var busy = false
    @Published private(set) var back = false
    @Published private(set) var failed = false
    private var returnURL: URL?
    private var retryURL: URL
    private var canReturn = true
    private var submittedPage: URL?
    private let arabic: Bool

    init(initial: URL, arabic: Bool) {
        self.arabic = arabic
        retryURL = initial
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.applicationNameForUserAgent = "ElementsCustomer/1.0"
        // Use the existing email registration and login forms. Remove website
        // navigation in the app only. The native menu uses the mobile logout API.
        let adapt = """
        if (location.origin === 'https://elements.com.qa' && location.pathname.startsWith('/events/')) {
          const main = document.querySelector('main.ee-main');
          if (main) {
            const trim = () => document.querySelectorAll('header.ee-site-header, footer#colophon, nav.ee-nav, .ee-google-sign-in, form[action*="/sign-in/google"], .ee-site-menu-toggle, .hc-nav-trigger, .hc-offcanvas-nav').forEach(n => n.remove());
            trim();
            document.addEventListener('DOMContentLoaded', trim, {once:true});
            window.addEventListener('load', trim, {once:true});
            document.documentElement.style.setProperty('--ee-site-header-height','0px');
            // The site's floating Continue button can hide reservation links on
            // iPhone. Keep it in the summary until there is a valid selection.
            const submit = main.querySelector('[data-ee-ticket-submit]');
            if (submit) {
              const place = () => {
                if (submit.disabled) {
                  submit.style.setProperty('position','static','important');
                } else {
                  submit.style.removeProperty('position');
                }
              };
              place();
              new MutationObserver(place).observe(submit,{attributes:true,attributeFilter:['disabled']});
            }
          }
        }
        """
        config.userContentController.addUserScript(WKUserScript(source: adapt, injectionTime: .atDocumentEnd,
                                                                 forMainFrameOnly: true, in: .defaultClient))
        if let resource = Bundle.main.url(forResource: "CustomerLanguage", withExtension: "js"),
           let script = try? String(contentsOf: resource, encoding: .utf8) {
            let source = "(function(arabic) {\n" + script + "\n})(\(arabic ? "true" : "false"));"
            config.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                                                     forMainFrameOnly: true, in: .defaultClient))
        }
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .black
        view.underPageBackgroundColor = .black
        view.allowsLinkPreview = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        load(initial)
    }

    func load(_ url: URL) {
        guard LiveLinks.isCustomerPage(url) else { return }
        submittedPage = nil
        failed = false
        busy = true
        retryURL = url
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
    }

    func retry() { load(retryURL) }

    func previous() {
        if canReturn, let url = view.backForwardList.backItem?.url,
           LiveLinks.isCustomerPage(url) {
            // History is limited to the navigation before the first form POST.
            view.goBack()
        }
    }

    func refreshPayment() {
        guard let status = returnURL else { return }
        returnURL = nil
        canReturn = false
        back = false
        load(status)
    }

    private func end(failure: Bool = false) {
        busy = false
        submittedPage = nil
        back = canReturn && view.canGoBack
        failed = failure
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let main = action.targetFrame?.isMainFrame ?? true
        let get = action.request.httpMethod == "GET"
        let clicked = action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        if !main {
            let map = url.scheme == "https" && ["www.google.com", "maps.google.com"].contains(url.host ?? "")
                      && url.path.hasPrefix("/maps/")
            decisionHandler(map || LiveLinks.isCustomerPage(url) || url.absoluteString == "about:blank" ? .allow : .cancel)
            return
        }
        guard LiveLinks.isCustomerPage(url) else {
            let source = submittedPage ?? webView.url
            decisionHandler(.cancel)
            if get, action.sourceFrame.isMainFrame,
               let status = LiveLinks.paymentStatus(for: url, from: source) {
                guard payment == nil, returnURL == nil else { return }
                end()
                returnURL = LiveLinks.localized(status, arabic: arabic)
                payment = HostedPayment(url: url)
            } else if clicked && get && (LiveLinks.external(url) || LiveLinks.isShareMessage(url, from: webView.url)) {
                UIApplication.shared.open(url)
            } else if url.host == "api.skipcash.app" {
                retryURL = LiveLinks.localized(LiveLinks.recoveryPage(for: source ?? LiveLinks.root), arabic: arabic)
                end(failure: true)
            }
            return
        }
        if get && LiveLinks.isCatalog(url) && (clicked || action.navigationType == .other) {
            decisionHandler(.cancel)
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
        submittedPage = get ? nil : url
        if !get { canReturn = false; back = false }
        retryURL = get ? url : LiveLinks.localized(LiveLinks.recoveryPage(for: url), arabic: arabic)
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
        // Keep the server's form validation and customer-facing 4xx messages visible.
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        busy = true
        failed = false
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { end(failure: true) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled && (error as NSError).code != 102 { end(failure: true) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { end(failure: true) }
    }
}

private struct WebContent: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct PaymentBrowser: UIViewControllerRepresentable {
    let payment: HostedPayment
    @Binding var presented: HostedPayment?

    func makeCoordinator() -> Coordinator { Coordinator($presented) }
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        var value: Binding<HostedPayment?>
        init(_ value: Binding<HostedPayment?>) { self.value = value }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { value.wrappedValue = nil }
    }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let safari = SFSafariViewController(url: payment.url)
        safari.delegate = context.coordinator
        return safari
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct WebScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var browser: EventBrowser
    @ObservedObject var session: CustomerSession
    let arabic: Bool
    let showEvents: () -> Void

    init(initial: URL, arabic: Bool, session: CustomerSession, showEvents: @escaping () -> Void) {
        _browser = StateObject(wrappedValue: EventBrowser(initial: initial, arabic: arabic))
        self.session = session
        self.arabic = arabic
        self.showEvents = showEvents
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel(arabic ? "إغلاق" : "Close")
                if browser.back {
                    Button { browser.previous() } label: {
                        Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                    }.accessibilityLabel(arabic ? "رجوع" : "Back")
                }
                Spacer(minLength: 0)
                if browser.busy { ProgressView().controlSize(.small) }
                Text(arabic ? "إليمنتس" : "Elements").font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                Button { browser.load(LiveLinks.localized(LiveLinks.page("cart/"), arabic: arabic)) } label: {
                    Image(systemName: "bag").frame(width: 44, height: 44)
                }.accessibilityLabel(arabic ? "السلة" : "Cart")
                CustomerMenu(session: session, arabic: arabic, open: { destination in
                    browser.load(LiveLinks.localized(destination, arabic: arabic))
                }) {
                    showEvents()
                    dismiss()
                }.disabled(browser.busy)
            }.tint(.white).padding(.horizontal, 6)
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
                WebContent(view: browser.view).privacySensitive()
                    .overlay {
                        if browser.busy && browser.view.url == nil {
                            ProgressView(arabic ? "جارٍ التحميل" : "Loading").padding(24)
                        }
                    }
            }
        }
        .background(.black)
        .disabled(session.signingOut)
        .allowsHitTesting(!session.signingOut)
        .task(id: browser.busy) {
            if !browser.busy { await session.refresh() }
        }
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
        .onChange(of: browser.catalogRequested) { _, requested in
            if requested { showEvents(); dismiss() }
        }
        .sheet(item: $browser.payment, onDismiss: browser.refreshPayment) { payment in
            VStack(spacing: 0) {
                Text(arabic ? "بعد الدفع، اضغط على تم للتحقق من حالة الدفع." : "After checkout, tap Done to check your payment status.")
                    .font(.footnote).padding(12)
                PaymentBrowser(payment: payment, presented: $browser.payment).ignoresSafeArea(edges: .bottom)
            }
        }
    }
}
