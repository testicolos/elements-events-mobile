package qa.com.elements.customer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.net.Uri;
import android.os.Build;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

abstract class ElementsActivity extends Activity {
    static final int MATCH = -1, WRAP = -2;
    static final int BG = 0xff0b0a0d, NAV = 0xff100f13, PANEL = 0xff19181c, LINE = 0xff343137;
    static final int WHITE = 0xfffffbfc, SECONDARY = 0xffbbb7c1, RED = 0xffff5460, ACTION = 0xffc9122a;
    boolean arabic;
    LinearLayout root;
    private Runnable backAction;

    String t(String english, String ar) { return arabic ? ar : english; }
    int dp(int size) { return Math.round(size * getResources().getDisplayMetrics().density); }

    void setup(boolean ar, Runnable onBack) {
        backAction = onBack;
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, onBack::run);
        }
        arabic = ar;
        root = stack();
        root.setBackgroundColor(BG);
        root.setLayoutDirection(ar ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);
        root.setTextDirection(ar ? View.TEXT_DIRECTION_FIRST_STRONG_RTL : View.TEXT_DIRECTION_FIRST_STRONG_LTR);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            root.setOnApplyWindowInsetsListener((v, insets) -> {
                android.graphics.Insets safe = insets.getInsets(WindowInsets.Type.systemBars()
                        | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                v.setPadding(safe.left, safe.top, safe.right, safe.bottom);
                return WindowInsets.CONSUMED;
            });
        }
        setContentView(root);
    }

    // Android 8–12L have no OnBackInvokedDispatcher. Keep the deprecated override
    // confined to those versions. Android 13+ uses the platform callback above.
    @android.annotation.SuppressLint("GestureBackNavigation")
    @SuppressWarnings("deprecation")
    @Override public void onBackPressed() {
        if (Build.VERSION.SDK_INT < 33 && backAction != null) backAction.run();
        else super.onBackPressed();
    }

    LinearLayout.LayoutParams lp(int width, int height) { return new LinearLayout.LayoutParams(width, height); }
    LinearLayout.LayoutParams flex() { return new LinearLayout.LayoutParams(0, WRAP, 1); }
    LinearLayout stack() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }
    LinearLayout row() {
        LinearLayout layout = new LinearLayout(this);
        layout.setGravity(Gravity.CENTER_VERTICAL);
        return layout;
    }
    void pad(View v, int x, int y) { v.setPadding(dp(x), dp(y), dp(x), dp(y)); }
    void gap(LinearLayout v, int h) { v.addView(new View(this), lp(dp(h),dp(h))); }
    void divider(LinearLayout v) {
        View line = new View(this);
        line.setBackgroundColor(LINE);
        v.addView(line,lp(MATCH,1));
    }

    GradientDrawable shape(int fill, int border, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(fill);
        if (border != 0) shape.setStroke(dp(1), border);
        shape.setCornerRadius(dp(radius));
        return shape;
    }
    void pressable(View v, int fill, int border, int radius, Runnable action) {
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40ffffff), shape(fill,border,radius),
                shape(WHITE,0,radius)));
        v.setFocusable(true);
        v.setOnClickListener(clicked -> action.run());
    }
    TextView text(String value, float sp, int color, boolean bold) {
        TextView label = new TextView(this);
        label.setText(value);
        label.setTextColor(color);
        label.setTextSize(sp);
        label.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        // Follow the in-app language even when Android uses a different locale.
        label.setLayoutDirection(arabic ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);
        label.setTextDirection(arabic ? View.TEXT_DIRECTION_RTL : View.TEXT_DIRECTION_LTR);
        label.setTextLocale(arabic ? new java.util.Locale("ar","QA") : java.util.Locale.ENGLISH);
        if (bold) label.setTypeface(Typeface.DEFAULT_BOLD);
        label.setIncludeFontPadding(false);
        if (arabic) label.setLineSpacing(dp(1),1.08f);
        return label;
    }
    TextView heading(String value, int size) {
        TextView label = text(value,size,WHITE,true);
        if (Build.VERSION.SDK_INT >= 28) label.setAccessibilityHeading(true);
        return label;
    }
    ImageView icon(int drawable, int color) {
        ImageView image = new ImageView(this);
        image.setImageResource(drawable);
        if (color != 0) image.setColorFilter(color);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        return image;
    }
    ImageView iconButton(int drawable, String label, Runnable action) {
        ImageView image = icon(drawable,WHITE);
        pressable(image,0,0,24,action);
        image.setContentDescription(label);
        pad(image,12,12);
        return image;
    }
    TextView button(String title, Runnable action) {
        TextView button = text(title,15,WHITE,true);
        pressable(button,ACTION,0,13,action);
        button.setGravity(Gravity.CENTER);
        button.setMinHeight(dp(50));
        pad(button,16,12);
        return button;
    }
    void message(String value) { Toast.makeText(this,value,Toast.LENGTH_LONG).show(); }
    boolean browser(String url) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE));
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            message(t("No app can open this link.","لا يتوفر تطبيق لفتح هذا الرابط."));
            return false;
        }
    }
}
