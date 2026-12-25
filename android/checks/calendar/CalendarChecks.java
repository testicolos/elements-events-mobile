package qa.com.elements.customer;

import java.time.Instant;

/**
 * Offline JVM test. Compile this file with CalendarEntry.java and Links.java
 * against the project's existing jsoup jar, then run this class with that jar.
 */
public final class CalendarChecks {
    private static int count;
    private static void check(boolean condition, String label) {
        if (!condition) throw new AssertionError(label);
        count++;
    }

    public static void main(String[] args) {
        String page = "https://elements.com.qa/events/sample-event?lang=en&ref=ignored";
        String finish = "<div><dd><time datetime=\"2027-01-30T02:00:00+03:00\">End</time></dd></div>";
        String fields = """
                <h1 id="event-detail-title">Music &amp; Arts</h1>
                <dl class="ee-event-detail__meta">
                <div><dd><time datetime="2027-01-29T19:00:00+03:00">Start</time></dd></div>
                """ + finish + """
                <div><dd><a href="#venue"><svg><path/></svg>Garden, Doha</a></dd></div>
                <div><dd><bdi dir="ltr">18+</bdi></dd></div>
                </dl>
                <div id="event-description-text"><p>Open at <b>six</b>.</p><p>Welcome!</p><form>private</form></div>
                <div id="event-rules-text">Excluded text</div>
                """;
        String html = "<main class='ee-main'><article class='ee-event-detail'>" + fields + "</article></main>";
        CalendarEntry event = CalendarEntry.detail(html, page, false);
        check(event != null, "public event");
        check(event.title.equals("Music & Arts") && event.venue.equals("Garden, Doha"), "decoded title and venue");
        check(event.notes.equals("Open at six.\nWelcome!"), "plain notes only");
        check(event.url.equals("https://elements.com.qa/events/sample-event?lang=en"), "clean public link");
        check(event.start.equals(Instant.parse("2027-01-29T16:00:00Z")), "Doha instant");
        check(event.proposedEnd().equals(event.start.plusSeconds(7 * 3600)), "overnight end");
        CalendarEntry translated = CalendarEntry.detail(fields.replace("Music &amp; Arts", "الفنون"), page, true);
        check(translated.duplicateKey().equals(event.duplicateKey()), "language-independent identity");
        check(translated.url.endsWith("?lang=ar"), "Arabic URL");
        CalendarEntry noEnd = CalendarEntry.detail(fields.replace(finish, ""), page, true);
        check(noEnd.venue.equals("Garden, Doha") && noEnd.end == null, "venue with absent end");
        check(noEnd.proposedEnd().equals(event.start.plusSeconds(3600)), "suggested duration");
        check(noEnd.description(true).contains("ساعة") && noEnd.description(false).contains("one-hour"), "unknown end note");
        check(CalendarEntry.detail(fields.replace("2027-01-30", "2027-01-22"), page, false) == null, "reversed dates");
        check(CalendarEntry.detail(fields.replace("2027-01-29", "2027-02-31"), page, false) == null, "invalid date");
        check(CalendarEntry.detail(fields.replace("Garden, Doha", ""), page, false) == null, "missing venue");
        check(CalendarEntry.detail(fields.replace("event-detail-title", "other"), page, false) == null, "missing title");
        for (String bad : new String[] { null, "https://example.com/events/sample-event",
                "https://elements.com.qa/events/my-tickets/100", "https://elements.com.qa/events/table-share/" + "a".repeat(64),
                "https://elements.com.qa/events/sample-event%2Fother","https://elements.com.qa/events/admin/" }) {
            check(CalendarEntry.detail(html, bad, true) == null, "untrusted page");
        }
        String[] valid = {"29 January 2027, 7:00 pm Doha time", "29 يناير 2027, 7:00 م بتوقيت الدوحة",
                "٢٩ يناير ٢٠٢٧، ٧:٠٠ م بتوقيت الدوحة", "2027-01-29T19:00:00+03:00", "2027-01-29T16:00:00Z"};
        for (String date : valid) {
            CalendarEntry ticket = CalendarEntry.booked(event.title, event.venue, date, false);
            check(ticket != null && ticket.matches(event.title,event.venue,event.start), "ticket " + date);
            check(ticket.duplicateKey().equals(event.ticketKey()), "offline ticket shares identity with public details");
            check(ticket.url == null && ticket.description(false).contains("Booked through Elements."), "unlisted ticket");
        }
        for (String bad : new String[]{"31 February 2027, 7:00 pm Doha time", "29 January 2027, 7:00 pm",
                "+999999999-01-29T19:00:00+03:00", "29 January +999999999, 7:00 pm Doha time",
                "Friday, 7 pm", "2027-01-29T19:00:00", "29 يناير 2027, 25:30 ص بتوقيت الدوحة"}) {
            check(CalendarEntry.booked(event.title, event.venue, bad, false) == null, "invalid ticket time");
        }
        check(!event.duplicateKey().equals(CalendarEntry.detail(fields.replace("2027-01-29T19", "2027-01-29T20"), page, false)
                .duplicateKey()), "new performance has a different identity");
        check(!event.matches("Other",event.venue,event.start), "different event");
        check(!event.matches(event.title,"Other",event.start), "different venue");
        check(!event.matches(event.title,event.venue,event.start.plusSeconds(60)), "different performance");
        System.out.println("PASS " + count + " offline calendar checks");
    }
}
