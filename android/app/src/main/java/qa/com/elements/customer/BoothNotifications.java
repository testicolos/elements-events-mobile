package qa.com.elements.customer;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.SystemClock;
import android.widget.CheckBox;
import android.widget.LinearLayout;
import java.util.Collections;
import java.util.UUID;

/** Shared decision history for foreground polling and authenticated push refreshes. */
final class BoothNotifications {
    private static final String CHANNEL = "booth_decisions";
    private static final String PREFS = "booth_alerts";
    private static final String OWNER = "owner", TAP = "tap", COUNT = "count", LAST = "last";
    private static final int ID = 7163;
    private static final int FLAGS = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_ONE_SHOT;

    private final MainActivity owner;
    private final SharedPreferences prefs;
    private CheckBox toggle, remote;
    private android.widget.TextView remoteNote;
    private final BoothPush push;
    private static long lastSnapshot;
    private String requesting = "", opening = "";
    private long expires;
    private BoothAlertPolicy.Enrollment pending;

    BoothNotifications(MainActivity owner) {
        this.owner = owner;
        push=BoothPush.instance(owner);
        prefs = owner.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private static Intent destination(Context context) {
        return new Intent(context,MainActivity.class)
                .setAction(context.getPackageName()+".OPEN_BOOTH_REQUESTS")
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
    }

    private static void cancel(Context context) {
        context.getSystemService(NotificationManager.class).cancel(ID);
        PendingIntent tap = PendingIntent.getActivity(context,ID,destination(context),
                FLAGS | PendingIntent.FLAG_NO_CREATE);
        if (tap != null) tap.cancel();
    }

    // Called by the first-party WebView after a top-level page settles.
    static void reconcile(Context context) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS,Context.MODE_PRIVATE);
        String enabled = prefs.getString(OWNER,"");
        if (!enabled.isEmpty() && (!BoothAlertPolicy.matches(enabled,ElementsData.session()) || !allowed(context))) {
            clear(context);
        }
        BoothPush.instance(context).reconcile(ElementsData.session());
    }

    static void clear(Context context) {
        BoothPush.instance(context).disable(ElementsData.session());
        context.getSharedPreferences(PREFS,Context.MODE_PRIVATE).edit().clear().apply();
        cancel(context);
    }

    static boolean flushConsent(Context context) {
        return context.getSharedPreferences(PREFS,Context.MODE_PRIVATE).edit().commit();
    }

    static boolean consented(Context context,String cookie) {
        String scope=context.getSharedPreferences(PREFS,Context.MODE_PRIVATE).getString(OWNER,"");
        return BoothAlertPolicy.matches(scope,cookie) && allowed(context);
    }

    void reset() {
        pending = null;
        requesting = "";
        opening = "";
        if (toggle!=null) toggle.setChecked(false);
        if (remote!=null) { remote.setChecked(false); remote.setVisibility(android.view.View.GONE); }
        if (remoteNote!=null) remoteNote.setVisibility(android.view.View.GONE);
        clear(owner);
    }

    void dismiss() {
        opening = "";
        // Keep the unread snapshot so dismissing does not re-alert on the next refresh.
        prefs.edit().remove(TAP).apply();
        cancel(owner);
    }

    private boolean allowed() { return allowed(owner); }
    private static boolean allowed(Context owner) {
        NotificationManager manager=owner.getSystemService(NotificationManager.class);
        if (Build.VERSION.SDK_INT >= 33 && owner.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return false;
        NotificationChannel channel = manager.getNotificationChannel(CHANNEL);
        return manager.areNotificationsEnabled()
                && (channel == null || channel.getImportance() != NotificationManager.IMPORTANCE_NONE);
    }

    void session(String session) {
        push.reconcile(session);
        String enabled = prefs.getString(OWNER,"");
        if ((!enabled.isEmpty() && (!BoothAlertPolicy.matches(enabled,session) || !allowed()))
                || (pending != null && (!BoothAlertPolicy.matches(pending.scope,session) || !allowed()))
                || (!requesting.isEmpty() && !BoothAlertPolicy.matches(requesting,session))) {
            if (toggle != null) toggle.setChecked(false);
            reset();
        }
    }

    // Render only in the signed-in account screen. Neither checking the
    // inbox nor receiving a notification can trigger a permission prompt.
    void settings(LinearLayout parent, String verified) {
        String scope = BoothAlertPolicy.scope(verified);
        if (scope.isEmpty()) return;
        CheckBox choice = new CheckBox(owner);
        toggle = choice;
        choice.setText(owner.t("Booth decision notifications","إشعارات قرارات طلبات الحجز"));
        choice.setTextColor(ElementsActivity.WHITE);
        choice.setTextSize(16);
        choice.setMinHeight(owner.dp(48));
        choice.setSaveEnabled(false);
        choice.setChecked(allowed() && (scope.equals(prefs.getString(OWNER,""))
                || (pending != null && scope.equals(pending.scope))));
        choice.setOnClickListener(v -> {
            if (!BoothAlertPolicy.matches(scope,ElementsData.session())) { choice.setChecked(false); return; }
            if (!choice.isChecked()) { reset(); return; }
            choice.setChecked(false);
            toggle = choice;
            requesting = scope;
            if (Build.VERSION.SDK_INT >= 33 && owner.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                    != PackageManager.PERMISSION_GRANTED) {
                owner.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},ID);
            } else permission(ID);
        });
        parent.addView(choice);
        parent.addView(owner.text(owner.t(
                "Get updates while using the main screen. Signing out turns off alerts on this device.",
                "تلقّ التحديثات أثناء استخدام الشاشة الرئيسية. يتوقف التنبيه على هذا الجهاز عند تسجيل الخروج."),
                13,ElementsActivity.SECONDARY,false));
        if (push.supported()) {
            remote=new CheckBox(owner);
            remote.setSaveEnabled(false);
            remote.setTextColor(ElementsActivity.WHITE);
            remote.setTextSize(15);
            remote.setMinHeight(owner.dp(48));
            remote.setText(owner.t("Notify me when the app is closed",
                    "أرسل لي إشعارات عند إغلاق التطبيق"));
            remote.setOnClickListener(v -> {
                if (!BoothAlertPolicy.matches(scope,ElementsData.session())) { remote.setChecked(false); return; }
                if (remote.isChecked()) push.enable(verified);
                else { push.disable(verified); dismiss(); }
                showRemote(verified);
            });
            parent.addView(remote);
            remoteNote=owner.text("",13,ElementsActivity.SECONDARY,false);
            parent.addView(remoteNote);
            showRemote(verified);
        }
        owner.gap(parent,12);
    }

    void showRemote(String cookie) {
        if (remote==null) return;
        remote.setVisibility(consented(owner,cookie) && (push.available(cookie) || push.opted(cookie))
                ? android.view.View.VISIBLE : android.view.View.GONE);
        remote.setChecked(push.opted(cookie));
        remoteNote.setVisibility(remote.getVisibility());
        if (push.opted(cookie) && !push.registered(cookie))
            remoteNote.setText(owner.t("Waiting to sync. In-app updates remain available.",
                    "بانتظار المزامنة. ستستمر التحديثات داخل التطبيق."));
        else remoteNote.setText(owner.t("Uses Google Firebase Cloud Messaging for this sign-in.",
                "تستخدم هذه الميزة خدمة Google Firebase Cloud Messaging لجلسة الدخول الحالية."));
    }

    void permission(int requestCode) {
        if (requestCode != ID || requesting.isEmpty()) return;
        String key = requesting;
        requesting = "";
        if (!BoothAlertPolicy.matches(key,ElementsData.session())) return;
        boolean enabled = allowed();
        if (toggle != null) toggle.setChecked(enabled);
        if (enabled) {
            // Keep remote opt-in hidden until the new session snapshot is stored.
            // A paused activity retries on resume. Offline reads never grant consent.
            pending = new BoothAlertPolicy.Enrollment(key,CustomerSync.inboxSequence());
            owner.message(owner.t("Syncing booth alerts…","جارٍ مزامنة إشعارات الحجز…"));
            owner.refreshCustomer();
        } else owner.message(owner.t("Notifications are off in Android settings. In-app updates will continue.",
                "الإشعارات متوقفة في إعدادات أندرويد. ستستمر التحديثات داخل التطبيق."));
    }

    // MainActivity is exported. Treat every supplied intent as untrusted. An
    // opaque one-time tap only requests navigation on the next verified refresh.
    boolean accept(Intent intent) {
        if (!destination(owner).getAction().equals(intent.getAction())) return false;
        String supplied;
        try { supplied = intent.getStringExtra(TAP); }
        catch (RuntimeException invalid) { return true; }
        String enabled = prefs.getString(OWNER,"");
        if (BoothAlertPolicy.validTap(enabled,ElementsData.session(),prefs.getString(TAP,""),supplied)) {
            dismiss();
            opening = enabled;
            expires = SystemClock.elapsedRealtime()+30_000;
        }
        return true;
    }

    // Only called after both authenticated reads and MainActivity's lifecycle
    // and session checks. Never follow any destination supplied by an intent.
    void update(String verified, CustomerSync.Inbox inbox) {
        if (!verified.equals(ElementsData.session())) return;
        if (pending != null) {
            if (!pending.accepts(verified,inbox.sequence) || inbox.sequence < lastSnapshot) return;
            if (!allowed()) { reset(); return; }
            BoothAlertPolicy.Snapshot baseline = BoothAlertPolicy.snapshot(verified,inbox.count,
                    inbox.accepted,inbox.declined);
            prefs.edit().clear().putString(OWNER,pending.scope).putInt(COUNT,baseline.count)
                    .putStringSet(LAST,baseline.decisions).apply();
            pending = null;
            lastSnapshot = inbox.sequence;
            push.observe(verified,inbox.pushAvailable);
            showRemote(verified);
            return;
        }
        push.observe(verified,inbox.pushAvailable);
        showRemote(verified);
        String enabled = prefs.getString(OWNER,"");
        if (!BoothAlertPolicy.matches(enabled,verified)) return;
        if (!allowed()) { reset(); return; }
        boolean tapped = opening.equals(enabled) && SystemClock.elapsedRealtime() < expires;
        opening = "";
        present(owner,verified,inbox,owner.arabic,tapped);
        if (tapped && inbox.count>0) owner.openWeb("booth-requests/");
    }

    static void background(Context app,String cookie,CustomerSync.Inbox inbox,boolean ar) {
        if (consented(app,cookie) && cookie.equals(ElementsData.session()))
            present(app,cookie,inbox,ar,false);
    }

    // Only on the main thread. A slower, older refresh cannot overwrite a newer decision.
    private static void present(Context context,String verified,CustomerSync.Inbox inbox,boolean ar,boolean tapped) {
        if (inbox.sequence<lastSnapshot) return;
        lastSnapshot=inbox.sequence;
        SharedPreferences prefs=context.getSharedPreferences(PREFS,Context.MODE_PRIVATE);
        BoothAlertPolicy.Snapshot before = new BoothAlertPolicy.Snapshot(prefs.getInt(COUNT,0),
                prefs.getStringSet(LAST,Collections.emptySet()));
        BoothAlertPolicy.Snapshot now = BoothAlertPolicy.snapshot(verified,inbox.count,inbox.accepted,inbox.declined);
        if (tapped || now.count < before.count) {
            prefs.edit().remove(TAP).apply();
            cancel(context);
        }
        // Local-only upgrades may have stored an owner without an unread snapshot.
        boolean initialized = prefs.contains(COUNT);
        if (initialized && !tapped && now.hasNew(before)) post(context,prefs,inbox,ar);
        if (!initialized || now.count != before.count || !before.decisions.equals(now.decisions))
            prefs.edit().putInt(COUNT,now.count).putStringSet(LAST,now.decisions).apply();
    }

    private static void post(Context owner,SharedPreferences prefs,CustomerSync.Inbox inbox,boolean ar) {
        NotificationManager manager=owner.getSystemService(NotificationManager.class);
        if (Build.VERSION.SDK_INT >= 33 && owner.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return;
        String nonce = UUID.randomUUID().toString();
        manager.createNotificationChannel(new NotificationChannel(CHANNEL,
                ar ? "قرارات طلبات الحجز" : "Booth decisions",NotificationManager.IMPORTANCE_DEFAULT));
        PendingIntent tap = PendingIntent.getActivity(owner,ID,destination(owner).putExtra(TAP,nonce),
                FLAGS | PendingIntent.FLAG_CANCEL_CURRENT);
        Notification note = new Notification.Builder(owner,CHANNEL)
                .setSmallIcon(R.drawable.ic_events).setContentTitle(inbox.title(ar))
                .setContentText(inbox.detail(ar)).setContentIntent(tap)
                .setAutoCancel(true).setLocalOnly(true).setVisibility(Notification.VISIBILITY_SECRET)
                .setTimeoutAfter(60 * 60 * 1000L).build();
        prefs.edit().putString(TAP,nonce).apply();
        try { manager.notify(ID,note); }
        catch (SecurityException revoked) { clear(owner); }
    }
}
