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
    private var pendingOpen = false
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
        guard Self.configured, !data.isEmpty else { return }
        let fresh = data.map { String(format: "%02x", $0) }.joined()
        if token != fresh { syncedLanguage = nil }
        token = fresh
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
            if working {
                UserDefaults.standard.removeObject(forKey: Self.preference)
                failed = true
                working = false
            }
            return // Wait for the next scheduled check instead of retrying recursively.
        }
        refreshID = UUID()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.userInfo["elements"] as? String == "booth" {
            await MainActor.run { self.refreshID = UUID() }
        }
        // The signed-in banner is the single foreground presentation.
        return []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.content.userInfo["elements"] as? String == "booth" else { return }
        await MainActor.run {
            self.pendingOpen = true
            self.refreshID = UUID()
        }
    }

    func consumeTap() -> Bool {
        defer { pendingOpen = false }
        return pendingOpen
    }

    func reset() {
        operation?.cancel()
        timeout?.cancel()
        waitingForToken = false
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

    // Only an explicit tap may request notification permission. Existing
    // users keep in-app updates if permission is denied or APNs is offline.
    func toggle(session: CustomerSession, arabic: Bool) {
        guard Self.configured, (session.booths.pushAvailable || enabled), !working,
              let key = session.boothConsentKey else { return }
        let current = session.identity
        working = true
        failed = false
        operation = Task { @MainActor in
            do {
                if enabled {
                    guard let token else { throw URLError(.cannotConnectToHost) }
                    try await session.registerBoothAlerts(token: token, arabic: arabic, enabled: false, account: current)
                    guard !Task.isCancelled, current == session.identity else { return }
                    UserDefaults.standard.removeObject(forKey: Self.preference)
                    syncedLanguage = nil
                    enabled = false
                    working = false
                    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                    return
                }
                let center = UNUserNotificationCenter.current()
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                guard !Task.isCancelled, current == session.identity, key == session.boothConsentKey else { return }
                guard allowed else {
                    working = false
                    if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                        _ = await UIApplication.shared.open(settings)
                    }
                    return
                }
                UserDefaults.standard.set(key, forKey: Self.preference)
                if token == nil { requestToken() }
                else { refreshID = UUID() }
            } catch {
                if !Task.isCancelled { working = false; failed = true }
            }
        }
    }

    func sync(session: CustomerSession, arabic: Bool) async {
        guard Self.configured, session.booths.pushAvailable, let key = session.boothConsentKey,
              UserDefaults.standard.string(forKey: Self.preference) == key else { return }
        let current = session.identity
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard !Task.isCancelled, key == session.boothConsentKey,
              UserDefaults.standard.string(forKey: Self.preference) == key else { return }
        let allowed = settings.authorizationStatus == .authorized
        guard let token else {
            // A new app process must acquire its own APNs token, even
            // when revoking a previous opt-in after a Settings change.
            requestToken()
            return
        }
        if enabled && working { return } // The user is disabling alerts.
        if enabled && allowed && account == current && syncedLanguage == arabic { return }
        do {
            try await session.registerBoothAlerts(token: token, arabic: arabic, enabled: allowed, account: current)
            guard !Task.isCancelled, current == session.identity else { return }
            account = current
            syncedLanguage = arabic
            enabled = allowed
            working = false
            if !allowed { UserDefaults.standard.removeObject(forKey: Self.preference) }
        } catch {
            guard !Task.isCancelled else { return }
            if working && !enabled {
                UserDefaults.standard.removeObject(forKey: Self.preference)
                failed = true
            }
            working = false
        }
    }
}

struct BoothRefresh: Equatable {
    let active: Bool
    let account: UUID
    let signal: UUID
    let arabic: Bool
}
