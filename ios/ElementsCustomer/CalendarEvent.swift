import Foundation

struct CalendarEvent: Identifiable, Sendable {
    static let doha = TimeZone(identifier: "Asia/Qatar")!
    let title: String
    let venue: String
    let start: Date
    let end: Date?
    let notes: String
    let link: URL?

    // The public slug is stable across languages. Different ticket classes for
    // one performance should produce a single calendar reminder.
    var id: String { "\(link?.path ?? title + "|" + venue)|\(Int(start.timeIntervalSince1970 / 60))" }

    static func ticketStart(_ date: String) -> Date? {
        if let instant = ISO8601DateFormatter().date(from: date) { return instant }
        let ar = date.hasSuffix(" بتوقيت الدوحة")
        guard ar || date.hasSuffix(" Doha time") else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: ar ? "ar_QA" : "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = doha
        parser.dateFormat = ar ? "d MMMM yyyy, h:mm a 'بتوقيت الدوحة'" : "d MMMM yyyy, h:mm a 'Doha time'"
        parser.isLenient = false
        let input = date.replacingOccurrences(of: "،", with: ",")
        // Some Foundation versions normalize out-of-range days into the
        // following month even when leniency is disabled.
        guard let day = Int(input.prefix(while: { $0.isNumber }).compactMap(\.wholeNumberValue).map(String.init).joined()),
              let parsed = parser.date(from: input) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = doha
        guard calendar.component(.day, from: parsed) == day else { return nil }
        return parsed
    }

    // Both the public HTML and the isolated WebKit snapshot use the same
    // fields. No checkout links, ticket numbers, QR payloads or HTML in notes.
    static func detail(_ html: String, url: URL, arabic: Bool) -> Self? {
        guard LiveLinks.isCustomerPage(url),
              url.path.range(of: #"^/events/[a-z0-9][a-z0-9-]{0,79}/?$"#, options: .regularExpression) != nil,
              let title = html.fields(#"<h1\b[^>]*id="event-detail-title"[^>]*>(.*?)</h1>"#).first?.calendarText,
              !title.isEmpty,
              let meta = html.fields(#"<dl\b[^>]*class="ee-event-detail__meta"[^>]*>(.*?)</dl>"#).first else { return nil }
        let dates = meta.fields(#"<time\b[^>]*datetime="([^"]+)""#)
        // Location follows the start and optional end. An age limit can follow it.
        let fields = meta.fields(#"<dd\b[^>]*>(.*?)</dd>"#)
        guard fields.indices.contains(dates.count) else { return nil }
        let venue = fields[dates.count].calendarText
        let iso = ISO8601DateFormatter()
        guard !venue.isEmpty, (1...2).contains(dates.count),
              let start = iso.date(from: dates[0]) else { return nil }
        var end: Date?
        if dates.count == 2 {
            guard let finish = iso.date(from: dates[1]), finish > start else { return nil }
            end = finish
        }
        let notes = html.fields(#"<div\b[^>]*id="event-description-text"[^>]*>(.*?)</div>"#).first?.calendarText ?? ""
        let link = CatalogPage.url(path: url.lastPathComponent, arabic: arabic)
        return Self(title: title, venue: venue, start: start, end: end, notes: notes, link: link)
    }

    // Existing tickets only include title, local date and venue. Match all three
    // locally. Older production API versions return English even in Arabic mode.
    static func booked(title: String, venue: String, date: String, arabic: Bool) async -> Self? {
        guard !title.isEmpty, !venue.isEmpty, let start = ticketStart(date) else { return nil }
        for language in arabic ? [false, true] : [false] {
            guard !Task.isCancelled else { return nil }
            guard let events = try? await CatalogPage.load(arabic: language) else { break }
            let matches = events.filter {
                $0.title == title && $0.venue == venue && abs($0.starts.timeIntervalSince(start)) < 60
            }
            guard matches.count == 1, let match = matches.first else { continue }
            let url = match.link(arabic: arabic)
            if let html = try? await CatalogPage.publicHTML(url),
               let event = detail(html, url: url, arabic: arabic), event.start == match.starts {
                return event
            }
            break
        }
        // An unlisted event still has a verified start on the booked ticket.
        return Self(title: title, venue: venue, start: start, end: nil,
                    notes: arabic ? "فعالية محجوزة عبر إليمنتس." : "Booked through Elements.", link: nil)
    }
}

private extension String {
    var calendarText: String {
        replacingOccurrences(of: #"<(?:br\b[^>]*|/p|/li|/div)>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;", with: "'")
            .cardText
    }
}

#if os(iOS)
import CryptoKit
import EventKit
import EventKitUI
import SwiftUI
import WebKit

struct EventCalendarButton: View {
    let webView: WKWebView
    let arabic: Bool
    @State private var detail: CalendarEvent?

    var body: some View {
        ZStack {
            if let detail {
                CalendarAction(arabic: arabic, compact: true) { detail }
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task(id: webView.url) {
            detail = nil
            guard let url = webView.url, LiveLinks.isCustomerPage(url) else { return }
            let script = """
            (() => {
                if (location.origin !== "https://elements.com.qa") return "";
                const article = document.querySelector("main.ee-main article.ee-event-detail");
                if (!article) return "";
                return ["#event-detail-title", ".ee-event-detail__meta", "#event-description-text"]
                    .map(s => article.querySelector(s)?.outerHTML || "").join("");
            })()
            """
            let result = try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
            guard !Task.isCancelled, webView.url == url, let html = result as? String else { return }
            detail = CalendarEvent.detail(html, url: url, arabic: arabic)
        }
    }
}

struct CalendarAction: View {
    let arabic: Bool
    let compact: Bool
    let resolve: () async -> CalendarEvent?
    @State private var loading = false
    @State private var editor: CalendarEvent?
    @State private var duplicate: CalendarEvent?
    @State private var failed = false

    var body: some View {
        let label = arabic ? "إضافة إلى التقويم" : "Add to Calendar"
        Button { loading = true } label: {
            if loading {
                ProgressView().controlSize(.small).frame(width: 44, height: 44)
            } else if compact {
                Image(systemName: "calendar.badge.plus").frame(width: 44, height: 44)
            } else {
                Label(label, systemImage: "calendar.badge.plus").frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(compact ? "calendar.event" : "calendar.ticket")
        .disabled(loading)
        .task(id: loading) {
            guard loading else { return }
            let item = await resolve()
            guard !Task.isCancelled else { return }
            loading = false
            guard let item else { failed = true; return }
            if item.wasAdded { duplicate = item } else { editor = item }
        }
        .alert(arabic ? "تعذّر قراءة موعد الفعالية" : "Unable to read event time", isPresented: $failed) {
            Button(arabic ? "حسنًا" : "OK", role: .cancel) {}
        }
        .alert(arabic ? "سبق أن أضفت هذه الفعالية" : "You already added this event",
               isPresented: Binding(get: { duplicate != nil }, set: { if !$0 { duplicate = nil } }),
               presenting: duplicate) { item in
            Button(arabic ? "إضافة نسخة أخرى" : "Add another copy") { editor = item }
            Button(arabic ? "إلغاء" : "Cancel", role: .cancel) {}
        }
        .sheet(item: $editor) { item in
            CalendarEditor(item: item, arabic: arabic) { saved in
                if saved { item.markAdded() }
                editor = nil
            }
            .interactiveDismissDisabled()
        }
    }
}

private extension CalendarEvent {
    // The system editor runs out of process. No permission to read calendars
    // is needed. Remember only a digest of this device's confirmed additions.
    static let historyKey = "elements.calendar.added"
    var digest: String { Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString() }
    var history: [String: Date] {
        UserDefaults.standard.dictionary(forKey: Self.historyKey) as? [String: Date] ?? [:]
    }
    var wasAdded: Bool { history[digest] != nil }
    func markAdded() {
        var saved = history.filter { $0.value > Date() }
        saved[digest] = max(Date(), end ?? start).addingTimeInterval(86400)
        UserDefaults.standard.set(saved, forKey: Self.historyKey)
    }
}

private struct CalendarEditor: UIViewControllerRepresentable {
    let item: CalendarEvent
    let arabic: Bool
    let complete: (Bool) -> Void

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let store = EKEventStore()
        let complete: (Bool) -> Void
        init(_ complete: @escaping (Bool) -> Void) { self.complete = complete }
        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            complete(action == .saved)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(complete) }
    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = context.coordinator.store
        let event = EKEvent(eventStore: store)
        event.title = item.title
        event.timeZone = CalendarEvent.doha
        event.startDate = item.start
        event.endDate = item.end ?? item.start.addingTimeInterval(3600)
        event.location = item.venue
        event.url = item.link
        let missing = arabic
            ? "وقت الانتهاء غير متوفر. عدّل المدة المقترحة وهي ساعة واحدة قبل الحفظ."
            : "End time unavailable. Adjust the suggested one-hour duration before saving."
        event.notes = item.end == nil ? missing + "\n\n" + item.notes : item.notes
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}
}
#endif
