package qa.com.elements.customer;

import android.graphics.Bitmap;
import android.graphics.Outline;
import android.graphics.drawable.Drawable;
import android.text.Editable;
import android.text.TextWatcher;
import android.util.LruCache;
import android.view.Gravity;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import static qa.com.elements.customer.ElementsActivity.*;

final class EventFeed {
    private final MainActivity a;
    private final ExecutorService catalogue = Executors.newSingleThreadExecutor();
    private final ExecutorService images = Executors.newFixedThreadPool(3);
    private final LruCache<String,Bitmap> posters = new LruCache<>(12 * 1024) {
        @Override protected int sizeOf(String key, Bitmap value) { return value.getAllocationByteCount()/1024; }
    };
    private List<ElementsData.Event> events;
    private int version, fetching = -1;
    private LinearLayout results;
    private boolean savedOnly;
    private String query = "";

    EventFeed(MainActivity activity) { a = activity; }
    void reset() { version++; events = null; }
    void close() { version++; catalogue.shutdownNow(); images.shutdownNow(); posters.evictAll(); }

    void show(LinearLayout parent, boolean saved) {
        savedOnly = saved;
        query = "";
        version++;
        Set<String> favourites = saved();
        a.title(parent,saved ? a.t("ON THIS DEVICE","على هذا الجهاز") : a.t("DOHA   /   QATAR","الدوحة   /   قطر"),
                saved ? a.t("Saved events","الفعاليات المحفوظة") : a.t("Upcoming events","الفعاليات القادمة"));
        if (!saved) {
            EditText search = new EditText(a);
            search.setSingleLine();
            search.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
            search.setHint(a.t("Search events or venues","ابحث عن فعالية أو موقع"));
            search.setTextSize(15);
            search.setTextColor(WHITE);
            search.setHintTextColor(SECONDARY);
            search.setBackground(a.shape(PANEL,LINE,14));
            search.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
            search.setMinimumHeight(a.dp(50));
            a.pad(search,14,11);
            Drawable lens = a.getDrawable(R.drawable.ic_search);
            lens.setTint(SECONDARY);
            lens.setBounds(0,0,a.dp(21),a.dp(21));
            search.setCompoundDrawablesRelative(lens,null,null,null);
            search.setCompoundDrawablePadding(a.dp(11));
            search.addTextChangedListener(new TextWatcher() {
                @Override public void beforeTextChanged(CharSequence s,int i,int n,int m) {}
                @Override public void onTextChanged(CharSequence s,int i,int n,int m) {}
                @Override public void afterTextChanged(Editable value) {
                    query = value.toString().trim().toLowerCase(Locale.ROOT);
                    if (events != null) render();
                }
            });
            parent.addView(search);
            a.gap(parent,19);
        }
        results = a.stack();
        parent.addView(results);
        if (saved && favourites.isEmpty()) { empty(); return; }
        if (events != null) render();
        else results.addView(new ProgressBar(a));
        refresh();
    }

    // Refresh data independently of the search field, scroll position and active forms.
    void refresh() {
        if (results == null || fetching == version || (savedOnly && saved().isEmpty())) return;
        int request = fetching = version;
        boolean ar = a.arabic;
        catalogue.execute(() -> {
            try {
                List<ElementsData.Event> found = ElementsData.catalogue(ar);
                a.runOnUiThread(() -> {
                    if (request != version) return;
                    fetching = -1;
                    events = found;
                    posters.evictAll();
                    render();
                });
            } catch (Exception unavailable) {
                a.runOnUiThread(() -> {
                    if (request != version) return;
                    fetching = -1;
                    if (events != null) return;
                    results.removeAllViews();
                    results.addView(a.info(a.t("Couldn’t load events. Check your connection.","تعذّر تحميل الفعاليات. تحقّق من اتصالك.")));
                    a.gap(results,14);
                    results.addView(a.button(a.t("Retry","إعادة المحاولة"),() -> a.tab(savedOnly ? 1 : 0)));
                });
            }
        });
    }

    private Set<String> saved() { return new HashSet<>(a.prefs.getStringSet("saved",Collections.emptySet())); }

    private void empty() {
        results.addView(a.info(savedOnly ? a.t("Tap the heart on an event to save it here.","اضغط على القلب لحفظ الفعالية هنا.")
                : (query.isEmpty() ? a.t("No upcoming events yet.","لا توجد فعاليات قادمة حاليًا.")
                : a.t("No matches. Try a different event or venue.","لا توجد نتائج. جرّب فعالية أو موقعًا آخر."))));
        if (savedOnly) {
            a.gap(results,14);
            results.addView(a.button(a.t("Explore events","استكشف الفعاليات"),() -> a.tab(0)));
        }
    }

    private void render() {
        results.removeAllViews();
        Set<String> selected = saved();
        for (ElementsData.Event event : events) {
            boolean favourite = selected.contains(event.path);
            if (savedOnly && !favourite) continue;
            if (!(event.title+" "+event.venue+" "+event.path).toLowerCase(Locale.ROOT).contains(query)) continue;
            results.addView(card(event,favourite));
            a.gap(results,19);
        }
        if (results.getChildCount() == 0) empty();
    }

    private LinearLayout card(ElementsData.Event event, boolean favourite) {
        LinearLayout card = a.stack();
        a.pressable(card,PANEL,LINE,18,() -> a.openWeb(event.path));
        card.setClipToOutline(true);
        card.setOutlineProvider(new ViewOutlineProvider() {
            @Override public void getOutline(View v, Outline outline) {
                outline.setRoundRect(0,0,v.getWidth(),v.getHeight(),a.dp(18));
            }
        });
        ImageView poster = new ImageView(a);
        FrameLayout hero = new FrameLayout(a) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                Drawable artwork = poster.getDrawable();
                float ratio = artwork == null || artwork.getIntrinsicWidth() < 1
                        ? 9f/16f : artwork.getIntrinsicHeight() / (float) artwork.getIntrinsicWidth();
                int height = Math.round(View.MeasureSpec.getSize(widthSpec)*Math.max(.35f,Math.min(1.5f,ratio)));
                super.onMeasure(widthSpec,View.MeasureSpec.makeMeasureSpec(height,View.MeasureSpec.EXACTLY));
            }
        };
        hero.setBackgroundColor(0xff25171d);
        ImageView placeholder = a.icon(R.drawable.mark,0);
        placeholder.setAlpha(.55f);
        hero.addView(placeholder,new FrameLayout.LayoutParams(a.dp(64),a.dp(64),Gravity.CENTER));
        poster.setScaleType(ImageView.ScaleType.FIT_CENTER);
        hero.addView(poster,new FrameLayout.LayoutParams(MATCH,MATCH));
        showPoster(poster,placeholder,event.image);
        ImageView heart = a.iconButton(R.drawable.ic_saved,"",() -> {});
        heart.setBackground(a.shape(0xdf0c0a0f,0x40ffffff,24));
        updateHeart(heart,favourite,event.title);
        heart.setOnClickListener(clicked -> {
            Set<String> next = saved();
            if (!next.add(event.path)) next.remove(event.path);
            a.prefs.edit().putStringSet("saved",next).apply();
            if (savedOnly) render();
            else updateHeart(heart,next.contains(event.path),event.title);
        });
        FrameLayout.LayoutParams hp = new FrameLayout.LayoutParams(a.dp(48),a.dp(48),Gravity.END|Gravity.TOP);
        hp.setMarginEnd(a.dp(11));
        hp.topMargin = a.dp(11);
        hero.addView(heart,hp);
        card.addView(hero,a.lp(MATCH,WRAP));
        LinearLayout body = a.stack();
        a.pad(body,16,16);
        Locale locale = a.arabic ? new Locale("ar","QA") : Locale.ENGLISH;
        String date = DateTimeFormatter.ofPattern(a.t("EEE, d MMM yyyy   ·   h:mm a","EEEE، d MMMM yyyy   ·   h:mm a"),locale)
                .format(event.starts.atZoneSameInstant(ZoneId.of("Asia/Qatar")));
        TextView time = a.text(date.toUpperCase(locale),12,RED,true);
        if (!a.arabic) time.setLetterSpacing(.055f);
        body.addView(time);
        a.gap(body,7);
        body.addView(a.heading(event.title,20));
        if (!event.venue.isEmpty()) {
            a.gap(body,7);
            LinearLayout place = a.row();
            place.addView(a.icon(R.drawable.ic_pin,SECONDARY),a.lp(a.dp(17),a.dp(17)));
            a.gap(place,6);
            place.addView(a.text(event.venue,14,SECONDARY,false),a.flex());
            body.addView(place);
        }
        a.gap(body,16);
        a.divider(body);
        a.gap(body,12);
        LinearLayout action = a.row();
        action.addView(a.text(event.price,15,WHITE,true),a.flex());
        a.gap(action,8);
        TextView view = a.button(a.t("View event  →","عرض الفعالية  ←"),() -> a.openWeb(event.path));
        view.setMaxWidth(a.dp(160));
        action.addView(view);
        body.addView(action);
        card.addView(body);
        return card;
    }

    private void updateHeart(ImageView target, boolean selected, String title) {
        target.setImageResource(selected ? R.drawable.ic_heart : R.drawable.ic_saved);
        target.setColorFilter(selected ? RED : WHITE);
        target.setSelected(selected);
        target.setContentDescription((selected ? a.t("Remove from saved","إزالة من المحفوظات") : a.t("Save event","حفظ الفعالية"))+" "+title);
    }

    private void showPoster(ImageView target, ImageView placeholder, String path) {
        if (path.isEmpty()) return;
        Bitmap cached = posters.get(path);
        if (cached != null) { placeholder.setVisibility(View.GONE); target.setImageBitmap(cached); return; }
        target.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewDetachedFromWindow(View view) {}
            @Override public void onViewAttachedToWindow(View view) {
                view.removeOnAttachStateChangeListener(this);
                images.execute(() -> {
                    try {
                        Bitmap art = ElementsData.poster(path);
                        if (art == null) return;
                        posters.put(path,art);
                        a.runOnUiThread(() -> {
                            if (target.isAttachedToWindow()) {
                                placeholder.setVisibility(View.GONE);
                                target.setImageBitmap(art);
                                target.requestLayout();
                            }
                        });
                    } catch (Exception ignored) { /* The event details remain accessible without the poster. */ }
                });
            }
        });
    }
}
