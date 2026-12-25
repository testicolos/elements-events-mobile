// From ios/: xcrun swiftc ElementsCustomer/{Catalog,LiveLinks,CalendarEvent}.swift Tests/CalendarChecks.swift -o /tmp/calendar-checks && /tmp/calendar-checks
import Foundation

@main
enum CalendarChecks {
    static func main() {
        let source = URL(string: "https://elements.com.qa/events/sample-event?lang=en&ref=ignored")!
        let end = #"<dd><time datetime="2027-01-30T02:00:00+03:00">End</time></dd>"#
        let html = """
        <h1 id="event-detail-title">Music &amp; Arts</h1>
        <dl class="ee-event-detail__meta">
        <dd><time datetime="2027-01-29T19:00:00+03:00">Start</time></dd>
        \(end)
        <dd><a href="#venue"><svg><path/></svg>Garden, Doha</a></dd>
        <dd><bdi dir="ltr">18+</bdi></dd>
        </dl>
        <div id="event-description-text"><p>Open at <b>six</b>.</p><p>Welcome!</p></div>
        <div id="event-rules-text">Excluded text</div>
        """
        guard let show = CalendarEvent.detail(html, url: source, arabic: false) else {
            fatalError("Event page did not parse")
        }
        precondition(show.title == "Music & Arts" && show.venue == "Garden, Doha")
        precondition(show.notes == "Open at six.\nWelcome!")
        precondition(show.link?.absoluteString == "https://elements.com.qa/events/sample-event?lang=en")
        precondition(show.start == ISO8601DateFormatter().date(from: "2027-01-29T16:00:00Z"))
        precondition(show.end?.timeIntervalSince(show.start) == 7 * 3600)
        precondition(CalendarEvent.ticketStart("29 January 2027, 7:00 pm Doha time") == show.start)
        precondition(CalendarEvent.ticketStart("29 يناير 2027, 7:00 م بتوقيت الدوحة") == show.start)
        precondition(CalendarEvent.ticketStart("31 February 2027, 7:00 pm Doha time") == nil)
        precondition(CalendarEvent.ticketStart("Friday, 7 pm") == nil)
        let ar = html.replacingOccurrences(of: "Music &amp; Arts", with: "الفنون")
        let translated = CalendarEvent.detail(ar, url: source, arabic: true)
        precondition(translated?.id == show.id && translated?.title == "الفنون")
        let noEnd = html.replacingOccurrences(of: end, with: "")
        let unknown = CalendarEvent.detail(noEnd, url: source, arabic: false)
        precondition(unknown?.venue == "Garden, Doha" && unknown?.end == nil)
        let reversed = html.replacingOccurrences(of: "2027-01-30", with: "2027-01-22")
        precondition(CalendarEvent.detail(reversed, url: source, arabic: false) == nil)
        for url in ["https://example.com/events/sample-event", "https://elements.com.qa/events/my-tickets/100",
                    "https://elements.com.qa/events/table-share/" + String(repeating: "a", count: 64)] {
            precondition(CalendarEvent.detail(html, url: URL(string: url)!, arabic: false) == nil)
        }
        print("Calendar passed: Doha date/time, overnight end, EN/AR ticket dates and identity, venue, notes, optional end, invalid metadata and private link exclusion.")
    }
}
