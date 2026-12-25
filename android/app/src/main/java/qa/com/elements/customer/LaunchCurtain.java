package qa.com.elements.customer;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.content.Intent;
import android.graphics.Canvas;
import android.os.Bundle;
import android.view.ViewGroup;
import android.view.animation.PathInterpolator;
import android.widget.ImageView;

/** A one-shot overlay. The normal home screen renders and loads beneath it. */
final class LaunchCurtain extends ViewGroup {
    private static final int HOLD_MS = 650, DURATION_MS = 800, STAGGER_MS = 120;
    private static final int FAILSAFE_MS = 2200;
    private static boolean firstLaunch = true;
    private final Runnable removed;
    private final Runnable reveal = this::reveal;
    private final Runnable finish = this::dismiss;
    private boolean rendered;

    static LaunchCurtain showOnce(Activity owner, Bundle state, Runnable removed) {
        // Consume the first launch even for link entry or a restored task.
        // No preference is stored and returning to the app cannot replay it.
        if (!firstLaunch) return null;
        firstLaunch = false;
        Intent launch = owner.getIntent();
        if (state != null || !owner.isTaskRoot() || !ValueAnimator.areAnimatorsEnabled()
                || !Intent.ACTION_MAIN.equals(launch.getAction()) || launch.getData() != null
                || (launch.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return null;

        LaunchCurtain curtain = new LaunchCurtain(owner, removed);
        owner.addContentView(curtain, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
        return curtain;
    }

    private LaunchCurtain(Activity owner, Runnable removed) {
        super(owner);
        this.removed = removed;
        setLayoutDirection(LAYOUT_DIRECTION_LTR);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        setClickable(true);
        for (int image : new int[]{R.drawable.launch_left, R.drawable.launch_center, R.drawable.launch_right}) {
            ImageView column = new ImageView(owner);
            // Only the moving panels have a background. The spaces they leave
            // immediately reveal live content, including on Arabic screens.
            column.setBackgroundColor(0xff080808);
            column.setScaleType(ImageView.ScaleType.CENTER_CROP);
            column.setImageResource(image);
            addView(column);
        }
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        int width = MeasureSpec.getSize(widthSpec);
        int height = MeasureSpec.getSize(heightSpec);
        setMeasuredDimension(width, height);
        int panelWidth = MeasureSpec.makeMeasureSpec(Math.round(width * .34f), MeasureSpec.EXACTLY);
        int panelHeight = MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY);
        for (int i = 0; i < getChildCount(); ++i) getChildAt(i).measure(panelWidth, panelHeight);
    }

    @Override protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        for (int i = 0; i < getChildCount(); ++i) {
            int x = Math.round(getWidth() * i / 3f);
            getChildAt(i).layout(x, 0, x + getChildAt(i).getMeasuredWidth(), getHeight());
        }
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        postDelayed(finish, FAILSAFE_MS);
    }

    @Override protected void dispatchDraw(Canvas canvas) {
        super.dispatchDraw(canvas);
        if (!rendered) {
            rendered = true;
            postDelayed(reveal, HOLD_MS);
        }
    }

    private void reveal() {
        if (!ValueAnimator.areAnimatorsEnabled() || getHeight() == 0) {
            dismiss();
            return;
        }
        PathInterpolator easeIn = new PathInterpolator(.42f, 0f, 1f, 1f);
        for (int i = 0; i < getChildCount(); ++i) {
            getChildAt(i).animate().translationY(-getHeight())
                    .setInterpolator(easeIn).setDuration(DURATION_MS).setStartDelay(i * STAGGER_MS)
                    .withEndAction(i == getChildCount() - 1 ? finish : null).start();
        }
    }

    void dismiss() {
        if (getParent() instanceof ViewGroup parent) parent.removeView(this);
    }

    @Override protected void onDetachedFromWindow() {
        removeCallbacks(reveal);
        removeCallbacks(finish);
        for (int i = 0; i < getChildCount(); ++i) getChildAt(i).animate().cancel();
        removed.run();
        super.onDetachedFromWindow();
    }
}
