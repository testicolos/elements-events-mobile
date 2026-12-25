package qa.com.elements.customer;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioManager;
import android.net.Uri;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.ForegroundColorSpan;
import android.util.SparseArray;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.MediaController;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.VideoView;

import static qa.com.elements.customer.ElementsActivity.*;

/** Local, guest-accessible introduction to Elements. Only explicit website links leave the app. */
final class ElementsShowcase {
    private final MainActivity a;
    private final int width, inset;
    private final Service[] services;
    private final SparseArray<Bitmap> photos = new SparseArray<>();
    private Dialog sheet;
    private VideoView film;

    private record Service(int photo, float focus, String slug, String title, String description) {}

    ElementsShowcase(MainActivity activity) {
        a = activity;
        width = Math.min(640, a.getResources().getConfiguration().screenWidthDp);
        inset = a.dp(Math.round(width * .054f));
        services = new Service[] {
            new Service(R.drawable.showcase_corporate, .74f, "corporate-events/",
                    a.t("Corporate events", "فعاليات الشركات"),
                    a.t("A product launch, a gala or a company gathering. We design the room, set the stage and run the show.",
                            "من حفل إطلاق منتج إلى لقاء الشركة السنوي، نصمّم المكان ونجهّز المسرح وندير الفعالية.")),
            new Service(R.drawable.showcase_weddings, .66f, "weddings/",
                    a.t("Weddings", "حفلات الزفاف"),
                    a.t("We plan the ceremony and reception around you, from the first guest’s arrival to the last dance.",
                            "نخطط لحفل زفافكما بما يعكس ذوقكما، من لحظة وصول الضيوف حتى نهاية السهرة.")),
            new Service(R.drawable.showcase_concerts, .5f, "festivals-concerts/",
                    a.t("Festivals & concerts", "المهرجانات والحفلات"),
                    a.t("We bring artists, stage crews and audiences together for live shows in Qatar.",
                            "نجمع الفنانين وفرق الإنتاج والجمهور في عروض حيّة في قطر.")),
            new Service(R.drawable.showcase_private, .82f, "private-parties/",
                    a.t("Private parties", "الحفلات الخاصة"),
                    a.t("Tell us who’s coming and what you’re celebrating. We’ll plan a setting and a programme around your guests.",
                            "أخبرنا عن مناسبتك وضيوفك لنصمّم المكان والبرنامج بما يناسبهم.")),
            new Service(R.drawable.showcase_exhibitions, .61f, "exhibitions-conferences/",
                    a.t("Exhibitions & conferences", "المعارض والمؤتمرات"),
                    a.t("From registration desks to speaker sessions, we plan the way visitors move through your event.",
                            "نخطط لرحلة الزائر من مكاتب التسجيل إلى قاعات المحاضرات وجلسات النقاش.")),
            new Service(R.drawable.showcase_production, .6f, "production-technical/",
                    a.t("Technical production", "الإنتاج التقني"),
                    a.t("Lighting, sound, video and stage crews work together from the first rehearsal to the final cue.",
                            "تعمل فرق الإضاءة والصوت والفيديو والمسرح معاً من أول بروفة حتى ختام العرض."))
        };
    }

    void show(LinearLayout content) {
        content.addView(hero());
        LinearLayout head = a.row();
        head.setPadding(inset,0,inset,a.dp(10));
        head.addView(heading(servicesTitle()),a.flex());
        head.addView(action(a.t("View all","عرض الكل"),R.drawable.ic_menu_next,RED,this::allServices));
        content.addView(head);

        HorizontalScrollView scroll = new HorizontalScrollView(a);
        scroll.setHorizontalScrollBarEnabled(false);
        LinearLayout row = a.row();
        row.setPadding(inset,0,inset,0);
        for (Service service : services) {
            if (row.getChildCount() > 0) a.gap(row,11);
            row.addView(card(service),a.lp(a.dp(Math.round(width * .416f)),cardHeight()));
        }
        scroll.addView(row);
        content.addView(scroll);

        LinearLayout story = a.stack();
        story.setPadding(inset,a.dp(24),inset,a.dp(20));
        a.divider(story);
        a.gap(story,24);
        story.addView(heading(a.t("Our story","قصّتنا")));
        story.addView(paragraph(a.t("We’re the Doha team behind the stage lights, the wedding entrances and the last song of the night.",
                "من الدوحة، نصمّم تفاصيل الحفل من إضاءة المسرح وزفّة العروسين إلى آخر أغنية في السهرة.")));
        story.addView(siteLink(a.t("Meet Elements","تعرّف على إليمنتس"),"story/",RED),a.lp(WRAP,WRAP));
        a.gap(story,23);
        story.addView(contact());
        a.gap(story,8);
        story.addView(siteLink(a.t("Visit elements.com.qa","زيارة موقع إليمنتس"),"",WHITE),a.lp(MATCH,WRAP));
        content.addView(story);
    }

    private TextView text(String value, float size, int color, boolean bold) {
        TextView label = a.text(value,size,color,bold);
        if (a.arabic) label.setTypeface(a.getResources().getFont(bold ? R.font.cairo_bold : R.font.cairo_regular));
        return label;
    }

    private TextView paragraph(String value) {
        TextView label = text(value,16,0xffcbc8cd,false);
        if (!a.arabic) label.setLineSpacing(a.dp(4),1.05f);
        a.pad(label,0,12);
        return label;
    }

    private View rule() {
        View line = new View(a);
        line.setBackgroundColor(RED);
        return line;
    }

    private LinearLayout heading(String title) {
        LinearLayout group = a.row();
        TextView label = a.heading(title,22);
        if (a.arabic) label.setTypeface(a.getResources().getFont(R.font.cairo_bold));
        group.addView(label);
        a.gap(group,11);
        group.addView(rule(),a.lp(a.dp(25),a.dp(2)));
        return group;
    }

    private String servicesTitle() { return a.t("What we do","ماذا نقدّم"); }

    private LinearLayout action(String title, int icon, int color, Runnable click) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER);
        row.setMinimumHeight(a.dp(48));
        row.addView(text(title,15,color,true));
        a.gap(row,6);
        row.addView(a.icon(icon,color),a.lp(a.dp(18),a.dp(18)));
        a.pressable(row,0,0,10,click);
        return row;
    }

    private LinearLayout siteLink(String title, String path, int color) {
        return action(title,R.drawable.ic_showcase_external,color,
                () -> a.browser(Links.SITE + a.t("/","/ar/") + path));
    }

    private LinearLayout contact() {
        LinearLayout button = siteLink(a.t("Plan your event","خطّط لفعاليتك"),"get-in-touch/",WHITE);
        button.setMinimumHeight(a.dp(52));
        button.setBackground(a.shape(ACTION,0,10));
        return button;
    }

    // Preserve the focal point of wide photos when the service cards crop to portrait.
    private ImageView photo(int resource, float focus) {
        ImageView image = new ImageView(a) {
            @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) {
                super.onSizeChanged(w,h,oldW,oldH);
                float iw = getDrawable().getIntrinsicWidth(), ih = getDrawable().getIntrinsicHeight();
                float scale = Math.max(w / iw,h / ih);
                Matrix matrix = new Matrix();
                matrix.setScale(scale,scale);
                matrix.postTranslate((w - iw * scale) * focus,(h - ih * scale) / 2);
                setImageMatrix(matrix);
            }
        };
        image.setScaleType(ImageView.ScaleType.MATRIX);
        Bitmap bitmap = photos.get(resource);
        if (bitmap == null) {
            // The grid, rail and detail sheet share one decode per photo.
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inSampleSize = resource == R.drawable.showcase_hero ? 1 : 2;
            bitmap = BitmapFactory.decodeResource(a.getResources(),resource,options);
            photos.put(resource,bitmap);
        }
        image.setImageBitmap(bitmap);
        return image;
    }

    private FrameLayout hero() {
        FrameLayout hero = new FrameLayout(a);
        int height = a.dp(Math.max(318,Math.min(396,Math.round(width * .97f))));
        ImageView image = photo(R.drawable.showcase_hero,.4f);
        image.setForeground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,
                new int[]{BG,0xad0b0a0d,0x110b0a0d,0,0}));
        hero.addView(image,new FrameLayout.LayoutParams(MATCH,Math.round(.86f * height)));

        LinearLayout copy = a.stack();
        copy.setMinimumHeight(height);
        copy.setGravity(Gravity.BOTTOM | Gravity.START);
        copy.setPadding(inset,0,inset,a.dp(18));
        LinearLayout location = a.row();
        location.addView(rule(),a.lp(a.dp(23),a.dp(2)));
        a.gap(location,9);
        TextView city = text(a.t("DOHA, QATAR","الدوحة، قطر"),a.arabic ? 14 : 11,WHITE,true);
        if (!a.arabic) city.setLetterSpacing(.2f);
        city.setShadowLayer(a.dp(4),0,1,Color.BLACK);
        location.addView(city);
        copy.addView(location);
        a.gap(copy,a.arabic ? 4 : 12);
        SpannableString headline = new SpannableString(a.t("BEHIND\nTHE SHOW.","خلف\nالكواليس."));
        headline.setSpan(new ForegroundColorSpan(RED),headline.length()-1,headline.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        TextView title = a.heading("",40);
        title.setTypeface(a.getResources().getFont(a.arabic ? R.font.cairo_bold : R.font.syncopate_bold));
        if (!a.arabic) title.setLetterSpacing(-.05f);
        title.setLineSpacing(0,a.arabic ? .78f : 1);
        title.setTextSize(TypedValue.COMPLEX_UNIT_DIP,Math.min(52,width * (a.arabic ? .122f : .103f)));
        title.setText(headline);
        copy.addView(title);
        a.gap(copy,11);
        LinearLayout play = a.row();
        play.setMinimumHeight(a.dp(48));
        ImageView icon = a.icon(R.drawable.ic_showcase_play,0);
        icon.setBackground(a.shape(WHITE,0,20));
        a.pad(icon,11,11);
        play.addView(icon,a.lp(a.dp(39),a.dp(39)));
        a.gap(play,11);
        play.addView(text(a.t("Watch showreel","شاهد الفيديو"),15,WHITE,true));
        a.gap(play,12);
        View divider = new View(a);
        divider.setBackgroundColor(0x50ffffff);
        play.addView(divider,a.lp(a.dp(1),a.dp(15)));
        a.gap(play,12);
        TextView time = a.text("0:09",13,SECONDARY,false);
        time.setTextDirection(View.TEXT_DIRECTION_LTR);
        play.addView(time);
        a.pressable(play,0,0,20,this::playFilm);
        copy.addView(play,a.lp(WRAP,WRAP));
        hero.addView(copy,new FrameLayout.LayoutParams(MATCH,WRAP));
        return hero;
    }

    private int cardHeight() { return a.dp(Math.round(width * .465f)); }

    private FrameLayout card(Service service) {
        FrameLayout card = new FrameLayout(a);
        a.pressable(card,PANEL,LINE,12,() -> detail(service));
        card.setClipToOutline(true);
        ImageView photo = photo(service.photo,service.focus);
        photo.setForeground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,
                new int[]{0xf0000000,0x4d000000,0x05000000,0x44000000}));
        card.addView(photo,new FrameLayout.LayoutParams(MATCH,MATCH));
        ImageView arrow = a.icon(R.drawable.ic_showcase_next,WHITE);
        a.pad(arrow,12,12);
        card.addView(arrow,new FrameLayout.LayoutParams(a.dp(43),a.dp(43),Gravity.END | Gravity.TOP));
        TextView name = text(service.title,16,WHITE,true);
        a.pad(name,12,14);
        name.setAutoSizeTextTypeUniformWithConfiguration(12,17,1,TypedValue.COMPLEX_UNIT_SP);
        name.setMaxLines(3);
        card.addView(name,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.BOTTOM));
        return card;
    }

    private void allServices() {
        LinearLayout grid = a.stack();
        grid.setPadding(inset,a.dp(20),inset,a.dp(28));
        grid.addView(heading(servicesTitle()));
        for (int i = 0; i < services.length; i += 2) {
            a.gap(grid,12);
            LinearLayout pair = a.row();
            pair.addView(card(services[i]),new LinearLayout.LayoutParams(0,cardHeight(),1));
            a.gap(pair,11);
            pair.addView(card(services[i+1]),new LinearLayout.LayoutParams(0,cardHeight(),1));
            grid.addView(pair);
        }
        present(grid,false);
    }

    private void detail(Service service) {
        LinearLayout page = a.stack();
        page.addView(photo(service.photo,service.focus),a.lp(MATCH,a.dp(Math.round(width * .54f))));
        LinearLayout description = a.stack();
        description.setPadding(inset,a.dp(22),inset,a.dp(28));
        description.addView(heading(service.title));
        description.addView(paragraph(service.description));
        description.addView(siteLink(a.t("Explore this service","تفاصيل الخدمة"),service.slug,RED),a.lp(WRAP,WRAP));
        a.gap(description,14);
        description.addView(contact());
        page.addView(description);
        present(page,false);
    }

    private void playFilm() {
        LinearLayout player = a.stack();
        player.setPadding(0,a.dp(16),0,a.dp(16));
        LinearLayout title = heading(a.t("Elements Experience","إليمنتس إكسبيرينس"));
        title.setPaddingRelative(inset,0,a.dp(56),0);
        player.addView(title);
        a.gap(player,16);
        VideoView video = new VideoView(a);
        FrameLayout stage = new FrameLayout(a);
        stage.addView(video,new FrameLayout.LayoutParams(MATCH,MATCH,Gravity.CENTER));
        int available = a.root.getHeight()-a.root.getPaddingTop()-a.root.getPaddingBottom()-a.dp(110);
        player.addView(stage,a.lp(MATCH,Math.min(a.dp(width * 9 / 16),Math.max(available,a.dp(110)))));
        present(player,true);
        film = video;
        video.setAudioFocusRequest(AudioManager.AUDIOFOCUS_NONE);
        video.setMediaController(new MediaController(a));
        video.setOnCompletionListener(mp -> stopFilm());
        video.setOnErrorListener((mp,what,extra) -> {
            stopFilm();
            a.message(a.t("Couldn’t play the video.","تعذّر تشغيل الفيديو."));
            return true;
        });
        video.setVideoURI(Uri.parse("android.resource://" + a.getPackageName() + "/" + R.raw.showcase_reel));
        video.start();
    }

    private void present(LinearLayout contents, boolean video) {
        dismiss();
        Dialog dialog = new Dialog(a);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        FrameLayout panel = new FrameLayout(a);
        panel.setLayoutDirection(a.arabic ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);
        panel.setBackground(a.shape(PANEL,0,22));
        panel.setClipToOutline(true);
        ScrollView scroll = new ScrollView(a);
        scroll.addView(contents);
        panel.addView(scroll,new FrameLayout.LayoutParams(MATCH,WRAP));
        ImageView close = a.iconButton(R.drawable.ic_close,a.t("Close","إغلاق"),dialog::dismiss);
        close.setBackground(a.shape(0xdb100f13,0,24));
        FrameLayout.LayoutParams pos = new FrameLayout.LayoutParams(a.dp(48),a.dp(48),Gravity.TOP | Gravity.END);
        pos.setMargins(a.dp(8),a.dp(8),a.dp(8),0);
        panel.addView(close,pos);
        dialog.setContentView(panel);
        dialog.setCanceledOnTouchOutside(true);
        Window window = dialog.getWindow();
        window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        window.setGravity(video ? Gravity.CENTER : Gravity.BOTTOM);
        window.setDimAmount(.76f);
        dialog.setOnDismissListener(ignored -> {
            if (sheet == dialog) dismiss();
        });
        sheet = dialog;
        dialog.show();
        window.setLayout(Math.min(a.root.getWidth(),a.dp(640)),WRAP);
    }

    void stopFilm() { if (film != null) dismiss(); }

    void dismiss() {
        if (film != null) {
            film.stopPlayback();
            film = null;
        }
        if (sheet != null) {
            sheet.dismiss();
            sheet = null;
        }
    }
}
