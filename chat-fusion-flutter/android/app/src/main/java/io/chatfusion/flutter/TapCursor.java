package io.chatfusion.flutter;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.animation.OvershootInterpolator;
import android.view.animation.PathInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageView;

/**
 * The on-screen "mouse" for phone control: Joyride's cursor (res/drawable-nodpi/cursor.png)
 * in one full-screen overlay that never takes touches. It stays put between actions and glides
 * from where it was to the next point, presses there, and fades out after a few idle seconds.
 * The old marker added and removed a window for every tap, which made it flash.
 * Main thread only.
 */
final class TapCursor {
    private static final long IDLE_MS = 15000;
    private final Context ctx;
    private final Handler main = new Handler(Looper.getMainLooper());
    private WindowManager wm;
    private FrameLayout layer;
    private ImageView cursor;
    private View pulse;
    private float d, tipX, tipY;
    private boolean placed;
    private final PathInterpolator glide = new PathInterpolator(.2f, 0f, .15f, 1f);
    private final Runnable fade = this::fadeOut;

    TapCursor(Context ctx) { this.ctx = ctx; }

    private boolean ensure() {
        PhoneControlService.assertMain("TapCursor");
        if (layer != null) return true;
        wm = (WindowManager) ctx.getSystemService(Context.WINDOW_SERVICE);
        d = ctx.getResources().getDisplayMetrics().density;
        tipX = 4 * d; tipY = 4 * d; // the rounded tip of the cursor image, inside its 44 dp box
        layer = new FrameLayout(ctx);
        layer.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        layer.setClipChildren(false);
        pulse = new View(ctx) {
            private final Paint pen = new Paint(Paint.ANTI_ALIAS_FLAG);
            { pen.setStyle(Paint.Style.STROKE); }
            @Override protected void onDraw(Canvas c) {
                pen.setColor(0xff161522); pen.setStrokeWidth(5 * d);
                c.drawCircle(getWidth() / 2f, getHeight() / 2f, 27 * d, pen);
                pen.setColor(Color.WHITE); pen.setStrokeWidth(3 * d);
                c.drawCircle(getWidth() / 2f, getHeight() / 2f, 27 * d, pen);
            }
        };
        pulse.setAlpha(0f);
        layer.addView(pulse, new FrameLayout.LayoutParams((int) (62 * d), (int) (62 * d)));
        cursor = new ImageView(ctx);
        cursor.setImageResource(R.drawable.cursor);
        Paint shadow = new Paint();
        shadow.setShadowLayer(2.5f * d, 0f, d, 0xbd10142c);
        cursor.setLayerType(View.LAYER_TYPE_SOFTWARE, shadow);
        cursor.setPivotX(tipX);
        cursor.setPivotY(tipY);
        cursor.setAlpha(0f);
        layer.addView(cursor, new FrameLayout.LayoutParams((int) (44 * d), (int) (44 * d)));
        WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE | WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.TOP | Gravity.START;
        if (android.os.Build.VERSION.SDK_INT >= 28) lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        try { wm.addView(layer, lp); } catch (Exception e) { layer = null; return false; }
        return true;
    }

    /** Glide time for a trip of [px] pixels: slow enough to follow with the eye. */
    static long travelMs(double px, float density) {
        if (px < 4 * density) return 0; // already there
        return (long) Math.max(160, Math.min(300, px / density * 0.6));
    }

    /** Glides to (x, y) in screen pixels (0.16 to 0.3 s, so the eye can follow it) and runs
     *  [arrived] at once: the touch never waits for the animation. */
    void moveTo(float x, float y, Runnable arrived) {
        main.removeCallbacks(fade);
        if (!ensure()) { arrived.run(); return; }
        float left = x - tipX, top = y - tipY;
        cursor.animate().cancel();
        flip(x, y);
        if (!placed) {
            // First appearance: start from the middle of the screen, so the trip is visible.
            int w = ctx.getResources().getDisplayMetrics().widthPixels, h = ctx.getResources().getDisplayMetrics().heightPixels;
            cursor.setTranslationX(w / 2f - tipX);
            cursor.setTranslationY(h * .55f - tipY);
            placed = true;
        }
        float dx = left - cursor.getTranslationX(), dy = top - cursor.getTranslationY();
        long ms = travelMs(Math.hypot(dx, dy), d);
        cursor.animate().alpha(1f).translationX(left).translationY(top).setDuration(ms).setInterpolator(glide)
                .withEndAction(() -> main.postDelayed(fade, IDLE_MS)).start();
        arrived.run();
    }

    /** The press: the cursor squashes and a ring spreads from the tip. */
    void press(float x, float y) {
        if (!ensure()) return;
        main.removeCallbacks(fade);
        pulse.animate().cancel();
        pulse.setTranslationX(x - 31 * d);
        pulse.setTranslationY(y - 31 * d);
        pulse.setAlpha(1f);
        pulse.setScaleX(.25f);
        pulse.setScaleY(.25f);
        pulse.animate().scaleX(1f).scaleY(1f).alpha(0f).setDuration(320).start();
        float sx = Math.signum(cursor.getScaleX()) == 0 ? 1 : Math.signum(cursor.getScaleX());
        float sy = Math.signum(cursor.getScaleY()) == 0 ? 1 : Math.signum(cursor.getScaleY());
        cursor.setScaleX(sx * .82f);
        cursor.setScaleY(sy * .74f);
        cursor.animate().scaleX(sx).scaleY(sy).setDuration(190).setInterpolator(new OvershootInterpolator(2f)).start();
        main.postDelayed(fade, IDLE_MS);
    }

    /** Follows a swipe or drag from where it is to (x, y) over [ms]. */
    void drag(float x, float y, long ms) {
        if (!ensure()) return;
        main.removeCallbacks(fade);
        cursor.animate().cancel();
        flip(x, y);
        cursor.animate().alpha(1f).translationX(x - tipX).translationY(y - tipY).setDuration(Math.max(50, ms))
                .setInterpolator(new android.view.animation.LinearInterpolator()).withEndAction(() -> main.postDelayed(fade, IDLE_MS)).start();
    }

    /** Near the right or bottom edge the cursor points the other way so it stays on screen. */
    private void flip(float x, float y) {
        int w = ctx.getResources().getDisplayMetrics().widthPixels, h = ctx.getResources().getDisplayMetrics().heightPixels;
        cursor.setScaleX(x + 41 * d > w ? -1f : 1f);
        cursor.setScaleY(y + 41 * d > h ? -1f : 1f);
    }

    private void fadeOut() {
        if (cursor == null) return;
        cursor.animate().alpha(0f).setDuration(400).start();
    }

    void hide() {
        main.removeCallbacks(fade);
        if (layer == null) return;
        try { wm.removeView(layer); } catch (Exception ignored) { }
        layer = null; cursor = null; pulse = null; placed = false;
    }
}
