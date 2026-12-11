package dev.androidgameports.stud;

import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

/**
 * Where links come in: roblox.com game pages opened with Stud, text shared to
 * Stud, and home-screen game shortcuts. A small card shows what is happening.
 */
public class LinkActivity extends StudActivity {
    static final String EXTRA_TEXT = "text";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        String text = textOf(getIntent());
        LinearLayout card = Ui.card(this);
        card.setGravity(Gravity.CENTER_HORIZONTAL);
        card.setPadding(Ui.px(this, 22), Ui.px(this, 22), Ui.px(this, 26), Ui.px(this, 26));
        ProgressBar spin = new ProgressBar(this);
        spin.setIndeterminateTintList(android.content.res.ColorStateList.valueOf(Theme.accent(this)));
        TextView status = Ui.text(this, getString(R.string.opening_roblox), 15, Theme.TEXT);
        status.setGravity(Gravity.CENTER);
        Button close = Ui.button(this, getString(R.string.cancel), 0, false);
        close.setOnClickListener(v -> finish());
        card.addView(spin);
        card.addView(status, Ui.wide(this, 12));
        card.addView(close, Ui.wide(this, 16));
        FrameLayout root = new FrameLayout(this);
        root.setBackground(new Theme.GridDrawable(this));
        FrameLayout.LayoutParams cl = new FrameLayout.LayoutParams(Ui.px(this, 320),
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        root.addView(card, cl);
        setContentView(root);

        Joiner.join(this, text, new Joiner.Listener() {
            @Override public void status(String s) {
                status.setText(s);
            }

            @Override public void done(boolean ok, String s) {
                status.setText(s);
                spin.setVisibility(android.view.View.GONE);
                if (ok) new Handler(Looper.getMainLooper()).postDelayed(LinkActivity.this::finish, 600);
                else close.setText(R.string.back);
            }
        });
    }

    static String textOf(Intent i) {
        if (i == null) return null;
        if (i.hasExtra(EXTRA_TEXT)) return i.getStringExtra(EXTRA_TEXT);
        if (Intent.ACTION_SEND.equals(i.getAction())) return i.getStringExtra(Intent.EXTRA_TEXT);
        return i.getDataString();
    }
}
