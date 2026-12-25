package qa.com.elements.customer;

import android.annotation.SuppressLint;
import android.app.Application;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Message;
import android.view.WindowManager;
import android.webkit.CookieManager;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebStorage;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.ByteArrayInputStream;
import java.util.ArrayList;
import java.util.Collections;

/**
 * Unexported payment-only process. The bank never receives the Elements
 * WebView's cookies, scripts or native controls. There is no JS bridge here.
 * The only result is whether a return was seen, never a payment decision.
 */
public final class HostedCheckoutActivity extends ElementsActivity {
    private static boolean isolated;
    private final ArrayList<WebView> windows = new ArrayList<>();
    private FrameLayout container;
    private TextView host;
    private boolean table, started, foreground, clean;
    private String launch;

    private boolean isolate() {
        if (Build.VERSION.SDK_INT < 28 || !Application.getProcessName().equals(getPackageName() + ":payment"))
            return false;
        if (!isolated) {
            try {
                WebView.setDataDirectorySuffix("payment");
                isolated = true;
            } catch (RuntimeException unavailable) {
                return false; // Never fall back to the customer profile.
            }
        }
        return true;
    }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        launch = getIntent().getStringExtra("gateway");
        if (state != null || Links.gatewayId(launch) == null || !isolate()) {
            finish(); // A recreated activity must not start a second payment.
            return;
        }
        table = getIntent().getBooleanExtra("table",false);
        setup(getIntent().getBooleanExtra("ar",false),this::finish);
        LinearLayout bar = row();
        pad(bar,5,4);
        bar.addView(iconButton(R.drawable.ic_close,t("Close payment","إغلاق الدفع"),this::finish),lp(dp(48),dp(48)));
        host = heading(Links.GATEWAY,16);
        bar.addView(host,flex());
        root.addView(bar,lp(MATCH,WRAP));
        container = new FrameLayout(this);
        root.addView(container,new LinearLayout.LayoutParams(MATCH,0,1));
        WebStorage.getInstance().deleteAllData();
        CookieManager.getInstance().removeAllCookies(ignored -> {
            clean = true;
            openWhenReady();
        });
    }

    private void openWhenReady() {
        if (!foreground || !clean || started || isFinishing() || isDestroyed()) return;
        started = true;
        attach().loadUrl(launch);
    }

    @SuppressLint("SetJavaScriptEnabled")
    private WebView attach() {
        WebView view = new WebView(this);
        view.setBackgroundColor(BG);
        WebSettings settings = view.getSettings();
        settings.setAllowContentAccess(false);
        settings.setAllowFileAccess(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setSupportMultipleWindows(true);
        // Bank challenges may use redirects, frames or a child window. Only
        // the isolated payment profile can participate in these navigations.
        CookieManager.getInstance().setAcceptThirdPartyCookies(view,true);
        view.setWebViewClient(new BankNavigation());
        view.setWebChromeClient(new BankWindows());
        windows.add(view);
        container.addView(view);
        return view;
    }

    private void detach(WebView view) {
        if (!windows.remove(view)) return;
        container.removeView(view);
        view.destroy();
    }

    private void stop(boolean returned) {
        if (isFinishing() || isDestroyed()) return;
        setResult(returned ? RESULT_OK : RESULT_CANCELED);
        finish();
    }

    private void updateHost(WebView view, String url) {
        if (url == null || windows.isEmpty() || windows.get(windows.size()-1) != view) return;
        String name = Uri.parse(url).getHost();
        host.setText(name == null ? "" : name);
    }

    private final class BankNavigation extends WebViewClient {
        @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            String url = request.getUrl().toString();
            if (Links.hostedPage(url)) return false;
            if (request.isForMainFrame()) stop(Links.endsHosted(url,table,true));
            return true;
        }

        // Main-frame POST (including a bank return) bypasses shouldOverrideUrlLoading.
        @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            String url = request.getUrl().toString();
            if (Links.hostedPage(url) || !request.isForMainFrame()
                    && (url.startsWith("data:") || url.startsWith("blob:"))) return null;
            if (request.isForMainFrame()) runOnUiThread(() -> stop(Links.endsHosted(url,table,true)));
            return new WebResourceResponse("text/plain","utf-8",403,"Blocked",Collections.emptyMap(),
                    new ByteArrayInputStream(new byte[0]));
        }

        @Override public void onPageStarted(WebView view, String url, Bitmap icon) {
            if (!Links.hostedPage(url)) {
                view.stopLoading();
                stop(Links.endsHosted(url,table,true));
            } else updateHost(view,url);
        }

        @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            if (request.isForMainFrame()) stop(false);
        }

        @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            detach(view);
            stop(false);
            return true;
        }

        @Override public void onFormResubmission(WebView view, Message dontResend, Message resend) {
            dontResend.sendToTarget();
            stop(false);
        }
    }

    private final class BankWindows extends WebChromeClient {
        @Override public boolean onCreateWindow(WebView view, boolean dialog, boolean gesture, Message result) {
            if (isFinishing() || !windows.contains(view) || windows.size() >= 3) return false;
            ((WebView.WebViewTransport)result.obj).setWebView(attach());
            result.sendToTarget();
            return true;
        }
        @Override public void onCloseWindow(WebView view) {
            if (windows.indexOf(view) <= 0) { stop(false); return; }
            detach(view);
            WebView top = windows.get(windows.size()-1);
            updateHost(top,top.getUrl());
        }
    }

    @Override protected void onResume() {
        super.onResume();
        foreground = true;
        for (WebView view : windows) view.onResume();
        openWhenReady();
    }

    @Override protected void onPause() {
        foreground = false;
        for (WebView view : windows) view.onPause();
        super.onPause();
    }

    @Override protected void onDestroy() {
        for (WebView view : new ArrayList<>(windows)) detach(view);
        if (isolated && container != null) {
            WebStorage.getInstance().deleteAllData();
            CookieManager.getInstance().removeAllCookies(null);
        }
        super.onDestroy();
    }
}
