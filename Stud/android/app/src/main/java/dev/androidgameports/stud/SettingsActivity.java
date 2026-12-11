package dev.androidgameports.stud;

import android.app.AlertDialog;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.method.LinkMovementMethod;
import android.text.Html;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.File;

/**
 * Stud's settings window (ui/src/settings_window.cpp) with the tabs that apply
 * on Android. The rest are listed under About, with why.
 */
public class SettingsActivity extends StudActivity {
    static final String EXTRA_TAB = "tab";
    private static final int[] TABS = {R.string.general, R.string.themes, R.string.history, R.string.roblox,
            R.string.about};

    private int tab;
    private LinearLayout content;
    private LinearLayout tabBar;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        tab = state != null ? state.getInt(EXTRA_TAB) : getIntent().getIntExtra(EXTRA_TAB, 0);
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);

        tabBar = new LinearLayout(this);
        tabBar.setPadding(Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 4));
        HorizontalScrollView tabs = new HorizontalScrollView(this);
        tabs.setHorizontalScrollBarEnabled(false);
        tabs.addView(tabBar);
        page.addView(tabs, Ui.wide());

        content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(Ui.px(this, 16), 0, Ui.px(this, 16), Ui.px(this, 24));
        ScrollView scroll = new ScrollView(this);
        scroll.addView(content);
        page.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1));
        setPage(getString(R.string.app_name) + " " + getString(R.string.settings), true, page);
        show(tab);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putInt(EXTRA_TAB, tab);
    }

    /** Stud's sidebar entry: kRaised, an accent bar on the left when selected. */
    private TextView tabButton(int i) {
        TextView t = Ui.text(this, getString(TABS[i]), 15, i == tab ? Theme.TEXT : Theme.SECONDARY);
        t.setPadding(Ui.px(this, 16), Ui.px(this, 9), Ui.px(this, 16), Ui.px(this, 9));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(i == tab ? ((Theme.accent(this) & 0x00ffffff) | 0x1a000000) : Theme.RAISED);
        bg.setStroke(Ui.px(this, 1), i == tab ? Theme.accent(this) : Theme.LINE);
        bg.setCornerRadius(Theme.radius(this));
        t.setBackground(bg);
        t.setOnClickListener(v -> show(i));
        return t;
    }

    private void show(int i) {
        tab = i;
        tabBar.removeAllViews();
        for (int j = 0; j < TABS.length; j++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.rightMargin = Ui.px(this, 8);
            tabBar.addView(tabButton(j), lp);
        }
        content.removeAllViews();
        switch (TABS[i] == R.string.general ? 0 : TABS[i] == R.string.themes ? 1 : TABS[i] == R.string.history ? 2
                : TABS[i] == R.string.roblox ? 3 : 4) {
            case 0: general(); break;
            case 1: themes(); break;
            case 2: history(); break;
            case 3: roblox(); break;
            default: about(); break;
        }
    }

    private void addCard(LinearLayout card) {
        content.addView(card, Ui.wide(this, 12));
    }

    // General

    private static final String[][] LANGUAGES = {{"system", null}, {"en", "English"},
            {"pt-BR", "Português (Brasil)"}, {"ru", "Русский"}, {"uk", "Українська"}};

    private String languageName(String code) {
        for (String[] l : LANGUAGES) if (l[0].equals(code)) return l[1] == null ? getString(R.string.system_language) : l[1];
        return code;
    }

    private void general() {
        Settings s = Settings.of(this);
        LinearLayout card = Ui.card(this);
        Button lang = Ui.button(this, languageName(s.language()), 0, false);
        lang.setTextSize(14);
        lang.setOnClickListener(v -> {
            String[] names = new String[LANGUAGES.length];
            for (int i = 0; i < names.length; i++) names[i] = languageName(LANGUAGES[i][0]);
            new AlertDialog.Builder(this).setTitle(R.string.language).setItems(names, (d, w) -> {
                s.setLanguage(LANGUAGES[w][0]);
                recreate();
            }).show();
        });
        card.addView(Ui.row(this, getString(R.string.language), null, lang));
        card.addView(Ui.row(this, getString(R.string.player_directly), null,
                Ui.toggle(this, s.playerDirectly(), (b, on) -> s.setPlayerDirectly(on))));
        addCard(card);

        LinearLayout data = Ui.card(this);
        Button clear = Ui.button(this, getString(R.string.clear), 0, false);
        clear.setTextSize(14);
        clear.setOnClickListener(v -> new AlertDialog.Builder(this).setTitle(R.string.studs_data)
                .setMessage(R.string.studs_data_android).setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.clear, (d, w) -> {
                    Joiner.history(this).clear();
                    deleteTree(new File(getCacheDir(), "icons"));
                    s.clear();
                    Ui.toast(this, getString(R.string.studs_data_cleared));
                    recreate();
                }).show());
        data.addView(Ui.row(this, getString(R.string.studs_data), getString(R.string.studs_data_android), clear));
        addCard(data);
    }

    private static void deleteTree(File f) {
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteTree(k);
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }

    // Themes

    private void themes() {
        Settings s = Settings.of(this);
        LinearLayout card = Ui.card(this);
        LinearLayout swatches = new LinearLayout(this);
        for (int colour : Theme.ACCENTS) {
            View sw = new View(this);
            GradientDrawable d = new GradientDrawable();
            d.setColor(colour);
            d.setCornerRadius(Theme.radius(this));
            d.setStroke(Ui.px(this, colour == s.accent() ? 3 : 1), colour == s.accent() ? Theme.TEXT : Theme.OUTLINE);
            sw.setBackground(d);
            sw.setOnClickListener(v -> {
                s.setAccent(colour);
                recreate();
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(Ui.px(this, 30), Ui.px(this, 30));
            lp.leftMargin = Ui.px(this, 6);
            swatches.addView(sw, lp);
        }
        LinearLayout accentRow = Ui.row(this, getString(R.string.accent), null, null);
        accentRow.setOrientation(LinearLayout.VERTICAL);
        accentRow.setGravity(Gravity.START);
        LinearLayout.LayoutParams sl = Ui.wide(this, 10);
        accentRow.addView(swatches, sl);
        card.addView(accentRow);
        card.addView(Ui.row(this, getString(R.string.grid), null, Ui.toggle(this, s.grid(), (b, on) -> {
            s.setGrid(on);
            recreate();
        })));
        LinearLayout radii = new LinearLayout(this);
        for (int r : new int[] {0, 4, 8, 12}) {
            TextView t = Ui.text(this, r + " dp", 13, r == s.radius() ? Theme.ON_ACCENT : Theme.TEXT);
            GradientDrawable d = new GradientDrawable();
            d.setColor(r == s.radius() ? Theme.accent(this) : Theme.RAISED);
            d.setStroke(Ui.px(this, 1), Theme.OUTLINE);
            d.setCornerRadius(Ui.dp(this, r));
            t.setBackground(d);
            t.setPadding(Ui.px(this, 10), Ui.px(this, 6), Ui.px(this, 10), Ui.px(this, 6));
            t.setOnClickListener(v -> {
                s.setRadius(r);
                recreate();
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.leftMargin = Ui.px(this, 6);
            radii.addView(t, lp);
        }
        LinearLayout radiusRow = Ui.row(this, getString(R.string.corner_radius), null, null);
        radiusRow.setOrientation(LinearLayout.VERTICAL);
        radiusRow.setGravity(Gravity.START);
        radiusRow.addView(radii, Ui.wide(this, 10));
        card.addView(radiusRow);
        addCard(card);
    }

    // History

    private void history() {
        Settings s = Settings.of(this);
        LinearLayout card = Ui.card(this);
        card.addView(Ui.row(this, getString(R.string.track_games), getString(R.string.track_games_android),
                Ui.toggle(this, s.historyGames(), (b, on) -> s.setHistoryGames(on))));
        card.addView(Ui.row(this, getString(R.string.track_servers), getString(R.string.track_servers_android),
                Ui.toggle(this, s.historyServers(), (b, on) -> s.setHistoryServers(on))));
        addCard(card);
        Button open = Ui.button(this, getString(R.string.history), R.drawable.ic_history, false);
        open.setOnClickListener(v -> startActivity(new android.content.Intent(this, HistoryActivity.class)));
        content.addView(open, Ui.wide(this, 14));
    }

    // Roblox

    private void roblox() {
        String version = RobloxClient.version(this);
        LinearLayout card = Ui.card(this);
        card.addView(Ui.row(this, getString(R.string.roblox_app), version != null
                ? getString(R.string.roblox_installed, version) : getString(R.string.roblox_not_installed), null));
        TextView about = Ui.text(this, getString(R.string.roblox_app_about), 13, Theme.MUTED);
        about.setPadding(Ui.px(this, 16), Ui.px(this, 12), Ui.px(this, 16), Ui.px(this, 12));
        card.addView(about);
        LinearLayout buttons = new LinearLayout(this);
        buttons.setPadding(Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 14));
        Button open = Ui.button(this, getString(R.string.open_roblox), 0, true);
        open.setOnClickListener(v -> RobloxClient.open(this));
        Button store = Ui.button(this, getString(R.string.google_play), 0, false);
        store.setOnClickListener(v -> RobloxClient.openStore(this));
        Button info = Ui.button(this, getString(R.string.app_info), 0, false);
        info.setEnabled(version != null);
        info.setOnClickListener(v -> RobloxClient.openAppInfo(this));
        for (Button b : new Button[] {open, store, info}) {
            b.setTextSize(14);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
            if (buttons.getChildCount() > 0) lp.leftMargin = Ui.px(this, 8);
            buttons.addView(b, lp);
        }
        card.addView(buttons);
        addCard(card);

        LinearLayout account = Ui.card(this);
        account.addView(Ui.row(this, getString(R.string.roblox_account), getString(R.string.roblox_account_about), null));
        addCard(account);
    }

    // About

    private void about() {
        LinearLayout head = new LinearLayout(this);
        head.setGravity(Gravity.CENTER_VERTICAL);
        ImageView cube = new ImageView(this);
        cube.setImageResource(R.drawable.stud_cube);
        head.addView(cube, new LinearLayout.LayoutParams(Ui.px(this, 72), Ui.px(this, 72)));
        LinearLayout words = new LinearLayout(this);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(Ui.px(this, 10), 0, 0, 0);
        words.addView(Ui.bold(this, getString(R.string.version, BuildConfig.VERSION_NAME), 17, Theme.TEXT));
        words.addView(Ui.text(this, getString(R.string.by, "CatPieLeaf"), 14, Theme.SECONDARY));
        words.addView(Ui.text(this, getString(R.string.unofficial_port, BuildConfig.STUD_VERSION), 12.5f, Theme.MUTED));
        head.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        content.addView(head, Ui.wide(this, 14));

        LinearLayout links = new LinearLayout(this);
        Button upstream = Ui.button(this, getString(R.string.upstream), R.drawable.ic_github, false);
        upstream.setOnClickListener(v -> Ui.openUrl(this, "https://github.com/CatPieLeaf/Stud"));
        Button source = Ui.button(this, getString(R.string.source_code), R.drawable.ic_github, false);
        source.setOnClickListener(v -> Ui.openUrl(this,
                "https://github.com/Zeptoreal1/Android-Game-Ports"));
        for (Button b : new Button[] {upstream, source}) {
            b.setTextSize(14);
            Drawables.tint(b, Theme.TEXT);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
            if (links.getChildCount() > 0) lp.leftMargin = Ui.px(this, 8);
            links.addView(b, lp);
        }
        content.addView(links, Ui.wide(this, 14));

        content.addView(Ui.section(this, getString(R.string.not_on_android)));
        LinearLayout missing = Ui.card(this);
        TextView intro = Ui.text(this, getString(R.string.not_on_android_intro) + "\n\n"
                + getString(R.string.not_on_android_list), 13.5f, Theme.SECONDARY);
        intro.setPadding(Ui.px(this, 16), Ui.px(this, 14), Ui.px(this, 16), Ui.px(this, 14));
        missing.addView(intro);
        content.addView(missing, Ui.wide());

        content.addView(Ui.section(this, getString(R.string.credits)));
        String[][] credits = {
                {"Stud", "https://github.com/CatPieLeaf/Stud", "CatPieLeaf. AGPL-3.0-or-later"},
                {"Komi's Manga", "https://github.com/komi-store/komi-store", getString(R.string.credit_theme)},
                {"Quadra's Grid", "https://github.com/QuadraHQ/Quadra-Legacy", getString(R.string.credit_theme)},
                {"Archivo", "https://github.com/Omnibus-Type/Archivo", getString(R.string.credit_archivo)},
                {"JetBrains Mono", "https://github.com/JetBrains/JetBrainsMono", getString(R.string.credit_mono)},
                {"Boblox Classic", "https://www.deviantart.com/ripoof/art/Roblox-Classic-FONT-880246616",
                        getString(R.string.credit_logo_font)},
                {"Simple Icons", "https://simpleicons.org", getString(R.string.credit_icons)},
        };
        StringBuilder html = new StringBuilder();
        for (String[] c : credits) {
            html.append("<p><a href=\"").append(c[1]).append("\">").append(Html.escapeHtml(c[0])).append("</a><br>")
                    .append(Html.escapeHtml(c[2])).append("</p>");
        }
        html.append("<p>").append(Html.escapeHtml(getString(R.string.port_credit))).append("</p>");
        content.addView(htmlCard(html.toString()), Ui.wide());

        content.addView(Ui.section(this, getString(R.string.licence)));
        content.addView(htmlCard("<p>" + Html.escapeHtml(getString(R.string.licence_text)) + "</p>"
                + "<p><a href=\"https://github.com/CatPieLeaf/Stud/blob/main/LICENSE\">LICENSE</a> &nbsp; "
                + "<a href=\"https://github.com/CatPieLeaf/Stud/blob/main/NOTICE.md\">NOTICE</a></p>"
                + "<p>Roblox is a trademark of Roblox Corporation. Stud is not affiliated with, endorsed by or "
                + "supported by Roblox Corporation.</p>"), Ui.wide());
    }

    private LinearLayout htmlCard(String html) {
        LinearLayout card = Ui.card(this);
        TextView t = Ui.text(this, Html.fromHtml(html, Html.FROM_HTML_MODE_COMPACT), 13.5f, Theme.SECONDARY);
        t.setLinkTextColor(Theme.accent(this));
        t.setMovementMethod(LinkMovementMethod.getInstance());
        t.setPadding(Ui.px(this, 16), Ui.px(this, 12), Ui.px(this, 16), Ui.px(this, 12));
        card.addView(t);
        return card;
    }

    /** Tints a button's icons: the GitHub logo is black in Stud's resources. */
    static final class Drawables {
        static void tint(Button b, int colour) {
            for (android.graphics.drawable.Drawable d : b.getCompoundDrawables()) {
                if (d != null) d.setTint(colour);
            }
        }
    }
}
