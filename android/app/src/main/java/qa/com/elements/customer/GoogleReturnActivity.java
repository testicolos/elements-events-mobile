package qa.com.elements.customer;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/** The public callback is only a wake-up. It cannot supply identity, cookies, or a destination. */
public final class GoogleReturnActivity extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        Intent intent = getIntent();
        if (state == null && Intent.ACTION_VIEW.equals(intent.getAction())) {
            GoogleSignIn.returned(this,intent.getDataString());
        }
        finish();
    }
}
