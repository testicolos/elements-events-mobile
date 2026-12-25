import SwiftUI
import UserNotifications

struct BoothInbox: Equatable {
    var count = 0
    var pushAvailable = false
    var decisions: BoothDecisions?

    func title(arabic: Bool) -> String {
        if count == 1, let decisions {
            if decisions.accepted.count == 1 {
                return arabic ? "تم قبول طلب الحجز" : "Booth request accepted"
            }
            if decisions.declined.count == 1 {
                return arabic ? "تم رفض طلب الحجز" : "Booth request declined"
            }
        }
        return arabic ? "تحديثات طلبات الحجز" : "Booth request updates"
    }

    func detail(arabic: Bool) -> String {
        if count > 1, let decisions {
            let yes = decisions.accepted.count, no = decisions.declined.count
            return arabic ? "المقبولة \(yes) · المرفوضة \(no)" : "Accepted \(yes) · Declined \(no)"
        }
        return arabic ? "عرض طلبات الحجز" : "View reservation requests"
    }
}

struct BoothBanner: View {
    let inbox: BoothInbox
    let arabic: Bool
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge.fill").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(inbox.title(arabic: arabic)).font(.subheadline.bold())
                        Text(inbox.detail(arabic: arabic)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("booth.open")
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel(arabic ? "إخفاء التنبيه" : "Dismiss notification")
            .accessibilityIdentifier("booth.dismiss")
        }
        .buttonStyle(.plain)
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 8)
        .background(Color(white: 0.10)).privacySensitive()
    }
}

// A push is only a prompt to refresh. All destinations and decision text
// come from the currently authenticated account, never the APNs payload.
@MainActor
final class BoothPush: NSObject, ObservableObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let preference = "elements.boothOptIn"
    #if ELEMENTS_BOOTH_PUSH && !targetEnvironment(simulator)
    static let configured = true
    #else
    static let configured = false
    #endif

    @Published private(set) var refreshID = UUID()
    @Published private(set) var working = false
    @Published private(set) var enabled = false
    @Published var failed = false
    private var taps = BoothTaps()
    private var explicitChange = false
    private var storedPreference: String? { UserDefaults.standard.string(forKey: Self.preference) }
    private var operation: Task<Void, Never>?
    private var token: String?
    private var account: UUID?
    private var syncedLanguage: Bool?
    private var waitingForToken = false
    private var timeout: Task<Void, Never>?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken data: Data) {
        guard Self.configured, storedPreference != nil else { return }
        guard (16...256).contains(data.count) else { finishRegistration(success: false); return }
        let fresh = data.map { String(format: "%02x", $0) }.joined()
        if token != fresh { syncedLanguage = nil }
        token = fresh
        if BoothRegistration.removing(storedPreference) { UIApplication.shared.unregisterForRemoteNotifications() }
        finishRegistration(success: true)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        finishRegistration(success: false)
    }

    private func finishRegistration(success: Bool) {
        timeout?.cancel()
        waitingForToken = false
        if !success {
            token = nil
            if explicitChange {
                failed = true
                explicitChange = false
            }
            return // Wait for the next scheduled check instead of retrying recursively.
        }
        refreshID = UUID()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.trigger is UNPushNotificationTrigger,
           notification.request.content.userInfo["elements"] as? String == "booth" {
            await MainActor.run {
                if Self.configured, self.storedPreference != nil { self.refreshID = UUID() }
            }
        }
        // The signed-in banner is the single foreground presentation.
        return []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.trigger is UNPushNotificationTrigger,
              response.notification.request.content.userInfo["elements"] as? String == "booth" else { return }
        let id = response.notification.request.identifier
        await MainActor.run {
            let consent = self.storedPreference
            guard Self.configured, self.taps.receive(id: id, consent: consent) else { return }
            self.refreshID = UUID()
        }
    }

    func consumeTap(for key: String? = nil) -> Bool {
        let consent = storedPreference == key ? key : nil
        return taps.consume(for: consent)
    }

    func tokenForSignOut(key: String?) -> String? {
        guard Self.configured, let key, storedPreference == key || storedPreference == BoothRegistration.removal(key) else { return nil }
        return token
    }

    func registered(arabic: Bool) -> Bool {
        account != nil && token != nil && syncedLanguage == arabic
    }

    func invalidateRegistration() {
        // A failed logout must be able to restore the still-active opt-in.
        syncedLanguage = nil
        refreshID = UUID()
    }

    func reset() {
        operation?.cancel()
        timeout?.cancel()
        waitingForToken = false
        explicitChange = false
        token = nil
        account = nil
        syncedLanguage = nil
        working = false
        enabled = false
        failed = false
    }

    private func requestToken() {
        guard !waitingForToken else { return }
        waitingForToken = true
        UIApplication.shared.registerForRemoteNotifications()
        timeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            if waitingForToken { finishRegistration(success: false) }
        }
    }

    private func revoke(_ key: String) {
        UserDefaults.standard.set(BoothRegistration.removal(key), forKey: Self.preference)
        _ = consumeTap()
        enabled = false
        syncedLanguage = nil
        account = nil
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        if token != nil { UIApplication.shared.unregisterForRemoteNotifications() }
    }

    // Only an explicit tap may request permission. A revocation takes
    // effect locally even when the worker or registration endpoint is down.
    func toggle(session: CustomerSession, arabic: Bool) {
        guard Self.configured, (session.booths.pushAvailable || enabled), !working,
              let key = session.boothConsentKey else { return }
        let current = session.identity
        failed = false
        if enabled {
            revoke(key)
            explicitChange = true
            operation = Task { @MainActor in
                // Removal can proceed without a successful inbox GET.
                await sync(session: session, arabic: arabic, refreshed: false)
            }
            return
        }
        working = true
        operation = Task { @MainActor in
            defer { if current == session.identity { working = false } }
            guard !Task.isCancelled, current == session.identity, key == session.boothConsentKey else { return }
            do {
                let center = UNUserNotificationCenter.current()
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                guard !Task.isCancelled, current == session.identity, key == session.boothConsentKey else { return }
                guard allowed else {
                    if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                        _ = await UIApplication.shared.open(settings)
                    }
                    return
                }
                UserDefaults.standard.set(key, forKey: Self.preference)
                // A previous opt-out may have unregistered the cached token.
                token = nil
                enabled = true
                explicitChange = true
                refreshID = UUID()
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    func sync(session: CustomerSession, arabic: Bool, refreshed: Bool) async {
        guard Self.configured, !working, let key = session.boothConsentKey, let stored = storedPreference,
              stored == key || stored == BoothRegistration.removal(key) else { return }
        let current = session.identity
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard !Task.isCancelled, !working, current == session.identity,
              key == session.boothConsentKey, storedPreference == stored else { return }
        let action = BoothRegistration.resolve(stored, key: key,
                                                authorized: settings.authorizationStatus == .authorized,
                                                available: refreshed && session.booths.pushAvailable)
        switch action {
        case .none: return
        case .wait:
            enabled = true // Keep the off switch available during an outage.
            return
        case .remove:
            if stored == key { revoke(key) }
        case .register:
            enabled = true
            if account == current && syncedLanguage == arabic && token != nil { return }
        }
        guard let token else {
            // Reacquire on a cold start, including to remove an old binding.
            requestToken()
            return
        }
        let registering = action == .register
        working = true
        defer {
            if current == session.identity {
                working = false
                if Task.isCancelled { refreshID = UUID() }
            }
        }
        do {
            try await session.registerBoothAlerts(token: token, arabic: arabic, enabled: registering, account: current)
            guard !Task.isCancelled, current == session.identity, self.token == token else { return }
            explicitChange = false
            if registering {
                account = current
                syncedLanguage = arabic
            } else {
                UserDefaults.standard.removeObject(forKey: Self.preference)
                self.token = nil
            }
        } catch {
            guard !Task.isCancelled, current == session.identity else { return }
            // Keep session-scoped intent for the next authenticated sync.
            if explicitChange {
                failed = true
                explicitChange = false
            }
        }
    }
}

struct BoothRefresh: Equatable {
    let active: Bool
    let account: UUID
    let signal: UUID
    let arabic: Bool
}
