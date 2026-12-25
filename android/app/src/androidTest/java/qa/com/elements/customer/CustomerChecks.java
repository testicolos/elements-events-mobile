package qa.com.elements.customer;

import android.app.Activity;
import android.app.NotificationManager;
import android.webkit.CookieManager;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import javax.net.ssl.HttpsURLConnection;
import android.app.Instrumentation;
import android.content.Intent;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.TextView;
import java.io.FileOutputStream;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONException;
import org.json.JSONObject;

/** For a fresh disposable .dev emulator only. No order creation, account or real gateway. */
public final class CustomerChecks extends Instrumentation {
    private int checks;
    private MainActivity a;
    private WebView web;

    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }

    private void check(boolean passed, String name) {
        if (!passed) throw new AssertionError(name);
        checks++;
    }
    private void main(Runnable job) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> {
            try { job.run(); }
            catch (Throwable bad) { failure.set(bad); }
        });
        if (failure.get()!=null) throw new AssertionError(failure.get());
    }
    private boolean has(View view,String text) {
        if (view instanceof TextView && text.contentEquals(((TextView)view).getText())) return true;
        if (view instanceof ViewGroup parent)
            for (int i=0;i<parent.getChildCount();i++) if (has(parent.getChildAt(i),text)) return true;
        return false;
    }
    private void capture(String name) throws Exception {
        waitForIdleSync();
        Thread.sleep(400);
        Bitmap frame = getUiAutomation().takeScreenshot();
        check(frame != null,"screen " + name);
        try (FileOutputStream file = a.openFileOutput(name + ".png",0)) {
            frame.compress(Bitmap.CompressFormat.PNG,100,file);
        }
        frame.recycle();
    }
    private TextView find(View view,String text) {
        if (view instanceof TextView item && text.contentEquals(item.getText())) return item;
        if (view instanceof ViewGroup parent) for(int i=0;i<parent.getChildCount();i++) {
            TextView item=find(parent.getChildAt(i),text);
            if(item!=null) return item;
        }
        return null;
    }

    private void awaitText(String target) throws Exception {
        boolean[] found = {false};
        for (int i=0;i<50 && !found[0];i++) {
            Thread.sleep(100);
            main(() -> found[0]=has(a.root,target));
        }
        check(found[0],"missing "+target);
    }

    // In-process HTTPS fixtures for this disposable instrumentation process only.
    // No sockets, redirects, real credentials, WebView loads or payment requests.
    private static final String SYNTHETIC = "ee_ticketing_session="+new String(new char[64]).replace('\0','b');
    private static volatile boolean declined, loggedOut, unexpected;
    private static final class Fixture extends HttpsURLConnection {
        Fixture(URL url) { super(url); }
        @Override public void connect() {}
        @Override public void disconnect() {}
        @Override public boolean usingProxy() { return false; }
        @Override public Certificate[] getLocalCertificates(){return null;}
        @Override public Certificate[] getServerCertificates(){return null;}
        @Override public String getCipherSuite(){return "fixture";}
        @Override public OutputStream getOutputStream() {return new ByteArrayOutputStream();}
        @Override public int getResponseCode() throws IOException {
            if (!"elements.com.qa".equals(url.getHost()) || !SYNTHETIC.equals(getRequestProperty("Cookie"))) {
                unexpected=true;
                throw new IOException("unrecognized fixture");
            }
            return loggedOut ? 401 : 200;
        }
        @Override public InputStream getInputStream() throws IOException {
            String body;
            String id = declined ? "8" : "7";
            switch(url.getPath()) {
                case "/events/api/mobile/v1/cart" -> body="{items:[{quantity:2}]}";
                case "/events/api/booth-approvals/" -> body="{unread:1}";
                case "/events/booth-requests/" -> body="<li class='ee-card ee-order ee-order-history__order' data-order-id='"
                        +id+"' data-ee-approval-id='"+id+"' data-booth-status='"+(declined?"rejected":"approved")+"'></li>";
                case "/events/api/mobile/v1/logout" -> {
                    loggedOut="POST".equals(getRequestMethod());
                    body="{success:"+loggedOut+"}";
                }
                default -> { unexpected=true; throw new IOException("unexpected route"); }
            }
            return new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8));
        }
    }

    private void testAccount() throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> "https".equals(protocol) ? new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL url) { return new Fixture(url); }
        } : null);
        check(new URL(Links.ROOT).openConnection() instanceof Fixture,"isolated API");
        NotificationManager manager = a.getSystemService(NotificationManager.class);
        try {
            main(() -> {
                a.tab(4);
                CookieManager.getInstance().setCookie(Links.ROOT,SYNTHETIC+"; Secure; Path=/events/; HttpOnly");
                check(SYNTHETIC.equals(ElementsData.session()),"fixture attached");
                a.refreshCustomer();
            });
            awaitText("Sign out");
            awaitText("Booth request accepted");
            main(() -> {
                check(has(a.root,"2") && has(a.root,"My wallet"),"member badge and wallet");
                check(!has(a.root,"Sign in with Google"),"no guest login");
                check(manager.getActiveNotifications().length==0,"no implicit opt-in");
                if(android.os.Build.VERSION.SDK_INT<33) find(a.root,"Booth decision notifications").performClick();
            });
            capture("fixture-member");
            declined=true;
            main(() -> { a.setArabic(true); a.refreshCustomer(); });
            awaitText("تم رفض طلب الحجز");
            capture("fixture-declined");
            if (android.os.Build.VERSION.SDK_INT<33) {
                android.service.notification.StatusBarNotification[] active=manager.getActiveNotifications();
                check(active.length==1 && active[0].getNotification().contentIntent!=null,"one local alert and tap");
                check("تم رفض طلب الحجز".equals(active[0].getNotification().extras.getString("android.title")),"Arabic OS notification");
                // Stop navigation before any WebView is created. Inspect only the selected path.
                AtomicReference<String> destination = new AtomicReference<>();
                ActivityMonitor monitor = new ActivityMonitor() {
                    @Override public ActivityResult onStartActivity(Intent intent) {
                        if (intent.getComponent()!=null && CheckoutActivity.class.getName().equals(intent.getComponent().getClassName())) {
                            destination.set(intent.getStringExtra("path"));
                            return new ActivityResult(Activity.RESULT_CANCELED,null);
                        }
                        return null;
                    }
                };
                addMonitor(monitor);
                try {
                    active[0].getNotification().contentIntent.send();
                    for(int i=0;i<50 && destination.get()==null;i++) Thread.sleep(100);
                    check("booth-requests/".equals(destination.get()),"verified booth notification destination");
                    try {
                        active[0].getNotification().contentIntent.send();
                        throw new AssertionError("replayed notification");
                    } catch (android.app.PendingIntent.CanceledException expected) { checks++; }
                } finally { removeMonitor(monitor); }
                // A different decision can still arrive after opening the first.
                declined=false;
                main(a::refreshCustomer);
                awaitText("تم قبول طلب الحجز");
                Thread.sleep(300);
                check(manager.getActiveNotifications().length==1,"new decision after tap");
            }
            main(() -> {
                a.setArabic(false);
                check(has(a.root,declined ? "Booth request declined" : "Booth request accepted"),"English switch");
                find(a.root,"Sign out").performClick();
            });
            awaitText("Sign in");
            Thread.sleep(300);
            check(loggedOut && ElementsData.session().isEmpty(),"sign out revoked and cleared");
            check(manager.getActiveNotifications().length==0,"sign out clears notifications");
            check(!unexpected,"no other routes");
            main(() -> check(!has(a.root,"My wallet") && !has(a.root,"2"),"no member leaks after logout"));
        } finally {
            if (SYNTHETIC.equals(ElementsData.session())) main(() -> CustomerSync.clearRevoked(SYNTHETIC,()->{}));
        }
    }

    private void testData() throws Exception {
        String member = "ee_ticketing_session=" + new String(new char[64]).replace('\0','a');
        String guest = member.replace("session","guest_cart");
        for (String route : new String[]{"cart","account","tickets?lang=ar","tickets/22/qr"}) {
            check(ElementsData.allowed(ElementsData.API+route,member),"valid session scope");
            check(!ElementsData.allowed(ElementsData.API+route,guest),"guest scope");
        }
        check(ElementsData.allowed("/events/",guest),"guest catalogue");
        check(!ElementsData.allowed(ElementsData.API+"tickets/../logout",member),"reject traversal");
        check(!ElementsData.allowed(ElementsData.API+"cart",member+"; "+guest),"reject extra cookies");
        check(!ElementsData.allowed("https://example.org/events/",member),"reject other host");
        check(CartBadge.parseItems(new JSONObject("{items:[]}"))==0,"empty");
        check(CartBadge.parseItems(new JSONObject("{items:[{quantity:2}]}"))==2,"tickets");
        check(CartBadge.parseItems(new JSONObject("{items:[{quantity:2},{quantity:12,table_count:1}]}"))==3,"table");
        try { CartBadge.parseItems(new JSONObject("{items:[{quantity:-1}]}")); throw new AssertionError("negative"); }
        catch (JSONException expected) { checks++; }
        check(CartBadge.parseHeader("<header class=ee-site-header><a data-ee-cart-count='2'></a></header>")==2,"guest badge");
        check(CartBadge.parseHeader("<div data-ee-cart-count='99'></div>")==-1,"untrusted badge");
        String accepted = "<li class='ee-card ee-order ee-order-history__order' data-order-id='7' data-ee-approval-id='7' data-booth-status='approved'></li>";
        String declined = accepted.replace("7","8").replace("approved","rejected");
        CustomerSync.Inbox yes = CustomerSync.decisions(1,accepted), no = CustomerSync.decisions(1,declined);
        check(yes.accepted.size()==1 && no.declined.size()==1 && !yes.same(no),"both decisions");
        check(CustomerSync.decisions(2,accepted+declined).specific(),"batch");
        check(!CustomerSync.decisions(1,accepted+accepted).specific(),"duplicate rejected");
        check(!CustomerSync.decisions(1,declined.replace("rejected","failed")).specific(),"failed payment is not a decline");
        check(!CustomerSync.decisions(1,accepted.replace("approval-id='7'","approval-id='9'")).specific(),"wrong account marker");
        main(() -> {
            a.setArabic(false);
            a.tab(4);
            check(has(a.root,"Sign in") && has(a.root,"Register") && has(a.root,"Sign in with Google"),"guest");
            for (String label:new String[]{"My wallet","Delete account","Sign out","Orders and receipts","Reservation requests"})
                check(!has(a.root,label),"private action " + label);
            check("Booth request accepted".equals(yes.title(a)),"English notice");
            a.setArabic(true);
            check(a.root.getLayoutDirection()==View.LAYOUT_DIRECTION_RTL && has(a.root,"تسجيل الدخول"),"Arabic");
            check("تم رفض طلب الحجز".equals(no.title(a)),"Arabic decline");
            a.setArabic(false);
            check(a.root.getLayoutDirection()==View.LAYOUT_DIRECTION_LTR && has(a.root,"Sign in"),"back to English");
            a.tab(3);
            check(has(a.root,"Sign in or register"),"guest tickets");
            CartBadge badge = new CartBadge(a,()->{});
            badge.showCount(2);
            check(has(badge,"2"),"two");
            badge.showCount(100);
            check(has(badge,"99+"),"upper bound");
            badge.showCount(0);
            check(badge.getChildAt(1).getVisibility()==View.GONE,"cleared");
        });
    }
    @android.annotation.SuppressLint("SetJavaScriptEnabled")
    private void testWeb() throws Exception {
        CountDownLatch ready = new CountDownLatch(1);
        main(() -> {
            web = new WebView(a);
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setBlockNetworkLoads(true);
            web.setWebViewClient(new WebViewClient(){
                @Override public void onPageFinished(WebView view,String url){ ready.countDown(); }
            });
            web.loadDataWithBaseURL(Links.ROOT+"fixture/",
                    "<header class=ee-site-header><div data-ee-cart-count=0><span class=ee-site-cart__count>2</span></div></header>"+
                    "<main class=ee-main><button data-ee-ticket-submit>Select</button></main>",
                    "text/html","utf-8",null);
        });
        check(ready.await(10,TimeUnit.SECONDS),"local web fixture");
        for (int n : new int[]{2,5,1,0}) {
            CountDownLatch read = new CountDownLatch(1);
            AtomicReference<String> number = new AtomicReference<>();
            main(() -> web.evaluateJavascript("document.querySelector('span').textContent='"+n+"';"+
                    "document.querySelector('span').hidden="+(n==0)+";"+CartBadge.READ,
                    value -> {number.set(value);read.countDown();}));
            check(read.await(5,TimeUnit.SECONDS) && String.valueOf(n).equals(number.get()),"live quantity "+n);
        }
        main(() -> web.destroy());
    }
    private void result(PaymentPolicy.Outcome outcome,String name,String expected,boolean ar) throws Exception {
        main(() -> {
            a.setArabic(ar);
            a.root.removeAllViews();
            a.root.addView(PaymentResult.panel(a,outcome,()->{},()->{}),a.lp(-1,-1));
            check(has(a.root,expected),"native result "+name);
            check(!has(a.root,"Retry") && !has(a.root,"إعادة المحاولة") && !has(a.root,"Check status"),"no retry/status");
            if (!ar) check(has(a.root,"My tickets") == (outcome==PaymentPolicy.Outcome.PAID),"gate tickets");
        });
        capture(name);
    }
    @Override public void onStart() {
        Bundle answer = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try {
            check("qa.com.elements.customer.dev".equals(getTargetContext().getPackageName()),"debug only");
            check(ElementsData.session().isEmpty() && CustomerSync.cookie("ee_ticketing_guest_cart").isEmpty(),"fresh guest only");
            a=(MainActivity)startActivitySync(new Intent(getTargetContext(),MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            testData();
            testWeb();
            testAccount();
            result(PaymentPolicy.Outcome.FAILED,"fixture-failed","Payment failed",false);
            result(PaymentPolicy.Outcome.PAID,"fixture-paid","Payment successful",false);
            result(PaymentPolicy.Outcome.CANCELLED,"fixture-cancelled","أُلغيت عملية الدفع",true);
            main(() -> a.setArabic(false));
            code = Activity.RESULT_OK;
            answer.putString("result","PASS "+checks+" guest, order, cart, receipt, language and booth checks");
        } catch (Throwable error) {
            answer.putString("result","FAIL after "+checks+" checks, "+error.getClass().getSimpleName()
                    +(error instanceof AssertionError ? " "+error.getMessage() : "")+" at "+error.getStackTrace()[0]);
        } finally {
            if (a != null) runOnMainSync(a::finish);
            finish(code,answer);
        }
    }
}
