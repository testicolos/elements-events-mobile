package qa.com.elements.customer;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.lang.ref.WeakReference;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;

/** Authenticated registration and refresh. FCM is only a wake-up hint. */
final class BoothPush {
    interface Messaging {
        boolean available(Context app);
        String token() throws Exception;
        void delete() throws Exception;
    }

    static boolean isHint(Map<String,String> data) {
        return data != null && data.size()==1 && "booth".equals(data.get("elements"));
    }

    private static BoothPush shared;
    static synchronized BoothPush instance(Context context) {
        if (shared==null) shared=new BoothPush(context,new BoothTransport());
        return shared;
    }

    private final Context app;
    private final SharedPreferences prefs;
    private final Messaging messaging;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService serial = Executors.newSingleThreadExecutor();
    private WeakReference<MainActivity> foreground = new WeakReference<>(null);
    private volatile String capability = "";
    private volatile long generation;
    private volatile Future<?> pendingRevoke;
    private volatile String synced = "";
    private long nextSync;
    private static final String CONSENT="remote", REMOVE="remove";

    BoothPush(Context context,Messaging driver) {
        app=context.getApplicationContext();
        prefs=app.getSharedPreferences("booth_push",Context.MODE_PRIVATE);
        messaging=driver;
    }

    void visible(MainActivity activity,boolean active) {
        if (active) foreground=new WeakReference<>(activity);
        else if (foreground.get()==activity) foreground.clear();
    }
    boolean supported() { return messaging.available(app); }
    boolean opted(String cookie) { return BoothAlertPolicy.matches(prefs.getString(CONSENT,""),cookie); }
    boolean available(String cookie) { return supported() && BoothAlertPolicy.matches(capability,cookie); }
    boolean registered(String cookie) {
        return opted(cookie) && available(cookie)
                && synced.equals(BoothAlertPolicy.scope(cookie)+(arabic()?":ar":":en"));
    }
    private boolean permitted(String cookie) {
        return supported() && opted(cookie) && BoothNotifications.consented(app,cookie)
                && cookie.equals(ElementsData.session());
    }
    private boolean arabic() {
        return app.getSharedPreferences("elements",Context.MODE_PRIVATE)
                .getBoolean("ar","ar".equals(Locale.getDefault().getLanguage()));
    }

    // User must explicitly opt into remote updates, including after upgrading from local-only builds.
    void enable(String cookie) {
        if (!available(cookie) || !BoothNotifications.consented(app,cookie)
                || !cookie.equals(ElementsData.session())) return;
        generation++;
        prefs.edit().putString(CONSENT,BoothAlertPolicy.scope(cookie)).apply();
        sync(cookie,true);
    }

    void observe(String cookie,boolean ready) {
        if (!supported() || !cookie.equals(ElementsData.session())) return;
        capability=ready ? BoothAlertPolicy.scope(cookie) : "";
        if (ready) sync(cookie,false);
        else { generation++; synced=""; }
    }

    void reconcile(String cookie) {
        if (!supported()) return;
        if (!prefs.getString(CONSENT,"").isEmpty() && !permitted(cookie)) disable(cookie);
        if (!prefs.getString(REMOVE,"").isEmpty() && (pendingRevoke==null || pendingRevoke.isDone()))
            revoke(cookie);
    }

    void disable(String cookie) {
        String scope=prefs.getString(CONSENT,"");
        if (scope.isEmpty()) return;
        generation++;
        // Stop local delivery before any network or token operation.
        synced="";
        prefs.edit().remove(CONSENT).putString(REMOVE,scope).apply();
        revoke(cookie);
    }
    private void revoke(String cookie) {
        String old=prefs.getString(REMOVE,"");
        if (old.isEmpty() || !supported()) return;
        pendingRevoke=serial.submit(() -> {
            // Flush pending apply() writes on the serial worker, including revocation,
            // before touching a provider. Never restore a stale preference here.
            if (!prefs.edit().commit()) return;
            synced="";
            if (!old.equals(prefs.getString(REMOVE,""))) return;
            // Never send the former account's token under a replacement session.
            String token=BoothTokenStore.read(app,old);
            boolean removed=token.isEmpty() || !BoothAlertPolicy.matches(old,cookie);
            if (!removed) {
                try { removed=BoothRegistration.post(cookie,token,arabic(),false); }
                catch (ElementsData.Expired expired) { removed=true; }
                catch (Exception offline) { /* retry while the same session is available */ }
            }
            boolean deleted=false;
            try { messaging.delete(); deleted=true; }
            catch (Exception offline) { /* retry on next foreground */ }
            if (removed && deleted && old.equals(prefs.getString(REMOVE,""))) {
                BoothTokenStore.clear(app);
                prefs.edit().remove(REMOVE).apply();
            }
        });
    }
    void beforeLogout() {
        Future<?> task=pendingRevoke;
        if (task==null) return;
        // Sign-out also revokes all server bindings via session deletion.
        try { task.get(1200,TimeUnit.MILLISECONDS); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); }
        catch (Exception unavailable) { /* never block sign-out on a provider outage */ }
    }

    void sync(String cookie,boolean force) {
        if (!available(cookie) || !permitted(cookie)) return;
        long turn=generation;
        serial.execute(() -> register(cookie,force,turn));
    }
    private boolean current(String cookie,long turn) {
        return turn==generation && available(cookie) && permitted(cookie);
    }

    private boolean register(String cookie,boolean force,long turn) {
        if (!current(cookie,turn)) return true;
        String scope=BoothAlertPolicy.scope(cookie);
        boolean ar=arabic();
        String state=scope+(ar ? ":ar" : ":en");
        if (!force && state.equals(synced) && SystemClock.elapsedRealtime()<nextSync) return true;
        // Persist the user's two choices before acquiring a token. A process
        // killed immediately after registration must still know whose opt-in it was.
        if (!BoothNotifications.flushConsent(app) || !prefs.edit().commit()
                || !current(cookie,turn)) return false;
        if (force) synced="";
        try {
            String token=messaging.token();
            if (!BoothRegistration.valid(token) || !current(cookie,turn)) return false;
            String old=BoothTokenStore.read(app,scope);
            if (!old.isEmpty() && !old.equals(token)) {
                // Rotate case-sensitive tokens. A stale token is never reused for a different login.
                if (!BoothRegistration.post(cookie,old,ar,false)) return false;
            }
            if (!current(cookie,turn)) return false;
            if (!old.equals(token) && !BoothTokenStore.save(app,scope,token)) return false;
            if (!current(cookie,turn) || !BoothRegistration.post(cookie,token,ar,true)) return false;
            if (!current(cookie,turn)) return false;
            prefs.edit().remove(REMOVE).apply();
            synced=state;
            main.post(() -> {
                MainActivity activity=foreground.get();
                if (activity!=null) activity.boothSettingsChanged();
            });
            nextSync=SystemClock.elapsedRealtime()+30*60_000L;
            return true;
        } catch (ElementsData.Expired revoked) {
            expired(cookie);
            return true;
        } catch (Exception offline) { return false; }
    }

    private void expired(String cookie) {
        main.post(() -> {
            if (cookie.equals(ElementsData.session())) BoothNotifications.clear(app);
        });
    }

    // JobScheduler runs this off the main thread. The app never displays or follows provider text.
    boolean refresh(boolean rotation,BooleanSupplier cancelled) {
        String cookie=ElementsData.session();
        if (cancelled.getAsBoolean()) return true;
        if (!permitted(cookie)) {
            main.post(() -> BoothNotifications.reconcile(app));
            return true;
        }
        long turn=generation;
        try {
            CustomerSync.Inbox inbox=CustomerSync.inbox(cookie,true);
            if (cancelled.getAsBoolean() || !inbox.pushAvailable || turn!=generation || !permitted(cookie))
                return true;
            capability=BoothAlertPolicy.scope(cookie);
            if (rotation) return serial.submit(() -> cancelled.getAsBoolean() || register(cookie,true,turn))
                    .get(30,TimeUnit.SECONDS);
            CountDownLatch shown=new CountDownLatch(1);
            main.post(() -> {
                try {
                    if (cancelled.getAsBoolean() || !current(cookie,turn)) return;
                    MainActivity activity=foreground.get();
                    if (activity!=null) activity.receiveBooth(cookie,inbox);
                    else BoothNotifications.background(app,cookie,inbox,arabic());
                } finally { shown.countDown(); }
            });
            // Persist the new decision snapshot and tap nonce before JobScheduler
            // is allowed to end a cold, otherwise idle app process.
            return shown.await(4,TimeUnit.SECONDS) && BoothNotifications.flushConsent(app);
        } catch (ElementsData.Expired revoked) {
            expired(cookie);
            return true;
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
            return false;
        } catch (Exception unavailable) { return false; }
    }
}
