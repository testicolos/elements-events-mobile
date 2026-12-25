package qa.com.elements.customer;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.app.job.JobWorkItem;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/** Queues empty work items only. Job IDs distinguish token changes from inbox hints. */
public final class BoothRefreshJob extends JobService {
    private static final int INBOX = 7164, ROTATION = 7165, MAX_DELIVERIES = 3;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final HashMap<Integer, Run> running = new HashMap<>(); // main thread only

    static boolean enabled(Context context) {
        // Only the release Firebase transport can enable a real job. The .dev
        // instrumentation process supplies a fake transport for isolated OS checks.
        return BoothPush.instance(context).supported();
    }

    static void enqueue(Context context, boolean rotation, boolean highPriority) {
        if (!enabled(context)) return;
        JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (scheduler == null) return;
        int id = rotation ? ROTATION : INBOX;
        if (!rotation && highPriority && Build.VERSION.SDK_INT >= 31
                && submit(context, scheduler, id, true)) return;
        // Quota exhaustion must not discard the hint. A foreground sync also covers OS refusal.
        submit(context, scheduler, id, false);
    }

    private static boolean submit(Context context, JobScheduler scheduler, int id, boolean expedited) {
        try {
            JobInfo.Builder job = new JobInfo.Builder(id, new ComponentName(context, BoothRefreshJob.class))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY);
            if (expedited && Build.VERSION.SDK_INT >= 31) job.setExpedited(true);
            return scheduler.enqueue(job.build(), new JobWorkItem(new Intent())) == JobScheduler.RESULT_SUCCESS;
        } catch (RuntimeException unavailable) {
            return false;
        }
    }

    @Override public boolean onStartJob(JobParameters params) {
        int id = params.getJobId();
        if (!enabled(this) || (id != INBOX && id != ROTATION)) return false;
        Run run = new Run(params);
        Run old = running.put(id, run);
        if (old != null) old.stop();
        run.future = worker.submit(run);
        return true;
    }

    @Override public boolean onStopJob(JobParameters params) {
        Run run = running.remove(params.getJobId());
        if (run == null) return false;
        run.stop();
        // The OS redelivers unfinished items with an incremented delivery count.
        return enabled(this);
    }

    @Override public void onDestroy() {
        for (Run run : running.values()) run.stop();
        running.clear();
        worker.shutdownNow();
        super.onDestroy();
    }

    private final class Run implements Runnable {
        final JobParameters params;
        Future<?> future;
        volatile boolean cancelled;

        Run(JobParameters params) { this.params = params; }

        void stop() {
            cancelled = true;
            future.cancel(true);
        }

        @Override public void run() {
            boolean retry = false;
            try {
                retry = !drain();
            } catch (IllegalStateException stoppedByScheduler) {
                // A stop can invalidate the dequeue/complete handle during a network call.
                retry = !cancelled;
            } finally {
                boolean reschedule = retry;
                main.post(() -> {
                    if (!running.remove(params.getJobId(), this) || cancelled) return;
                    // A final empty dequeue finishes the job automatically. Explicitly finish
                    // only when requesting backoff for work that was left unacknowledged.
                    if (reschedule) jobFinished(params, true);
                });
            }
        }

        private boolean drain() {
            ArrayList<JobWorkItem> batch = new ArrayList<>();
            while (!cancelled) {
                // Coalesce a burst into one authenticated fetch. A hint arriving during the
                // fetch is queued for the next batch, even when a job is already running.
                JobWorkItem item;
                while (!cancelled && batch.size() < 64 && (item = params.dequeueWork()) != null) {
                    if (item.getDeliveryCount() > MAX_DELIVERIES) params.completeWork(item);
                    else batch.add(item);
                }
                if (cancelled || batch.isEmpty()) return true;
                boolean ok;
                try {
                    ok = BoothPush.instance(getApplicationContext())
                            .refresh(params.getJobId() == ROTATION, () -> cancelled);
                } catch (RuntimeException unavailable) {
                    ok = false;
                }
                boolean retry = false;
                for (JobWorkItem work : batch) {
                    if (cancelled) return true;
                    if (ok || work.getDeliveryCount() >= MAX_DELIVERIES) params.completeWork(work);
                    else retry = true;
                }
                if (retry) return false;
                batch.clear();
            }
            return true;
        }
    }
}
