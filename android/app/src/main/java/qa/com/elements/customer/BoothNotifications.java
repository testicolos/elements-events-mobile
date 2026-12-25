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

/**
 * Local notifications only. The existing foreground refresh supplies the
 * authenticated inbox. No push token, background task or new network route.
 */
final class BoothNotifications {
    private static final String CHANNEL = "booth_decisions";
    private static final String PREFS = "booth_alerts";
    private static final String OWNER = "owner", TAP = "tap", COUNT = "count", LAST = "last";
    private static final int ID = 7163;
    private static final int FLAGS = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_ONE_SHOT;

    private final MainActivity owner;
    private final SharedPreferences prefs;
    private final NotificationManager manager;
    private CheckBox toggle;
    private String requesting = "", opening = "";
    private long expires;

    BoothNotifications(MainActivity owner) {
        this.owner = owner;
        prefs = owner.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        manager = owner.getSystemService(NotificationManager.class);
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
        if (!enabled.isEmpty() && !BoothAlertPolicy.matches(enabled,ElementsData.session())) {
            prefs.edit().clear().apply();
            cancel(context);
        }
    }

    void reset() {
        requesting = "";
        opening = "";
        toggle = null;
        prefs.edit().clear().apply();
        cancel(owner);
    }

    void dismiss() {
        opening = "";
        // Keep the unread snapshot so dismissing does not re-alert on the next refresh.
        prefs.edit().remove(TAP).apply();
        cancel(owner);
    }

    private boolean allowed() {
        if (Build.VERSION.SDK_INT >= 33 && owner.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return false;
        NotificationChannel channel = manager.getNotificationChannel(CHANNEL);
        return manager.areNotificationsEnabled()
                && (channel == null || channel.getImportance() != NotificationManager.IMPORTANCE_NONE);
    }

    void session(String session) {
        String enabled = prefs.getString(OWNER,"");
        if ((!enabled.isEmpty() && (!BoothAlertPolicy.matches(enabled,session) || !allowed()))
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
        choice.setChecked(scope.equals(prefs.getString(OWNER,"")) && allowed());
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
        owner.gap(parent,12);
    }

    void permission(int requestCode) {
        if (requestCode != ID || requesting.isEmpty()) return;
        String key = requesting;
        requesting = "";
        if (!BoothAlertPolicy.matches(key,ElementsData.session())) return;
        boolean enabled = allowed();
        if (toggle != null) toggle.setChecked(enabled);
        if (enabled) prefs.edit().putString(OWNER,key).apply();
        else owner.message(owner.t("Notifications are off in Android settings. In-app updates will continue.",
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
        String enabled = prefs.getString(OWNER,"");
        if (!verified.equals(ElementsData.session()) || !BoothAlertPolicy.matches(enabled,verified)) return;
        if (!allowed()) { reset(); return; }
        BoothAlertPolicy.Snapshot before = new BoothAlertPolicy.Snapshot(prefs.getInt(COUNT,0),
                prefs.getStringSet(LAST,Collections.emptySet()));
        BoothAlertPolicy.Snapshot now = BoothAlertPolicy.snapshot(verified,inbox.count,inbox.accepted,inbox.declined);
        boolean tapped = opening.equals(enabled) && SystemClock.elapsedRealtime() < expires;
        opening = "";
        if (tapped || now.count < before.count) dismiss();
        if (!tapped && now.hasNew(before)) post(inbox);
        if (now.count != before.count || !before.decisions.equals(now.decisions))
            prefs.edit().putInt(COUNT,now.count).putStringSet(LAST,now.decisions).apply();
        if (tapped) owner.openWeb("booth-requests/");
    }

    private void post(CustomerSync.Inbox inbox) {
        if (Build.VERSION.SDK_INT >= 33 && owner.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return;
        String nonce = UUID.randomUUID().toString();
        manager.createNotificationChannel(new NotificationChannel(CHANNEL,
                owner.t("Booth decisions","قرارات طلبات الحجز"),NotificationManager.IMPORTANCE_DEFAULT));
        PendingIntent tap = PendingIntent.getActivity(owner,ID,destination(owner).putExtra(TAP,nonce),
                FLAGS | PendingIntent.FLAG_CANCEL_CURRENT);
        Notification note = new Notification.Builder(owner,CHANNEL)
                .setSmallIcon(R.drawable.ic_events).setContentTitle(inbox.title(owner))
                .setContentText(inbox.detail(owner)).setContentIntent(tap)
                .setAutoCancel(true).setLocalOnly(true).setVisibility(Notification.VISIBILITY_SECRET)
                .setTimeoutAfter(60 * 60 * 1000L).build();
        prefs.edit().putString(TAP,nonce).apply();
        try { manager.notify(ID,note); }
        catch (SecurityException revoked) { dismiss(); }
    }
}
