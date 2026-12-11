package dev.androidgameports.stud;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.StateListDrawable;

/**
 * Stud's grid theme (ui/src/theme.h, theme.cpp), drawn with Android's canvas
 * instead of Qt's: the same colours, the 32 px grid, square controls with a
 * hard 3 px shadow, and Archivo / JetBrains Mono.
 */
public final class Theme {
    private Theme() {}

    // theme.h
    public static final int WINDOW = 0xff10141b;
    public static final int VIEW = 0xff121820;
    public static final int CARD = 0xff18212c;
    public static final int RAISED = 0xff202b38;
    public static final int BAR = 0xff0c0e12;
    public static final int LINE = 0xff263343;
    public static final int OUTLINE = 0xff344458;
    public static final int TEXT = 0xffedf2f8;
    public static final int SECONDARY = 0xffacb9ca;
    public static final int MUTED = 0xff8493a7;
    public static final int ON_ACCENT = 0xff0c1829;
    public static final int SHADOW = 0xff000000;
    public static final int PANEL = 0xff151c25;
    // theme.cpp
    public static final int FIELD = 0xff090b0f;
    public static final int PRESSED = 0xff2b3340;
    public static final int DISABLED = 0xff5d6878;
    public static final int GRID_LINE = Color.argb(Math.round(0.09f * 255), 128, 158, 197);
    public static final int DEFAULT_ACCENT = 0xffa6c8ff;
    public static final int OUTDATED = 0xffd62f2f;

    /** Accent presets for the Themes page: Stud's own, then a few of the system-accent hues. */
    public static final int[] ACCENTS = {DEFAULT_ACCENT, 0xff8fe3c6, 0xffe2dc5c, 0xffd9a6ff, 0xffff9fc8, 0xffffb37a};

    private static Typeface sans, sansBold, sansItalic, mono;

    public static int accent(Context c) {
        return Settings.of(c).accent();
    }

    public static boolean grid(Context c) {
        return Settings.of(c).grid();
    }

    public static float radius(Context c) {
        return Ui.dp(c, Settings.of(c).radius());
    }

    public static Typeface sans(Context c) {
        load(c);
        return sans;
    }

    public static Typeface sansBold(Context c) {
        load(c);
        return sansBold;
    }

    public static Typeface sansItalic(Context c) {
        load(c);
        return sansItalic;
    }

    public static Typeface mono(Context c) {
        load(c);
        return mono;
    }

    private static synchronized void load(Context c) {
        if (sans != null) return;
        try {
            // Archivo.ttf is a variable font; Typeface.Builder picks its weights.
            sans = new Typeface.Builder(c.getAssets(), "fonts/Archivo.ttf").setFontVariationSettings("'wght' 400").build();
            sansBold = new Typeface.Builder(c.getAssets(), "fonts/Archivo.ttf").setFontVariationSettings("'wght' 700")
                    .setWeight(700).build();
            sansItalic = Typeface.create(sans, Typeface.ITALIC);
            mono = Typeface.createFromAsset(c.getAssets(), "fonts/JetBrainsMono.ttf");
        } catch (RuntimeException e) {
            sans = Typeface.SANS_SERIF;
            sansBold = Typeface.DEFAULT_BOLD;
            sansItalic = Typeface.create(Typeface.SANS_SERIF, Typeface.ITALIC);
            mono = Typeface.MONOSPACE;
        }
    }

    /** The page: kWindow with a one-pixel line every 32 px (grid_backdrop.rs). */
    public static final class GridDrawable extends Drawable {
        private final Paint line = new Paint();
        private final float cell;
        private final boolean grid;

        public GridDrawable(Context c) {
            cell = Ui.dp(c, 32);
            grid = grid(c);
            line.setColor(GRID_LINE);
            line.setStrokeWidth(Math.max(1f, Ui.dp(c, 1) * 0.75f));
        }

        @Override public void draw(Canvas canvas) {
            Rect b = getBounds();
            canvas.drawColor(WINDOW);
            if (!grid) return;
            for (float x = b.left; x < b.right; x += cell) canvas.drawLine(x, b.top, x, b.bottom, line);
            for (float y = b.top; y < b.bottom; y += cell) canvas.drawLine(b.left, y, b.right, y, line);
        }

        @Override public void setAlpha(int alpha) {}
        @Override public void setColorFilter(ColorFilter cf) {}
        @Override public int getOpacity() { return PixelFormat.OPAQUE; }
    }

    /** A filled box with a border, and Manga's hard square shadow when `shadow` > 0. */
    public static final class BoxDrawable extends Drawable {
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint border = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint shade = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float shadow, radius, stroke;

        public BoxDrawable(Context c, int fillColor, int borderColor, float shadowDp) {
            fill.setColor(fillColor);
            border.setColor(borderColor);
            border.setStyle(Paint.Style.STROKE);
            stroke = Ui.dp(c, 1);
            border.setStrokeWidth(stroke);
            shade.setColor(SHADOW);
            shadow = Ui.dp(c, shadowDp);
            radius = radius(c);
        }

        @Override public void draw(Canvas canvas) {
            Rect b = getBounds();
            RectF face = new RectF(b.left, b.top, b.right - shadow, b.bottom - shadow);
            if (shadow > 0) {
                RectF s = new RectF(face);
                s.offset(shadow, shadow);
                canvas.drawRoundRect(s, radius, radius, shade);
            }
            canvas.drawRoundRect(face, radius, radius, fill);
            face.inset(stroke / 2, stroke / 2);
            canvas.drawRoundRect(face, radius, radius, border);
        }

        @Override public void setAlpha(int alpha) {}
        @Override public void setColorFilter(ColorFilter cf) {}
        @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }

    /** Stud's push button: kRaised, kOutline, kPressed while held; `primary` borders it in the accent. */
    public static Drawable button(Context c, boolean primary) {
        int edge = primary ? accent(c) : OUTLINE;
        StateListDrawable s = new StateListDrawable();
        s.addState(new int[] {-android.R.attr.state_enabled}, new BoxDrawable(c, PANEL, LINE, 3));
        s.addState(new int[] {android.R.attr.state_pressed}, new BoxDrawable(c, PRESSED, accent(c), 3));
        s.addState(new int[] {android.R.attr.state_focused}, new BoxDrawable(c, RAISED, accent(c), 3));
        s.addState(new int[] {}, new BoxDrawable(c, RAISED, edge, 3));
        return s;
    }

    public static ColorStateList buttonText(Context c) {
        return new ColorStateList(new int[][] {{-android.R.attr.state_enabled}, {}}, new int[] {DISABLED, TEXT});
    }
}
