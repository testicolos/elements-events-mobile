package qa.com.elements.customer;

import static qa.com.elements.customer.PaymentPolicy.Outcome.*;

/**
 * JVM only, no Android, network or provider. Compile with Links.java and
 * PaymentPolicy.java using javac -encoding UTF-8 -d out, then run
 * java -cp out qa.com.elements.customer.PaymentChecks
 */
public final class PaymentChecks {
    private static final String A = "11111111-1111-4111-8111-111111111111";
    private static final String B = "22222222-2222-4222-8222-222222222222";
    private static final String GATEWAY = "https://api.skipcash.app/pay/";
    private static final String RESULT = Links.ROOT + "payment-return/?id=";
    private static final String ORDER = RESULT + A + "&lang=en";
    private static int total;

    private static void check(boolean condition) {
        if (!condition) throw new AssertionError("Failed case " + (total + 1));
        total++;
    }

    public static void main(String[] args) {
        String directive = "form-action 'self' " + GATEWAY;
        check(PaymentPolicy.approved("default-src 'self'; " + directive + ";"));
        check(PaymentPolicy.approved("FORM-ACTION\t'self'  " + GATEWAY));
        for (String policy : new String[]{null, "", "form-action 'self'", directive + "; " + directive,
                directive + " https://other.example/", directive + "\n", directive + ",default-src 'none'",
                directive.replace("https:","http:"), directive.replace("api.","sandbox."),
                directive.replace("app/pay", "app.evil.example/pay"), directive + "*", "report-uri " + GATEWAY})
            check(!PaymentPolicy.approved(policy));

        for (String from : new String[]{"cart/","cart-checkout/1/","event-checkout/2/","booth-payment/999/"})
            check(ORDER.equals(Links.status(GATEWAY + A,Links.page(from,false),false)));
        check((RESULT + A + "&lang=ar").equals(Links.status(GATEWAY + A, Links.page("cart/",true),true)));
        for (String from : new String[]{null, ORDER, Links.ROOT + "order-history/", Links.ROOT + "cart-checkout/0",
                Links.ROOT + "wallet/", Links.ROOT + "sign-in/", "https://evil.example/events/cart/"})
            check(Links.status(GATEWAY + A,from,false) == null);
        check(Links.recovery(Links.page("cart-checkout/3",false),false).equals(Links.page("order-history/",false)));
        check(Links.recovery(Links.page("wallet/",true),true).equals(Links.page("wallet/",true)));
        for (String gateway : new String[]{null, "", GATEWAY, GATEWAY + A + "?id=" + B, GATEWAY + A + "#",
                GATEWAY + "00000000-0000-0000-0000-000000000000", GATEWAY + A + "/",
                "https://api.skipcash.app@evil.example/pay/" + A,"https://api.skipcash.app:443/pay/" + A,
                "https://api.skipcash.app/pay/../pay/" + A,"https://api.skipcash.app/pay/%31" + A.substring(1),
                "http://api.skipcash.app/pay/" + A, "https://api.skipcash.app.evil.example/pay/" + A})
            check(Links.status(gateway,Links.page("cart/",false),false) == null);

        String share = Links.page("table-share/" + "a".repeat(64) + "/",true);
        String tableCallback = Links.ROOT + "table-return/" + "b".repeat(32) + "/";
        check(share.equals(Links.status(GATEWAY + A,share,true)));
        check(Links.endsHosted(tableCallback,true,true));
        check(!Links.endsHosted(tableCallback,false,true));
        check(!Links.endsHosted(ORDER,true,true));
        check(!Links.endsHosted(ORDER,false,false));
        check(!Links.endsHosted(ORDER + "#fake",false,true));
        check(!Links.endsHosted(ORDER.replace("qa/","qa.evil.example/"),false,true));
        check(!Links.endsHosted(Links.ROOT + "payment-return/%2e",false,true));
        String wake = Links.ROOT + "payment-return/?paymentId=" + B + "&status=paid";
        check(Links.endsHosted(wake,false,true));
        check(Links.returnId(wake) == null);
        check(Links.hostedPage("https://bank.example:443/challenge"));
        check(Links.hostedPage("about:blank"));
        for (String url : new String[]{ORDER,wake, "https://sub.elements.com.qa/","https://elements.com.qa./",
                "https://user@bank.example","https://bank.example:444/", "http://bank.example/",
                "javascript:alert(0)", "file:///tmp/sample","intent://bank.example/"})
            check(!Links.hostedPage(url));
        check(!Links.customer(Links.ROOT + "sign-in/apple/"));
        check(!Links.customer(Links.ROOT + "sign-in/google/"));

        for (String document : new String[]{null, "", wake, RESULT + B, RESULT + A + "&id=" + A, ORDER + "#",
                ORDER + "&lang=ar", ORDER + "&paymentId=" + B, ORDER + "&status=paid",
                ORDER.replace("qa/", "qa.evil.example/"), ORDER.replace("https", "http")})
            check(PaymentPolicy.outcome(ORDER,document,"paid","Payment successful") == UNAVAILABLE);
        check(PaymentPolicy.outcome(null,ORDER,"paid","Payment successful") == UNAVAILABLE);
        check(PaymentPolicy.outcome(ORDER,ORDER,"paid","Payment successful") == PAID);
        check(PaymentPolicy.outcome(ORDER,RESULT + A + "&lang=ar","paid","تم الدفع بنجاح") == PAID);
        check(PaymentPolicy.outcome(ORDER,ORDER,"paid","Payment received") == RECEIVED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"paid",null) == RECEIVED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"failed","Payment successful") == FAILED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"pending","Payment successful") == WAIT);
        check(PaymentPolicy.outcome(ORDER,ORDER,"checking","Payment failed") == WAIT);
        check(PaymentPolicy.outcome(ORDER,ORDER,"cancelled","") == CANCELLED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"expired","") == EXPIRED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"refund_pending","") == REFUND_PENDING);
        check(PaymentPolicy.outcome(ORDER,ORDER,"refunded","") == REFUNDED);
        check(PaymentPolicy.outcome(ORDER,ORDER,"review","Payment received") == REVIEW);
        check(PaymentPolicy.outcome(ORDER,ORDER,"unknown","Payment successful") == UNAVAILABLE);
        check(PaymentPolicy.outcome(ORDER,ORDER,null,null) == UNAVAILABLE);
        System.out.println("Payment checks passed: " + total);
    }
}
