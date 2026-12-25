package qa.com.elements.customer;

import android.annotation.SuppressLint;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.os.Build;
import android.webkit.RenderProcessGoneDetail;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Message;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;

/**
 * Customer forms stay with Elements, including validation, CSRF, reservation expiry and wallet credit.
 * Payment details stay in the hosted gateway. Chrome receives no Elements session or result instructions.
 */
public final class CheckoutActivity extends ElementsActivity {
    private volatile WebView web;
    private LinearLayout bar;
    private TextView title;
    private EventCalendar calendar;
    private CartBadge cart;
    private GoogleSignIn google;
    private boolean startGoogle;
    private int pageGeneration;
    private final Runnable readBadge = this::readCart;
    private ProgressBar progress;
    private LinearLayout failure;
    private String languageJS, pending, initial;
    private ValueCallback<Uri[]> picker;
    private volatile String submitted, recovery;
    private volatile boolean posted;
    private boolean failed;
    private FrameLayout body;
    private ScrollView waiting;
    private volatile String paymentUrl;
    private String gateway;
    private ScrollView resultPanel;
    private AlertDialog cancellation;
    private boolean userClosed, offered, loading, dead;
    private int policyGeneration, recoveries, restoreY;
    private static final int HOSTED = 20;
    private static final int CHROME_PAYMENT = 21;
    private Thread watcher;
    private final Runnable healthTimeout = this::recover;
    private boolean resumed, paymentLoaded;
    private long checkStarted;
    private int checkGeneration;
    private final Runnable nextCheck = this::refreshPayment;
    private static final long CHECK_INTERVAL_MS = 1000;
    private static final int IMAGE = 19;
    private static final String SHELL = """
        (() => {
            if (location.origin !== 'https://elements.com.qa' || !location.pathname.startsWith('/events/')) return;
            const main = document.querySelector('main.ee-main');
            if (!main) return;
            const reveal = () => {
                if (document.visibilityState === 'hidden') return;
                document.documentElement.classList.remove('ee-page-loading','ee-page-ready');
                document.body.getBoundingClientRect();
            };
            reveal();
            document.addEventListener('visibilitychange',reveal);
            window.addEventListener('pageshow',reveal);
            // Keep the first-party badge in the DOM so quantities can be read.
            const header = document.querySelector('header.ee-site-header');
            if (header) { header.style.setProperty('display','none','important'); header.inert = true; }
            document.querySelectorAll('footer#colophon,nav.ee-nav,.ee-google-sign-in,.ee-apple-sign-in,form[action*="/sign-in/google"],form[action*="/sign-in/apple"],a[href*="/sign-in/google"],a[href*="/sign-in/apple"],.ee-site-menu-toggle,.hc-nav-trigger,.hc-offcanvas-nav').forEach(node => node.remove());
            const submitted = new WeakSet();
            document.addEventListener('submit', event => {
                const form = event.target;
                if (!form.matches('form[data-ee-payment-submit],form[data-ee-checkout-cancel]')) return;
                if (submitted.has(form)) { event.preventDefault(); return; }
                if (!event.defaultPrevented) submitted.add(form);
            });
            main.querySelectorAll('[data-payment-result="failed"] [data-payment-retry],[data-payment-result="failed"] form[data-ee-checkout-cancel]').forEach(node => node.remove());
            document.documentElement.style.setProperty('--ee-site-header-height','0px');
            const submit = main.querySelector('[data-ee-ticket-submit]');
            if (submit) {
                const place = () => submit.disabled ? submit.style.setProperty('position','static','important') : submit.style.removeProperty('position');
                place();
                new MutationObserver(place).observe(submit,{attributes:true,attributeFilter:['disabled']});
            }
        })();
        """;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        setup(getIntent().getBooleanExtra("ar",false),this::previous);
        String path = getIntent().getStringExtra("path");
        initial = path == null ? null : Links.page(path,arabic);
        if (initial == null) { finish(); return; }
        bar = row();
        pad(bar,5,4);
        bar.addView(iconButton(R.drawable.ic_back,t("Back","رجوع"),this::previous),lp(dp(48),dp(48)));
        title = heading(label(initial),18);
        title.setMaxLines(2);
        bar.addView(title,flex());
        calendar = new EventCalendar(this,bar);
        cart = new CartBadge(this,() -> {
            if (!loading && paymentUrl == null && pending == null && gateway == null)
                load(Links.page("cart/",arabic));
        });
        bar.addView(cart,lp(dp(48),dp(48)));
        startGoogle = state == null && getIntent().getBooleanExtra("google",false);
        bar.addView(iconButton(R.drawable.ic_close,t("Close","إغلاق"),this::finish),lp(dp(48),dp(48)));
        root.addView(bar,lp(MATCH,WRAP));
        divider(root);
        progress = new ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal);
        root.addView(progress,lp(MATCH,dp(2)));
        failure = stack();
        pad(failure,18,24);
        failure.addView(text(t("We couldn’t open this page. Check your connection. If you submitted a payment, check its status before trying again.",
                "تعذّر فتح هذه الصفحة. تحقّق من اتصالك. إذا أرسلت دفعة، تأكّد من حالتها قبل إعادة المحاولة."),16,SECONDARY,false));
        gap(failure,16);
        failure.addView(button(t("Reconnect","إعادة الاتصال"),() -> load(recovery)));
        failure.setVisibility(View.GONE);
        root.addView(failure);
        languageJS = language();
        body = new FrameLayout(this);
        waiting = waitPanel();
        body.addView(waiting);
        root.addView(body,new LinearLayout.LayoutParams(MATCH,0,1));
        createWebView();
        if (state != null) {
            posted = state.getBoolean("posted");
            userClosed = state.getBoolean("closed");
            offered = state.getBoolean("offered");
            restoreY = state.getInt("offset");
        }
        String restore = state == null ? initial : state.getString("recovery",initial);
        load(restore);
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void createWebView() {
        web = new WebView(this);
        web.setBackgroundColor(BG);
        body.addView(web,0);
        WebSettings settings = web.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setUserAgentString(settings.getUserAgentString()+" ElementsCustomer/1.0.1");
        CookieManager.getInstance().setAcceptThirdPartyCookies(web,false);
        web.setWebViewClient(new Navigation());
        web.setWebChromeClient(new Chrome());
        customerWebCreated(web);
    }

    private ScrollView waitPanel() {
        ScrollView panel = new ScrollView(this);
        panel.setFillViewport(true);
        panel.setBackgroundColor(BG);
        panel.setClickable(true);
        panel.setVisibility(View.GONE);
        LinearLayout message = stack();
        message.setGravity(Gravity.CENTER);
        pad(message,24,24);
        message.addView(new ProgressBar(this),lp(dp(40),dp(40)));
        gap(message,20);
        TextView caption = text(t("Please wait while we verify your payment.",
                "يرجى الانتظار بينما نتحقق من عملية الدفع."),18,WHITE,true);
        caption.setGravity(Gravity.CENTER);
        caption.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        message.addView(caption);
        gap(message,24);
        message.addView(button(t("View orders","عرض الطلبات"),() -> leavePayment("order-history/")));
        panel.addView(message);
        return panel;
    }

    private void verifyGateway() {
        if (gateway == null || !resumed || isFinishing()) return;
        int token = ++policyGeneration;
        String target = gateway;
        new Thread(() -> {
            boolean enabled = PaymentPolicy.enabled();
            runOnUiThread(() -> {
                if (token != policyGeneration || !resumed || isFinishing() || isDestroyed()
                        || !target.equals(gateway)) return;
                gateway = null;
                if (!enabled) { error(); return; }
                pending = recovery;
                CookieManager.getInstance().flush();
                if (openPaymentTab(target)) return;
                if (Build.VERSION.SDK_INT < 28) {
                    if (!browser(target)) { pending = null; error(); }
                    return;
                }
                Intent launch = new Intent(this,HostedCheckoutActivity.class)
                        .putExtra("ar",arabic).putExtra("table",Links.sharePath(pending) != null)
                        .putExtra("gateway",target);
                try { startActivityForResult(launch,HOSTED); }
                catch (ActivityNotFoundException | SecurityException unavailable) {
                    pending = null;
                    error();
                }
            });
        },"ElementsCartPolicy").start();
    }

    private boolean openPaymentTab(String target) {
        String id = Links.gatewayId(target);
        if (id == null || !id.equalsIgnoreCase(Links.returnId(pending))) return false;
        Intent tab = new Intent(Intent.ACTION_VIEW, Uri.parse(target))
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage("com.android.chrome");
        Bundle options = new Bundle();
        options.putBinder("android.support.customtabs.extra.SESSION", null);
        tab.putExtras(options);
        try {
            // Keep the tab in this task, with its own request code. Do not start a new task.
            startActivityForResult(tab, CHROME_PAYMENT);
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            return false;
        }
        watchPayment(pending,ElementsData.session());
        return true;
    }

    private void stopWatching() {
        if (watcher != null) watcher.interrupt();
        watcher = null;
    }

    private void watchPayment(String original, String session) {
        stopWatching();
        if (!CheckoutWatch.allowed(original,session)) return;
        long started = SystemClock.elapsedRealtime();
        watcher = new Thread(() -> {
            Thread owner = Thread.currentThread();
            int errors = 0;
            while (!owner.isInterrupted()) {
                long elapsed = SystemClock.elapsedRealtime() - started;
                long delay = CheckoutWatch.interval(elapsed,errors);
                if (delay == 0 || elapsed + delay >= CheckoutWatch.WINDOW_MS) return;
                try {
                    Thread.sleep(delay);
                    if (owner.isInterrupted() || SystemClock.elapsedRealtime() - started >= CheckoutWatch.WINDOW_MS
                            || !session.equals(ElementsData.session())) return;
                    String raw = CheckoutWatch.read(original,session);
                    if (raw == null || owner.isInterrupted()) return;
                    // No HTML is executed or passed to the WebView. No receipt or session is persisted.
                    JSONObject reply = new JSONObject(raw);
                    String state = reply.getString("state");
                    errors = 0;
                    if (!CheckoutWatch.resolved(original,state)) continue;
                    runOnUiThread(() -> {
                        if (watcher != owner || isFinishing() || isDestroyed() || !CheckoutWatch.mayClose(
                                original,pending,session,ElementsData.session(),state,SystemClock.elapsedRealtime()-started)) return;
                        stopWatching();
                        // An external browser may have switched tasks. Manual return follows the same path.
                        try { finishActivity(CHROME_PAYMENT); }
                        catch (SecurityException unavailable) { /* User can close the tab. */ }
                    });
                    return;
                } catch (InterruptedException stopped) {
                    return;
                } catch (java.io.IOException | JSONException | RuntimeException unavailable) {
                    errors++;
                }
            }
        }, "ElementsCheckout");
        watcher.start();
    }

    private void cover(boolean visible) {
        waiting.setVisibility(visible ? View.VISIBLE : View.GONE);
        bar.setVisibility(visible ? View.GONE : View.VISIBLE);
        web.setImportantForAccessibility(visible ? View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                : View.IMPORTANT_FOR_ACCESSIBILITY_AUTO);
        if (visible) progress.setVisibility(View.INVISIBLE);
        customerOverlay(visible);
    }

    private void leavePayment(String path) {
        stopVerification();
        load(Links.page(path,arabic));
    }

    private void cancelCheck() {
        checkGeneration++;
        if (web != null) web.removeCallbacks(nextCheck);
    }

    private void stopVerification() {
        stopWatching();
        cancelCheck();
        policyGeneration++;
        gateway = null;
        paymentLoaded = userClosed = offered = false;
        paymentUrl = null;
        if (cancellation != null) { cancellation.dismiss(); cancellation = null; }
        if (resultPanel != null) { body.removeView(resultPanel); resultPanel = null; }
        cover(false);
    }

    private void beginReturn(String url) {
        if (paymentUrl == null) {
            paymentUrl = url;
            posted = true;
            cover(true);
        }
        recovery = paymentUrl;
        paymentLoaded = false;
        checkStarted = SystemClock.uptimeMillis();
        cancelCheck();
    }

    private boolean currentPayment() {
        return resumed && !failed && !isFinishing() && web != null && pending == null
                && paymentLoaded && resultPanel == null && cancellation == null
                && paymentUrl != null && paymentUrl.equals(web.getUrl());
    }

    // Read only the status and heading rendered by the authenticated first-party
    // page, never a message, callback query or script sent by the bank.
    private static final String READ_RESULT = """
        (() => {
            const nodes = document.querySelectorAll('main [data-payment-result]');
            if (nodes.length !== 1) return null;
            const result = nodes[0];
            return {state:result.dataset.paymentResult, heading:result.querySelector('h1')?.textContent?.trim(),
                    canCancel:!!result.querySelector('form[data-ee-checkout-cancel]')};
        })()
        """;

    private void inspectPayment() {
        if (!currentPayment()) return;
        cancelCheck();
        int token = checkGeneration;
        web.evaluateJavascript("location.href === " + JSONObject.quote(paymentUrl) + " && " + READ_RESULT,value -> {
            if (token != checkGeneration || !currentPayment()) return;
            try {
                JSONObject receipt = new JSONObject(value == null ? "" : value);
                PaymentPolicy.Outcome outcome = PaymentPolicy.outcome(paymentUrl,web.getUrl(),
                        receipt.optString("state"),receipt.optString("heading"));
                switch (outcome) {
                    case WAIT -> {
                        if (userClosed && !offered && receipt.optBoolean("canCancel")) {
                            offerCancellation();
                            return;
                        }
                        long elapsed = SystemClock.uptimeMillis() - checkStarted;
                        web.postDelayed(nextCheck,Math.max(0L,CHECK_INTERVAL_MS - elapsed));
                    }
                    case REVIEW -> {
                        // Elements supplies support instructions. Never imply successful admission.
                        stopVerification();
                        customerReady(web.getUrl());
                    }
                    case UNAVAILABLE -> error();
                    default -> {
                        paymentLoaded = false;
                        resultPanel = PaymentResult.panel(this,outcome,
                                () -> leavePayment("order-history/"),() -> leavePayment("my-tickets/"));
                        body.addView(resultPanel);
                        waiting.setVisibility(View.GONE);
                        web.setVisibility(View.INVISIBLE);
                    }
                }
            } catch (JSONException invalid) { error(); }
        });
    }

    // Closing the bank never cancels an order. Offer a choice only if Elements
    // exposes its own authenticated form after verifying the original attempt.
    private void offerCancellation() {
        offered = true;
        cancellation = new AlertDialog.Builder(this)
                .setTitle(t("Return to cart?","العودة إلى السلة؟"))
                .setMessage(t("Elements will recheck payment before releasing the reservation.",
                        "سنتحقق من الدفع مجدداً قبل إلغاء الطلب."))
                .setPositiveButton(t("Cancel unpaid checkout","إلغاء الطلب غير المدفوع"),(dialog,which) -> {
                    cancellation = null;
                    cancelUnpaid();
                })
                .setNegativeButton(t("Keep reservation","الاحتفاظ بالحجز"),(dialog,which) -> {
                    cancellation = null;
                    refreshPayment();
                })
                .setOnCancelListener(dialog -> { cancellation = null; refreshPayment(); })
                .show();
    }

    private void cancelUnpaid() {
        if (!currentPayment()) return;
        String original = paymentUrl;
        String script = """
            (() => {
                const result = document.querySelector('main [data-payment-result]');
                if (!['checking','pending'].includes(result?.dataset.paymentResult)) return false;
                const form = result.querySelector('form[data-ee-checkout-cancel]');
                if (!form || form.method !== 'post' || !form.elements.csrf?.value ||
                    form.elements.outcome?.value !== 'cancel' || !form.requestSubmit) return false;
                const url = new URL(form.action);
                if (url.origin !== location.origin || !/^[/]events[/]cart-checkout[/][1-9][0-9]*[/]?$/.test(url.pathname)) return false;
                form.requestSubmit();
                return true;
            })()
            """;
        stopVerification();
        web.evaluateJavascript("location.href === " + JSONObject.quote(original) + " && " + script,submitted -> {
            if (!"true".equals(submitted) && web != null && original.equals(web.getUrl())) load(original);
        });
    }

    private void refreshPayment() {
        if (!currentPayment()) return;
        beginReturn(paymentUrl);
        web.loadUrl(paymentUrl); // Fresh authenticated GET. Never replay the checkout POST.
    }

    private String language() {
        try (InputStream input = getAssets().open("customer-language.js")) {
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            byte[] block = new byte[4096];
            int n;
            while ((n=input.read(block))>0) output.write(block,0,n);
            return "(function(arabic){\n"+new String(output.toByteArray(), StandardCharsets.UTF_8)+"\n})("+arabic+");";
        } catch(Exception error) { return ""; }
    }
    private String label(String url) {
        String path = Uri.parse(url).getPath();
        if (path == null) return "Elements";
        String[] parts = path.split("/");
        String key = parts.length > 2 ? parts[2] : "";
        return switch (key) {
            case "wallet" -> t("My wallet","محفظتي");
            case "cart","cart-checkout","event-checkout" -> t("Cart","السلة");
            case "table-split" -> t("Table payments","دفع قيمة الطاولة");
            case "table-share","table-return" -> t("My share","حصتي");
            case "profile" -> t("My profile","ملفي الشخصي");
            case "sign-in" -> t("Sign in","تسجيل الدخول");
            case "register","sign-up" -> t("Create an account","إنشاء حساب");
            case "my-tickets" -> t("My tickets","تذاكري");
            case "order-history" -> t("Orders","الطلبات");
            case "payment-return" -> t("Payment status","حالة الدفع");
            case "booth-requests","booth-payment" -> t("Reservations","الحجوزات");
            case "api" -> t("Delete account","حذف الحساب");
            default -> t("Elements events","فعاليات إليمنتس");
        };
    }
    private void load(String url) {
        if (!Links.customer(url)) { finish(); return; }
        customerStarted();
        recovery = url;
        submitted = null;
        failed = false;
        title.setText(label(url));
        failure.setVisibility(View.GONE);
        if (Links.returnId(url) != null) beginReturn(url);
        web.setVisibility(View.VISIBLE);
        loading = true;
        web.loadUrl(url);
    }

    private void error() {
        if (web == null || isFinishing() || resultPanel != null || pending != null) return;
        web.removeCallbacks(healthTimeout);
        stopVerification();
        customerStarted();
        failed = true;
        loading = false;
        web.setVisibility(View.GONE);
        progress.setVisibility(View.INVISIBLE);
        failure.setVisibility(View.VISIBLE);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putString("recovery",pending != null ? pending : recovery);
        state.putBoolean("posted",posted);
        state.putBoolean("closed",userClosed);
        state.putBoolean("offered",offered);
        state.putInt("offset",restoreY);
    }

    private void recover() {
        if (!resumed || web == null || isFinishing() || pending != null || gateway != null || resultPanel != null) return;
        dead = false;
        if (recoveries++ >= 2) { error(); return; }
        load(recovery);
    }

    // Preserve form inputs, history and scroll position on a normal resume.
    // Only a dead, missing or unresponsive document warrants a fresh safe GET.
    private void checkDocument() {
        if (failed || loading || resultPanel != null || paymentUrl != null || !Links.customer(web.getUrl())) return;
        WebView view = web;
        String url = view.getUrl();
        view.requestLayout();
        view.invalidate();
        view.removeCallbacks(healthTimeout);
        view.postDelayed(healthTimeout,6000L);
        view.evaluateJavascript("""
            (() => {
                if (location.origin !== 'https://elements.com.qa' || !document.body) return false;
                document.documentElement.classList.remove('ee-page-loading','ee-page-ready');
                return document.body.childElementCount > 0 && document.body.getBoundingClientRect().height > 0;
            })()
            """,healthy -> {
                if (view != web || !resumed || loading || !url.equals(view.getUrl())) return;
                view.removeCallbacks(healthTimeout);
                if (!"true".equals(healthy)) recover();
            });
    }

    @Override protected void onResume() {
        super.onResume();
        if (web == null) return;
        resumed = true;
        web.onResume();
        if (pending != null) {
            stopWatching();
            String url = pending;
            pending = null;
            dead = false;
            if (Links.sharePath(url) != null) cover(false);
            load(url);
        } else if (gateway != null) verifyGateway();
        else if (dead) recover();
        else if (paymentUrl != null) inspectPayment();
        else checkDocument();
        customerResumed();
    }

    @Override protected void onPause() {
        resumed = false;
        policyGeneration++;
        cancelCheck();
        if (web != null) {
            customerStopped();
            web.removeCallbacks(healthTimeout);
            restoreY = web.getScrollY();
            web.onPause();
            CookieManager.getInstance().flush();
        }
        super.onPause();
    }
    @Override protected void onDestroy() {
        stopWatching();
        policyGeneration++;
        cancelCheck();
        if (cancellation != null) cancellation.dismiss();
        if (picker != null) picker.onReceiveValue(null);
        customerDestroyed();
        if (web != null) {
            web.removeCallbacks(healthTimeout);
            body.removeView(web);
            web.stopLoading();
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }
    private void previous() {
        if (paymentUrl != null && resultPanel == null) { leavePayment("order-history/"); return; }
        // Never navigate back into a submitted payment, cancellation or transfer.
        if (web != null && !posted && !failed && web.canGoBack()) web.goBack();
        else finish();
    }

    private void customerStarted() {
        customerStopped();
        calendar.hide();
        if (google != null) google.navigating();
    }
    private void customerReady(String url) {
        if (web == null || !Links.customer(url) || !url.equals(web.getUrl())) return;
        BoothNotifications.reconcile(this);
        calendar.inspect(web);
        google.pageFinished(url);
        readCart();
    }
    private void customerResumed() {
        google.resume();
        readCart();
    }
    private void customerStopped() {
        pageGeneration++;
        if (web != null) web.removeCallbacks(readBadge);
    }
    private void customerDestroyed() {
        customerStopped();
        if (calendar != null) calendar.hide();
        if (google != null) { google.close(); google = null; }
    }
    private void customerWebCreated(WebView view) {
        google = new GoogleSignIn(this,view,this::load,startGoogle);
        startGoogle = false;
    }
    private void customerOverlay(boolean covered) {
        if (covered) customerStarted();
    }

    private void readCart() {
        WebView view = web;
        if (view == null || !resumed || failed || loading || paymentUrl != null
                || pending != null || gateway != null || resultPanel != null) return;
        String url = view.getUrl();
        if (!Links.customer(url)) return;
        customerStopped();
        int stamp = pageGeneration;
        view.evaluateJavascript(CartBadge.READ,value -> {
            if (stamp != pageGeneration || web != view || !url.equals(view.getUrl())) return;
            if (value != null && value.matches("[0-9]{1,7}")) cart.showCount(Integer.parseInt(value));
            view.postDelayed(readBadge,350L);
        });
    }

    private final class Navigation extends WebViewClient {
        @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            String next = request.getUrl().toString();
            if (view != web) return true;
            if (!request.isForMainFrame()) {
                return !(Links.customer(next) || next.equals("about:blank")
                        || next.startsWith("https://www.google.com/maps/") || next.startsWith("https://maps.google.com/maps/"));
            }
            if (pending != null || gateway != null || resultPanel != null) return true;
            if (paymentUrl != null) {
                // Never replace the original status GET with a URL supplied by a redirect.
                if (paymentUrl.equals(next) && "GET".equals(request.getMethod())) return false;
                error();
                return true;
            }
            if (Links.customer(next)) {
                if (request.hasGesture() && next.matches("https://elements\\.com\\.qa/events/?(?:\\?lang=(?:en|ar))?")) {
                    finish();
                    return true;
                }
                if ("GET".equals(request.getMethod()) && Links.returnId(next) != null) beginReturn(next);
                return false;
            }
            if (!request.getMethod().equals("GET")) return true;
            String source = submitted == null ? view.getUrl() : submitted;
            String status = Links.status(next,source,arabic);
            if (status != null) {
                posted = true;
                userClosed = offered = false;
                recovery = status;
                gateway = next;
                view.removeCallbacks(healthTimeout);
                cover(true);
                verifyGateway();
            } else if (request.hasGesture() && (Links.external(next) || Links.message(next,view.getUrl()))) {
                browser(next);
            } else if (Links.GATEWAY.equals(request.getUrl().getHost()) || next.contains("/pay/")) {
                recovery = Links.recovery(source,arabic);
                error();
            }
            return true;
        }

        // WebView does not call shouldOverrideUrlLoading for POST. Capture its source here
        // before the gateway redirect. A recovery loads a fresh GET, never the submitted body.
        @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            String url = request.getUrl().toString();
            boolean form = !"GET".equals(request.getMethod()) && !"HEAD".equals(request.getMethod());
            if (request.isForMainFrame() || form) {
                if (view != web || !Links.customer(url) || form && paymentUrl != null)
                    return new WebResourceResponse("text/plain","utf-8",403,"Blocked",Collections.emptyMap(),
                            new ByteArrayInputStream(new byte[0]));
                if (request.isForMainFrame() && form) {
                    posted = true;
                    submitted = url;
                    recovery = Links.recovery(url,arabic);
                }
            }
            return null;
        }
        @Override public void onPageStarted(WebView view, String url, android.graphics.Bitmap icon) {
            if (view != web || pending != null || gateway != null || resultPanel != null) return;
            web.removeCallbacks(healthTimeout);
            if (!Links.customer(url) || paymentUrl != null && !paymentUrl.equals(url)) {
                view.stopLoading();
                error();
                return;
            }
            customerStarted();
            loading = true;
            if (Links.returnId(url) != null) beginReturn(url);
            title.setText(label(url));
            if (submitted == null) recovery = url;
        }
        @Override public void onPageCommitVisible(WebView view, String url) {
            // Images can keep onPageFinished pending. A committed first-party
            // receipt can already be verified. The normal finish is the fallback.
            if (view != web || url == null || !url.equals(view.getUrl()) || failed || !resumed) return;
            if (url.equals(paymentUrl) && !paymentLoaded && resultPanel == null) {
                view.evaluateJavascript("document.querySelectorAll('main [data-payment-result]').length===1",ready -> {
                    if (!"true".equals(ready) || view != web || !url.equals(view.getUrl())
                            || !url.equals(paymentUrl) || paymentLoaded || resultPanel != null) return;
                    paymentLoaded = true;
                    inspectPayment();
                });
            } else if (paymentUrl == null && Links.customer(url) && pending == null && gateway == null) {
                calendar.inspect(view);
            }
        }

        @Override public void onPageFinished(WebView view, String url) {
            if (failed || !Links.customer(url) || pending != null || gateway != null || view != web || resultPanel != null) return;
            if (!url.equals(view.getUrl()) || paymentUrl != null && !paymentUrl.equals(url)) return;
            loading = false;
            recoveries = 0;
            submitted = null;
            view.evaluateJavascript(SHELL,null);
            if (!languageJS.isEmpty()) view.evaluateJavascript(languageJS,null);
            CookieManager.getInstance().flush();
            if (url.equals(paymentUrl)) {
                paymentLoaded = true;
                inspectPayment();
            } else {
                if (restoreY > 0) {
                    int offset = restoreY;
                    restoreY = 0;
                    view.post(() -> { if (view == web && url.equals(view.getUrl())) view.scrollTo(0,offset); });
                }
                customerReady(url);
            }
        }
        @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            if (view != web) return true;
            cancelCheck();
            customerDestroyed();
            view.removeCallbacks(healthTimeout);
            body.removeView(view);
            web = null;
            view.destroy();
            if (isFinishing() || isDestroyed()) return true;
            createWebView();
            if (resultPanel != null || pending != null || gateway != null) return true;
            dead = true;
            if (resumed) recover();
            return true;
        }
        @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError failure) {
            if (view == web && request.isForMainFrame() && pending == null && gateway == null
                    && Links.customer(request.getUrl().toString())) error();
        }
        @Override public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse response) {
            if (view != web || !request.isForMainFrame() || pending != null || gateway != null) return;
            if (response.getStatusCode() >= 500 || paymentUrl != null) error();
        }
        @Override public void onFormResubmission(WebView view, Message dontResend, Message resend) {
            dontResend.sendToTarget();
        }
    }
    private final class Chrome extends WebChromeClient {
        @Override public void onProgressChanged(WebView view, int value) {
            progress.setProgress(value);
            progress.setVisibility(value < 100 && !failed && paymentUrl == null ? View.VISIBLE : View.INVISIBLE);
        }
        @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
            if (!Links.customer(view.getUrl())) return false;
            if (picker != null) picker.onReceiveValue(null);
            picker = callback;
            Intent select = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*");
            try { startActivityForResult(select,IMAGE); }
            catch(ActivityNotFoundException e) { picker.onReceiveValue(null); picker = null; }
            return true;
        }
    }
    @Override protected void onActivityResult(int code, int result, Intent data) {
        super.onActivityResult(code,result,data);
        // A Chrome result (including cancellation) is never evidence of a payment.
        if (code == CHROME_PAYMENT) return;
        if (code == HOSTED) {
            // No external result URI, account data or payment status is consumed.
            userClosed = result != RESULT_OK;
            return;
        }
        if (code != IMAGE || picker == null) return;
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        picker.onReceiveValue(uri != null && "content".equals(uri.getScheme()) ? new Uri[]{uri} : null);
        picker = null;
    }
}
