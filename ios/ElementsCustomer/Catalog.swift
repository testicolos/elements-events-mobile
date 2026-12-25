import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct CatalogEvent: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let venue: String
    let starts: Date
    let availability: String
    let poster: URL?

    func link(arabic: Bool) -> URL {
        CatalogPage.url(path: id, arabic: arabic)
    }

    func schedule(arabic: Bool) -> String {
        // Ticket times follow the venue, including when the device is abroad.
        var style = Date.FormatStyle.dateTime.weekday().day().month().year().hour().minute()
        style.timeZone = TimeZone(identifier: "Asia/Qatar")!
        style.calendar = Calendar(identifier: .gregorian)
        style.locale = Locale(identifier: arabic ? "ar_QA" : "en_QA")
        return starts.formatted(style)
    }

    func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [title, venue, id].contains {
            $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

// The public catalogue supplies translated copy, the custom event slug, listing
// poster and live sale status together. It caps each category row at four cards.
struct CatalogPage: Sendable {
    var events: [CatalogEvent] = []
    var more: [String] = []

    static func url(path: String = "", arabic: Bool) -> URL {
        URL(string: "https://elements.com.qa/events/\(path)?lang=\(arabic ? "ar" : "en")")!
    }

    static func parse(_ html: String) throws -> CatalogPage {
        if html.contains(#"class="ee-empty-events""#) { return CatalogPage() }
        let iso = ISO8601DateFormatter()
        var page = CatalogPage()
        for section in html.components(separatedBy: "data-ee-category-panel=") {
            let cards = section.fields(#"<article\b[^>]*class="ee-event-card"[^>]*>(.*?)</article>"#)
            if cards.count >= 4,
               let category = section.fields(#"href="/events/category/([a-z0-9][a-z0-9-]{0,99})/?(?:\?[^"]*)?""#).first {
                page.more.append("category/" + category)
            }
            for card in cards {
                guard let slug = card.fields(#"href="/events/([a-z0-9]+(?:-[a-z0-9]+)*)/?(?:\?[^"]*)?""#).first,
                      slug.count <= 80,
                      !["admin", "api", "sign-out", "profile", "cart", "event-check-in", "register", "sign-in"].contains(slug),
                      let title = card.fields(#"class="ee-event-card__title"[^>]*>([^<]+)"#).first,
                      let date = card.fields(#"datetime="([^"]+)""#).first,
                      let start = iso.date(from: date) else { throw URLError(.cannotParseResponse) }
                let venueBlock = card.fields(#"class="ee-event-card__venue"[^>]*>(.*?)</p>"#).first
                let spans = venueBlock?.fields(#"<span[^>]*>([^<]+)</span>"#) ?? []
                let price = card.fields(#"class="(?:ee-event-card__price|ee-badge)"[^>]*>([^<]+)"#).first
                let image = card.fields(#"src="(/events/event-(?:listing-)?image/[1-9][0-9]*)""#).first
                page.events.append(CatalogEvent(
                    id: slug, title: title.cardText, venue: spans.count > 1 ? spans[0].cardText : "",
                    starts: start, availability: price?.cardText ?? "",
                    poster: image.flatMap { URL(string: "https://elements.com.qa" + $0) }
                ))
            }
        }
        guard !page.events.isEmpty else { throw URLError(.cannotParseResponse) }
        return page
    }

    // Revalidate identical public URLs after a publish or poster replacement.
    // Leave cookies and all WebKit storage untouched.
    static func freshRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    static func publicHTML(_ url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(for: freshRequest(url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              http.mimeType == "text/html", let body = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }
        return body
    }

    static func load(arabic: Bool, fetch: (URL) async throws -> String = CatalogPage.publicHTML) async throws -> [CatalogEvent] {
        let page = try await parse(fetch(url(arabic: arabic)))
        var events = page.events
        for path in Set(page.more) {
            try Task.checkCancellation()
            let extra = try await parse(fetch(url(path: path, arabic: arabic)))
            events += extra.events
        }
        var seen: Set<String> = []
        return events.filter { seen.insert($0.id).inserted }.sorted { $0.starts < $1.starts }
    }
}

extension String {
    func fields(_ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap { match in
            Range(match.range(at: 1), in: self).map { String(self[$0]) }
        }
    }

    // The server escapes text with PHP htmlspecialchars. Decode once, without executing markup.
    var cardText: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

#if os(iOS)
import SwiftUI
import UIKit

struct CatalogView: View {
    let arabic: Bool
    let savedOnly: Bool
    let visible: Bool
    let onOpen: (URL) -> Void

    @State private var query = ""
    @State private var events: [CatalogEvent]?
    @State private var failed = false
    @State private var revision = UUID()
    @State private var posterRevision = UUID()
    @State private var refreshing = false
    @State private var contentLanguage: Bool?
    private struct RefreshContext: Equatable {
        var active: Bool
        var arabic: Bool
        var savedOnly: Bool
    }
    private var context: RefreshContext {
        RefreshContext(active: visible && phase == .active, arabic: arabic, savedOnly: savedOnly)
    }
    private var refreshInterval: Int { 30 }
    @AppStorage("elements.savedEvents") private var stored = ""
    @Environment(\.scenePhase) private var phase

    private var saved: Set<String> { Set(stored.split(separator: ",").map(String.init)) }

    private func toggle(_ id: String) {
        var ids = saved
        if ids.remove(id) == nil { ids.insert(id) }
        stored = ids.sorted().joined(separator: ",")
    }

    @MainActor private func refresh(automatic: Bool = false) async {
        guard context.active, !Task.isCancelled, !automatic || !refreshing else { return }
        let requestID = UUID()
        revision = requestID
        refreshing = true
        defer { if revision == requestID { refreshing = false } }
        if !automatic { failed = false }
        do {
            let fresh = try await CatalogPage.load(arabic: arabic)
            guard !Task.isCancelled, revision == requestID else { return }
            if events != fresh { events = fresh }
            posterRevision = requestID
            failed = false
        } catch {
            guard !Task.isCancelled, revision == requestID else { return }
            // Keep previously loaded cards and the user's scroll position.
            if !automatic || events == nil { failed = true }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                search
                if failed {
                    VStack(spacing: 14) {
                        Label(arabic ? "تعذر تحديث الفعاليات" : "Couldn’t refresh events", systemImage: "wifi.exclamationmark")
                        Button(arabic ? "حاول مجددًا" : "Try again") { Task { await refresh() } }
                            .buttonStyle(.bordered)
                    }.padding()
                }
                if let events {
                    let ids = saved
                    let eligible = savedOnly ? events.filter { ids.contains($0.id) } : events
                    let visible = eligible.filter { $0.matches(query) }
                    if visible.isEmpty {
                        if !eligible.isEmpty {
                            ContentUnavailableView(arabic ? "لا توجد نتائج" : "No matches", systemImage: "magnifyingglass")
                        } else if savedOnly {
                            ContentUnavailableView(arabic ? "لا توجد فعاليات محفوظة" : "No saved events", systemImage: "bookmark",
                                description: Text(arabic ? "اضغط على رمز الحفظ لحفظ الفعالية على هذا الجهاز." : "Tap a bookmark to save an upcoming event on this iPhone."))
                        } else if !failed {
                            ContentUnavailableView(arabic ? "لا توجد فعاليات قادمة" : "No upcoming events", systemImage: "calendar")
                        }
                    }
                    ForEach(visible) { event in
                        card(event, saved: ids.contains(event.id))
                    }
                } else if !failed {
                    ProgressView(arabic ? "جارٍ تحميل الفعاليات" : "Loading events").padding(.top, 56)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 570)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
        .task(id: context) {
            // SwiftUI cancels the old loop on backgrounding, covering the
            // list, or changing tabs/languages. Reject even late manual reads.
            guard !Task.isCancelled else { return }
            revision = UUID()
            refreshing = false
            guard context.active else { return }
            if contentLanguage != arabic {
                contentLanguage = arabic
                events = nil
            }
            await refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(refreshInterval)) } catch { return }
                await refresh(automatic: true)
            }
        }
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(arabic ? "ابحث عن فعالية أو مكان" : "Search events or venues", text: $query)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel(arabic ? "مسح البحث" : "Clear search")
            }
        }
        .frame(minHeight: 46)
        .padding(.leading, 14).padding(.trailing, 4)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func card(_ event: CatalogEvent, saved: Bool) -> some View {
        let destination = event.link(arabic: arabic)
        let saveLabel = saved ? (arabic ? "إزالة من المحفوظات" : "Remove from saved") : (arabic ? "حفظ الفعالية" : "Save event")
        return VStack(spacing: 0) {
            Button { onOpen(destination) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    if let poster = event.poster {
                        CatalogPoster(url: poster, revision: posterRevision, active: context.active)
                            .id(poster)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label(event.schedule(arabic: arabic), systemImage: "calendar")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color(red: 1, green: 0.39, blue: 0.4))
                        Text(event.title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                        if !event.venue.isEmpty {
                            Label(event.venue, systemImage: "mappin").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("event.details")
            .accessibilityHint(arabic ? "عرض تفاصيل الفعالية" : "View event details")
            Divider().padding(.horizontal, 16)
            HStack(spacing: 4) {
                Button { onOpen(destination) } label: {
                    HStack(spacing: 8) {
                        Text(event.availability.isEmpty ? (arabic ? "عرض الفعالية" : "View event") : event.availability)
                            .font(.headline)
                        Image(systemName: "arrow.forward").font(.subheadline.weight(.bold))
                    }
                    .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                ShareLink(item: destination) {
                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(arabic ? "مشاركة الفعالية" : "Share event")
                Button { toggle(event.id) } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(saved ? Color.accentColor : Color.white)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(saveLabel)
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.white.opacity(0.1)).allowsHitTesting(false))
    }
}

// A replacement upload may keep the same image URL. Only update visible
// artwork and keep the previous image on screen until fresh bytes arrive.
private struct CatalogPoster: View {
    let url: URL
    let revision: UUID
    let active: Bool
    @State private var image: UIImage?
    @State private var lastData: Data?
    @State private var onscreen = false
    @State private var loaded: UUID?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image("ElementsMark").resizable().scaledToFit().frame(width: 58, height: 58)
                    .frame(maxWidth: .infinity).frame(height: 196)
                    .background(Color.black.opacity(0.3))
            }
        }
        .onAppear { onscreen = true }
        .onDisappear { onscreen = false }
        .task(id: active && onscreen ? revision : nil) {
            guard active, onscreen, loaded != revision else { return }
            do {
                let (data, response) = try await URLSession.shared.data(for: CatalogPage.freshRequest(url))
                guard !Task.isCancelled, let http = response as? HTTPURLResponse,
                      http.statusCode == 200, http.url == url, http.mimeType?.hasPrefix("image/") == true else { return }
                if lastData != data {
                    guard let decoded = UIImage(data: data) else { return }
                    lastData = data
                    image = decoded
                }
                loaded = revision
            } catch { /* Preserve artwork on temporary network failures. */ }
        }
    }
}
#endif
