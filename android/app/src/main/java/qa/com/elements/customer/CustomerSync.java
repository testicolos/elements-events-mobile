package qa.com.elements.customer;

import android.webkit.CookieManager;
import org.json.JSONObject;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;

import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

/** Customer-only reads. No cookie or order identifiers are saved or logged. */
final class CustomerSync {
    private CustomerSync() {}
    static String cookie(String name) {
        String values = CookieManager.getInstance().getCookie(Links.ROOT);
        if (values == null) return "";
        String result = "";
        for (String raw : values.split(";")) {
            String line = raw.trim();
            if (!line.startsWith(name + "=")) continue;
            if (!result.isEmpty() || !line.substring(name.length()+1).matches("[0-9a-f]{64}")) return "";
            result = line;
        }
        return result;
    }

    static String read(String route, String cookie, int limit) throws Exception {
        return new String(ElementsData.fetch(route,cookie,limit),StandardCharsets.UTF_8);
    }
    static int cart(String session, String guest) throws Exception {
        if (session.isEmpty()) return guest.isEmpty() ? 0 :
                CartBadge.parseHeader(read("/events/",guest,4_000_000));
        try {
            JSONObject data = new JSONObject(read(ElementsData.API + "cart",session,2_000_000));
            return CartBadge.parseItems(data);
        } catch (ElementsData.Expired expired) { throw expired; }
        catch (Exception missingQuote) {
            JSONObject data = new JSONObject(read(ElementsData.API + "account",session,1_000_000));
            if (!"customer".equals(data.getJSONObject("account").getString("role"))) throw new ElementsData.Expired();
            return CartBadge.parseHeader(read("/events/",session,4_000_000));
        }
    }

    static final class Inbox {
        final int count;
        final Set<String> accepted = new HashSet<>(), declined = new HashSet<>();
        Inbox(int count) { this.count = count; }
        boolean same(Inbox other) {
            return other != null && count == other.count && accepted.equals(other.accepted) && declined.equals(other.declined);
        }
        boolean specific() { return count == accepted.size()+declined.size(); }
        String title(ElementsActivity a) {
            if (count==1 && specific()) return !accepted.isEmpty()
                ? a.t("Booth request accepted","تم قبول طلب الحجز")
                : a.t("Booth request declined","تم رفض طلب الحجز");
            return a.t("Booth request updates","تحديثات طلبات الحجز");
        }
        String detail(ElementsActivity a) {
            if (count>1 && specific()) return a.t("Accepted " + accepted.size() + " · Declined " + declined.size(),
                    "المقبولة " + accepted.size() + " · المرفوضة " + declined.size());
            return a.t("View reservation requests","عرض طلبات الحجز");
        }
    }
    static Inbox decisions(int count,String page) {
        Inbox result = new Inbox(count);
        Document doc = Jsoup.parse(page);
        doc.select("script,style,template,textarea").remove();
        Set<String> seen = new HashSet<>();
        for (Element row:doc.select("li.ee-card.ee-order.ee-order-history__order[data-order-id]")) {
            String id=row.attr("data-order-id");
            if(!id.matches("[1-9][0-9]{0,18}")) continue;
            if(!seen.add(id)) {
                result.accepted.remove(id);
                result.declined.remove(id);
                continue;
            }
            if(!id.equals(row.attr("data-ee-approval-id"))) continue;
            switch(row.attr("data-booth-status")) {
                case "approved": case "awaiting-payment": case "checking-payment": case "paid":
                    result.accepted.add(id); break;
                case "declined": case "rejected": result.declined.add(id); break;
            }
        }
        return result.specific() ? result : new Inbox(count);
    }
    static Inbox inbox(String cookie) throws Exception {
        if(cookie.isEmpty()) return new Inbox(0);
        JSONObject data = new JSONObject(read("/events/api/booth-approvals/",cookie,8192));
        int count=data.getInt("unread");
        if(count<0 || count>1_000_000) throw new IllegalArgumentException();
        if(count==0) return new Inbox(0);
        try { return decisions(count,read("/events/booth-requests/",cookie,2_000_000)); }
        catch(ElementsData.Expired denied){ throw denied; }
        catch(Exception unavailable) { return new Inbox(count); }
    }
    // Remove only the revoked customer session and its CSRF seed. This leaves
    // language, consent and unrelated cookies intact.
    static void clearRevoked(String expected, Runnable done) {
        if (expected.isEmpty() || !expected.equals(ElementsData.session())) { done.run(); return; }
        CookieManager store = CookieManager.getInstance();
        String expired = "=; Max-Age=0; Path=/events/; Secure; HttpOnly; SameSite=Lax";
        store.setCookie(Links.ROOT, "ee_ticketing_csrf"+expired, ignored -> {
            if (!expected.equals(ElementsData.session())) { done.run(); return; }
            store.setCookie(Links.ROOT,"ee_ticketing_session"+expired, ok -> {
                store.flush();
                done.run();
            });
        });
    }
}
