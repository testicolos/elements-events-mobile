import SwiftUI

@main
struct ElementsCustomerApp: App {
    @UIApplicationDelegateAdaptor(BoothPush.self) private var boothPush
    var body: some Scene {
        WindowGroup {
            CustomerHome()
                .modifier(LaunchCurtain())
                .environmentObject(boothPush)
                .preferredColorScheme(.dark)
                .tint(Color(red: 1, green: 0.29, blue: 0.31))
        }
    }
}

private enum SectionTab: Int, CaseIterable {
    case events, saved, elements, tickets, account
    var icon: Image {
        switch self {
        case .events: Image(systemName: "calendar")
        case .saved: Image(systemName: "bookmark")
        case .elements: Image("ElementsMark").resizable()
        case .tickets: Image(systemName: "ticket")
        case .account: Image(systemName: "person.crop.circle")
        }
    }
    func label(_ ar: Bool) -> String {
        switch self {
        case .events: ar ? "الفعاليات" : "Events"
        case .saved: ar ? "المحفوظات" : "Saved"
        case .elements: ar ? "إليمنتس" : "Elements"
        case .tickets: ar ? "تذاكري" : "My tickets"
        case .account: ar ? "الحساب" : "Account"
        }
    }
}

private struct Destination: Identifiable {
    let id = UUID()
    let url: URL
    var signIn: SignInProvider? = nil
}

// SwiftUI can report .inactive while a system sheet is in front. Cover
// app snapshots on backgrounding, then remove the cover on activation
// independently of network completion. Keep the underlying views mounted.
struct PrivacyCover: ViewModifier {
    let enabled: Bool
    @Environment(\.scenePhase) private var phase
    @State private var concealed = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if enabled && concealed {
                    ZStack {
                        Color(white: 0.055).ignoresSafeArea()
                        Image("ElementsMark").resizable().scaledToFit().frame(width: 54)
                    }
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: phase, initial: true) { _, value in
                if value == .background { concealed = true }
                if value == .active { concealed = false }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                concealed = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                concealed = false
            }
    }
}

struct CartButton: View {
    @ObservedObject var session: CustomerSession
    let arabic: Bool
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            Image(systemName: "bag").font(.title3).frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if session.cartCount > 0 {
                        Text(session.cartCount > 99 ? "99+" : String(session.cartCount))
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.white).padding(.horizontal, 4)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color(red: 0.79, green: 0.02, blue: 0.12), in: Capsule())
                            .accessibilityHidden(true)
                    }
                }
        }
        .tint(.white)
        .accessibilityLabel(arabic ? "السلة" : "Cart")
        .accessibilityValue(session.cartCount.formatted())
        .accessibilityIdentifier("customer.cart")
    }
}

struct CustomerMenu: View {
    @EnvironmentObject private var boothPush: BoothPush
    @ObservedObject var session: CustomerSession
    let arabic: Bool
    let open: (URL) -> Void
    let didSignOut: () -> Void
    @State private var failed = false

    var body: some View {
        if session.signedIn {
            Menu {
                Button { open(LiveLinks.page("wallet/")) } label: {
                    Label(arabic ? "محفظتي" : "My wallet", systemImage: "wallet.pass")
                }
                Button { open(LiveLinks.page("order-history/")) } label: {
                    Label(arabic ? "الطلبات والإيصالات" : "Orders and receipts", systemImage: "receipt")
                }
                Divider()
                Button(role: .destructive) {
                    Task {
                        do {
                            try await session.signOut(push: boothPush, arabic: arabic)
                            didSignOut()
                        } catch {
                            failed = true
                        }
                    }
                } label: {
                    Label(arabic ? "تسجيل الخروج" : "Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } label: {
                ZStack {
                    if session.signingOut {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "line.3.horizontal").font(.title3)
                    }
                }.frame(width: 44, height: 44)
            }
            .tint(.white)
            .accessibilityLabel(arabic ? "قائمة الحساب" : "Account menu")
            .accessibilityIdentifier("account.menu")
            .alert(arabic ? "تعذّر تسجيل الخروج" : "Couldn't sign out", isPresented: $failed) {
                Button(arabic ? "حسنًا" : "OK", role: .cancel) {}
            } message: {
                Text(arabic ? "تحقق من الاتصال وحاول مجددًا." : "Check your connection and try again.")
            }
        }
    }
}

private struct CustomerHome: View {
    @EnvironmentObject private var boothPush: BoothPush
    @State private var dismissedBooths: BoothDismissal?
    private var boothContext: BoothRefresh {
        BoothRefresh(active: phase == .active && web == nil && session.signedIn && !session.signingOut,
                     account: session.identity, signal: boothPush.refreshID, arabic: arabic)
    }
    @AppStorage("elements.arabic") private var arabic = Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
    @State private var tab = SectionTab.elements
    @State private var web: Destination?
    @StateObject private var session = CustomerSession()
    @State private var ticketsRevision = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var appeared = false

    private var languageSwitch: some View {
        Button {
            // Change text, locale and reading direction together, outside any
            // in-flight tab or disclosure animation.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { arabic.toggle() }
        } label: {
            ViewThatFits(in: .horizontal) {
                Text(arabic ? "الإنجليزية" : "العربية").fixedSize()
                Image(systemName: "globe")
            }
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(arabic ? "الإنجليزية" : "العربية")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Image("ElementsMark").resizable().scaledToFit().frame(width: 39, height: 42)
                            .accessibilityHidden(true)
                            .rotationEffect(.degrees(appeared || reduceMotion ? 0 : -45))
                        Text(tab.label(arabic)).font(.title2.bold())
                    }.fixedSize()
                    Text(tab.label(arabic)).font(.headline).lineLimit(2).minimumScaleFactor(0.72)
                }.accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                languageSwitch
                CartButton(session: session, arabic: arabic) { open(LiveLinks.page("cart/")) }
                CustomerMenu(session: session, arabic: arabic, open: open) {
                    ticketsRevision = UUID()
                    tab = .events
                }
            }
            .id(arabic)
            .padding(.leading, 17).padding(.trailing, 8).padding(.vertical, 7)
            Divider()
            if boothContext.active, session.booths.count > 0,
               dismissedBooths?.covers(count: session.booths.count, decisions: session.booths.decisions) != true {
                BoothBanner(inbox: session.booths, arabic: arabic) {
                    open(LiveLinks.page("booth-requests/"))
                } dismiss: {
                    // Hide the banner only. Reading requires viewing the actual rows.
                    dismissedBooths = BoothDismissal(count: session.booths.count, decisions: session.booths.decisions)
                }
            }
            Group {
                switch tab {
                case .events, .saved:
                    CatalogView(arabic: arabic, savedOnly: tab == .saved, visible: web == nil, onOpen: open)
                case .elements:
                    ElementsShowcase(arabic: arabic).id(arabic)
                case .tickets:
                    TicketsView(arabic: arabic, visible: web == nil, onOpen: open).id(ticketsRevision)
                case .account:
                    AccountLinks(session: session, arabic: arabic, open: open, choose: { provider in
                        guard web == nil, !session.signedIn, !session.signingOut else { return }
                        let url = LiveLinks.localized(LiveLinks.page("sign-in/"), arabic: arabic)
                        web = Destination(url: url, signIn: provider)
                    }) {
                        ticketsRevision = UUID()
                        tab = .events
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(y: appeared || reduceMotion ? 0 : 14)
            Divider()
            HStack(spacing: 0) {
                ForEach(SectionTab.allCases, id: \.rawValue) { item in
                    Button {
                        tab = item
                    } label: {
                        VStack(spacing: 5) {
                            item.icon.font(.title3).symbolVariant(item == tab ? .fill : .none)
                                .scaledToFit().frame(width: 27, height: 27).accessibilityHidden(true)
                            Text(item.label(arabic)).font(.caption.weight(.medium))
                                .lineLimit(2).minimumScaleFactor(0.75)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
                    }
                    .foregroundStyle(item == tab ? Color.accentColor : .secondary)
                    .accessibilityIdentifier(item == .elements ? "tab.elements" : item.label(arabic))
                    .accessibilityAddTraits(item == tab ? .isSelected : [])
                }
            }
            .id(arabic)
            .padding(.horizontal, 4).padding(.top, 4)
            .background(Color(white: 0.055).ignoresSafeArea())
        }
        .background(Color.black.ignoresSafeArea())
        .disabled(session.signingOut)
        .onChange(of: session.identity) {
            dismissedBooths = nil
            boothPush.reset()
            if !session.signedIn { _ = boothPush.consumeTap() }
        }
        .onChange(of: session.booths) {
            if session.booths.count == 0 { dismissedBooths = nil }
        }
        .task(id: boothContext) {
            guard boothContext.active else { return }
            while !Task.isCancelled {
                let refreshed = await session.refreshBooths()
                guard !Task.isCancelled else { return }
                if refreshed, boothPush.consumeTap(for: session.boothConsentKey),
                   session.booths.count > 0, web == nil {
                    open(LiveLinks.page("booth-requests/"))
                    return
                }
                await boothPush.sync(session: session, arabic: arabic, refreshed: refreshed)
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: phase == .active && web == nil) {
            // While the web screen is open it owns the cart bridge. A native
            // refresh must never replace the session during a payment.
            guard phase == .active, web == nil else { return }
            while !Task.isCancelled {
                await session.refresh()
                if !session.signedIn && !Task.isCancelled { _ = boothPush.consumeTap() }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.55)) { appeared = true } }
        .onOpenURL { url in
            guard web == nil, !session.signingOut, let share = LiveLinks.invitation(url.absoluteString) else { return }
            open(share)
        }
        .fullScreenCover(item: $web, onDismiss: {
            ticketsRevision = UUID()
        }) { destination in
            WebScreen(initial: destination.url, arabic: arabic, session: session, choice: destination.signIn) { tab = .events }
        }
        .modifier(PrivacyCover(enabled: tab == .tickets || tab == .account))
        .onChange(of: session.signedIn) { ticketsRevision = UUID() }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: arabic ? "ar_QA" : "en_QA"))
    }

    private func open(_ url: URL) {
        if LiveLinks.isCatalog(url) {
            tab = .events
        } else if LiveLinks.isCustomerPage(url) {
            web = Destination(url: LiveLinks.localized(url, arabic: arabic))
        } else if LiveLinks.external(url) {
            UIApplication.shared.open(url)
        }
    }
}

private struct AccountLinks: View {
    @EnvironmentObject private var boothPush: BoothPush
    @ObservedObject var session: CustomerSession
    let arabic: Bool
    let open: (URL) -> Void
    let choose: (SignInProvider) -> Void
    let didSignOut: () -> Void
    @State private var logoutFailed = false
    @State private var showingPrivacy = false
    @State private var tableLinkExpanded = false
    @State private var invitation = ""
    @State private var invalidInvitation = false

    private func openInvitation() {
        guard let link = LiveLinks.invitation(invitation) else {
            invalidInvitation = true
            return
        }
        invalidInvitation = false
        invitation = ""
        open(link)
    }

    var body: some View {
        List {
            Section {
                if session.signedIn {
                    row("Profile", "الملف الشخصي", "person", "profile/")
                    row("My wallet", "محفظتي", "wallet.pass", "wallet/")
                    row("Orders and receipts", "الطلبات والإيصالات", "receipt", "order-history/")
                    row("Reservation requests", "طلبات الحجز", "calendar.badge.clock", "booth-requests/")
                        .badge(session.booths.count)
                    row("My tickets and refunds", "التذاكر والاسترداد", "ticket", "my-tickets/")
                    Button(role: .destructive) {
                        Task {
                            do {
                                try await session.signOut(push: boothPush, arabic: arabic)
                                didSignOut()
                            } catch { logoutFailed = true }
                        }
                    } label: {
                        Label(arabic ? "تسجيل الخروج" : "Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(minHeight: 38)
                    }.accessibilityIdentifier("account.signOut")
                } else {
                    row("Sign in", "تسجيل الدخول", "person", "sign-in/")
                    row("Register", "إنشاء حساب", "person.badge.plus", "register/")
                }
            }
            if session.signedIn && BoothPush.configured && (session.booths.pushAvailable || boothPush.enabled) {
                Section {
                    Button {
                        boothPush.toggle(session: session, arabic: arabic)
                    } label: {
                        HStack {
                            Label(boothPush.enabled
                                  ? (arabic ? "إيقاف إشعارات طلبات الحجز" : "Turn off booth alerts")
                                  : (arabic ? "تفعيل إشعارات طلبات الحجز" : "Turn on booth alerts"),
                                  systemImage: boothPush.enabled ? "bell.slash" : "bell")
                            if boothPush.working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(boothPush.working)
                    .accessibilityIdentifier("booth.push.toggle")
                } footer: {
                    if boothPush.enabled && (!session.booths.pushAvailable || !boothPush.registered(arabic: arabic)) {
                        Text(arabic ? "بانتظار مزامنة الإشعارات. ستستمر التحديثات داخل التطبيق."
                             : "Waiting to sync booth alerts. In-app updates remain available.")
                    } else {
                        Text(arabic ? "إشعار خاص على هذا الجهاز عند قبول الطلب أو رفضه خلال جلسة تسجيل الدخول الحالية."
                             : "Get a private alert on this iPhone when your booth request is accepted or declined during this sign-in.")
                    }
                }
            }
            Section {
                DisclosureGroup(isExpanded: $tableLinkExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(arabic
                             ? "ألصق رابط حصتك من صاحب الحجز. يمكنك مراجعة المبلغ والمهلة قبل الدفع."
                             : "Paste the individual link from your table organizer. Review the amount and deadline before paying.")
                            .font(.subheadline)
                        TextField(arabic ? "رابط الحصة" : "Table share link", text: $invitation)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                            .environment(\.layoutDirection, .leftToRight)
                            .accessibilityIdentifier("table.invitation")
                            .privacySensitive()
                            .onChange(of: invitation) { invalidInvitation = false }
                            .submitLabel(.go).onSubmit { openInvitation() }
                        if invalidInvitation {
                            Text(arabic ? "ألصق رابط دفع الحصة الكامل من إليمنتس فقط." : "Paste only the full Elements table share link.")
                                .font(.footnote).foregroundStyle(Color.accentColor)
                        }
                        Button(arabic ? "عرض حصتي" : "View my share", action: openInvitation)
                            .buttonStyle(.borderedProminent).disabled(invitation.isEmpty)
                    }
                    .padding(.vertical, 8)
                } label: {
                    Label(arabic ? "فتح رابط طاولة" : "Open a table link", systemImage: "link")
                        .frame(minHeight: 38)
                }
            } footer: {
                Text(arabic
                     ? "لتقسيم المبلغ، أضف طاولة واحدة إلى سلّة فارغة. يظهر خيار التقسيم عند الدفع إذا كان مفعّلاً لحسابك."
                     : "To split a bill, add one table to an empty cart. Eligible accounts can choose Split Payment at checkout.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                row("Help and contact", "المساعدة والتواصل", "envelope", "https://elements.com.qa/#elements-home-contact")
                Button { showingPrivacy = true } label: {
                    HStack {
                        Label(arabic ? "سياسة الخصوصية" : "Privacy policy", systemImage: "hand.raised")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 38)
                }
                .tint(.primary)
                .accessibilityIdentifier("account.privacy")
                row("Terms and conditions", "الشروط والأحكام", "doc.text", "https://elements.com.qa/terms/")
            }
            if session.signedIn {
                Section {
                    row("Delete account", "حذف الحساب", "trash", "api/mobile/v1/account-deletion", destructive: true)
                } footer: {
                    Text(arabic
                         ? "أدخل الرمز المرسل إلى بريدك الإلكتروني وأكّد الحذف. سيُحذف حسابك نهائيًا على الفور إلا إذا كان لديك رصيد في المحفظة أو تذاكر أو حجوزات نشطة أو دفعات أو مبالغ مستردة معلّقة. في هذه الحالة يبقى حسابك نشطًا حتى يراجع فريقنا طلبك."
                         : "Enter the code sent to your email and confirm permanent deletion. Deletion is immediate unless you have wallet credit, active tickets or bookings, or a pending payment or refund. Your account stays active during staff review.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !session.signedIn {
                SignInChoices(arabic: arabic, choose: choose)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Color.black)
            }
        }
        // List reuses UIKit cells, including the prior language's text
        // measurements and leading edge. Replace only those cells. Keep
        // the active tab, session, disclosure state and draft outside it.
        .id(arabic)
        .multilineTextAlignment(.leading)
        .alert(arabic ? "تعذّر تحديث الإشعارات" : "Couldn't update notifications", isPresented: $boothPush.failed) {
            Button(arabic ? "حسنًا" : "OK", role: .cancel) {}
        }
        .alert(arabic ? "تعذّر تسجيل الخروج" : "Couldn't sign out", isPresented: $logoutFailed) {
            Button(arabic ? "حسنًا" : "OK", role: .cancel) {}
        } message: {
            Text(arabic ? "تحقق من الاتصال وحاول مجددًا." : "Check your connection and try again.")
        }
        .task { await session.refresh() }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { invitation = "" }
        .sheet(isPresented: $showingPrivacy) {
            PhonePrivacyNotice(arabic: arabic)
        }
    }

    private func row(_ en: String, _ ar: String, _ icon: String, _ path: String, destructive: Bool = false) -> some View {
        let external = path.hasPrefix("https://")
        return Button {
            open(external ? URL(string: path)! : LiveLinks.page(path))
        } label: {
            HStack {
                Label {
                    Text(verbatim: arabic ? ar : en)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: icon)
                }
                Spacer()
                Image(systemName: external ? "arrow.up.right" : "chevron.forward").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 38)
        }
        .tint(destructive ? .red : .primary)
    }
}

// Packaged in the iPhone binary. Reading this notice needs no web session.
private struct PhonePrivacyNotice: View {
    let arabic: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("elements.savedEvents") private var saved = ""
    @State private var confirmClear = false

    private var sections: [(String, String)] {
        arabic ? [
            ("التصفّح على آيفون", "يمكنك استعراض الفعاليات دون حساب. يجري البحث في قائمة الفعاليات على جهازك. تُحفظ اللغة والفعاليات المحفوظة محليًا حتى تغيّرها أو تمسح بيانات التطبيق. حذف الحساب لا يمسح هذه الإعدادات. المفضلة التي تضيفها إلى حسابك عبر صفحات الحجز تُحفظ على خوادمنا."),
            ("الحساب والتذاكر", "إنشاء الحساب مخصّص للبالغين من سن ١٨ عامًا. تبقى شروط حضور كل فعالية مستقلة. نستخدم الاسم والبريد الإلكتروني والهاتف ومعرّف الحساب وبصمة كلمة المرور للتحقّق من الحساب وإصدار التذاكر واستعادة الدخول. صورة الملف الشخصي اختيارية. نسجّل اختيارات الحجز والأسعار والخصومات والموافقة على الشروط ورموز التذاكر والدخول وطلبات الدعم والاسترداد. قد نحتاج إلى اسم حساب إنستغرام عام لمراجعة حجز خاص أو إلى رقم اللوحة ودولة التسجيل لموقف سيارة."),
            ("من يعالج بياناتك", "يستخدم الموظفون ومنظّمو الفعاليات المخوّلون المعلومات اللازمة للحجز والدخول والمواقف وتسوية الطلبات، وقد يستخدمون تقارير وقوائم دخول مؤقتة دون اتصال. يقدّم مزوّدو الاستضافة والبريد الإلكتروني خدمات التخزين وإرسال الرسائل. قد تعالج هذه الجهات معلومات خارج قطر. لا يطلب التطبيق موقعك الجغرافي. قد تتلقّى خرائط جوجل أو أوبن ستريت ماب عنوان الإنترنت ومنطقة الفعالية عند عرض الخريطة."),
            ("الدفع", "نرسل إلى سكيب كاش اسمك وبريدك وهاتفك والمبلغ ومرجع العملية لإتمام الدفع. تُدخل معلومات الدفع في صفحة مزوّد الخدمة. نتلقّى المراجع وحالة الدفع والاسترداد وقد نتلقّى سبب رفض العملية. تخضع سجلات مزوّد الدفع لسياسة الخصوصية الخاصة به."),
            ("خيارات تسجيل الدخول", "تتحقق Apple وجوجل من هويتك خارج صفحة الحجز. تستخدم إليمنتس معرّف الخدمة والبريد المؤكد للوصول إلى حسابك. يمكنك إخفاء بريدك الشخصي لدى Apple أو الاستمرار بالبريد وكلمة المرور."),
            ("إشعارات الحجز", "عند تفعيل إشعارات طلبات الحجز، تستخدم إليمنتس رمز الإشعارات على هذا الجهاز واللغة لإرسال تنبيه خاص عبر آبل خلال جلسة الدخول الحالية. افتح التطبيق للاطلاع على القرار. يمكنك إيقاف الإشعارات من الحساب أو إعدادات آيفون."),
            ("ملفات الارتباط والخيارات", "تحمي الملفات الضرورية النماذج وتحفظ تسجيل الدخول حتى ١٢ ساعة وسلّة الزائر حتى ساعة ولغة صفحات الحجز حتى سنة. يمكنك قبول التحليلات الاختيارية أو رفضها وتغيير اختيارك من إعدادات ملفات تعريف الارتباط في صفحات الحجز. نحفظ الاختيار لمدة ١٨٠ يومًا. عند الموافقة نستخدم معرّف زائر لمدة ٣٠ يومًا ومصدر الزيارة لمدة ٣٠ دقيقة وإحالة لمدة ٢٤ ساعة. قد نربط مشاهدات الفعاليات بإتمام الطلب ونحتفظ بنسبة الإحالة إلى الطلب المدفوع. يمكنك الحجز دون هذه التحليلات. لا نستخدم بيانات الحجز لإرسال إعلانات دون موافقة منفصلة يمكنك سحبها."),
            ("مدة الاحتفاظ", "نحتفظ بملفك وصورتك أثناء استخدام الحساب. بعد ٢٤ شهرًا من الخمول نمنحك ٣٠ يومًا لتسجيل الدخول قبل إغلاق الحساب، ونؤجّل الإغلاق للطلبات القائمة. تبقى التذاكر السابقة في سجلك حتى ١٢ شهرًا بعد الفعالية. نحذف تفاصيل الدخول المرتبطة بك خلال ٩٠ يومًا، وقوائم الدخول المؤقتة خلال ٤٨ ساعة من مطابقة السجلات. نحذف تفاصيل المركبة وإنستغرام خلال سبعة أيام من الفعالية أو الرفض أو الإلغاء."),
            ("السجلات والنسخ الاحتياطية", "نحدّد مدة بيانات التحليل التفصيلية وسجلات الأمن بـ٩٠ يومًا، وطلبات الدعم الاعتيادية بـ١٢ شهرًا من إغلاقها والنسخ الاحتياطية الدورية بـ٣٠ يومًا. نحتفظ بالمراسلات التجارية المطلوبة لخمس سنوات وبالسجلات المحاسبية والمستندات المؤيّدة لعشر سنوات تلي السنة المعنية. قد نحتفظ بالحدّ اللازم لمدة أطول لالتزام قانوني أو تحقيق أو نزاع قائم. نقيّد الوصول إلى هذه السجلات."),
            ("تقسيم المبلغ والمحفظة", "نسجّل مبالغ الحصص وحالتها وأرصدة المحفظة والتحويلات. يظهر لصاحب الحجز المبلغ المدفوع من كل حصة. إذا انتهت مهلة الحجز قبل اكتمال الدفع، يُضاف المبلغ إلى محفظة الدافع المسجّل. إذا دفعت كضيف، يُضاف المبلغ إلى محفظة صاحب الحجز ويظهر له رقم هاتفك والمبلغ. نستخدم البريد الإلكتروني للمستلم لعرض اسمه قبل تأكيد التحويل. تُظهر سجلات التحويل اسم الطرف الآخر. شارك رابط الدفع مع الشخص المعني فقط. إذا اخترت واتساب، يُفتح الرابط ونص الدعوة في واتساب."),
            ("حذف الحساب", "من «الحساب» اختر «حذف الحساب». أدخل رمز البريد المؤلّف من ستة أرقام خلال عشر دقائق ثم أكّد الحذف النهائي. نزيل الملف ونسجّل خروجك من جميع الأجهزة فورًا إلا إذا كان لديك رصيد في المحفظة أو تذاكر أو حجوزات نشطة أو دفعات أو مبالغ مستردة معلّقة. في هذه الحالة يبقى الحساب نشطًا أثناء المراجعة. نسعى إلى توضيح الخطوات التالية خلال سبعة أيام ونبلغك عند إتمام الحذف. قد تبقى مراجع مالية ومعرّف داخلي معطّل في السجلات المطلوبة. لا يكفي حذف التطبيق لإغلاق الحساب."),
            ("حقوقك والتواصل معنا", "يمكنك طلب الاطّلاع على بياناتك أو نسخة منها أو تصحيحها أو حذفها أو الاعتراض على معالجتها أو سحب موافقتك. قد نتحقّق من هويتك. نردّ خلال ٣٠ يومًا تقويميًا ونوضح سبب أي رفض. يحقّ لك تقديم شكوى إلى الوكالة الوطنية للأمن السيبراني في قطر.")
        ] : [
            ("Browsing on iPhone", "You can browse without signing in. Search runs on your iPhone. Your language and saved events stay on this device until you change them or erase local app data. Deleting your account leaves those settings in place. Favourites saved to your account through booking pages are stored on our servers."),
            ("Accounts and tickets", "Registration is for adults aged 18 or older. Each event has its own entry rules. We use your name, email, phone, account ID and a password hash to verify your account, issue tickets and restore access. A profile photo is optional. We record booking choices, prices, discounts, acceptance of terms, ticket codes, entries and support or refund requests. We may need a public Instagram username to review a special reservation or a plate number and country of registration for parking."),
            ("Who handles your data", "Authorized staff and event hosts use the details needed for bookings, parking, entry and customer service. They may use restricted reports and temporary offline entry lists. Hosting and email providers store data and deliver messages. Providers may process information outside Qatar. The app does not request your GPS location. Google Maps or OpenStreetMap may receive your IP address and the venue area when a map loads."),
            ("Payments", "We send your name, email, phone, amount and transaction reference to SkipCash. You enter payment details on the provider’s checkout page. We receive transaction references, payment and refund status and sometimes a reason for a decline. SkipCash handles its records under its own privacy policy."),
            ("Optional sign-in", "Apple and Google verify your identity outside the booking page. Elements uses a provider identifier and verified email to find your account. Apple can keep your personal email private. You can continue using email and password instead."),
            ("Booth notifications", "When you turn on booth alerts, Elements uses this iPhone’s notification token and language to send a private update through Apple during your current sign-in. Open the app to see the decision. Turn alerts off in Account or in iPhone Settings."),
            ("Cookies and choices", "Essential cookies protect forms, keep you signed in for up to 12 hours and remember a guest cart for up to one hour and booking language for up to a year. Accept or decline optional analytics and change your choice in Cookie settings on booking pages. We remember the choice for 180 days. With permission, a visitor ID lasts up to 30 days, a traffic source cookie 30 minutes and a referral cookie 24 hours. We may connect event views to checkout and keep a referral credit with a paid order. You can book without analytics. Promotional messages require separate consent, which you can withdraw."),
            ("How long we keep data", "We keep your profile and photo while you use the account. After 24 months of inactivity, we give you 30 days to sign in before closure. Open bookings and payments pause closure. Ticket history is available for up to 12 months after an event. We remove identifiable entry logs within 90 days and dispose of temporary registers within 48 hours after reconciliation. We clear parking and Instagram details within seven days of the event, cancellation or rejection."),
            ("Records and backups", "Our limits are 90 days for detailed analytics and security logs, 12 months after closure for routine support and 30 days for rolling backups. We keep required business correspondence for five years and accounting records and supporting documents for ten years after the relevant year. We restrict access and may retain necessary records longer for legal obligations, investigations or open disputes."),
            ("Split payments and wallet", "We record each share’s amount and status, wallet balances and transfers. The organizer sees payment progress. If the reservation expires before full payment, signed-in payers receive credit in their own wallet. If you pay as a guest, the organizer receives the credit and can see your phone number and amount. We use the recipient’s email to show their name before you confirm a transfer. Transfer history displays the other customer’s name. Share payment links only with their intended recipients. Choosing WhatsApp opens the link and invitation text in WhatsApp."),
            ("Deleting your account", "Choose Account → Delete account. Enter the six-digit email code within ten minutes and confirm permanent deletion. We remove your profile and sign you out everywhere immediately unless wallet credit, active tickets, bookings, payments or refunds require staff review. In that case your account stays active. We aim to explain the next steps within seven days and notify you when deletion is complete. Required records may retain financial references and a disabled internal customer ID. Removing the app leaves the account open."),
            ("Your rights", "Contact us to access, copy, correct or delete your data, object to processing or withdraw consent. We may verify your identity. We respond within 30 calendar days and explain any refusal. You may complain to Qatar’s National Cyber Security Agency.")
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Label(arabic ? "إليمنتس على آيفون" : "Elements for iPhone", systemImage: "hand.raised.fill")
                        .font(.title2.bold()).foregroundStyle(Color.accentColor)
                    Text(arabic
                         ? "تدير شركة إليمنتس إكسباي إيفنتس تطبيق إليمنتس في قطر. يشمل هذا الإشعار التطبيق وصفحات التذاكر التي تفتحها داخله."
                         : "Elements Expi Events operates Elements Experience in Qatar. This notice covers the app and the ticketing pages you open inside it.")
                    ForEach(sections, id: \.0) { item in
                        Divider()
                        VStack(alignment: .leading, spacing: 9) {
                            Text(item.0).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(item.1).foregroundStyle(Color(white: 0.84))
                        }
                    }
                    Link("info@elements.com.qa", destination: URL(string: "mailto:info@elements.com.qa")!)
                        .environment(\.layoutDirection, .leftToRight)
                    Link(arabic ? "سياسة خصوصية سكيب كاش" : "SkipCash privacy policy",
                         destination: URL(string: "https://skipcash.app/privacypolicy")!)
                    if !saved.isEmpty {
                        Button(arabic ? "مسح الفعاليات المحفوظة على هذا الجهاز" : "Clear saved events on this iPhone", role: .destructive) {
                            confirmClear = true
                        }
                        .confirmationDialog(arabic ? "مسح الفعاليات المحفوظة؟" : "Clear saved events?", isPresented: $confirmClear) {
                            Button(arabic ? "مسح" : "Clear", role: .destructive) { saved = "" }
                            Button(arabic ? "إلغاء" : "Cancel", role: .cancel) {}
                        }
                    }
                }
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            }
            .navigationTitle(arabic ? "سياسة الخصوصية" : "Privacy policy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(arabic ? "تم" : "Done") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: arabic ? "ar_QA" : "en_QA"))
    }
}
