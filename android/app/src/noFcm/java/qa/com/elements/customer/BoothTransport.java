package qa.com.elements.customer;

import android.content.Context;

/** Default builds and debug never initialize or depend on Firebase. */
final class BoothTransport implements BoothPush.Messaging {
    @Override public boolean available(Context context) { return false; }
    @Override public String token() { throw new IllegalStateException(); }
    @Override public void delete() {}
}
