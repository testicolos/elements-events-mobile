package qa.com.elements.customer;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;

/**
 * A short-lived observer of the original Elements GET while the Chrome tab covers
 * checkout. A terminal reply can only dismiss the tab. The app still requests
 * its own authenticated receipt on resume. No provider URL, POST, or redirect.
 */
final class CheckoutWatch {
    static final long WINDOW_MS = 15 * 60_000L;
    private static final int LIMIT = 262144;
    private CheckoutWatch() {}

    static boolean allowed(String original, String session) {
        return Links.returnId(original) != null && original.startsWith(Links.ROOT + "payment-return/?id=")
                && (original.endsWith("&lang=en") || original.endsWith("&lang=ar"))
                && session != null && session.matches("ee_ticketing_session=[0-9a-f]{64}");
    }

    static boolean mayClose(String original, String pending, String session, String current,
                            String state, long elapsed) {
        if (!allowed(original,session) || !original.equals(pending) || !session.equals(current)
                || elapsed < 0 || elapsed >= WINDOW_MS) return false;
        return resolved(original,state);
    }

    static boolean resolved(String original, String state) {
        return switch (PaymentPolicy.outcome(original,original,state,null)) {
            case PAID, RECEIVED, FAILED, CANCELLED, EXPIRED, REFUNDED, REFUND_PENDING, REVIEW -> true;
            case WAIT, UNAVAILABLE -> false;
        };
    }

    static long interval(long elapsed, int errors) {
        if (elapsed < 0 || elapsed >= WINDOW_MS) return 0;
        if (errors > 0) return Math.min(30_000, 5000L << Math.min(errors,3));
        return elapsed < 90_000L ? 4000L : elapsed < 300_000L ? 8000L : 15_000L;
    }

    static String read(String original, String session) throws IOException {
        if (!allowed(original,session)) throw new IOException("Invalid status request");
        HttpsURLConnection request = (HttpsURLConnection)new URL(original).openConnection();
        try {
            request.setInstanceFollowRedirects(false);
            request.setUseCaches(false);
            request.setConnectTimeout(4000);
            request.setReadTimeout(8000);
            request.setRequestMethod("GET");
            request.setRequestProperty("Cookie",session);
            request.setRequestProperty("User-Agent","ElementsCustomer/1.0.1");
            request.setRequestProperty("X-Elements-Status","1");
            request.setRequestProperty("Accept","application/json");
            request.setRequestProperty("Cache-Control","no-store");
            int code = request.getResponseCode();
            if (code == 401 || code == 403 || code == 404 || code / 100 == 3) return null;
            String type = request.getContentType();
            if (code != 200 || type == null || !"application/json".equalsIgnoreCase(type.split(";",2)[0].trim())
                    || request.getContentLengthLong() > LIMIT) throw new IOException("No status");
            try (InputStream in=request.getInputStream(); ByteArrayOutputStream out=new ByteArrayOutputStream()) {
                byte[] block = new byte[4096];
                for (int n; (n=in.read(block))!=-1;) {
                    if (out.size()+n > LIMIT) throw new IOException("Oversized status");
                    out.write(block,0,n);
                }
                return new String(out.toByteArray(),StandardCharsets.UTF_8);
            }
        } finally { request.disconnect(); }
    }
}
