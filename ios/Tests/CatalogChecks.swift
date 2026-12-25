import Foundation

@main
struct CatalogChecks {
    static func main() throws {
        let card = """
        <article class="ee-event-card">
            <a class="ee-event-card__link" href="/events/night-1?return=%2Fevents%2Fcategory%2Fmusic">
                <time class="ee-event-card__date" datetime="2027-01-29T19:00:00+03:00"></time>
                <img class="ee-event-image--card" src="/events/event-listing-image/7">
                <h3 class="ee-event-card__title">Music &amp; Light</h3>
                <p class="ee-event-card__venue"><span>Doha</span><span>7:00 pm</span></p>
                <span class="ee-event-card__price">From QAR 199.00</span>
            </a>
        </article>
        """
        let page = try CatalogPage.parse(card)
        let event = page.events[0]
        precondition(event.title == "Music & Light" && event.venue == "Doha")
        precondition(event.id == "night-1" && event.matches("  musiC ") && event.matches("doha"))
        precondition(event.availability == "From QAR 199.00")
        precondition(event.poster?.absoluteString == "https://elements.com.qa/events/event-listing-image/7")
        precondition(event.link(arabic: true).absoluteString == "https://elements.com.qa/events/night-1?lang=ar")
        precondition(event.starts == ISO8601DateFormatter().date(from: "2027-01-29T16:00:00Z"))
        let localized = card.replacingOccurrences(of: "Music &amp; Light", with: "ليلة موسيقية")
            .replacingOccurrences(of: "<span>Doha</span>", with: "")
            .replacingOccurrences(of: "ee-event-card__price", with: "ee-badge")
            .replacingOccurrences(of: "From QAR 199.00", with: "نفدت التذاكر")
            .replacingOccurrences(of: "/events/event-listing-image/7", with: "https://example.org/artwork")
        let arabic = try CatalogPage.parse(localized).events[0]
        precondition(arabic.venue.isEmpty && arabic.matches("ليلة") && arabic.poster == nil)
        precondition(arabic.availability == "نفدت التذاكر")
        let row = #"<section data-ee-category-panel="music"><a href="/events/category/music">Show all</a>"#
        let complete = try CatalogPage.parse(row + String(repeating: card, count: 4) + "</section>")
        precondition(complete.more == ["category/music"] && page.more.isEmpty)
        for invalid in ["https://example.com", "/events/admin", "/events/..", "/events/night%2F1"] {
            let altered = card.replacingOccurrences(of: "/events/night-1", with: invalid)
            precondition((try? CatalogPage.parse(altered)) == nil)
        }
        let empty = try CatalogPage.parse(#"<section class="ee-empty-events"></section>"#)
        precondition(empty.events.isEmpty && (try? CatalogPage.parse("<html></html>")) == nil)
        print("PASS — localized catalogue, event links, artwork, prices, categories and empty states")
    }
}
