package dev.androidgameports.stud;

import android.app.Activity;
import android.content.Context;
import android.content.res.Configuration;
import android.os.Bundle;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.FrameLayout;
import android.widget.LinearLayout;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.util.Locale;

/** Every Stud page: its language, the grid page and the title bar. */
public abstract class StudActivity extends Activity {
    @Override
    protected void attachBaseContext(Context base) {
        super.attachBaseContext(withLanguage(base));
    }

    static Context withLanguage(Context base) {
        String lang = Settings.of(base).language();
        if ("system".equals(lang)) return base;
        Locale locale = Locale.forLanguageTag(lang);
        Configuration conf = new Configuration(base.getResources().getConfiguration());
        conf.setLocale(locale);
        return base.createConfigurationContext(conf);
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Window w = getWindow();
        w.setStatusBarColor(Theme.BAR);
        w.setNavigationBarColor(Theme.WINDOW);
    }

    /**
     * Debug builds: `--es capture NAME --ei captureDelay MS` draws this page into
     * NAME.png in the app's external files folder, for README screenshots on
     * devices whose screen can't be captured from outside.
     */
    @Override
    protected void onResume() {
        super.onResume();
        String name = getIntent().getStringExtra("capture");
        if (!BuildConfig.DEBUG || name == null || !name.matches("[a-z0-9-]+")) return;
        int delay = getIntent().getIntExtra("captureDelay", 3000);
        getWindow().getDecorView().postDelayed(() -> capture(name), delay);
    }

    private void capture(String name) {
        View root = getWindow().getDecorView();
        if (root.getWidth() == 0 || root.isLayoutRequested()) {
            root.postDelayed(() -> capture(name), 500);  // a change still being laid out
            return;
        }
        Bitmap b = Bitmap.createBitmap(root.getWidth(), root.getHeight(), Bitmap.Config.ARGB_8888);
        root.draw(new Canvas(b));
        File f = new File(getExternalFilesDir(null), name + ".png");
        File tmp = new File(getExternalFilesDir(null), name + ".part");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            b.compress(Bitmap.CompressFormat.PNG, 100, out);
            out.getFD().sync();
            out.close();
            if (!tmp.renameTo(f)) throw new java.io.IOException("rename failed");
            Log.i(RobloxClient.TAG, "Captured " + f);
        } catch (java.io.IOException e) {
            Log.w(RobloxClient.TAG, "Capture failed: " + e);
        }
    }

    /** Puts `content` under Stud's title bar on the grid. */
    protected void setPage(CharSequence title, boolean back, View content) {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackground(new Theme.GridDrawable(this));
        root.addView(Ui.titleBar(this, title, back), new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        FrameLayout body = new FrameLayout(this);
        body.addView(content);
        root.addView(body, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1));
        setContentView(root);
    }
}
