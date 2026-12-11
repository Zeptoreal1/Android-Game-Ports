package dev.androidgameports.stud;

import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.Bitmap;
import android.graphics.drawable.Icon;
import android.os.Bundle;
import android.text.InputType;
import android.text.format.DateUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;

/** Stud's History tab as a page: games played through Stud, their servers, and a box to join by link or ID. */
public class HistoryActivity extends StudActivity {
    private LinearLayout list;
    private TextView joinStatus;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        int pad = Ui.px(this, 16);
        page.setPadding(pad, Ui.px(this, 4), pad, pad);

        page.addView(Ui.section(this, getString(R.string.join_box_title)));
        LinearLayout box = Ui.card(this);
        box.setPadding(Ui.px(this, 14), Ui.px(this, 14), Ui.px(this, 18), Ui.px(this, 16));
        LinearLayout line = new LinearLayout(this);
        line.setGravity(Gravity.CENTER_VERTICAL);
        EditText field = new EditText(this);
        field.setHint(R.string.join_box_hint);
        field.setHintTextColor(Theme.MUTED);
        field.setTextColor(Theme.TEXT);
        field.setTypeface(Theme.sans(this));
        field.setTextSize(15);
        field.setSingleLine(true);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setImeOptions(EditorInfo.IME_ACTION_GO);
        field.setBackground(new Theme.BoxDrawable(this, Theme.FIELD, Theme.OUTLINE, 0));
        field.setPadding(Ui.px(this, 12), Ui.px(this, 10), Ui.px(this, 12), Ui.px(this, 10));
        Button go = Ui.button(this, getString(R.string.join), 0, true);
        line.addView(field, new LinearLayout.LayoutParams(0, Ui.px(this, 48), 1));
        LinearLayout.LayoutParams gl = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                Ui.px(this, 52));
        gl.leftMargin = Ui.px(this, 10);
        line.addView(go, gl);
        box.addView(line);
        joinStatus = Ui.text(this, getString(R.string.join_box_help), 12.5f, Theme.MUTED);
        box.addView(joinStatus, Ui.wide(this, 10));
        page.addView(box, Ui.wide());
        Runnable join = () -> Joiner.join(this, field.getText().toString(), new Joiner.Listener() {
            @Override public void status(String s) {
                joinStatus.setTextColor(Theme.SECONDARY);
                joinStatus.setText(s);
            }

            @Override public void done(boolean ok, String s) {
                joinStatus.setTextColor(ok ? Theme.SECONDARY : Theme.OUTDATED);
                joinStatus.setText(s);
                if (ok) field.setText("");
                refresh();
            }
        });
        go.setOnClickListener(v -> join.run());
        field.setOnEditorActionListener((v, id, e) -> {
            if (id == EditorInfo.IME_ACTION_GO || (e != null && e.getKeyCode() == KeyEvent.KEYCODE_ENTER)) {
                join.run();
                return true;
            }
            return false;
        });

        page.addView(Ui.section(this, getString(R.string.history)));
        list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        page.addView(list, Ui.wide());

        Button clear = Ui.button(this, getString(R.string.clear_history), 0, false);
        clear.setOnClickListener(v -> new AlertDialog.Builder(this)
                .setTitle(R.string.clear_history)
                .setMessage(R.string.clear_history_question)
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.clear, (d, w) -> {
                    Joiner.history(this).clear();
                    refresh();
                }).show());
        page.addView(clear, Ui.wide(this, 18));

        ScrollView scroll = new ScrollView(this);
        scroll.addView(page);
        setPage(getString(R.string.history), true, scroll);
        refresh();
    }

    @Override
    protected void onResume() {
        super.onResume();
        refresh();
    }

    private void refresh() {
        if (list == null) return;
        list.removeAllViews();
        List<History.Entry> entries = Joiner.history(this).load();
        if (entries.isEmpty()) {
            TextView empty = Ui.text(this, getString(Settings.of(this).historyGames() ? R.string.no_history
                    : R.string.history_off), 14, Theme.MUTED);
            empty.setGravity(Gravity.CENTER);
            empty.setPadding(Ui.px(this, 12), Ui.px(this, 24), Ui.px(this, 12), Ui.px(this, 24));
            list.addView(empty, Ui.wide());
            return;
        }
        for (History.Entry e : entries) list.addView(entryCard(e), Ui.wide(this, list.getChildCount() == 0 ? 0 : 12));
    }

    private LinearLayout entryCard(History.Entry e) {
        LinearLayout card = Ui.card(this);
        LinearLayout head = new LinearLayout(this);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 8), Ui.px(this, 12));
        ImageView icon = new ImageView(this);
        icon.setImageResource(R.drawable.studred);
        icon.setBackgroundColor(Theme.RAISED);
        Icons.into(icon, e.icon, getCacheDir());
        head.addView(icon, new LinearLayout.LayoutParams(Ui.px(this, 56), Ui.px(this, 56)));
        LinearLayout words = new LinearLayout(this);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(Ui.px(this, 12), 0, Ui.px(this, 4), 0);
        TextView name = Ui.bold(this, e.name.isEmpty() ? getString(R.string.place_n, e.place) : e.name, 15.5f,
                Theme.TEXT);
        name.setMaxLines(2);
        words.addView(name);
        words.addView(Ui.text(this, getString(R.string.last_played, DateUtils.getRelativeTimeSpanString(
                e.lastPlayed * 1000, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS)), 12.5f, Theme.MUTED));
        head.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        ImageView more = new ImageView(this);
        more.setImageResource(android.R.drawable.ic_menu_more);
        more.setColorFilter(Theme.SECONDARY);
        more.setPadding(Ui.px(this, 8), Ui.px(this, 8), Ui.px(this, 8), Ui.px(this, 8));
        more.setOnClickListener(v -> {
            PopupMenu m = new PopupMenu(this, more);
            m.getMenu().add(0, 1, 0, R.string.add_shortcut);
            m.getMenu().add(0, 2, 1, R.string.remove);
            m.setOnMenuItemClickListener(item -> {
                if (item.getItemId() == 1) pinShortcut(e);
                else {
                    Joiner.history(this).remove(e.place);
                    refresh();
                }
                return true;
            });
            m.show();
        });
        head.addView(more, new LinearLayout.LayoutParams(Ui.px(this, 40), Ui.px(this, 40)));
        card.addView(head);

        LinearLayout actions = new LinearLayout(this);
        actions.setPadding(Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 12), Ui.px(this, 14));
        Button play = Ui.button(this, getString(R.string.join), 0, true);
        play.setOnClickListener(v -> open("roblox://placeId=" + e.place));
        actions.addView(play, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        if (!e.lastJob.isEmpty()) {
            Button rejoin = Ui.button(this, getString(R.string.rejoin_server), 0, false);
            rejoin.setOnClickListener(v -> open("roblox://placeId=" + e.place + "&gameInstanceId=" + e.lastJob));
            LinearLayout.LayoutParams rl = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
            rl.leftMargin = Ui.px(this, 10);
            actions.addView(rejoin, rl);
        }
        card.addView(actions);

        // Older servers: Stud's server rows, without the region Android can't see.
        for (int i = 1; i < Math.min(e.servers.size(), 4); i++) {
            History.Server s = e.servers.get(i);
            TextView go = Ui.text(this, getString(R.string.rejoin_server), 13, Theme.accent(this));
            go.setPadding(Ui.px(this, 8), Ui.px(this, 6), Ui.px(this, 8), Ui.px(this, 6));
            go.setOnClickListener(v -> open("roblox://placeId=" + e.place + "&gameInstanceId=" + s.job));
            String when = DateUtils.getRelativeTimeSpanString(s.joined * 1000, System.currentTimeMillis(),
                    DateUtils.MINUTE_IN_MILLIS).toString();
            card.addView(Ui.row(this, getString(R.string.server_n, s.job.length() > 8 ? s.job.substring(0, 8) : s.job),
                    when, go));
        }
        return card;
    }

    private void open(String link) {
        Joiner.join(this, link, new Joiner.Listener() {
            @Override public void status(String s) {}

            @Override public void done(boolean ok, String s) {
                if (!ok) Ui.toast(HistoryActivity.this, s);
                refresh();
            }
        });
    }

    private void pinShortcut(History.Entry e) {
        ShortcutManager sm = getSystemService(ShortcutManager.class);
        if (sm == null || !sm.isRequestPinShortcutSupported()) {
            Ui.toast(this, getString(R.string.shortcut_unsupported));
            return;
        }
        new Thread(() -> {
            Bitmap b = Icons.load(e.icon, getCacheDir());
            Icon icon = b != null ? Icon.createWithBitmap(b) : Icon.createWithResource(this, R.mipmap.ic_launcher);
            Intent launch = new Intent(Intent.ACTION_VIEW, null, this, LinkActivity.class)
                    .putExtra(LinkActivity.EXTRA_TEXT, "roblox://placeId=" + e.place);
            String label = e.name.isEmpty() ? getString(R.string.place_n, e.place) : e.name;
            ShortcutInfo info = new ShortcutInfo.Builder(this, "place-" + e.place)
                    .setShortLabel(label.length() > 24 ? label.substring(0, 24) : label)
                    .setLongLabel(label)
                    .setIcon(icon)
                    .setIntent(launch)
                    .build();
            runOnUiThread(() -> sm.requestPinShortcut(info, null));
        }).start();
    }
}
