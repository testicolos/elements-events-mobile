package qa.com.elements.customer;

import android.annotation.SuppressLint;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Message;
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
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;

/**
 * Customer forms stay with Elements, including validation, CSRF, reservation expiry and wallet credit.
 * Payment details are entered only in the hosted gateway in the user's browser.
 */
public final class CheckoutActivity extends ElementsActivity {
    private WebView web;
    private TextView title;
    private ProgressBar progress;
    private LinearLayout failure;
    private String languageJS, pending, initial;
    private ValueCallback<Uri[]> picker;
    private volatile String submitted, recovery;
    private volatile boolean posted;
    private boolean failed;
    private static final int IMAGE = 19;
    private static final String SHELL = """
        (() => {
            if (location.origin !== 'https://elements.com.qa' || !location.pathname.startsWith('/events/')) return;
            const main = document.querySelector('main.ee-main');
            if (!main) return;
            document.querySelectorAll('header.ee-site-header,footer#colophon,nav.ee-nav,.ee-google-sign-in,form[action*="/sign-in/google"],.ee-site-menu-toggle,.hc-nav-trigger,.hc-offcanvas-nav').forEach(node => node.remove());
            document.documentElement.style.setProperty('--ee-site-header-height','0px');
            const submit = main.querySelector('[data-ee-ticket-submit]');
            if (submit) {
                const place = () => submit.disabled ? submit.style.setProperty('position','static','important') : submit.style.removeProperty('position');
                place();
                new MutationObserver(place).observe(submit,{attributes:true,attributeFilter:['disabled']});
            }
        })();
        """;

    @SuppressLint("SetJavaScriptEnabled")
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        setup(getIntent().getBooleanExtra("ar",false),this::previous);
        String path = getIntent().getStringExtra("path");
        initial = path == null ? null : Links.page(path,arabic);
        if (initial == null) { finish(); return; }
        LinearLayout bar = row();
        pad(bar,5,4);
        bar.addView(iconButton(R.drawable.ic_back,t("Back","رجوع"),this::previous),lp(dp(48),dp(48)));
        title = heading(label(initial),18);
        bar.addView(title,flex());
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
        web = new WebView(this);
        web.setBackgroundColor(BG);
        root.addView(web,new LinearLayout.LayoutParams(MATCH,0,1));
        WebSettings settings = web.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setUserAgentString(settings.getUserAgentString()+" ElementsCustomer/1.0");
        CookieManager.getInstance().setAcceptThirdPartyCookies(web,false);
        web.setWebViewClient(new Navigation());
        web.setWebChromeClient(new Chrome());
        load(state == null ? initial : state.getString("recovery",initial));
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
        recovery = url;
        submitted = null;
        failed = false;
        title.setText(label(url));
        failure.setVisibility(View.GONE);
        web.setVisibility(View.VISIBLE);
        web.loadUrl(url);
    }
    private void error() {
        if (web == null || isFinishing()) return;
        failed = true;
        web.setVisibility(View.GONE);
        progress.setVisibility(View.INVISIBLE);
        failure.setVisibility(View.VISIBLE);
    }
    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putString("recovery",pending != null ? pending : recovery);
    }
    @Override protected void onResume() {
        super.onResume();
        if (web == null) return;
        web.onResume();
        if (pending != null) {
            String url = pending;
            pending = null;
            load(url);
        }
    }
    @Override protected void onPause() {
        if (web != null) {
            web.onPause();
            CookieManager.getInstance().flush();
        }
        super.onPause();
    }
    @Override protected void onDestroy() {
        if (picker != null) picker.onReceiveValue(null);
        if (web != null) {
            root.removeView(web);
            web.stopLoading();
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }
    private void previous() {
        // Once a form was submitted, leave this flow instead of replaying a checkout or transfer.
        if (web != null && !posted && !failed && web.canGoBack()) web.goBack();
        else finish();
    }

    private final class Navigation extends WebViewClient {
        @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            String next = request.getUrl().toString();
            if (!request.isForMainFrame()) {
                return !(Links.customer(next) || next.equals("about:blank")
                        || next.startsWith("https://www.google.com/maps/") || next.startsWith("https://maps.google.com/maps/"));
            }
            if (Links.customer(next)) {
                if (request.hasGesture() && next.matches("https://elements\\.com\\.qa/events/?(?:\\?lang=(?:en|ar))?")) {
                    finish();
                    return true;
                }
                return false;
            }
            if (!request.getMethod().equals("GET")) return true;
            String source = submitted == null ? view.getUrl() : submitted;
            String status = Links.status(next,source,arabic);
            if (status != null) {
                if (pending != null) return true;
                posted = true;
                recovery = status;
                pending = status;
                if (!browser(next)) { pending = null; error(); }
            } else if (request.hasGesture() && (Links.external(next) || Links.message(next,view.getUrl()))) {
                browser(next);
            } else if ("api.skipcash.app".equals(request.getUrl().getHost())) {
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
                if (!Links.customer(url))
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
            if (!Links.customer(url)) { view.stopLoading(); error(); return; }
            title.setText(label(url));
            if (submitted == null) recovery = url;
        }
        @Override public void onPageFinished(WebView view, String url) {
            if (failed || !Links.customer(url) || pending != null || web == null) return;
            submitted = null;
            view.evaluateJavascript(SHELL,null);
            if (!languageJS.isEmpty()) view.evaluateJavascript(languageJS,null);
            CookieManager.getInstance().flush();
        }
        @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError failure) {
            if (request.isForMainFrame() && pending == null && Links.customer(request.getUrl().toString())) error();
        }
        @Override public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse response) {
            if (request.isForMainFrame() && response.getStatusCode() >= 500) error();
        }
        @Override public void onFormResubmission(WebView view, Message dontResend, Message resend) {
            dontResend.sendToTarget();
        }
    }
    private final class Chrome extends WebChromeClient {
        @Override public void onProgressChanged(WebView view, int value) {
            progress.setProgress(value);
            progress.setVisibility(value < 100 && !failed ? View.VISIBLE : View.INVISIBLE);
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
        if (code != IMAGE || picker == null) return;
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        picker.onReceiveValue(uri != null && "content".equals(uri.getScheme()) ? new Uri[]{uri} : null);
        picker = null;
    }
}
