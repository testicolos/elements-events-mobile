package qa.com.elements.customer;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Base64;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;

/** Persist neither customer/order IDs nor the credential. Consent expires with the login. */
final class BoothAlertPolicy {
    private BoothAlertPolicy() {}

    private static String digest(String value) {
        try {
            byte[] bytes = MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.US_ASCII));
            return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        } catch (NoSuchAlgorithmException missing) { throw new IllegalStateException(missing); }
    }

    static String scope(String cookie) {
        return cookie != null && cookie.matches("ee_ticketing_session=[0-9a-f]{64}")
                ? digest("booth-consent:"+cookie) : "";
    }

    static boolean matches(String stored, String cookie) {
        return stored != null && !stored.isEmpty() && stored.equals(scope(cookie));
    }

    static boolean validTap(String stored, String session, String nonce, String supplied) {
        return matches(stored,session) && nonce != null && !nonce.isEmpty() && nonce.equals(supplied);
    }

    // Consent takes effect with a fresh authenticated baseline. A request
    // already in flight at the permission prompt cannot establish it.
    static final class Enrollment {
        final String scope;
        private final long after;
        Enrollment(String scope, long after) {
            this.scope = scope;
            this.after = after;
        }
        boolean accepts(String session, long sequence) {
            return sequence > after && matches(scope,session);
        }
    }

    static final class Snapshot {
        final int count;
        final Set<String> decisions;
        Snapshot(int count, Set<String> values) {
            this.count = count;
            this.decisions = values;
        }
        boolean hasNew(Snapshot old) {
            if (count <= 0) return false;
            if (count > old.count) return true;
            // A generic unread count becoming specific (or vice versa)
            // does not by itself prove another decision has arrived.
            return !decisions.isEmpty() && !old.decisions.isEmpty()
                    && !old.decisions.containsAll(decisions);
        }
    }

    static Snapshot snapshot(String session, int count, Set<String> accepted, Set<String> declined) {
        if (count < 1 || count > 1_000_000 || scope(session).isEmpty())
            return new Snapshot(0,Collections.emptySet());
        if (count != accepted.size()+declined.size() || count > 2048 || !Collections.disjoint(accepted,declined))
            return new Snapshot(count,Collections.emptySet());
        Set<String> values = new HashSet<>();
        // Include the random cookie in each decision digest so short numeric
        // identifiers cannot be read back from the preferences.
        for (String id : accepted) values.add(digest("booth-yes:"+session+":"+id));
        for (String id : declined) values.add(digest("booth-no:"+session+":"+id));
        return new Snapshot(count,values);
    }
}
