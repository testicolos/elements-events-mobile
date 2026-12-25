package qa.com.elements.customer;

import java.io.IOException;
import java.net.URL;
import java.util.List;
import java.util.Map;

import javax.net.ssl.HttpsURLConnection;

/** No provider keys, payment creation, capture or release logic belongs to the client. */
final class PaymentPolicy {
    private PaymentPolicy() {}

    // The redirect comes from Elements. Independently require the gateway enabled
    // by the enforced cart policy, like iOS. Never follow a login redirect or
    // pass a WebView session, order ID or checkout URL to this anonymous check.
    static boolean enabled() {
        HttpsURLConnection request = null;
        try {
            request = (HttpsURLConnection) new URL(Links.ROOT + "cart/").openConnection();
            request.setInstanceFollowRedirects(false);
            request.setUseCaches(false);
            request.setConnectTimeout(4000);
            request.setReadTimeout(6000);
            request.setRequestMethod("HEAD");
            request.setRequestProperty("User-Agent", "ElementsCustomer/1.0.1");
            int response = request.getResponseCode();
            if (response != 200 && response != 302 && response != 303) return false;
            String policy = null;
            for (Map.Entry<String,List<String>> header : request.getHeaderFields().entrySet()) {
                if (!"Content-Security-Policy".equalsIgnoreCase(header.getKey())) continue;
                if (policy != null || header.getValue().size() != 1) return false;
                policy = header.getValue().get(0);
            }
            return approved(policy);
        } catch (IOException | RuntimeException unavailable) {
            return false;
        } finally {
            if (request != null) request.disconnect();
        }
    }

    static boolean approved(String policy) {
        if (policy == null || policy.contains(",") || policy.contains("\r") || policy.contains("\n")) return false;
        boolean found = false;
        for (String directive : policy.split(";")) {
            String[] tokens = directive.trim().split("[ \t]+");
            if (!"form-action".equalsIgnoreCase(tokens[0])) continue;
            if (found || tokens.length != 3 || !"'self'".equals(tokens[1])
                    || !("https://" + Links.GATEWAY + "/pay/").equals(tokens[2])) return false;
            found = true;
        }
        return found;
    }

    enum Outcome { WAIT, PAID, RECEIVED, FAILED, CANCELLED, EXPIRED, REFUNDED, REFUND_PENDING, REVIEW, UNAVAILABLE }

    static Outcome outcome(String original, String document, String state, String heading) {
        String id = Links.returnId(original);
        if (id == null || !id.equals(Links.returnId(document)) || state == null) return Outcome.UNAVAILABLE;
        return switch (state) {
            case "pending", "checking" -> Outcome.WAIT;
            case "paid" -> "Payment successful".equals(heading) || "تم الدفع بنجاح".equals(heading)
                    ? Outcome.PAID : Outcome.RECEIVED;
            case "failed" -> Outcome.FAILED;
            case "cancelled" -> Outcome.CANCELLED;
            case "expired" -> Outcome.EXPIRED;
            case "refunded" -> Outcome.REFUNDED;
            case "refund_pending" -> Outcome.REFUND_PENDING;
            case "review" -> Outcome.REVIEW;
            default -> Outcome.UNAVAILABLE;
        };
    }
}
