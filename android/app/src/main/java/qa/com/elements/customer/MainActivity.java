package qa.com.elements.customer;

import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.InputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends ElementsActivity {
    SharedPreferences prefs;
    private final ExecutorService worker = Executors.newFixedThreadPool(2);
    private final EventFeed feed = new EventFeed(this);
    private ElementsShowcase showcase;
    private LinearLayout content;
    private LaunchCurtain curtain;
    private int page, generation;
    private boolean webOpened, signingOut, active, checkingAccount;
    private int syncGeneration, itemCount;
    private CartBadge cart;
    private BoothNotifications alerts;
    private LinearLayout boothSlot;
    private TextView accountTab;
    private CustomerSync.Inbox inbox = new CustomerSync.Inbox(0);
    private String verified = "", guest = "";
    private boolean dismissed;
    private final Runnable refresh = this::refreshCustomer;
    private static final int ELEMENTS = 2, PRIVACY = 5, QR = 6;
    private static final int[] ICONS = {R.drawable.ic_events, R.drawable.ic_saved, R.drawable.mark,
            R.drawable.ic_tickets, R.drawable.ic_account};

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        prefs = getSharedPreferences("elements", MODE_PRIVATE);
        setup(prefs.getBoolean("ar","ar".equals(Locale.getDefault().getLanguage())),this::goBack);
        alerts = new BoothNotifications(this);
        if (state == null) showInitial();
        else tab(state.getInt("tab",ELEMENTS));
        curtain = LaunchCurtain.showOnce(this, state, () -> curtain = null);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putInt("tab", page == QR ? 3 : page);
    }

    private void showInitial() {
        tab(ELEMENTS);
        acceptLink(getIntent());
    }
    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (curtain != null) curtain.dismiss();
        acceptLink(intent);
    }
    private void acceptLink(Intent intent) {
        if (alerts.accept(intent)) { if (active) refreshCustomer(); return; }
        if (!Intent.ACTION_VIEW.equals(intent.getAction())) return;
        String path = Links.sharePath(intent.getDataString());
        intent.setData(null);
        if (path != null) openWeb(path);
        else message(t("Invalid table share link.","رابط حصة الطاولة غير صالح."));
    }

    void setArabic(boolean language) {
        if (arabic == language) return;
        prefs.edit().putBoolean("ar",language).apply();
        arabic = language;
        if (signedIn()) BoothPush.instance(this).sync(verified,false);
        root.setLayoutDirection(arabic ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);
        root.setTextDirection(arabic ? View.TEXT_DIRECTION_FIRST_STRONG_RTL : View.TEXT_DIRECTION_FIRST_STRONG_LTR);
        feed.reset();
        tab(page == QR ? 3 : page);
    }

    void openWeb(String path) {
        openWeb(path,false);
    }

    private void openWeb(String path, boolean google) {
        if (webOpened || signingOut || Links.page(path,arabic) == null) return;
        if ("booth-requests/".equals(path)) alerts.dismiss();
        webOpened = true;
        startActivity(new Intent(this,CheckoutActivity.class).putExtra("path",path).putExtra("ar",arabic).putExtra("google",google));
    }

    @Override protected void onResume() {
        super.onResume();
        active = true;
        BoothPush.instance(this).visible(this,true);
        if (page == 3 && (webOpened || !ElementsData.session().isEmpty())) tab(3);
        webOpened = false;
        refreshCustomer();
    }

    private boolean signedIn() {
        return !verified.isEmpty() && verified.equals(ElementsData.session()) && !signingOut;
    }
    private void resetCustomer() {
        alerts.reset();
        checkingAccount = false;
        verified = "";
        itemCount = 0;
        inbox = new CustomerSync.Inbox(0);
        dismissed = false;
        cart.showCount(0);
        if (page == QR || page == 3 || page == 4) tab(page == QR ? 3 : page);
        else showDecisions();
    }

    void refreshCustomer() {
        root.removeCallbacks(refresh);
        if (!active || isDestroyed() || signingOut) return;
        root.postDelayed(refresh,30_000);
        if (page == 0 || page == 1) feed.refresh();
        String token = ElementsData.session();
        String guestToken = token.isEmpty() ? CustomerSync.cookie("ee_ticketing_guest_cart") : "";
        if ((!verified.isEmpty() && !verified.equals(token)) || !guestToken.equals(guest)) resetCustomer();
        guest = guestToken;
        alerts.session(token);
        int turn = ++syncGeneration;
        if (token.isEmpty() && checkingAccount) {
            checkingAccount = false;
            if (page == 4) tab(4);
        }
        if (token.isEmpty() && guestToken.isEmpty()) return;
        if (!token.isEmpty() && verified.isEmpty() && !checkingAccount) {
            checkingAccount = true;
            if (page == 4) tab(4);
        }
        worker.execute(() -> {
            try {
                int n = CustomerSync.cart(token,guestToken);
                runOnUiThread(() -> {
                    if (!matches(turn,token,guestToken)) return;
                    boolean changed = !token.equals(verified);
                    checkingAccount = false;
                    verified = token;
                    if (n >= 0) cart.showCount(itemCount = n);
                    if (changed && page == 4) tab(4);
                });
                if (token.isEmpty()) return;
                CustomerSync.Inbox decisions = CustomerSync.inbox(token,BoothPush.instance(this).supported());
                runOnUiThread(() -> {
                    if (!matches(turn,token,guestToken)) return;
                    receiveBooth(token,decisions);
                });
            } catch (ElementsData.Expired expired) {
                runOnUiThread(() -> {
                    if (!token.isEmpty() && matches(turn,token,guestToken)) {
                        resetCustomer();
                        CustomerSync.clearRevoked(token, () -> {
                            if (isDestroyed()) return;
                            if (page == 3 || page == 4) tab(page);
                            if (!token.equals(ElementsData.session())) refreshCustomer();
                        });
                    }
                });
            } catch (Exception offline) {
                runOnUiThread(() -> {
                    if (!matches(turn,token,guestToken) || !checkingAccount) return;
                    checkingAccount = false;
                    if (page == 4) tab(4);
                });
            }
        });
    }

    private boolean matches(int turn, String token, String guestToken) {
        return active && turn == syncGeneration && token.equals(ElementsData.session())
                && (!token.isEmpty() || guestToken.equals(CustomerSync.cookie("ee_ticketing_guest_cart")));
    }

    void receiveBooth(String token,CustomerSync.Inbox decisions) {
        if (!active || isDestroyed() || !signedIn() || !token.equals(verified)
                || decisions.sequence<inbox.sequence) return;
        alerts.update(token,decisions);
        boolean changed=!decisions.same(inbox);
        inbox=decisions;
        if (changed) {
            dismissed=false;
            showDecisions();
        }
    }

    void boothSettingsChanged() {
        if (active && !isDestroyed() && signedIn()) alerts.showRemote(verified);
    }

    private void showDecisions() {
        boothSlot.removeAllViews();
        boolean unread = inbox.count > 0 && signedIn();
        String label = t("Account","الحساب");
        accountTab.setText(unread ? String.format(Locale.ROOT,"%s · %d",label,inbox.count) : label);
        if (!unread || dismissed || page >= PRIVACY) return;
        LinearLayout banner = row();
        banner.setBackgroundColor(PANEL);
        pad(banner,16,6);
        LinearLayout details = stack();
        details.addView(text(inbox.title(this),15,WHITE,true));
        details.addView(text(inbox.detail(this),13,SECONDARY,false));
        pressable(details,0,0,8,() -> openWeb("booth-requests/"));
        banner.addView(details,flex());
        banner.addView(iconButton(R.drawable.ic_close,t("Dismiss","إخفاء"),() -> {
            alerts.dismiss();
            dismissed = true;
            showDecisions();
        }),lp(dp(48),dp(48)));
        boothSlot.addView(banner);
    }
    @Override public void onRequestPermissionsResult(int requestCode,String[] permissions,int[] results) {
        super.onRequestPermissionsResult(requestCode,permissions,results);
        alerts.permission(requestCode);
    }
    @Override protected void onPause() {
        if (curtain != null) curtain.dismiss();
        active = false;
        BoothPush.instance(this).visible(this,false);
        syncGeneration++;
        root.removeCallbacks(refresh);
        super.onPause();
    }
    @Override protected void onStop() {
        if (showcase != null) showcase.stopFilm();
        if (page == QR) tab(3);
        super.onStop();
    }
    @Override protected void onDestroy() {
        generation++;
        if (showcase != null) showcase.dismiss();
        feed.close();
        worker.shutdownNow();
        super.onDestroy();
    }
    private void goBack() {
        if (page == PRIVACY) tab(4);
        else if (page == QR) tab(3);
        else if (page != ELEMENTS) tab(ELEMENTS);
        else finish();
    }

    void tab(int index) {
        if (showcase != null) {
            showcase.dismiss();
            showcase = null;
        }
        page = index;
        generation++;
        root.removeAllViews();
        if (page == QR) getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout header = row();
        header.setPadding(dp(14),dp(6),dp(10),dp(6));
        // The cart occupies the physical top-right corner in both languages.
        cart = new CartBadge(this,() -> openWeb("cart/"));
        cart.showCount(itemCount);
        if (arabic) header.addView(cart,lp(dp(48),dp(48)));
        if (page >= PRIVACY)
            header.addView(iconButton(R.drawable.ic_back,t("Back","رجوع"),this::goBack),lp(dp(48),dp(48)));
        else {
            header.addView(icon(R.drawable.mark,0),lp(dp(39),dp(39)));
            gap(header,10);
        }
        LinearLayout brand = stack();
        brand.setGravity(Gravity.START);
        TextView name = text("ELEMENTS",15,WHITE,true);
        name.setLetterSpacing(.09f);
        name.setTextDirection(View.TEXT_DIRECTION_LTR);
        name.setTextAlignment(View.TEXT_ALIGNMENT_VIEW_START);
        name.setMaxLines(1);
        name.setAutoSizeTextTypeUniformWithConfiguration(9,15,1,TypedValue.COMPLEX_UNIT_DIP);
        brand.addView(name);
        TextView subtitle = text("EXPERIENCE",10,SECONDARY,true);
        subtitle.setLetterSpacing(.19f);
        subtitle.setTextDirection(View.TEXT_DIRECTION_LTR);
        subtitle.setTextAlignment(View.TEXT_ALIGNMENT_VIEW_START);
        subtitle.setMaxLines(1);
        subtitle.setAutoSizeTextTypeUniformWithConfiguration(7,10,1,TypedValue.COMPLEX_UNIT_DIP);
        brand.addView(subtitle);
        header.addView(brand,flex());
        if (page == 0 || page == 3)
            header.addView(iconButton(R.drawable.ic_refresh,t("Refresh","تحديث"),() -> {
                if (page == 0) feed.reset();
                tab(page);
            }),lp(dp(48),dp(48)));
        TextView language = text(t("العربية","English"),14,WHITE,true);
        pressable(language,0,0,16,() -> setArabic(!arabic));
        language.setMinHeight(dp(48));
        language.setMaxLines(1);
        language.setMaxWidth(dp(88));
        language.setAutoSizeTextTypeUniformWithConfiguration(12,16,1,TypedValue.COMPLEX_UNIT_DIP);
        pad(language,10,4);
        header.addView(language);
        if (!arabic) header.addView(cart,lp(dp(48),dp(48)));
        root.addView(header,lp(MATCH,WRAP));
        divider(root);

        boothSlot = stack();
        root.addView(boothSlot,lp(MATCH,WRAP));
        ScrollView scroll = new ScrollView(this);
        scroll.setClipToPadding(false);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setFillViewport(true);
        content = new LinearLayout(this) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                int width = Math.min(dp(640),View.MeasureSpec.getSize(widthSpec));
                super.onMeasure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),heightSpec);
            }
        };
        content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.START);
        if (page != ELEMENTS) content.setPadding(dp(18),dp(21),dp(18),dp(28));
        content.setFocusableInTouchMode(true);
        scroll.addView(content,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.CENTER_HORIZONTAL));
        root.addView(scroll,new LinearLayout.LayoutParams(MATCH,0,1));
        divider(root);
        LinearLayout nav = row();
        nav.setBackgroundColor(NAV);
        String[] labels = {t("Events","الفعاليات"),t("Saved","المحفوظات"),t("Elements","إليمنتس"),
                t("Tickets","التذاكر"),t("Account","الحساب")};
        for (int i=0;i<ICONS.length;i++) {
            final int target = i;
            boolean selected = i == page || i == 4 && page == PRIVACY || i == 3 && page == QR;
            LinearLayout item = stack();
            item.setGravity(Gravity.CENTER_HORIZONTAL);
            item.setSelected(selected);
            pressable(item,0,0,12,() -> tab(target));
            pad(item,1,8);
            ImageView symbol = icon(ICONS[i],i == ELEMENTS ? 0 : selected ? RED : SECONDARY);
            if (selected) symbol.setBackground(shape(0xff391921,0,17));
            if (i == ELEMENTS) pad(symbol,11,3);
            else pad(symbol,13,5);
            item.addView(symbol,lp(dp(48),dp(32)));
            gap(item,3);
            TextView label = text(labels[i],11,selected ? RED : SECONDARY,true);
            label.setGravity(Gravity.CENTER);
            if (i == 4) accountTab = label;
            item.addView(label);
            nav.addView(item,flex());
        }
        root.addView(nav,lp(MATCH,WRAP));
        showDecisions();
        switch(page) {
            case 0: case 1: feed.show(content, page == 1); break;
            case ELEMENTS:
                showcase = new ElementsShowcase(this);
                showcase.show(content);
                break;
            case 3: tickets(); break;
            case 4: account(); break;
            case PRIVACY: notice(); break;
        }
    }

    void title(LinearLayout area, String category, String value) {
        TextView kicker = text(category,12,RED,true);
        if (!arabic) kicker.setLetterSpacing(.13f);
        area.addView(kicker);
        gap(area,5);
        area.addView(heading(value,29));
        gap(area,18);
    }

    TextView info(String value) {
        TextView label = text(value,15,SECONDARY,false);
        label.setLineSpacing(dp(3),1.06f);
        return label;
    }
    LinearLayout panel() {
        LinearLayout card = stack();
        card.setBackground(shape(PANEL,LINE,18));
        pad(card,16,16);
        return card;
    }
    void link(LinearLayout list, int icon, String label, Runnable action) {
        LinearLayout link = row();
        link.setMinimumHeight(dp(56));
        pressable(link,0,0,12,action);
        pad(link,4,12);
        link.addView(icon(icon,RED),lp(dp(22),dp(22)));
        gap(link,14);
        link.addView(text(label,16,WHITE,true),flex());
        link.addView(icon(R.drawable.ic_menu_next,SECONDARY),lp(dp(21),dp(21)));
        list.addView(link,lp(MATCH,WRAP));
    }

    private void account() {
        title(content,t("ELEMENTS","إليمنتس"),t("My account","حسابي"));
        boolean session = signedIn();
        if (session) {
            content.addView(button(t("Sign out","تسجيل الخروج"),this::signOut));
            gap(content,12);
            alerts.settings(content,verified);
            memberLinks();
        } else {
            if (signingOut || checkingAccount) content.addView(new ProgressBar(this));
            else if (!ElementsData.session().isEmpty()) {
                content.addView(info(t("Couldn’t verify your account. Check your connection.",
                        "تعذّر التحقق من حسابك. تحقق من اتصالك.")));
                gap(content,12);
                content.addView(button(t("Reconnect","إعادة الاتصال"),this::refreshCustomer));
            }
            else {
                content.addView(button(t("Sign in","تسجيل الدخول"),() -> openWeb("sign-in/")));
                link(content,R.drawable.ic_account,t("Register","إنشاء حساب"),() -> openWeb("register/"));
                LinearLayout footer = stack();
                pad(footer,18,8);
                footer.addView(GoogleSignIn.button(this,() -> openWeb("sign-in/",true)),lp(MATCH,WRAP));
                root.addView(footer,root.getChildCount()-1,lp(MATCH,WRAP));
            }
        }
        gap(content,12);
        link(content,R.drawable.ic_shield,t("Privacy policy","سياسة الخصوصية"),this::privacy);
        divider(content);
        link(content,R.drawable.ic_file,t("Terms and conditions","الشروط والأحكام"),() -> browser(Links.SITE+"/terms/"));
        divider(content);
        link(content,R.drawable.ic_account,t("Help and contact","المساعدة والتواصل"),() -> browser("mailto:info@elements.com.qa"));
    }

    private void memberLinks() {
        LinearLayout wallet = panel();
        wallet.setBackground(shape(0xff2d141d,0xff63313b,18));
        link(wallet,R.drawable.ic_wallet,t("My wallet","محفظتي"),() -> openWeb("wallet/"));
        wallet.addView(info(t("Check your balance, review credits and transfer funds to another member.",
                "اطّلع على رصيدك وحركات المحفظة وحوّل الرصيد إلى عضو آخر.")));
        gap(wallet,14);
        wallet.addView(button(t("Open wallet","فتح المحفظة"),() -> openWeb("wallet/")));
        content.addView(wallet);
        gap(content,12);
        link(content,R.drawable.ic_account,t("My profile","ملفي الشخصي"),() -> openWeb("profile/"));
        divider(content);
        link(content,R.drawable.ic_file,t("Orders and receipts","الطلبات والإيصالات"),() -> openWeb("order-history/"));
        divider(content);
        link(content,R.drawable.ic_events,t("Reservation requests","طلبات الحجز"),() -> openWeb("booth-requests/"));
        divider(content);
        link(content,R.drawable.ic_tickets,t("Tickets and refunds","التذاكر والاسترداد"),() -> openWeb("my-tickets/"));
        gap(content,14);
        LinearLayout tables = panel();
        tables.addView(heading(t("Table payments","دفع قيمة الطاولة"),19));
        gap(tables,9);
        tables.addView(info(t("Add one table to an empty cart. If your account is eligible, choose Split Payment at checkout. You can follow each share in your orders.",
                "أضف طاولة واحدة إلى سلّة فارغة. إذا كان حسابك مؤهّلًا، اختر تقسيم المبلغ عند الدفع وتابع كل حصة في طلباتك.")));
        gap(tables,10);
        link(tables,R.drawable.ic_share,t("Open a table link","فتح رابط طاولة"),this::share);
        content.addView(tables);
        gap(content,14);
        link(content,R.drawable.ic_close,t("Delete account","حذف الحساب"),() -> openWeb(Links.DELETE));
        content.addView(info(t("Confirm deletion with a fresh email code. Deletion is immediate unless wallet credit, active tickets or bookings, or a pending payment or refund require staff review. Your account stays active during review.",
                "أكّد الحذف برمز جديد يصلك على بريدك. يُحذف الحساب فورًا إلا إذا كان لديك رصيد في المحفظة أو تذاكر أو حجوزات نشطة أو دفعات أو مبالغ مستردة معلّقة. يبقى الحساب نشطًا أثناء مراجعة الفريق للطلب.")));
    }

    private void share() {
        EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        input.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        input.setTextDirection(View.TEXT_DIRECTION_LTR);
        input.setSingleLine(true);
        input.setHint("https://elements.com.qa/events/…");
        AlertDialog dialog = new AlertDialog.Builder(this)
                .setTitle(t("Open a table link","فتح رابط طاولة"))
                .setMessage(t("Paste your individual link from the organizer to review the amount and deadline.",
                        "ألصق رابط حصتك الذي أرسله صاحب الحجز لمراجعة المبلغ والمهلة."))
                .setView(input).setNegativeButton(t("Cancel","إلغاء"),null)
                .setPositiveButton(t("View my share","عرض حصتي"),null).create();
        dialog.setOnShowListener(ignore -> dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            String path = Links.sharePath(input.getText().toString().trim());
            if (path == null) input.setError(t("Paste the full Elements table share link.","ألصق رابط حصة الطاولة الكامل من إليمنتس."));
            else {
                dialog.dismiss();
                openWeb(path);
            }
        }));
        dialog.show();
    }

    private void signOut() {
        if (signingOut) return;
        String cookie = ElementsData.session();
        signingOut = true;
        syncGeneration++;
        root.removeCallbacks(refresh);
        resetCustomer();
        worker.execute(() -> {
            try {
                BoothPush.instance(this).beforeLogout();
                ElementsData.signOut(cookie);
                runOnUiThread(() -> {
                    CustomerSync.clearRevoked(cookie,() -> {
                        signingOut = false;
                        if (isDestroyed()) return;
                        if (page == 4) tab(4);
                        refreshCustomer();
                    });
                });
            } catch(Exception e) {
                runOnUiThread(() -> {
                    signingOut = false;
                    if (isDestroyed()) return;
                    if (page == 4) tab(4);
                    refreshCustomer();
                    message(t("Sign out failed. Check your connection and retry.","تعذّر تسجيل الخروج. تحقّق من اتصالك وأعد المحاولة."));
                });
            }
        });
    }

    void privacy() { tab(PRIVACY); }
    private void notice() {
        title(content,t("ELEMENTS FOR ANDROID","إليمنتس على أندرويد"),t("Privacy policy","سياسة الخصوصية"));
        content.addView(info(t("Elements Expi Events operates Elements Experience in Qatar. This notice covers the app and the ticketing pages you open inside it.",
                "تدير شركة إليمنتس إكسباي إيفنتس تطبيق إليمنتس في قطر. يشمل هذا الإشعار التطبيق وصفحات التذاكر التي تفتحها داخله.")));
        try (InputStream in = getAssets().open(t("privacy-en.json","privacy-ar.json"))) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            int n;
            while ((n=in.read(buffer)) > 0) bytes.write(buffer,0,n);
            JSONArray sections = new JSONArray(new String(bytes.toByteArray(), StandardCharsets.UTF_8));
            for (int i=0;i<sections.length();i++) {
                JSONArray part = sections.getJSONArray(i);
                gap(content,18);
                divider(content);
                gap(content,18);
                content.addView(heading(part.getString(0),18));
                gap(content,9);
                content.addView(info(part.getString(1)));
            }
        } catch (Exception error) {
            content.addView(info(t("Contact us for a copy of the privacy policy.","تواصل معنا للحصول على نسخة من سياسة الخصوصية.")));
        }
        gap(content,14);
        link(content,R.drawable.ic_account,"info@elements.com.qa",() -> browser("mailto:info@elements.com.qa"));
        link(content,R.drawable.ic_shield,t("SkipCash privacy policy","سياسة خصوصية سكيب كاش"),() -> browser("https://skipcash.app/privacypolicy"));
        if (!prefs.getStringSet("saved", Collections.emptySet()).isEmpty())
            content.addView(button(t("Clear saved events on this device","مسح الفعاليات المحفوظة على هذا الجهاز"),() ->
                    new AlertDialog.Builder(this).setTitle(t("Clear saved events?","مسح الفعاليات المحفوظة؟"))
                            .setNegativeButton(t("Cancel","إلغاء"),null)
                            .setPositiveButton(t("Clear","مسح"),(dialog,which) -> {
                                prefs.edit().remove("saved").apply();
                                privacy();
                            }).show()));
    }

    private void tickets() {
        title(content,t("YOUR PASSES","بطاقات الدخول"),t("My tickets","تذاكري"));
        String cookie = ElementsData.session();
        if (cookie.isEmpty() || signingOut) { signIn(); return; }
        int issued = generation;
        ProgressBar loading = new ProgressBar(this);
        content.addView(loading);
        boolean ar = arabic;
        worker.execute(() -> {
            try {
                JSONArray tickets = ElementsData.tickets(cookie,ar);
                runOnUiThread(() -> {
                    if (issued != generation) return;
                    content.removeView(loading);
                    if (!cookie.equals(ElementsData.session())) { signIn(); return; }
                    if (tickets.length() == 0) {
                        content.addView(info(t("Your tickets will appear here after confirmation.","تظهر التذاكر هنا بعد تأكيد الحجز.")));
                        gap(content,16);
                        content.addView(button(t("Explore events","استكشف الفعاليات"),() -> tab(0)));
                    }
                    for (int i=0;i<tickets.length();i++) {
                        JSONObject ticket = tickets.optJSONObject(i);
                        if (ticket != null) content.addView(pass(ticket));
                    }
                    link(content,R.drawable.ic_file,t("Bookings and refunds","الحجوزات والاسترداد"),() -> openWeb("my-tickets/"));
                });
            } catch (Exception error) {
                runOnUiThread(() -> {
                    if (issued != generation) return;
                    content.removeView(loading);
                    if (error instanceof ElementsData.Expired) {
                        signIn();
                        if (cookie.equals(ElementsData.session()) && active) refreshCustomer();
                    }
                    else {
                        content.addView(info(t("Couldn’t load tickets. Check your connection.","تعذّر تحميل التذاكر. تحقّق من اتصالك.")));
                        gap(content,12);
                        content.addView(button(t("Retry","إعادة المحاولة"),() -> tab(3)));
                    }
                });
            }
        });
    }

    private void signIn() {
        content.addView(info(t("Sign in to see your tickets and entry codes.","سجّل الدخول لعرض تذاكرك ورموز الدخول.")));
        gap(content,15);
        content.addView(button(t("Sign in or register","تسجيل الدخول أو إنشاء حساب"),() -> openWeb("sign-in/")));
    }

    private LinearLayout pass(JSONObject ticket) {
        LinearLayout box = stack();
        LinearLayout card = panel();
        boolean ready = "ready".equals(ticket.optString("status"));
        String state = switch (ticket.optString("status")) {
            case "ready" -> t("READY FOR ENTRY","جاهزة للدخول");
            case "used" -> t("USED","مستخدمة");
            case "cancelled" -> t("CANCELLED","ملغاة");
            default -> t("UNAVAILABLE","غير متاحة");
        };
        card.addView(text(state,12,ready ? 0xff79d4b0 : SECONDARY,true));
        gap(card,8);
        card.addView(heading(ticket.optString("title"),20));
        gap(card,7);
        card.addView(text(ticket.optString("name"),16,WHITE,true));
        gap(card,8);
        card.addView(info(ticket.optString("date")));
        card.addView(info(ticket.optString("venue")));
        if (ready) EventCalendar.addTicket(this,card,ticket,worker);
        if (ready && ticket.optLong("id") > 0) {
            gap(card,16);
            divider(card);
            gap(card,16);
            card.addView(button(t("Show entry code","عرض رمز الدخول"),() -> qr(ticket)));
        }
        box.addView(card);
        gap(box,15);
        return box;
    }

    private void qr(JSONObject entry) {
        tab(QR);
        int issued = generation;
        String cookie = ElementsData.session();
        title(content,t("ENTRY CODE","رمز الدخول"),entry.optString("title"));
        content.addView(info(entry.optString("name")));
        ProgressBar loading = new ProgressBar(this);
        content.addView(loading);
        worker.execute(() -> {
            try {
                JSONObject ticket = ElementsData.ticket(cookie,entry.getLong("id"));
                if (!"ready".equals(ticket.optString("status")) || ticket.isNull("payload")
                        || ticket.optInt("remaining") < 1) throw new IllegalStateException();
                BitMatrix code = new QRCodeWriter().encode(ticket.getString("payload"),BarcodeFormat.QR_CODE,768,768);
                int[] pixels = new int[768*768];
                for(int y=0;y<768;y++) for(int x=0;x<768;x++) pixels[y*768+x] = code.get(x,y) ? 0xff000000 : 0xffffffff;
                Bitmap bitmap = Bitmap.createBitmap(pixels,768,768,Bitmap.Config.ARGB_8888);
                runOnUiThread(() -> {
                    if (generation != issued) return;
                    if (!cookie.equals(ElementsData.session())) { tab(3); return; }
                    content.removeView(loading);
                    gap(content,18);
                    ImageView image = new ImageView(this);
                    image.setContentDescription(t("Ticket QR code","رمز الاستجابة السريعة للتذكرة"));
                    image.setImageBitmap(bitmap);
                    image.setAdjustViewBounds(true);
                    image.setMaxHeight(dp(380));
                    content.addView(image,lp(MATCH,WRAP));
                    gap(content,18);
                    content.addView(info(t("Entries remaining","مرات الدخول المتبقية")+"   "+ticket.optInt("remaining")));
                });
            } catch (Exception failure) {
                runOnUiThread(() -> {
                    if (generation != issued) return;
                    message(t("This code is unavailable. Check your connection and ticket status.","هذا الرمز غير متاح. تحقّق من الاتصال وحالة تذكرتك."));
                    tab(3);
                });
            }
        });
    }
}
