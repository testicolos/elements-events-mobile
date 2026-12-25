package qa.com.elements.customer;

import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.SharedPreferences;
import android.provider.CalendarContract;
import android.view.Gravity;
import android.view.View;
import android.webkit.WebView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;

import static qa.com.elements.customer.ElementsActivity.*;

/** Android's calendar app owns the editable draft. No calendar read/write permission is needed. */
final class EventCalendar {
    private final ElementsActivity owner;
    private final ImageView action;
    private int revision;

    EventCalendar(ElementsActivity owner, LinearLayout bar) {
        this.owner = owner;
        String label = owner.t("Add to Calendar", "إضافة إلى التقويم");
        action = owner.icon(R.drawable.ic_events, WHITE);
        action.setContentDescription(label);
        action.setTooltipText(label);
        owner.pad(action, 12, 12);
        bar.addView(action, owner.lp(owner.dp(48), owner.dp(48)));
        hide();
    }

    void hide() {
        revision++;
        action.setVisibility(View.GONE);
        action.setOnClickListener(null);
    }

    // Only retrieve the three public fields, never an entire browser document.
    void inspect(WebView web) {
        hide();
        String page = web.getUrl();
        if (CalendarEntry.publicSlug(page) == null) return;
        int token = revision;
        web.evaluateJavascript("""
            (() => {
                if (location.origin !== 'https://elements.com.qa') return '';
                const article = document.querySelector('main.ee-main article.ee-event-detail');
                if (!article) return '';
                return ['#event-detail-title', '.ee-event-detail__meta', '#event-description-text']
                    .map(s => article.querySelector(s)?.outerHTML || '').join('');
            })()
            """, result -> {
            if (token != revision || result == null || !page.equals(web.getUrl()) || owner.isDestroyed()) return;
            try {
                Object raw = new JSONTokener(result).nextValue();
                if (!(raw instanceof String html) || html.isEmpty()) return;
                CalendarEntry event = CalendarEntry.detail(html, page, owner.arabic);
                if (event == null) return;
                owner.pressable(action, 0, 0, 24, () -> {
                    if (token == revision && page.equals(web.getUrl())) edit(owner, event);
                });
                action.setVisibility(View.VISIBLE);
            } catch (JSONException invalid) { /* Incomplete or replaced document. */ }
        });
    }

    static void addTicket(ElementsActivity owner, LinearLayout card, JSONObject ticket, ExecutorService worker) {
        if (!"ready".equals(ticket.optString("status"))) return;
        boolean arabic = owner.arabic;
        CalendarEntry booked = CalendarEntry.booked(ticket.optString("title"), ticket.optString("venue"),
                ticket.optString("date"), arabic);
        if (booked == null) return;
        String label = owner.t("Add to Calendar", "إضافة إلى التقويم");
        TextView button = owner.text(label, 15, WHITE, true);
        button.setMinHeight(owner.dp(48));
        button.setGravity(Gravity.CENTER);
        owner.pad(button, 10, 10);
        owner.pressable(button, PANEL, LINE, 13, () -> {
            String session = ElementsData.session();
            if (session.isEmpty()) return;
            button.setEnabled(false);
            button.setText(owner.t("Reading event details…", "جارٍ تحميل تفاصيل الفعالية…"));
            // Use the ticket's verified start if the listing is missing or slow.
            // Return to the UI only while this exact ticket and session are visible.
            class Lookup implements Runnable {
                private boolean finished;
                private Future<?> task;

                void finish(CalendarEntry event) {
                    if (finished) return;
                    finished = true;
                    owner.root.removeCallbacks(this);
                    button.setEnabled(true);
                    button.setText(label);
                    if (button.isAttachedToWindow() && button.hasWindowFocus()
                            && !owner.isFinishing() && !owner.isDestroyed() && arabic == owner.arabic
                            && session.equals(ElementsData.session())) edit(owner, event);
                }

                @Override public void run() {
                    if (finished) return;
                    task.cancel(true);
                    finish(booked);
                }
            }
            Lookup lookup = new Lookup();
            lookup.task = worker.submit(() -> {
                CalendarEntry event = detailsFor(booked, arabic);
                owner.runOnUiThread(() -> lookup.finish(event));
            });
            owner.root.postDelayed(lookup, 4000);
        });
        owner.gap(card, 10);
        card.addView(button, owner.lp(MATCH, WRAP));
    }

    private static CalendarEntry detailsFor(CalendarEntry booked, boolean arabic) {
        // Match locally. Ticket data never becomes part of the public request.
        try {
            for (boolean language : arabic ? new boolean[]{false, true} : new boolean[]{false}) {
                ElementsData.Event match = null;
                for (ElementsData.Event event : ElementsData.catalogue(language)) {
                    if (!booked.matches(event.title, event.venue, event.starts.toInstant())) continue;
                    if (match != null) return booked;
                    match = event;
                }
                if (Thread.currentThread().isInterrupted()) return booked;
                if (match == null) continue;
                String page = Links.page(match.path, arabic);
                if (CalendarEntry.publicSlug(page) == null) return booked;
                byte[] bytes = ElementsData.fetch(page.substring(Links.SITE.length()), "", 3_000_000);
                CalendarEntry detail = CalendarEntry.detail(new String(bytes, StandardCharsets.UTF_8), page, arabic);
                return detail != null && detail.start.equals(match.starts.toInstant()) ? detail : booked;
            }
        } catch (IOException unavailable) { /* Offline, private or no longer listed. */ }
        return booked;
    }

    private static void edit(ElementsActivity owner, CalendarEntry event) {
        SharedPreferences history = owner.getSharedPreferences("calendar_handoffs", 0);
        String id = event.duplicateKey(), ticketId = event.ticketKey();
        Runnable open = () -> {
            Intent intent = new Intent(Intent.ACTION_INSERT, CalendarContract.Events.CONTENT_URI)
                    .putExtra(CalendarContract.Events.TITLE, event.title)
                    .putExtra(CalendarContract.Events.EVENT_LOCATION, event.venue)
                    .putExtra(CalendarContract.Events.DESCRIPTION, event.description(owner.arabic))
                    .putExtra(CalendarContract.Events.EVENT_TIMEZONE, CalendarEntry.DOHA.getId())
                    .putExtra(CalendarContract.Events.EVENT_END_TIMEZONE, CalendarEntry.DOHA.getId())
                    .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, false)
                    .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, event.start.toEpochMilli())
                    .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, event.proposedEnd().toEpochMilli());
            try {
                owner.startActivity(intent);
            } catch (ActivityNotFoundException | SecurityException unavailable) {
                owner.message(owner.t("No calendar app is available.", "لا يتوفر تطبيق تقويم."));
                return;
            }
            // Calendar apps do not reliably distinguish dismissal from save.
            // Track only a successful handoff and never claim that it was saved.
            long now = System.currentTimeMillis();
            SharedPreferences.Editor edit = history.edit();
            for (Map.Entry<String, ?> entry : history.getAll().entrySet()) {
                if (entry.getValue() instanceof Long until && until <= now) edit.remove(entry.getKey());
            }
            long expiry = Math.max(now, event.proposedEnd().toEpochMilli()) + 86_400_000L;
            edit.putLong(id, expiry).putLong(ticketId, expiry).apply();
        };
        if (Math.max(history.getLong(id, 0), history.getLong(ticketId, 0)) > System.currentTimeMillis()) {
            new AlertDialog.Builder(owner)
                    .setTitle(owner.t("Open in Calendar again?", "فتح الفعالية في التقويم مرة أخرى؟"))
                    .setMessage(owner.t("Check whether you already saved this event to avoid a duplicate.",
                            "تحقّق مما إذا كنت قد حفظت هذه الفعالية من قبل لتجنّب تكرارها."))
                    .setPositiveButton(owner.t("Open again", "فتح مرة أخرى"), (dialog, which) -> open.run())
                    .setNegativeButton(owner.t("Cancel", "إلغاء"), null)
                    .show();
        } else open.run();
    }
}
