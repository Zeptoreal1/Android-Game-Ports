package dev.androidgameports.stud;

import android.content.Intent;
import android.content.res.Configuration;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.Random;

/**
 * Stud's welcome page (ui/src/chooser.cpp): the logo, by-line and version, a
 * quote, and the way in. On Android, Roblox Player is the official Roblox app.
 */
public class MainActivity extends StudActivity {
    static final String EXTRA_STAY = "stay";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        // "Open Roblox Player directly": straight to Roblox, unless Stud's own pages asked for this one.
        if (state == null && Settings.of(this).playerDirectly() && !getIntent().getBooleanExtra(EXTRA_STAY, false)
                && Intent.ACTION_MAIN.equals(getIntent().getAction()) && RobloxClient.installed(this)) {
            RobloxClient.open(this);
            finish();
            return;
        }
        build();
    }

    @Override
    protected void onRestart() {
        super.onRestart();
        recreate();  // a language or theme change in Settings
    }

    private void build() {
        boolean wide = getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setGravity(Gravity.CENTER_HORIZONTAL);
        int pad = Ui.px(this, 24);
        page.setPadding(pad, Ui.px(this, 28), pad, pad);

        // The emblem: the cube and the title, overlapping a little as in Stud.
        LinearLayout emblem = new LinearLayout(this);
        emblem.setGravity(Gravity.CENTER);
        ImageView cube = new ImageView(this);
        cube.setImageResource(R.drawable.stud_cube);
        cube.setAdjustViewBounds(true);
        ImageView title = new ImageView(this);
        title.setImageResource(R.drawable.stud_title);
        title.setAdjustViewBounds(true);
        title.setContentDescription(getString(R.string.app_name));
        emblem.addView(cube, new LinearLayout.LayoutParams(Ui.px(this, 120), Ui.px(this, 120)));
        // Both pictures carry their glow as transparent margin, so they overlap by that much.
        LinearLayout.LayoutParams tl = new LinearLayout.LayoutParams(Ui.px(this, 214), ViewGroup.LayoutParams.WRAP_CONTENT);
        tl.leftMargin = -Ui.px(this, 34);
        emblem.addView(title, tl);

        // By CatPieLeaf, the version, Discord and release notes.
        LinearLayout about = new LinearLayout(this);
        about.setOrientation(LinearLayout.VERTICAL);
        about.setGravity(wide ? Gravity.END : Gravity.CENTER_HORIZONTAL);
        TextView by = Ui.text(this, getString(R.string.by, "CatPieLeaf"), 17, Theme.TEXT);
        TextView version = Ui.text(this, getString(R.string.version, BuildConfig.VERSION_NAME), 17, Theme.TEXT);
        TextView port = Ui.text(this, getString(R.string.android_port), 12.5f, Theme.MUTED);
        for (TextView t : new TextView[] {by, version, port}) {
            t.setGravity(wide ? Gravity.END : Gravity.CENTER_HORIZONTAL);
            about.addView(t);
        }
        LinearLayout links = new LinearLayout(this);
        links.setGravity(Gravity.CENTER);
        ImageView discord = Ui.iconButton(this, R.drawable.ic_discord, "Discord");
        discord.setOnClickListener(v -> Ui.openUrl(this, "https://discord.gg/6dmBTA4cJw"));
        ImageView notes = Ui.iconButton(this, R.drawable.ic_info, getString(R.string.release_notes));
        notes.setOnClickListener(v -> Ui.openUrl(this, "https://github.com/CatPieLeaf/Stud/releases/tag/"
                + BuildConfig.STUD_VERSION));
        int side = Ui.px(this, 48);
        LinearLayout.LayoutParams il = new LinearLayout.LayoutParams(side, side);
        il.leftMargin = Ui.px(this, 6);
        links.addView(discord, il);
        links.addView(notes, il);
        LinearLayout.LayoutParams ll = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        ll.topMargin = Ui.px(this, 10);
        about.addView(links, ll);

        if (wide) {
            LinearLayout top = new LinearLayout(this);
            top.setGravity(Gravity.CENTER_VERTICAL);
            top.addView(emblem);
            LinearLayout.LayoutParams al = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            al.leftMargin = Ui.px(this, 32);
            top.addView(about, al);
            page.addView(top);
        } else {
            page.addView(emblem);
            page.addView(about, Ui.wide(this, 18));
        }

        String[] quotes = getResources().getStringArray(R.array.quotes);
        TextView quote = Ui.text(this, quotes[new Random().nextInt(quotes.length)], 17, Theme.TEXT);
        quote.setTypeface(Theme.sansItalic(this));
        quote.setGravity(Gravity.CENTER);
        page.addView(quote, Ui.wide(this, 26));

        // The buttons, centred: Roblox Player across, then History and Settings.
        Button player = Ui.button(this, getString(R.string.roblox_player), R.drawable.studred, true);
        player.setOnClickListener(v -> openPlayer());
        LinearLayout.LayoutParams pl = Ui.wide(this, 26);
        page.addView(player, pl);

        LinearLayout pair = new LinearLayout(this);
        Button history = Ui.button(this, getString(R.string.history), R.drawable.ic_history, false);
        history.setOnClickListener(v -> startActivity(new Intent(this, HistoryActivity.class)));
        Button settings = Ui.button(this, getString(R.string.settings), R.drawable.ic_settings, false);
        settings.setOnClickListener(v -> startActivity(new Intent(this, SettingsActivity.class)));
        LinearLayout.LayoutParams half = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
        pair.addView(history, half);
        LinearLayout.LayoutParams half2 = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
        half2.leftMargin = Ui.px(this, 12);
        pair.addView(settings, half2);
        page.addView(pair, Ui.wide(this, 12));

        Button studio = Ui.button(this, getString(R.string.roblox_studio), R.drawable.studblu, false);
        studio.setAlpha(0.55f);
        studio.setOnClickListener(v -> Ui.toast(this, getString(R.string.studio_not_on_android)));
        page.addView(studio, Ui.wide(this, 12));

        String installed = RobloxClient.version(this);
        TextView status = Ui.text(this, installed != null ? getString(R.string.roblox_app) + ": "
                + getString(R.string.roblox_installed, installed) : getString(R.string.roblox_app) + ": "
                + getString(R.string.roblox_not_installed), 12.5f, Theme.MUTED);
        status.setGravity(Gravity.CENTER);
        page.addView(status, Ui.wide(this, 18));

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        LinearLayout centre = new LinearLayout(this);
        centre.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams cl = new LinearLayout.LayoutParams(Math.min(Ui.px(this, 460),
                getResources().getDisplayMetrics().widthPixels), ViewGroup.LayoutParams.WRAP_CONTENT);
        centre.addView(page, cl);
        scroll.addView(centre, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT));
        setPage(getString(R.string.app_name), false, scroll);
    }

    private void openPlayer() {
        if (!RobloxClient.installed(this)) {
            Ui.toast(this, getString(R.string.roblox_missing));
        }
        RobloxClient.open(this);
    }

}
