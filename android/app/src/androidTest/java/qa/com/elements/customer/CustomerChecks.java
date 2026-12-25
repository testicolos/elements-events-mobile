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

    private String cold="", expectedAccess="";
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        if (args!=null) {
            cold=args.getString("boothCold","");
            expectedAccess=args.getString("boothAccess","");
        }
        start();
    }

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
    private static final String TOKEN="FakeToken_Only:0123456789AbCdEfGhIjKlMnOp";
    private static final String BUTTON="Notify me when the app is closed";
    private static volatile int bindings,unbindings,approvalReads;
    private static volatile String approvedId="7";
    private static volatile int status=200;
    private static volatile String boundLanguage="",boundToken="",response="{success:true}";
    private static volatile String ready="true";
    private static final class Driver implements BoothPush.Messaging {
        volatile int requested,deleted;
        volatile String value=TOKEN;
        @Override public boolean available(android.content.Context app){return true;}
        @Override public String token(){requested++;return value;}
        @Override public void delete(){deleted++;}
    }
    private final Driver driver=new Driver();
    private BoothPush push;

    private void until(java.util.function.BooleanSupplier done,String label) throws Exception {
        for(int i=0;i<100 && !done.getAsBoolean();i++) Thread.sleep(70);
        check(done.getAsBoolean(),label);
    }

    private static final class Fixture extends HttpsURLConnection {
        final ByteArrayOutputStream request=new ByteArrayOutputStream();
        Fixture(URL url) { super(url); }
        @Override public void connect() {}
        @Override public void disconnect() {}
        @Override public boolean usingProxy() { return false; }
        @Override public Certificate[] getLocalCertificates(){return null;}
        @Override public Certificate[] getServerCertificates(){return null;}
        @Override public String getCipherSuite(){return "fixture";}
        @Override public OutputStream getOutputStream() {return request;}
        @Override public int getResponseCode() throws IOException {
            if (!"elements.com.qa".equals(url.getHost()) || !SYNTHETIC.equals(getRequestProperty("Cookie"))) {
                unexpected=true;
                throw new IOException("unrecognized fixture");
            }
            if (url.getPath().endsWith("/booth-notifications")) {
                try {
                    JSONObject body=new JSONObject(request.toString("UTF-8"));
                    if (!"POST".equals(getRequestMethod()) || getInstanceFollowRedirects() || getUseCaches()
                            || !"application/json".equals(getRequestProperty("Content-Type"))
                            || !"1".equals(getRequestProperty("X-Elements-Booth")) || url.getQuery()!=null
                            || !"android".equals(body.get("platform")) || body.length()!=4
                            || !(body.get("enabled") instanceof Boolean)
                            || !(TOKEN.equals(body.get("token")) || (TOKEN+"2").equals(body.get("token"))))
                        throw new JSONException("registration contract");
                    if (body.getBoolean("enabled")) {
                        boundLanguage=body.getString("language");
                        boundToken=body.getString("token");
                        bindings++;
                    } else unbindings++;
                } catch(JSONException invalid) { unexpected=true; throw new IOException("binding contract"); }
                return status;
            }
            return loggedOut ? 401 : 200;
        }
        @Override public InputStream getInputStream() throws IOException {
            String body;
            String id = declined ? "8" : approvedId;
            switch(url.getPath()) {
                case "/events/api/mobile/v1/cart" -> body="{items:[{quantity:2}]}";
                case "/events/api/booth-approvals/" -> {
                    if (!"android=1".equals(url.getQuery())) unexpected=true;
                    approvalReads++;
                    body="{unread:1,push_available:"+ready+"}";
                }
                case "/events/api/mobile/v1/booth-notifications" -> body=response;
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

    private void isolated() throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> "https".equals(protocol) ? new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL url) { return new Fixture(url); }
        } : null);
        check(new URL(Links.ROOT).openConnection() instanceof Fixture,"isolated API");
        check(!new BoothTransport().available(getTargetContext()),"no real messaging on .dev");
        push=new BoothPush(getTargetContext(),driver);
        java.lang.reflect.Field shared=BoothPush.class.getDeclaredField("shared");
        shared.setAccessible(true);
        shared.set(null,push);
    }

    private void testPush(NotificationManager manager) throws Exception {
        check(BoothPush.isHint(java.util.Map.of("elements","booth")),"data-only wakeup");
        check(!BoothPush.isHint(java.util.Map.of("elements","payment")),"other topic");
        check(!BoothPush.isHint(java.util.Map.of("elements","booth","link","https://example.org")),"injected link");
        check(!BoothPush.isHint(null),"no data");
        String scope=BoothAlertPolicy.scope(SYNTHETIC);
        String other=BoothAlertPolicy.scope(SYNTHETIC.replace('b','a'));
        check(!BoothRegistration.valid("short") && !BoothRegistration.valid(TOKEN+"/"),"malformed tokens");
        check(!BoothRegistration.post(SYNTHETIC+"; extra=x",TOKEN,false,true),"no mixed credentials");
        check(!BoothRegistration.post(SYNTHETIC,"short",false,true),"no invalid registration");
        check(BoothTokenStore.save(a,scope,TOKEN),"sealed token");
        check(TOKEN.equals(BoothTokenStore.read(a,scope)),"recover own token");
        check(BoothTokenStore.read(a,other).isEmpty(),"wrong scope cannot recover token");
        check(!a.getSharedPreferences("booth_token_v1",0).getAll().toString().contains(TOKEN),"no plaintext token");
        BoothTokenStore.clear(a);
        check(BoothTokenStore.read(a,scope).isEmpty(),"key removed");
        check(!push.opted(SYNTHETIC) && driver.requested==0,"local consent is separate");
        main(() -> { push.observe(SYNTHETIC,false); push.enable(SYNTHETIC); });
        check(driver.requested==0 && !push.opted(SYNTHETIC),"capability required");
        ready="\"true\"";
        check(!CustomerSync.inbox(SYNTHETIC,true).pushAvailable,"boolean capability required");
        ready="true";
        main(() -> {push.observe(SYNTHETIC,true); find(a.root,BUTTON).performClick();});
        until(() -> bindings==1,"explicit consent registered");
        until(()->push.registered(SYNTHETIC),"registered English");
        capture("fixture-push-english");
        check("en".equals(boundLanguage) && TOKEN.equals(boundToken),"English case-sensitive token");
        check(push.refresh(false,()->true),"stopped job");
        check(push.refresh(false,()->false) && manager.getActiveNotifications().length==0
                && !a.getSharedPreferences("booth_alerts",0).contains("tap"),"no pre-consent replay");
        approvedId="9";
        int before=approvalReads;
        check(push.refresh(false,()->false),"foreground fixture");
        check(approvalReads==before+1,"refresh authenticated");
        String nonce=a.getSharedPreferences("booth_alerts",0).getString("tap","");
        check(!nonce.isEmpty(),"first OS notification");
        check(push.refresh(false,()->false),"duplicate foreground hint");
        check(nonce.equals(a.getSharedPreferences("booth_alerts",0).getString("tap","")),"hint and poll deduplicated");
        check(bindings==1,"no repeated registration");
        check(!push.opted(SYNTHETIC.replace('b','c')) && !push.available(SYNTHETIC.replace('b','c')),"scoped opt in");
        main(()->{
            Intent forged=new Intent(a,MainActivity.class).setAction(a.getPackageName()+".OPEN_BOOTH_REQUESTS")
                    .putExtra("tap","untrusted").putExtra("url","https://example.org/bad");
            a.onNewIntent(forged);
            check(nonce.equals(a.getSharedPreferences("booth_alerts",0).getString("tap","")),"forgery keeps valid tap intact");
        });
        driver.value=TOKEN+"2";
        BoothRefreshJob.enqueue(a,true,false);
        until(()->bindings==2 && push.registered(SYNTHETIC),"scheduled rotation");
        check(unbindings==1 && bindings==2 && driver.value.equals(boundToken),"old token retired");
        main(() -> {push.observe(SYNTHETIC,false);push.disable(SYNTHETIC);});
        until(() -> driver.deleted==1 && unbindings==2,"revoke while unavailable");
        before=approvalReads;
        check(push.refresh(false,()->false) && before==approvalReads,"no network after opt-out");
        main(() -> {push.observe(SYNTHETIC,true);push.enable(SYNTHETIC);});
        until(()->bindings==3,"opt in again");
        status=503;
        main(()->push.disable(SYNTHETIC));
        until(()->driver.deleted==2,"offline opt-out deletes provider token");
        check(!push.opted(SYNTHETIC),"offline opt-out immediate");
        push.beforeLogout();
        status=200;
        main(()->push.reconcile(SYNTHETIC));
        until(()->unbindings==4,"offline removal retried");
        push.beforeLogout();
        main(()->push.enable(SYNTHETIC));
        until(()->bindings==4,"binding restored by user");
        main(()->a.setArabic(true));
        until(()->"ar".equals(boundLanguage),"language rebind");
        until(()->push.registered(SYNTHETIC),"registration acknowledged in Arabic");
        capture("fixture-push-arabic");
        main(()->a.startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)));
        until(()->!a.hasWindowFocus(),"activity sent home");
        Thread.sleep(650);
        declined=true;
        ready="false";
        check(push.refresh(false,()->false) && nonce.equals(a.getSharedPreferences("booth_alerts",0).getString("tap","")),
                "remote flag blocks delivery");
        ready="true";
        BoothRefreshJob.enqueue(a,false,true);
        until(()->!nonce.equals(a.getSharedPreferences("booth_alerts",0).getString("tap","")),
                "Android JobScheduler background authenticated refresh");
        String second=a.getSharedPreferences("booth_alerts",0).getString("tap","");
        check(!nonce.equals(second) && !second.isEmpty(),"new decision at equal count");
        check(push.refresh(false,()->false) && second.equals(a.getSharedPreferences("booth_alerts",0).getString("tap","")),
                "duplicate background hint");
        until(()->manager.getActiveNotifications().length==1,"one visible background notification");
        check(!a.hasWindowFocus(),"activity still backgrounded");
        getUiAutomation().executeShellCommand("cmd statusbar expand-notifications").close();
        Thread.sleep(550);
        capture("fixture-background");
        getUiAutomation().executeShellCommand("cmd statusbar collapse").close();
        Thread.sleep(400);
        response="{success:\"true\"}";
        check(!BoothRegistration.post(SYNTHETIC,TOKEN,false,false),"strict success");
        response="{success:true}";
        status=302;
        check(!BoothRegistration.post(SYNTHETIC,TOKEN,false,false),"reject redirect");
        status=200;
    }

    // Observe the existing OS state. Never grant, revoke or prompt from this suite.
    private String notificationAccess() {
        if (android.os.Build.VERSION.SDK_INT<33) return "legacy";
        android.content.Context app=getTargetContext();
        if (app.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) return "denied";
        NotificationManager manager=app.getSystemService(NotificationManager.class);
        android.app.NotificationChannel channel=manager.getNotificationChannel("booth_decisions");
        return manager.areNotificationsEnabled() &&
                (channel==null || channel.getImportance()!=NotificationManager.IMPORTANCE_NONE)
                ? "granted" : "blocked";
    }

    private void testBlockedPush(NotificationManager manager) throws Exception {
        main(() -> {
            View remote=find(a.root,BUTTON);
            check(remote!=null && remote.getVisibility()==View.GONE,"remote choice hidden without access");
            // A synthetic preference left by a prior grant cannot override OS revocation.
            String scope=BoothAlertPolicy.scope(SYNTHETIC);
            a.getSharedPreferences("booth_alerts",0).edit().putString("owner",scope).apply();
            check(!BoothNotifications.consented(a,SYNTHETIC),"OS denial overrides local preference");
            push.observe(SYNTHETIC,true);
            push.enable(SYNTHETIC);
            check(!push.opted(SYNTHETIC),"OS denial blocks registration");
            a.getSharedPreferences("booth_push",0).edit().putString("remote",scope).apply();
            BoothNotifications.reconcile(a);
            check(!push.opted(SYNTHETIC) && !a.getSharedPreferences("booth_alerts",0).contains("owner"),
                    "revoked permission clears both opt-ins");
        });
        push.beforeLogout();
        int before=approvalReads;
        check(push.refresh(false,()->false) && before==approvalReads,"denied hint skips inbox");
        check(driver.requested==0 && bindings==0 && manager.getActiveNotifications().length==0,
                "denied state acquires no token and posts no notification");
    }

    private void testAccount(String access) throws Exception {
        NotificationManager manager = a.getSystemService(NotificationManager.class);
        boolean canNotify="legacy".equals(access) || "granted".equals(access);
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
                if (canNotify) {
                    check(access.equals(notificationAccess()),"unchanged permission before opt-in");
                    find(a.root,"Booth decision notifications").performClick();
                    check(!BoothNotifications.consented(a,SYNTHETIC),"wait for a fresh inbox before opt-in");
                }
            });
            if (canNotify) {
                until(()->BoothNotifications.consented(a,SYNTHETIC),"explicit local opt-in with baseline");
                check(manager.getActiveNotifications().length==0,"silent initial snapshot");
                main(()->{
                    find(a.root,"Booth decision notifications").performClick();
                    check(!BoothNotifications.consented(a,SYNTHETIC),"local opt-out clears consent");
                    approvedId="6";
                    find(a.root,"Booth decision notifications").performClick();
                });
                until(()->BoothNotifications.consented(a,SYNTHETIC),"fresh baseline after re-enabling");
                check(manager.getActiveNotifications().length==0,"silent re-enrollment");
            }
            capture("fixture-member");
            if (canNotify) testPush(manager);
            else testBlockedPush(manager);
            declined=true;
            if (!canNotify) {
                main(() -> { a.setArabic(true); a.refreshCustomer(); });
                awaitText("تم رفض طلب الحجز");
                check(manager.getActiveNotifications().length==0 && driver.requested==0,
                        "in-app banner works without posting an OS notification");
                capture("fixture-declined");
            }
            if (canNotify) {
                android.service.notification.StatusBarNotification[] active=manager.getActiveNotifications();
                check(active.length==1 && active[0].getNotification().contentIntent!=null,"one local alert and tap");
                check("تم رفض طلب الحجز".equals(active[0].getNotification().extras.getString("android.title")),"Arabic OS notification");
                if (android.os.Build.VERSION.SDK_INT>=33) {
                    // Reopen our own .dev Activity for the synthetic PendingIntent.send.
                    // The previous check already exercised the tray in the background.
                    getUiAutomation().executeShellCommand("am start -W --activity-single-top -n "
                            +a.getComponentName().flattenToString()).close();
                    until(a::hasWindowFocus,"QA activity resumed before synthetic tap");
                }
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
                    awaitText("تم رفض طلب الحجز");
                    capture("fixture-declined");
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
            if(canNotify) {
                check(driver.deleted>=4 && unbindings>=7 && !push.opted(SYNTHETIC),"logout unregistered");
                int before=approvalReads;
                check(push.refresh(false,()->false) && approvalReads==before,"stale hint after logout");
                check(BoothTokenStore.read(a,BoothAlertPolicy.scope(SYNTHETIC)).isEmpty(),"logout key purge");
            }
            if (canNotify) {
                main(()-> {
                    String switched=SYNTHETIC.replace('b','d');
                    check(!push.opted(switched) && !push.available(switched),"unrelated login cannot inherit registration");
                });
            }
            check(!unexpected,"no other routes");
            check(access.equals(notificationAccess()),"OS notification access unchanged");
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
    // Two different instrumentation processes. No Activity or Firebase is launched in either one.
    private void coldCheck() throws Exception {
        android.content.Context app=getTargetContext();
        android.content.SharedPreferences seed=app.getSharedPreferences("qa_cold",0);
        NotificationManager manager=app.getSystemService(NotificationManager.class);
        if ("seed".equals(cold)) {
            check((ElementsData.session().isEmpty() || (seed.contains("pid") && SYNTHETIC.equals(ElementsData.session())))
                    && CustomerSync.cookie("ee_ticketing_guest_cart").isEmpty(),"clean QA only");
            main(()->{
                CookieManager.getInstance().setCookie(Links.ROOT,SYNTHETIC+"; Secure; Path=/events/; HttpOnly; Max-Age=300");
                CookieManager.getInstance().flush();
                check(SYNTHETIC.equals(ElementsData.session()),"persistent synthetic login");
                app.getSharedPreferences("booth_alerts",0).edit().clear().putString("owner",BoothAlertPolicy.scope(SYNTHETIC)).putInt("count",0).apply();
                app.getSharedPreferences("elements",0).edit().putBoolean("ar",false).apply();
                push.observe(SYNTHETIC,true);
                push.enable(SYNTHETIC);
            });
            until(()->push.registered(SYNTHETIC),"seed registered");
            check(seed.edit().putInt("pid",android.os.Process.myPid()).commit(),"recorded seed process");
            return;
        }
        check("receive".equals(cold) && seed.contains("pid"),"seed first");
        check(seed.getInt("pid",-1)!=android.os.Process.myPid(),"new process");
        check(push.opted(SYNTHETIC) && a==null,"consent restored without activity");
        try {
            BoothRefreshJob.enqueue(app,false,true);
            until(()->manager.getActiveNotifications().length==1,"notification after cold job");
            android.app.Notification note=manager.getActiveNotifications()[0].getNotification();
            check("Booth request accepted".equals(note.extras.getString("android.title")),"cold English approval");
            check(note.contentIntent!=null && note.visibility==android.app.Notification.VISIBILITY_SECRET,"private tap");
            check(approvalReads==1 && driver.requested==0 && !unexpected,"no implicit token request or extra route");
            check(TOKEN.equals(BoothTokenStore.read(app,BoothAlertPolicy.scope(SYNTHETIC))),"encrypted token restored");
            getUiAutomation().executeShellCommand("cmd statusbar expand-notifications").close();
            Thread.sleep(900);
            Bitmap frame=getUiAutomation().takeScreenshot();
            check(frame!=null,"cold notification panel");
            try (FileOutputStream file=app.openFileOutput("fixture-cold.png",0)) {
                frame.compress(Bitmap.CompressFormat.PNG,100,file);
            } finally {
                frame.recycle();
                getUiAutomation().executeShellCommand("cmd statusbar collapse").close();
            }
            loggedOut=true;
            check(push.refresh(false,()->false),"revoked session");
            until(()->!push.opted(SYNTHETIC) && manager.getActiveNotifications().length==0,
                    "401 removes consent and alerts");
            push.beforeLogout();
            check(BoothTokenStore.read(app,BoothAlertPolicy.scope(SYNTHETIC)).isEmpty(),"cold key deleted");
            try {
                note.contentIntent.send();
                throw new AssertionError("tap after expiry");
            } catch (android.app.PendingIntent.CanceledException expected) { checks++; }
        } finally {
            main(()->{
                BoothNotifications.clear(app);
                if(SYNTHETIC.equals(ElementsData.session())) CustomerSync.clearRevoked(SYNTHETIC,()->{});
            });
            until(()->!SYNTHETIC.equals(ElementsData.session()),"fixture removed");
            seed.edit().clear().commit();
        }
    }

    @Override public void onStart() {
        Bundle answer = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try {
            check("qa.com.elements.customer.dev".equals(getTargetContext().getPackageName()),"debug only");
            String access=notificationAccess();
            answer.putString("boothAccess",access);
            check(expectedAccess.isEmpty() || access.equals(expectedAccess),"unexpected OS notification access");
            isolated();
            if (!cold.isEmpty()) {
                check("legacy".equals(access) || "granted".equals(access),"cold fixture needs notification access");
                coldCheck();
                answer.putString("result","PASS "+checks+" cold process "+cold+" checks");
                code=Activity.RESULT_OK;
                return;
            }
            check(ElementsData.session().isEmpty() && CustomerSync.cookie("ee_ticketing_guest_cart").isEmpty(),"fresh guest only");
            a=(MainActivity)startActivitySync(new Intent(getTargetContext(),MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            testData();
            testWeb();
            testAccount(access);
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
