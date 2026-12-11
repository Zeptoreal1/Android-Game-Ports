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
