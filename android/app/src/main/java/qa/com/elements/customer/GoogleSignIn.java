package qa.com.elements.customer;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.WebView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.function.Consumer;

import static qa.com.elements.customer.ElementsActivity.MATCH;
import static qa.com.elements.customer.ElementsActivity.WRAP;

/** One pending browser proof per process. Navigation and process death discard it. */
final class GoogleSignIn {
    private static final GoogleContract.Pending<GoogleSignIn> pending = new GoogleContract.Pending<>();
    private final ElementsActivity owner;
    private final WebView web;
    private final Consumer<String> load;
    private final LinearLayout footer;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final CookieManager jar = CookieManager.getInstance();
    private String page, previous;
    private boolean autoStart, closed, received;
    private int generation;
    private long deadline;
    private GoogleExchange.Start request;
    private Future<?> job;
    private AlertDialog registration;

    static LinearLayout button(ElementsActivity owner, Runnable action) {
        LinearLayout button = owner.row();
        button.setGravity(Gravity.CENTER);
        button.setMinimumHeight(owner.dp(48));
        owner.pad(button,12,10);
        ImageView logo = new ImageView(owner);
        logo.setImageResource(R.drawable.google_g);
        button.addView(logo, owner.lp(owner.dp(20),owner.dp(20)));
        owner.gap(button,12);
        button.addView(owner.text(owner.t("Sign in with Google","تسجيل الدخول باستخدام Google"),
                16,0xff202124,false));
        owner.pressable(button,0xffffffff,0xff747775,8,action);
        return button;
    }

    GoogleSignIn(ElementsActivity owner, WebView web, Consumer<String> load, boolean autoStart) {
        this.owner = owner;
        this.web = web;
        this.load = load;
        this.autoStart = autoStart;
        footer = button(owner,this::begin);
        footer.setVisibility(View.GONE);
        LinearLayout.LayoutParams params = owner.lp(MATCH,WRAP);
        params.setMargins(owner.dp(16),owner.dp(8),owner.dp(16),owner.dp(8));
        owner.root.addView(footer, params);
    }

    void navigating() {
        page = null;
        footer.setVisibility(View.GONE);
        reset();
    }

    void pageFinished(String url) {
        if (closed || url == null || !url.equals(web.getUrl())) return;
        if (!GoogleContract.loginPage(url)) {
            autoStart = false;
            navigating();
            return;
        }
        if (!url.equals(page)) {
            reset();
            page = url;
            footer.setVisibility(View.VISIBLE);
        }
        if (autoStart) {
            autoStart = false;
            begin();
        }
    }

    void close() {
        closed = true;
        navigating();
        owner.root.removeView(footer);
        worker.shutdownNow();
        main.removeCallbacksAndMessages(null);
    }

    private boolean current() {
        return !closed && !owner.isFinishing() && !owner.isDestroyed()
                && page != null && page.equals(web.getUrl());
    }

    private String cookie(String name) {
        return GoogleContract.cookie(jar.getCookie(GoogleContract.ROOT), name);
    }

    private boolean unchanged() {
        return current() && GoogleContract.replaceable(cookie(GoogleContract.SESSION), previous)
                && SystemClock.elapsedRealtime() < deadline;
    }

    private void reset() {
        generation++;
        if (pending.get() == this) pending.clear();
        if (job != null) job.cancel(true);
        if (registration != null) registration.dismiss();
        request = null;
        job = null;
        previous = null;
        registration = null;
        received = false;
        footer.setEnabled(true);
        footer.setAlpha(1f);
    }

    private void fail(String code) {
        boolean show = current();
        reset();
        if (!show) return;
        if ("existing".equals(code)) {
            owner.message(owner.t("Sign in with your password, then link Google from your profile on the website.",
                    "سجّل الدخول بكلمة المرور ثم اربط Google من ملفك الشخصي على الموقع."));
        } else {
            owner.message(owner.t("Couldn’t complete Google sign-in. Try again or use your email.",
                    "تعذّر تسجيل الدخول باستخدام Google. حاول مجدداً أو استخدم بريدك الإلكتروني."));
        }
    }

    private <T> void run(Callable<T> call, Consumer<T> use) {
        int attempt = generation;
        job = worker.submit(() -> {
            try {
                T result = call.call();
                main.post(() -> {
                    if (attempt != generation) return;
                    if (!unchanged()) { fail(""); return; }
                    use.accept(result);
                });
            } catch (Exception e) {
                String code = e instanceof GoogleExchange.Problem ? ((GoogleExchange.Problem)e).code : "";
                main.post(() -> {
                    if (attempt != generation) return;
                    if ("details".equals(code) && registration != null && unchanged())
                        GoogleRegistration.invalid(owner,registration);
                    else fail(code);
                });
            }
        });
    }

    private void begin() {
        if (!current() || !footer.isEnabled()) return;
        GoogleSignIn other = pending.get();
        if (other != null) other.reset();
        footer.setEnabled(false);
        footer.setAlpha(.6f);
        String before = cookie(GoogleContract.SESSION);
        previous = before;
        long now = SystemClock.elapsedRealtime();
        deadline = now + 600000;
        run(() -> GoogleExchange.start(before), reply -> {
            deadline = now + reply.seconds * 1000L;
            request = reply;
            pending.arm(this);
            try {
                if (!owner.hasWindowFocus() || !unchanged()) { fail(""); return; }
                owner.startActivity(browser(reply.url).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            } catch (RuntimeException unavailable) { fail(""); }
        });
    }

    // Resolve an ordinary HTTPS browser, not a handler for a specific domain.
    private Intent browser(String url) {
        PackageManager pm = owner.getPackageManager();
        Intent probe = new Intent(Intent.ACTION_VIEW, Uri.parse("https://browser.invalid/"))
                .addCategory(Intent.CATEGORY_BROWSABLE);
        ResolveInfo preferred = pm.resolveActivity(probe,PackageManager.MATCH_DEFAULT_ONLY);
        List<Intent> browsers = new ArrayList<>();
        for (ResolveInfo info : pm.queryIntentActivities(probe, PackageManager.MATCH_DEFAULT_ONLY
                | PackageManager.GET_RESOLVED_FILTER)) {
            if (!info.activityInfo.exported || info.filter == null || info.filter.countDataAuthorities() != 0)
                continue;
            String pkg = info.activityInfo.packageName;
            Intent target = new Intent(Intent.ACTION_VIEW,Uri.parse(url))
                    .addCategory(Intent.CATEGORY_BROWSABLE).setPackage(pkg);
            if (preferred != null && preferred.activityInfo != null &&
                    pkg.equals(preferred.activityInfo.packageName)) return target;
            browsers.add(target);
        }
        if (browsers.isEmpty()) throw new android.content.ActivityNotFoundException();
        Intent first = browsers.remove(0);
        if (browsers.isEmpty()) return first;
        return Intent.createChooser(first,null)
                .putExtra(Intent.EXTRA_INITIAL_INTENTS,browsers.toArray(new Intent[0]));
    }

    static void returned(Activity source, String signal) {
        GoogleSignIn login = pending.take(signal);
        if (login == null || login.request == null) return;
        if (!login.unchanged()) { login.fail(""); return; }
        // Bring the original private checkout back to the front. Redeem only in
        // that instance. Nothing from the incoming intent is forwarded.
        login.received = true;
        try {
            source.startActivity(new Intent(source,CheckoutActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                            | Intent.FLAG_ACTIVITY_SINGLE_TOP));
        } catch (RuntimeException unavailable) { login.fail(""); }
    }

    void resume() {
        if (closed) return;
        if (received) {
            received = false;
            redeem(new JSONObject());
        } else if (pending.get() == this) {
            // Back from the browser or chooser without a return link is cancellation.
            int attempt = generation;
            main.postDelayed(() -> {
                if (generation == attempt && pending.get() == this && owner.hasWindowFocus()) reset();
            },500);
        }
    }

    private void redeem(JSONObject profile) {
        GoogleExchange.Start proof = request;
        if (proof == null || !unchanged()) { fail(""); return; }
        run(() -> GoogleExchange.finish(proof,profile), reply -> {
            if (reply.needsProfile) {
                if (registration != null) { fail(""); return; }
                registration = GoogleRegistration.show(owner,this::redeem,this::reset);
            } else {
                install(reply);
            }
        });
    }

    private void install(GoogleExchange.Finish reply) {
        int attempt = generation;
        String csrf = GoogleContract.cookie(reply.csrf,GoogleContract.CSRF);
        String session = GoogleContract.cookie(reply.login,GoogleContract.SESSION);
        jar.setCookie(GoogleContract.ROOT,reply.csrf,first -> {
            if (attempt != generation) return;
            if (!Boolean.TRUE.equals(first) || !unchanged() || !csrf.equals(cookie(GoogleContract.CSRF))) {
                fail("");
                return;
            }
            jar.setCookie(GoogleContract.ROOT,reply.login,second -> {
                if (attempt != generation) return;
                if (!Boolean.TRUE.equals(second) || !current() || !csrf.equals(cookie(GoogleContract.CSRF))
                        || !session.equals(cookie(GoogleContract.SESSION))) { fail(""); return; }
                jar.flush();
                String next = Uri.parse(page).getQueryParameter("next");
                String path = GoogleContract.postLoginPath(next,cookie("ee_ticketing_guest_cart"));
                navigating();
                load.accept(Links.page(path,owner.arabic));
            });
        });
    }
}
