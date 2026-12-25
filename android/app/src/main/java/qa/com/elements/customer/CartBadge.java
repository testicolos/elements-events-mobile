package qa.com.elements.customer;

import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Element;

/** Numeric inventory units. A booked table counts once regardless of occupancy. */
final class CartBadge extends FrameLayout {
    static final int LIMIT = 1_000_000;
    private final ElementsActivity owner;
    private final TextView count;
    private int shown = -1;

    CartBadge(ElementsActivity owner, Runnable open) {
        super(owner);
        this.owner = owner;
        setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
        ImageView icon = owner.icon(R.drawable.ic_cart, ElementsActivity.WHITE);
        icon.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(icon,new LayoutParams(owner.dp(23),owner.dp(23),Gravity.CENTER));
        owner.pressable(this,0,0,24,open);
        count = owner.text("",11,ElementsActivity.WHITE,true);
        count.setTextDirection(TEXT_DIRECTION_LTR);
        count.setMaxLines(1);
        count.setGravity(Gravity.CENTER);
        count.setMinWidth(owner.dp(18));
        count.setMinHeight(owner.dp(18));
        count.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        count.setBackground(owner.shape(ElementsActivity.ACTION,0,12));
        owner.pad(count,4,0);
        addView(count,new LayoutParams(LayoutParams.WRAP_CONTENT,LayoutParams.WRAP_CONTENT,Gravity.TOP|Gravity.END));
        setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        showCount(0);
    }
    void showCount(int value) {
        if (value < 0 || value > LIMIT || value == shown) return;
        shown = value;
        count.setText(value > 99 ? "99+" : Integer.toString(value));
        count.setVisibility(value == 0 ? GONE : VISIBLE);
        setContentDescription(owner.t("Cart","السلة") + (value > 0 ? " · " + value : ""));
    }
    static int parseItems(JSONObject cart) throws JSONException {
        JSONArray items = cart.getJSONArray("items");
        int total = 0;
        for(int i=0;i<items.length();i++) {
            JSONObject item = items.getJSONObject(i);
            Object raw = item.get(item.isNull("table_count") ? "quantity" : "table_count");
            if (!(raw instanceof Integer || raw instanceof Long)) throw new JSONException("Invalid quantity");
            long value = ((Number)raw).longValue();
            if (value < 0 || value > LIMIT - total) throw new JSONException("Invalid cart total");
            total += (int)value;
        }
        return total;
    }
    static int parseHeader(String html) {
        Element badge = Jsoup.parse(html).selectFirst("header.ee-site-header [data-ee-cart-count]");
        if (badge == null) return -1;
        String raw = badge.attr("data-ee-cart-count");
        if (!raw.matches("[0-9]{1,7}")) return -1;
        int n = Integer.parseInt(raw);
        return n <= LIMIT ? n : -1;
    }

    // No native JS interface. Only evaluate on the visible customer page.
    // The site updates the header preview before it commits its cart.
    static final String READ = """
        (() => {
          if (location.origin !== 'https://elements.com.qa' || !location.pathname.startsWith('/events/')) return -1;
          const cart=document.querySelector('header.ee-site-header [data-ee-cart-count]');
          if(!cart || !/^[0-9]{1,7}$/.test(cart.dataset.eeCartCount)) return -1;
          let n=Number(cart.dataset.eeCartCount);
          const badge=cart.querySelector('.ee-site-cart__count');
          if(badge && document.querySelector('main.ee-main [data-ee-ticket-submit]')) {
             const s=badge.textContent.trim();
             if(badge.hidden) n=0;
             else if(/^[0-9]{1,7}$/.test(s)) n=Number(s);
             else if(s==='99+') n=Math.max(100,n);
          }
          return n<=1000000 ? n : -1;
        })()
        """;
}
