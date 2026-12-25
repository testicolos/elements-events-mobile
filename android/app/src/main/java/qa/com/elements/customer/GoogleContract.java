package qa.com.elements.customer;

import java.lang.ref.WeakReference;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/** Wire contract with the website. No Google secrets, tokens or OAuth URLs are embedded in the app. */
final class GoogleContract {
    static final String ROOT = "https://elements.com.qa/events/";
    static final String API = ROOT + "api/mobile/v1/";
    static final String SESSION = "ee_ticketing_session";
    static final String CSRF = "ee_ticketing_csrf";
    private GoogleContract() {}

    static boolean loginPage(String value) {
        if (value == null || value.length() > 8192) return false;
        try {
            URI page = URI.create(value);
            return "https".equals(page.getScheme()) && "elements.com.qa".equals(page.getRawAuthority())
                    && page.getRawPath().matches("/events/(sign-in|register)/?");
        } catch (IllegalArgumentException e) { return false; }
    }

    // Only the current login may be woken once. No identity, URL or provider
    // credential is accepted from another app, even on the correct scheme.
    static final class Pending<T> {
        private WeakReference<T> ref = new WeakReference<>(null);
        void arm(T login) { ref = new WeakReference<>(login); }
        T get() { return ref.get(); }
        void clear() { ref.clear(); }
        T take(String signal) {
            if (!"elements-experience://google-return".equals(signal)) return null;
            T login = get();
            clear();
            return login;
        }
    }

    static String postLoginPath(String next, String guestCart) {
        // Let the normal signed-in website route merge the guest cart.
        return token(guestCart) || "/cart/".equals(next) || "/cart".equals(next)
                ? "sign-in/?next=%2Fcart%2F" : "profile/";
    }

    static boolean token(String value) {
        return value != null && value.matches("[0-9a-f]{64}");
    }

    static boolean start(String handle, String url, long lifetime) {
        return token(handle) && lifetime > 0 && lifetime <= 600
                && (API + "google/begin?handle=" + handle).equals(url);
    }

    private static String hex(byte[] bytes) {
        StringBuilder out = new StringBuilder(64);
        for (byte b : bytes) out.append(Character.forDigit((b >>> 4) & 15, 16))
                .append(Character.forDigit(b & 15, 16));
        return out.toString();
    }

    static String verifier() {
        byte[] bytes = new byte[32];
        new SecureRandom().nextBytes(bytes);
        return hex(bytes);
    }

    static String challenge(String verifier) throws java.security.NoSuchAlgorithmException {
        if (!token(verifier)) throw new IllegalArgumentException();
        return hex(MessageDigest.getInstance("SHA-256").digest(verifier.getBytes(StandardCharsets.US_ASCII)));
    }

    // Only an absent cookie or the exact one independently confirmed revoked may be replaced.
    static String cookie(String header, String name) {
        if (header == null) return "";
        String found = "";
        for (String item : header.split(";")) {
            String part = item.trim();
            if (part.startsWith(name + "=")) {
                String value = part.substring(name.length() + 1);
                if (!found.isEmpty() || !token(value)) return "invalid";
                found = value;
            }
        }
        return found;
    }

    static boolean replaceable(String current, String revoked) {
        return "".equals(current) || token(revoked) && revoked.equals(current);
    }

    static boolean customer(String status, String role) {
        return "signed_in".equals(status) && "customer".equals(role);
    }

    // The server issues host-only cookies with these attributes. Validate independent
    // Set-Cookie fields before installing either of them into WebView.
    static String protectedHeader(List<String> fields, String name) {
        if (!SESSION.equals(name) && !CSRF.equals(name)) return null;
        String match = null;
        for (String field : fields) {
            if (field == null || !field.startsWith(name + "=")) continue;
            if (match != null || field.length() > 1024 || field.indexOf('\n') >= 0 || field.indexOf('\r') >= 0)
                return null;
            String[] parts = field.split(";");
            if (!token(parts[0].substring(name.length() + 1))) return null;
            Set<String> attrs = new HashSet<>();
            for (int i = 1; i < parts.length; i++) {
                String attr = parts[i].trim();
                int split = attr.indexOf('=');
                String key = (split < 0 ? attr : attr.substring(0,split)).toLowerCase(Locale.ROOT);
                String arg = split < 0 ? "" : attr.substring(split + 1);
                if (!attrs.add(key)) return null;
                switch (key) {
                    case "path": if (!"/events/".equals(arg)) return null; break;
                    case "secure": case "httponly": if (split >= 0) return null; break;
                    case "max-age": if (!arg.matches("[1-9][0-9]{0,4}") || Integer.parseInt(arg) > 43200) return null; break;
                    case "samesite": if (!"lax".equalsIgnoreCase(arg)) return null; break;
                    case "expires": if (arg.isEmpty() || arg.contains("=")) return null; break;
                    default: return null;
                }
            }
            for (String key : new String[]{"path","secure","httponly","max-age","samesite"})
                if (!attrs.contains(key)) return null;
            match = field;
        }
        return match;
    }

    static String digits(String input) {
        StringBuilder out = new StringBuilder(input.length());
        for (int i=0; i<input.length(); i++) {
            char c=input.charAt(i);
            int digit=Character.digit(c,10);
            out.append(digit<0 ? c : (char)('0'+digit));
        }
        return out.toString();
    }
}
