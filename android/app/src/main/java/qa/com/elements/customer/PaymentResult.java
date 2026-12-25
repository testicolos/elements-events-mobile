package qa.com.elements.customer;

import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import static qa.com.elements.customer.ElementsActivity.*;
import static qa.com.elements.customer.PaymentPolicy.Outcome;

/** Native final state. Only a confirmed, issued order links directly to tickets. */
final class PaymentResult {
    private PaymentResult() {}

    static ScrollView panel(ElementsActivity a, Outcome status, Runnable orders, Runnable tickets) {
        final String title, symbol;
        String detail = null;
        int color = SECONDARY;
        switch (status) {
            case PAID -> {
                title = a.t("Payment successful","تم الدفع بنجاح");
                detail = a.t("Your tickets are ready to view.","تذاكرك جاهزة للعرض.");
                symbol = "✓";
                color = 0xff60e4bd;
            }
            case RECEIVED -> {
                title = a.t("Payment received","تم استلام الدفعة");
                detail = a.t("You can find the details in Orders.","ستجد تفاصيل طلبك في قسم الطلبات.");
                symbol = "✓";
                color = 0xff60e4bd;
            }
            case FAILED -> {
                title = a.t("Payment failed","تعذّر الدفع");
                detail = a.t("No payment was confirmed for this attempt.","لم يتم تأكيد أي دفعة لهذه المحاولة.");
                symbol = "×";
                color = RED;
            }
            case CANCELLED -> {
                title = a.t("Checkout cancelled","أُلغيت عملية الدفع");
                symbol = "×";
            }
            case EXPIRED -> {
                title = a.t("Reservation expired","انتهت صلاحية الحجز");
                detail = a.t("The payment window has closed.","انتهت مهلة الدفع لهذا الحجز.");
                symbol = "×";
                color = 0xffffac48;
            }
            case REFUNDED -> {
                title = a.t("Payment refunded","استُردّ المبلغ");
                symbol = "↶";
                color = 0xff60e4bd;
            }
            case REFUND_PENDING -> {
                title = a.t("Refund pending","الاسترداد قيد المعالجة");
                detail = a.t("Your payment was received. No further payment is needed.",
                        "تم استلام دفعتك. لا حاجة للدفع مرة أخرى.");
                symbol = "…";
                color = 0xffffac48;
            }
            default -> throw new IllegalArgumentException("Missing terminal payment outcome");
        }
        ScrollView panel = new ScrollView(a);
        panel.setFillViewport(true);
        panel.setBackgroundColor(BG);
        panel.setClickable(true);
        LinearLayout content = a.stack();
        content.setGravity(Gravity.CENTER);
        a.pad(content,24,24);
        TextView mark = a.text(symbol,46,color,true);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        mark.setGravity(Gravity.CENTER);
        mark.setBackground(a.shape(color & 0x20ffffff,color & 0x55ffffff,50));
        content.addView(mark,a.lp(a.dp(100),a.dp(100)));
        a.gap(content,24);
        TextView heading = a.heading(title,26);
        heading.setGravity(Gravity.CENTER);
        heading.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        content.addView(heading);
        if (detail != null) {
            a.gap(content,10);
            TextView copy = a.text(detail,17,SECONDARY,false);
            copy.setGravity(Gravity.CENTER);
            content.addView(copy);
        }
        a.gap(content,48);
        if (status == Outcome.PAID) {
            content.addView(a.button(a.t("My tickets","تذاكري"),tickets));
            a.gap(content,12);
        }
        TextView history = a.button(a.t("View orders","عرض الطلبات"),orders);
        if (status == Outcome.PAID) a.pressable(history,PANEL,LINE,13,orders);
        content.addView(history);
        a.gap(content,12);
        TextView done = a.button(a.t("Done","تم"),a::finish);
        a.pressable(done,0,0,13,a::finish);
        content.addView(done);
        panel.addView(content);
        return panel;
    }
}
