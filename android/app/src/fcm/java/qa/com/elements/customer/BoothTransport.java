package qa.com.elements.customer;

import android.content.Context;
import com.google.android.gms.tasks.Tasks;
import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessaging;
import java.util.concurrent.TimeUnit;

/** Manifest auto-init stays off. Only an explicit, authorized opt-in can request a token. */
final class BoothTransport implements BoothPush.Messaging {
    @Override public boolean available(Context context) {
        return BuildConfig.ELEMENTS_FCM_ENABLED && "qa.com.elements.customer".equals(context.getPackageName())
                && !FirebaseApp.getApps(context).isEmpty();
    }

    @Override public String token() throws Exception {
        return Tasks.await(FirebaseMessaging.getInstance().getToken(),8,TimeUnit.SECONDS);
    }

    @Override public void delete() throws Exception {
        Tasks.await(FirebaseMessaging.getInstance().deleteToken(),5,TimeUnit.SECONDS);
    }
}
