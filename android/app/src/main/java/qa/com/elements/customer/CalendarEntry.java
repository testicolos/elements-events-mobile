package qa.com.elements.customer;

import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;
import org.jsoup.select.Elements;

import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.DateTimeException;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.ResolverStyle;
import java.util.Base64;
import java.util.Locale;

/** Public event metadata only. Never pass a ticket, QR code or checkout URL to Calendar. */
final class CalendarEntry {
    static final ZoneId DOHA = ZoneId.of("Asia/Qatar");
    private static final DateTimeFormatter EN = ticketFormat(Locale.US);
    private static final DateTimeFormatter AR = ticketFormat(new Locale("ar", "QA"));
    final String title, venue, notes, url;
    final Instant start, end;

    private CalendarEntry(String title, String venue, String notes, String url, Instant start, Instant end) {
        this.title = title;
        this.venue = venue;
        this.notes = notes;
        this.url = url;
        this.start = start;
        this.end = end;
    }

    private static DateTimeFormatter ticketFormat(Locale locale) {
        return new DateTimeFormatterBuilder().parseCaseInsensitive().appendPattern("d MMMM uuuu, h:mm a")
                .toFormatter(locale).withResolverStyle(ResolverStyle.STRICT);
    }

    private static Instant iso(String text) {
        try {
            OffsetDateTime date = OffsetDateTime.parse(text);
            return validYear(date.getYear()) ? date.toInstant() : null;
        } catch (DateTimeException invalid) { return null; }
    }

    private static boolean validYear(int year) { return year >= 1 && year <= 9999; }

    static CalendarEntry booked(String title, String venue, String date, boolean arabic) {
        title = title.trim();
        venue = venue.trim();
        if (title.isEmpty() || venue.isEmpty()) return null;
        Instant time = iso(date);
        if (time == null) {
            boolean ar = date.endsWith(" بتوقيت الدوحة");
            String suffix = ar ? " بتوقيت الدوحة" : " Doha time";
            if (!date.endsWith(suffix)) return null;
            StringBuilder input = new StringBuilder();
            for (int i = 0; i < date.length() - suffix.length(); i++) {
                char c = date.charAt(i);
                int digit = Character.digit(c, 10);
                input.append(digit >= 0 ? (char) ('0' + digit) : c == '،' ? ',' : c);
            }
            try {
                LocalDateTime local = LocalDateTime.parse(input, ar ? AR : EN);
                if (!validYear(local.getYear())) return null;
                time = local.atZone(DOHA).toInstant();
            } catch (DateTimeException invalid) { return null; }
        }
        return new CalendarEntry(title, venue, arabic ? "فعالية محجوزة عبر إليمنتس." : "Booked through Elements.",
                null, time, null);
    }

    static String publicSlug(String page) {
        if (!Links.customer(page)) return null;
        String path = URI.create(page).getRawPath();
        if (!path.matches("/events/[a-z0-9][a-z0-9-]{0,79}/?")) return null;
        return path.substring("/events/".length()).replace("/", "");
    }

    static CalendarEntry detail(String html, String page, boolean arabic) {
        String slug = publicSlug(page);
        if (slug == null || html == null || html.isEmpty()) return null;
        Document doc = Jsoup.parseBodyFragment(html);
        // Accept either the three selected fields from our top-level WebView or
        // the same fields inside the server-rendered public event article.
        Element article = doc.selectFirst("main.ee-main article.ee-event-detail");
        Element root = article == null ? doc.body() : article;
        Element heading = root.selectFirst("h1#event-detail-title");
        Element meta = root.selectFirst("dl.ee-event-detail__meta");
        if (heading == null || heading.text().isEmpty() || meta == null) return null;
        Elements fields = meta.select("dd");
        Elements times = meta.select("dd time[datetime]");
        if (times.isEmpty() || times.size() > 2 || fields.size() <= times.size()) return null;
        for (int i = 0; i < times.size(); i++)
            if (fields.get(i).selectFirst("time[datetime]") != times.get(i)) return null;
        String venue = fields.get(times.size()).text();
        Instant start = iso(times.first().attr("datetime"));
        Instant end = times.size() == 2 ? iso(times.last().attr("datetime")) : null;
        if (venue.isEmpty() || start == null || (times.size() == 2 && (end == null || !end.isAfter(start)))) return null;
        Element description = root.selectFirst("#event-description-text");
        String notes = "";
        if (description != null) {
            description.select("form, script, style, button, svg, [hidden]").remove();
            description.select("br").before("\n");
            description.select("p, li, div").after("\n");
            notes = description.wholeText().replace('\u00a0', ' ').replaceAll("[ \\t]+", " ")
                    .replaceAll(" *\\R[\\s]*", "\n").trim();
        }
        return new CalendarEntry(heading.text(), venue, notes, Links.page(slug, arabic), start, end);
    }

    boolean matches(String name, String place, Instant when) {
        return title.equals(name) && venue.equals(place) && start.getEpochSecond() / 60 == when.getEpochSecond() / 60;
    }

    Instant proposedEnd() { return end == null ? start.plusSeconds(3600) : end; }

    String description(boolean arabic) {
        String fallback = arabic ? "وقت الانتهاء غير متوفر. عدّل المدة المقترحة وهي ساعة واحدة قبل الحفظ."
                : "End time unavailable. Adjust the suggested one-hour duration before saving.";
        return ((end == null ? fallback + "\n\n" : "") + notes + (url == null ? "" : "\n\n" + url)).trim();
    }

    // Public slug and minute identify one performance across languages and ticket classes.
    String duplicateKey() { return url == null ? ticketKey() : digest(publicSlug(url)); }

    // Also warn after an offline ticket was opened without a public slug.
    String ticketKey() { return digest(title + "|" + venue); }

    private String digest(String identity) {
        String key = identity + "|" + start.getEpochSecond() / 60;
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(key.getBytes(StandardCharsets.UTF_8));
            return Base64.getUrlEncoder().withoutPadding().encodeToString(digest);
        } catch (NoSuchAlgorithmException missing) { throw new AssertionError(missing); }
    }
}
