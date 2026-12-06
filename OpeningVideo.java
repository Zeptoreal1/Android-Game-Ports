package io.vsimpostor.mobile;

import android.app.Activity;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.graphics.Color;
import android.media.MediaPlayer;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.ViewGroup;
import android.widget.FrameLayout;

public final class OpeningVideo implements SurfaceHolder.Callback {
    private static volatile int status;
    private static volatile OpeningVideo active;
    private final Activity activity;
    private final FrameLayout overlay;
    private final SurfaceView video;
    private final String path;
    private MediaPlayer player;
    private boolean closed;
    private boolean prepared;
    private final Runnable watchdog = () -> { if (!prepared) finish(); };

    public static boolean play(Context context, String path) {
        if (!(context instanceof Activity) || active != null) return false;
        Activity activity = (Activity) context;
        if (activity.isFinishing()) return false;
        status = 1;
        activity.runOnUiThread(() -> {
            try {
                OpeningVideo session = new OpeningVideo(activity, path);
                active = session;
                activity.addContentView(session.overlay, new ViewGroup.LayoutParams(-1, -1));
                session.overlay.postDelayed(session.watchdog, 15000);
            } catch (RuntimeException ignored) {
                OpeningVideo old = active;
                if (old != null) old.finish(); else status = 2;
            }
        });
        return true;
    }

    public static boolean isDone() { return status == 2; }

    private OpeningVideo(Activity activity, String path) {
        this.activity = activity;
        this.path = path;
        overlay = new FrameLayout(activity);
        overlay.setBackgroundColor(Color.BLACK);
        overlay.setClickable(true);
        overlay.setOnTouchListener((v, e) -> {
            if (e.getActionMasked() == MotionEvent.ACTION_UP) { v.performClick(); finish(); }
            return true;
        });
        video = new SurfaceView(activity);
        video.setZOrderMediaOverlay(true);
        video.getHolder().addCallback(this);
        overlay.addView(video, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {
        if (closed || player != null) return;
        try (AssetFileDescriptor fd = activity.getAssets().openFd(path)) {
            player = new MediaPlayer();
            player.setDisplay(holder);
            player.setDataSource(fd.getFileDescriptor(), fd.getStartOffset(), fd.getLength());
            player.setOnCompletionListener(p -> finish());
            player.setOnErrorListener((p, what, extra) -> { finish(); return true; });
            player.setOnPreparedListener(p -> {
                if (closed) return;
                int w = p.getVideoWidth(), h = p.getVideoHeight();
                int vw = overlay.getWidth(), vh = overlay.getHeight();
                if (w > 0 && h > 0 && vw > 0 && vh > 0) {
                    float ratio = Math.min((float)vw / w, (float)vh / h);
                    video.setLayoutParams(new FrameLayout.LayoutParams(
                        Math.max(1, Math.round(w * ratio)), Math.max(1, Math.round(h * ratio)), Gravity.CENTER));
                }
                prepared = true;
                overlay.removeCallbacks(watchdog);
                try { p.start(); } catch (IllegalStateException ignored) { finish(); }
            });
            player.prepareAsync();
        } catch (Exception ignored) { finish(); }
    }

    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}
    @Override public void surfaceDestroyed(SurfaceHolder holder) { if (!closed) finish(); }

    private void finish() {
        if (closed) return;
        closed = true;
        overlay.removeCallbacks(watchdog);
        video.getHolder().removeCallback(this);
        if (player != null) {
            player.setOnPreparedListener(null);
            player.setOnCompletionListener(null);
            player.setOnErrorListener(null);
            player.release();
            player = null;
        }
        if (overlay.getParent() instanceof ViewGroup)
            ((ViewGroup)overlay.getParent()).removeView(overlay);
        if (active == this) active = null;
        status = 2;
    }
}
