package qa.com.elements.customer;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

/** A data-only wakeup can request an inbox sync. It cannot supply display text or a destination. */
public final class BoothMessagingService extends FirebaseMessagingService {
    @Override public void onMessageReceived(RemoteMessage message) {
        if (!BoothRefreshJob.enabled(this) || message.getNotification() != null
                || !BoothPush.isHint(message.getData())) return;
        BoothRefreshJob.enqueue(this, false, message.getPriority() == RemoteMessage.PRIORITY_HIGH);
    }

    @Override public void onDeletedMessages() {
        BoothRefreshJob.enqueue(this, false, false);
    }

    @Override public void onNewToken(String ignored) {
        // Resolve the latest token only after checking consent and the current account.
        BoothRefreshJob.enqueue(this, true, false);
    }
}
