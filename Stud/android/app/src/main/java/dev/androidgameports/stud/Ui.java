package dev.androidgameports.stud;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CompoundButton;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

/** Builds Stud's controls in code: the same few pieces on every page. */
public final class Ui {
    private Ui() {}

    public static float dp(Context c, float v) {
        return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.getResources().getDisplayMetrics());
    }

    public static int px(Context c, float v) {
        return Math.round(dp(c, v));
    }

    public static TextView text(Context c, CharSequence s, float sp, int color) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setTypeface(Theme.sans(c));
        t.setLineSpacing(0, 1.1f);
        return t;
    }

    public static TextView bold(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, color);
        t.setTypeface(Theme.sansBold(c));
        return t;
    }

    /** Stud's button: an optional icon, then the label, centred. */
    public static Button button(Context c, CharSequence label, int iconRes, boolean primary) {
        Button b = new Button(c);
        b.setText(label);
        b.setAllCaps(false);
        b.setTypeface(Theme.sans(c));
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        b.setTextColor(Theme.buttonText(c));
        b.setBackground(Theme.button(c, primary));
        b.setStateListAnimator(null);
        b.setGravity(Gravity.CENTER);
        int h = px(c, 14);
        b.setPadding(h, px(c, 10), h + px(c, 3), px(c, 10) + px(c, 3));
        b.setMinHeight(px(c, 52));
        if (iconRes != 0) {
            android.graphics.drawable.Drawable d = c.getDrawable(iconRes);
            int s = px(c, 30);
            d.setBounds(0, 0, s, s);
            b.setCompoundDrawables(d, null, null, null);
            b.setCompoundDrawablePadding(px(c, 10));
        }
        return b;
    }

    /** A square icon button (Discord, release notes...). */
    public static ImageView iconButton(Context c, int iconRes, CharSequence description) {
        ImageView v = new ImageView(c);
        v.setImageResource(iconRes);
        v.setColorFilter(Theme.TEXT);
        v.setContentDescription(description);
        v.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        int p = px(c, 10);
        v.setPadding(p, p, p + px(c, 3), p + px(c, 3));
        v.setBackground(Theme.button(c, false));
        v.setClickable(true);
        v.setFocusable(true);
        return v;
    }

    /** A card of rows with kLine between them, like Stud's settings groups. */
    public static LinearLayout card(Context c) {
        LinearLayout card = new LinearLayout(c);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(new Theme.BoxDrawable(c, Theme.CARD, Theme.LINE, 4));
        card.setPadding(0, 0, px(c, 4), px(c, 4));
        card.setShowDividers(LinearLayout.SHOW_DIVIDER_MIDDLE);
        GradientDrawable line = new GradientDrawable();
        line.setColor(Theme.LINE);
        line.setSize(1, Math.max(1, px(c, 1)));
        card.setDividerDrawable(line);
        return card;
    }

    /** A row: heading, optional subtitle, and a control on the right. */
    public static LinearLayout row(Context c, CharSequence heading, CharSequence subtitle, View control) {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(px(c, 58));
        row.setPadding(px(c, 16), px(c, 10), px(c, 14), px(c, 10));
        LinearLayout words = new LinearLayout(c);
        words.setOrientation(LinearLayout.VERTICAL);
        words.addView(text(c, heading, 15, Theme.TEXT));
        if (!TextUtils.isEmpty(subtitle)) {
            TextView s = text(c, subtitle, 12.5f, Theme.MUTED);
            s.setPadding(0, px(c, 2), 0, 0);
            words.addView(s);
        }
        row.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        if (control != null) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.leftMargin = px(c, 12);
            row.addView(control, lp);
        }
        return row;
    }

    /** A row with its control under the heading, for wide controls (swatches, choices). */
    public static LinearLayout stackedRow(Context c, CharSequence heading, View control) {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.VERTICAL);
        row.setPadding(px(c, 16), px(c, 12), px(c, 14), px(c, 14));
        row.addView(text(c, heading, 15, Theme.TEXT));
        LinearLayout.LayoutParams lp = wide();
        lp.topMargin = px(c, 10);
        row.addView(control, lp);
        return row;
    }

    /** Stud's switch: a square track, the accent when on. */
    public static Switch toggle(Context c, boolean on, CompoundButton.OnCheckedChangeListener listener) {
        Switch s = new Switch(c);
        s.setChecked(on);
        int accent = Theme.accent(c);
        int[][] states = {{android.R.attr.state_checked}, {}};
        s.setThumbTintList(new android.content.res.ColorStateList(states, new int[] {accent, Theme.MUTED}));
        s.setTrackTintList(new android.content.res.ColorStateList(states,
                new int[] {(accent & 0x00ffffff) | 0x66000000, Theme.FIELD}));
        s.setOnCheckedChangeListener(listener);
        return s;
    }

    public static TextView section(Context c, CharSequence title) {
        TextView t = bold(c, title, 13, Theme.SECONDARY);
        t.setAllCaps(true);
        t.setLetterSpacing(0.06f);
        t.setPadding(px(c, 2), px(c, 18), 0, px(c, 8));
        return t;
    }

    public static LinearLayout.LayoutParams wide() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    public static LinearLayout.LayoutParams wide(Context c, int topDp) {
        LinearLayout.LayoutParams lp = wide();
        lp.topMargin = px(c, topDp);
        return lp;
    }

    public static void openUrl(Context c, String url) {
        try {
            c.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (ActivityNotFoundException e) {
            toast(c, url);
        }
    }

    public static void toast(Context c, CharSequence s) {
        Toast.makeText(c.getApplicationContext(), s, Toast.LENGTH_LONG).show();
    }

    /** Stud's title bar: the cube, the title in JetBrains Mono, and a back button on inner pages. */
    public static View titleBar(StudActivity a, CharSequence title, boolean back) {
        FrameLayout bar = new FrameLayout(a);
        bar.setBackground(new ColorDrawable(Theme.BAR));
        int h = px(a, 52);
        ImageView left = new ImageView(a);
        if (back) {
            left.setImageResource(R.drawable.ic_back);
            left.setColorFilter(Theme.TEXT);
            left.setContentDescription(a.getString(R.string.back));
            left.setOnClickListener(v -> a.finish());
            left.setBackgroundResource(android.R.drawable.list_selector_background);
        } else {
            left.setImageResource(R.mipmap.ic_launcher);
        }
        int p = px(a, back ? 14 : 12);
        left.setPadding(p, p, p, p);
        bar.addView(left, new FrameLayout.LayoutParams(h, h, Gravity.START | Gravity.CENTER_VERTICAL));
        TextView t = new TextView(a);
        t.setText(title);
        t.setTypeface(Theme.mono(a));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        t.setTextColor(Theme.accent(a));
        t.setSingleLine(true);
        t.setEllipsize(TextUtils.TruncateAt.END);
        FrameLayout.LayoutParams tl = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        tl.leftMargin = tl.rightMargin = h;
        bar.addView(t, tl);
        bar.setMinimumHeight(h);
        return bar;
    }
}
