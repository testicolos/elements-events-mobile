package qa.com.elements.customer;

import java.net.URI;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** All navigation decisions are made from the complete, unescaped authority and raw path. */
final class Links {
    static final String HOST = "elements.com.qa";
    static final String SITE = "https://" + HOST;
    static final String ROOT = SITE + "/events/";
    static final String DELETE = "api/mobile/v1/account-deletion";
    private static final Pattern SHARE = Pattern.compile("/events/(table-share/[a-f0-9]{64})/?");
    private static final Pattern PAYMENT = Pattern.compile("/pay/([a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12})");
    private Links() {}

    private static URI trusted(String raw, String host) {
        if (raw == null || raw.length() > 8192) return null;
        try {
            URI u = URI.create(raw);
            if (!"https".equalsIgnoreCase(u.getScheme()) || !host.equalsIgnoreCase(u.getRawAuthority())
                    || !host.equalsIgnoreCase(u.getHost()) || u.getUserInfo() != null) return null;
            String path = u.getRawPath();
            if (path == null || path.contains("%") || path.contains("//") || path.contains("\\")
                    || !u.normalize().getRawPath().equals(path)) return null;
            return u;
        } catch (IllegalArgumentException invalid) { return null; }
    }

    static String sharePath(String raw) {
        URI u = trusted(raw, HOST);
        if (u == null || u.getFragment() != null || u.getRawQuery() != null && !u.getRawQuery().matches("lang=(ar|en)")) return null;
        Matcher m = SHARE.matcher(u.getRawPath());
        return m.matches() ? m.group(1) + "/" : null;
    }

    static boolean customer(String raw) {
        URI u = trusted(raw, HOST);
        if (u == null) return false;
        String p = u.getRawPath();
        if (p.equals("/events") || p.equals("/events/")) return true;
        if (!p.startsWith("/events/") || !p.matches("/events/[A-Za-z0-9._/-]+")) return false;
        String path = p.substring(8).toLowerCase(Locale.ROOT);
        if (path.equals(DELETE) || path.equals(DELETE + "/")) return true;
        if (path.equals("table-share") || path.equals("table-split") || path.equals("table-return")) return false;
        if (path.startsWith("wallet/")) return path.equals("wallet/");
        if (path.startsWith("table-share/")) return sharePath(raw) != null;
        if (path.startsWith("table-split/")) return path.matches("table-split/[1-9][0-9]*/?");
        if (path.startsWith("table-return/")) return path.matches("table-return/[a-f0-9]{32}/?");
        return !path.matches("(?:admin|api|webhooks|event-check-in|test-mail|ticket-allocations|sign-in/google|assets)(?:/.*)?");
    }

    static String page(String path, boolean arabic) {
        String value = ROOT + path + (path.contains("?") ? "&" : "?") + "lang=" + (arabic ? "ar" : "en");
        return customer(value) ? value : null;
    }

    // Browser dismissal alone is never proof of payment. Ask Elements for authoritative status.
    static String status(String next, String current, boolean arabic) {
        if (!customer(current)) return null;
        URI target = trusted(next, "api.skipcash.app");
        if (target == null || target.getRawQuery() != null || target.getRawFragment() != null) return null;
        Matcher m = PAYMENT.matcher(target.getRawPath());
        if (!m.matches() || m.group(1).equals("00000000-0000-0000-0000-000000000000")) return null;
        String share = sharePath(current);
        if (share != null) return page(share, arabic);
        String from = URI.create(current).getRawPath();
        if (!from.matches("/events/(?:cart|payment-return|(?:cart-checkout|event-checkout|booth-payment)/[1-9][0-9]*)/?")) return null;
        return page("payment-return/?id=" + m.group(1), arabic);
    }

    static boolean external(String raw) {
        if ("tel:+97477771143".equals(raw) || "mailto:info@elements.com.qa".equals(raw)) return true;
        URI u = trusted(raw, HOST);
        if (u != null) return u.getRawPath().matches("/(?:terms/?|privacy-policy/?|get-in-touch/?|ar/?)?");
        URI map = trusted(raw, "www.google.com");
        if (map != null) return map.getRawPath().matches("/maps/search/?");
        return "https://wa.me/97470544405".equals(raw);
    }

    static boolean message(String raw, String from) {
        if (!customer(from) || !URI.create(from).getRawPath().startsWith("/events/table-split/")) return false;
        URI u = trusted(raw, "wa.me");
        if (u == null || !"/".equals(u.getRawPath()) || u.getFragment() != null
                || u.getRawQuery() == null || !u.getRawQuery().matches("text=[^&]+")) return false;
        String message = u.getQuery().substring(5);
        return sharePath(message.substring(message.lastIndexOf('\n') + 1).trim()) != null;
    }

    static String recovery(String raw, boolean arabic) {
        if (customer(raw)) {
            String path = URI.create(raw).getRawPath();
            if (path.matches("/events/(?:wallet|table-split/[0-9]+|table-share/[0-9a-f]{64})/?"))
                return page(path.substring(8),arabic);
        }
        return page("order-history/",arabic);
    }
}
