package qa.com.elements.customer;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;

import org.json.JSONArray;
import org.json.JSONObject;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.time.OffsetDateTime;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

import javax.net.ssl.HttpsURLConnection;

final class ElementsData {
    static class Expired extends IOException {}
    static final String API = "/events/api/mobile/v1/";
    private ElementsData() {}

    static String session() {
        return CustomerSync.cookie("ee_ticketing_session");
    }

    static boolean allowed(String path,String cookie) {
        if (!path.startsWith("/events/")) return false;
        if (cookie.isEmpty()) return true;
        if (cookie.matches("ee_ticketing_guest_cart=[0-9a-f]{64}")) return "/events/".equals(path);
        if (!cookie.matches("ee_ticketing_session=[0-9a-f]{64}")) return false;
        return path.matches("/events/api/mobile/v1/tickets(?:\\?lang=(?:ar|en)|/[1-9][0-9]*/qr)?")
                || path.equals(API+"cart") || path.equals(API+"account") || path.equals("/events/")
                || path.equals("/events/api/booth-approvals/") || path.equals("/events/api/booth-approvals/?android=1") || path.equals("/events/booth-requests/");
    }

    static byte[] fetch(String path, String cookie, int limit) throws IOException {
        if (!allowed(path,cookie)) throw new IOException("Invalid request");
        HttpsURLConnection connection = (HttpsURLConnection) new URL(Links.SITE + path).openConnection();
        connection.setConnectTimeout(10000);
        connection.setReadTimeout(16000);
        connection.setInstanceFollowRedirects(false);
        connection.setUseCaches(false);
        if (!cookie.isEmpty()) connection.setRequestProperty("Cookie", cookie);
        try {
            int status = connection.getResponseCode();
            if (status == 401) throw new Expired();
            if (status != 200 || connection.getContentLengthLong() > limit) throw new IOException("Unavailable");
            try (InputStream in = connection.getInputStream(); ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192];
                int count;
                while ((count = in.read(buffer)) != -1) {
                    if (bytes.size() + count > limit) throw new IOException("Response too large");
                    bytes.write(buffer, 0, count);
                }
                return bytes.toByteArray();
            }
        } finally { connection.disconnect(); }
    }

    static void signOut(String cookie) throws IOException {
        if (cookie.isEmpty()) return;
        HttpsURLConnection connection = (HttpsURLConnection)new URL(Links.SITE + API + "logout").openConnection();
        connection.setConnectTimeout(10000);
        connection.setReadTimeout(16000);
        connection.setInstanceFollowRedirects(false);
        connection.setUseCaches(false);
        connection.setRequestMethod("POST");
        connection.setRequestProperty("Cookie", cookie);
        connection.setRequestProperty("Content-Type", "application/json");
        connection.setDoOutput(true);
        try {
            try (java.io.OutputStream body = connection.getOutputStream()) {
                body.write("{}".getBytes(StandardCharsets.UTF_8));
            }
            int status = connection.getResponseCode();
            if (status == 401) return;
            if (status != 200) throw new IOException("Could not end session");
            try (InputStream in=connection.getInputStream(); ByteArrayOutputStream out=new ByteArrayOutputStream()) {
                byte[] buf=new byte[1024];
                for (int n;(n=in.read(buf))!=-1;) {
                    if (out.size()+n>8192) throw new IOException("Invalid logout response");
                    out.write(buf,0,n);
                }
                if (!Boolean.TRUE.equals(new JSONObject(out.toString("UTF-8")).opt("success")))
                    throw new IOException("Logout not confirmed");
            } catch (org.json.JSONException invalid) { throw new IOException("Invalid logout response"); }
        } finally { connection.disconnect(); }
    }

    static final class Event {
        final String path, title, venue, price, image;
        final OffsetDateTime starts;
        Event(String path, String title, String venue, String price, String image, OffsetDateTime starts) {
            this.path = path; this.title = title; this.venue = venue; this.price = price;
            this.image = image; this.starts = starts;
        }
    }

    private static String text(Element root, String selector) {
        Element field = root.selectFirst(selector);
        return field == null ? "" : field.text();
    }

    // The public catalogue provides the same custom slugs, localized labels and art as iPhone.
    static List<Event> catalogue(boolean arabic) throws IOException {
        String query = "?lang=" + (arabic ? "ar" : "en");
        Map<String,Event> events = new LinkedHashMap<>();
        Set<String> categories = new LinkedHashSet<>();
        String body = new String(fetch("/events/" + query, "", 3_000_000), StandardCharsets.UTF_8);
        Document first = Jsoup.parse(body);
        collect(first, events);
        for (Element section : first.select("[data-ee-category-panel]")) {
            if (section.select(".ee-event-card").size() < 4) continue;
            for (Element el : section.select("a[href^=/events/category/]")) {
                String link = el.attr("href");
                if (link.matches("/events/category/[a-z0-9][a-z0-9-]{0,99}/?")) categories.add(link);
            }
        }
        if (events.isEmpty() && first.selectFirst(".ee-empty-events") == null) throw new IOException("Unexpected catalogue");
        for (String path : categories) {
            if (Thread.currentThread().isInterrupted()) throw new IOException("Cancelled");
            String extra = new String(fetch(path + query, "", 3_000_000), StandardCharsets.UTF_8);
            collect(Jsoup.parse(extra), events);
        }
        List<Event> result = new ArrayList<>(events.values());
        result.sort(Comparator.comparing(e -> e.starts.toInstant()));
        return result;
    }

    private static void collect(Document doc, Map<String, Event> events) {
        for (Element root : doc.select("article.ee-event-card")) {
            Element link = root.selectFirst("a.ee-event-card__link, a[href^=/events/]");
            Element time = root.selectFirst("time[datetime]");
            Element poster = root.selectFirst("img[src]");
            if (link == null || time == null) continue;
            String slug = link.attr("href").split("\\?", 2)[0];
            if (!slug.matches("/events/[a-z0-9-]{1,80}/?") || !Links.customer(Links.SITE + slug)) continue;
            String path = slug.substring(8).replace("/", "");
            String title = text(root, ".ee-event-card__title");
            if (title.isEmpty() || events.containsKey(path)) continue;
            String image = poster == null ? "" : poster.attr("src");
            String venue = root.select(".ee-event-card__venue span").size() > 1 ? text(root, ".ee-event-card__venue span") : "";
            try {
                events.put(path, new Event(path, title, venue, text(root, ".ee-event-card__price, .ee-badge"), image,
                        OffsetDateTime.parse(time.attr("datetime"))));
            } catch (DateTimeParseException ignored) { /* Skip a malformed date without hiding the other events. */ }
        }
    }

    static Bitmap poster(String path) throws IOException {
        if (!path.matches("/events/event-(?:listing-)?image/[1-9][0-9]*/?")) return null;
        byte[] raw = fetch(path, "", 12_000_000);
        BitmapFactory.Options opt = new BitmapFactory.Options();
        opt.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(raw, 0, raw.length, opt);
        if (opt.outWidth <= 0 || opt.outHeight <= 0 || Math.max(opt.outWidth, opt.outHeight) > 16000) return null;
        opt.inJustDecodeBounds = false;
        opt.inSampleSize = 1;
        while (Math.max(opt.outWidth, opt.outHeight) / opt.inSampleSize > 1440) opt.inSampleSize *= 2;
        return BitmapFactory.decodeByteArray(raw, 0, raw.length, opt);
    }

    static JSONArray tickets(String cookie, boolean arabic) throws Exception {
        if (cookie.isEmpty()) throw new Expired();
        byte[] raw = fetch(API + "tickets?lang=" + (arabic ? "ar" : "en"), cookie, 2_000_000);
        return new JSONObject(new String(raw, StandardCharsets.UTF_8)).getJSONArray("tickets");
    }

    static JSONObject ticket(String cookie, long id) throws Exception {
        if (id <= 0 || cookie.isEmpty()) throw new Expired();
        byte[] raw = fetch(API + "tickets/" + id + "/qr", cookie, 16000);
        return new JSONObject(new String(raw, StandardCharsets.UTF_8));
    }
}
