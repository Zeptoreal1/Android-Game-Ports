package io.chatfusion.flutter;

import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.text.InputType;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.ArrayList;

/**
 * A floating Chat Fusion bubble that stays over every app while phone control is on.
 * Tap it to talk to the current chat without leaving the app you are in: with "Share
 * screen" ticked, each message carries a fresh screenshot of what is under the bubble.
 * It also owns the cursor (TapCursor) that shows where ChatGPT taps or swipes.
 */
final class OverlayBubble {
    private final PhoneControlService svc;
    private WindowManager wm;
    private float d;
    private View bubble;
    private WindowManager.LayoutParams bubbleLp;
    private LinearLayout panel;
    private TextView reply, status;
    private EditText input;
    private CheckBox share, live;
    private TextView micBtn;
    private SpeechRecognizer recognizer;
    private boolean listening;
    /** The on-screen cursor that shows where ChatGPT taps (see TapCursor). */
    final TapCursor cursor;
    /**
     * What the person chose in this session, kept outside the panel so reopening it does not
     * reset it. Screen sharing starts off until they tick it; it is never assumed.
     */
    private boolean shareConsent = false, liveConsent = false;
    /** Text typed in the panel; kept until the app confirms it took the message. */
    private String draft = "";
    private String pendingText;
    private final Runnable notDelivered = () -> {
        if (pendingText == null) return;
        draft = pendingText;
        pendingText = null;
        if (input != null && input.getText().length() == 0) input.setText(draft);
        if (status != null) status.setText("Not delivered. Open Chat Fusion, then tap Send again.");
    };

    OverlayBubble(PhoneControlService svc) {
        this.svc = svc; // the service is not attached yet here; see init()
        this.cursor = new TapCursor(svc);
    }

    private void init() {
        if (wm != null) return;
        wm = (WindowManager) svc.getSystemService(Context.WINDOW_SERVICE);
        d = svc.getResources().getDisplayMetrics().density;
    }

    boolean isShown() { return bubble != null; }

    // ---- bubble --------------------------------------------------------------------

    void show() {
        init();
        if (bubble != null) return;
        TextView b = new TextView(svc);
        b.setText("✦");
        b.setTextSize(22);
        b.setTextColor(Color.parseColor("#181818"));
        b.setGravity(Gravity.CENTER);
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(Color.parseColor("#b0cbed"));
        bg.setStroke((int) (2 * d), Color.parseColor("#262725"));
        b.setBackground(bg);
        b.setElevation(8 * d);
        bubbleLp = overlayParams((int) (54 * d), (int) (54 * d), false);
        bubbleLp.gravity = Gravity.TOP | Gravity.START;
        bubbleLp.x = svc.getResources().getDisplayMetrics().widthPixels - (int) (66 * d);
        bubbleLp.y = (int) (260 * d);
        b.setOnTouchListener(new View.OnTouchListener() {
            float sx, sy; int ox, oy; boolean moved;
            @Override public boolean onTouch(View v, MotionEvent e) {
                switch (e.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN: sx = e.getRawX(); sy = e.getRawY(); ox = bubbleLp.x; oy = bubbleLp.y; moved = false; return true;
                    case MotionEvent.ACTION_MOVE:
                        if (Math.abs(e.getRawX() - sx) + Math.abs(e.getRawY() - sy) > 12 * d) moved = true;
                        bubbleLp.x = ox + (int) (e.getRawX() - sx); bubbleLp.y = oy + (int) (e.getRawY() - sy);
                        try { wm.updateViewLayout(bubble, bubbleLp); } catch (Exception ignored) { }
                        return true;
                    case MotionEvent.ACTION_UP: if (!moved) togglePanel(); return true;
                }
                return false;
            }
        });
        bubble = b;
        try { wm.addView(bubble, bubbleLp); } catch (Exception e) { bubble = null; }
    }

    void hide() {
        cursor.hide();
        stopListening();
        if (panel != null) { try { wm.removeView(panel); } catch (Exception ignored) { } panel = null; }
        if (bubble != null) { try { wm.removeView(bubble); } catch (Exception ignored) { } bubble = null; }
    }

    /** Hidden while screenshots are taken and gestures land, so neither hits the bubble. */
    void setVisible(boolean v) {
        int vis = v ? View.VISIBLE : View.INVISIBLE;
        if (bubble != null) bubble.setVisibility(vis);
        if (panel != null) panel.setVisibility(vis);
    }

    // ---- panel ---------------------------------------------------------------------

    private void togglePanel() {
        if (panel != null) { collapse(); return; }
        LinearLayout p = new LinearLayout(svc);
        p.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.parseColor("#F2262725"));
        bg.setCornerRadius(18 * d);
        bg.setStroke((int) d, Color.parseColor("#3d5068"));
        p.setBackground(bg);
        p.setPadding((int) (14 * d), (int) (10 * d), (int) (10 * d), (int) (10 * d));

        LinearLayout head = row();
        TextView title = text("Chat Fusion", 15, "#eceeeb");
        head.addView(title, new LinearLayout.LayoutParams(0, -2, 1));
        head.addView(button("Open app", "#b0cbed", v -> { collapse(); if (MainActivity.current != null) MainActivity.current.bringToFront(); else svc.openApp(svc.getPackageName()); }));
        head.addView(button("✕", "#8f9488", v -> collapse()));
        p.addView(head);

        status = text("", 12, "#8f9488");
        p.addView(status);
        ScrollView sv = new ScrollView(svc);
        reply = text(lastReply, 14, "#eceeeb");
        reply.setTextIsSelectable(true);
        sv.addView(reply);
        p.addView(sv, new LinearLayout.LayoutParams(-1, (int) (180 * d)));

        LinearLayout opts = row();
        share = check("Share screen", shareConsent);
        live = check("Live voice", liveConsent);
        share.setOnCheckedChangeListener((b, on) -> shareConsent = on);
        live.setOnCheckedChangeListener((b, on) -> liveConsent = on);
        opts.addView(share); opts.addView(live);
        p.addView(opts);

        LinearLayout in = row();
        input = new EditText(svc);
        input.setHint("Ask about this screen…");
        input.setHintTextColor(Color.parseColor("#8f9488"));
        input.setTextColor(Color.parseColor("#eceeeb"));
        input.setTextSize(15);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        input.setImeOptions(EditorInfo.IME_ACTION_SEND);
        input.setOnEditorActionListener((v, id, ev) -> { send(); return true; });
        input.setText(draft);
        input.addTextChangedListener(new android.text.TextWatcher() {
            @Override public void beforeTextChanged(CharSequence c, int a, int b, int e) { }
            @Override public void onTextChanged(CharSequence c, int a, int b, int e) { }
            @Override public void afterTextChanged(android.text.Editable e) { draft = e.toString(); }
        });
        in.addView(input, new LinearLayout.LayoutParams(0, -2, 1));
        micBtn = button("🎤", "#eceeeb", v -> { if (listening) stopListening(); else listen(); });
        in.addView(micBtn);
        in.addView(button("Send", "#b0cbed", v -> send()));
        p.addView(in);

        WindowManager.LayoutParams lp = overlayParams(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT, true);
        lp.gravity = Gravity.BOTTOM;
        lp.horizontalMargin = 0.02f;
        lp.verticalMargin = 0.02f;
        lp.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE;
        panel = p;
        try { wm.addView(panel, lp); } catch (Exception e) { panel = null; }
    }

    private void collapse() {
        stopListening();
        if (panel != null) { try { wm.removeView(panel); } catch (Exception ignored) { } panel = null; }
    }

    private String lastReply = "Ask anything. With Share screen on, ChatGPT gets a screenshot of the app under this bubble.";

    void setReply(String text, String state) {
        svc.runOnMain(() -> {
            if ("received".equals(state)) {
                // The app has the message: now the draft can go.
                svc.cancelOnMain(notDelivered);
                pendingText = null;
                draft = "";
                if (status != null) status.setText("Sent — ChatGPT is working…");
                return;
            }
            if (text != null) lastReply = text;
            if (reply != null && text != null) reply.setText(text);
            if (status != null) status.setText(state == null ? "" : state);
            if (panel == null && text != null && !text.isEmpty() && bubble != null) togglePanel();
            if (text != null && live != null && live.isChecked() && "done".equals(state)) {
                // Live voice: the app speaks the reply, then the bubble listens again.
                if (MainActivity.current != null) MainActivity.current.speak(text, this::listenSoon);
                else listenSoon();
            }
        });
    }

    private void listenSoon() { svc.runOnMain(() -> { if (panel != null && live != null && live.isChecked()) listen(); }); }

    private void send() {
        if (input == null) return;
        String t = input.getText().toString().trim();
        if (t.isEmpty()) return;
        if (pendingText != null) return; // one message at a time until the app confirms it
        pendingText = t;
        input.setText("");
        final boolean withShot = share != null && share.isChecked();
        status.setText(withShot ? "Taking a screenshot…" : "Sending…");
        setVisible(false);
        Runnable go = () -> {
            if (!withShot) { setVisible(true); emitSend(t, null); return; }
            svc.screenshot(json -> svc.runOnMain(() -> { setVisible(true); emitSend(t, json); }));
        };
        svc.runOnMainDelayed(go, 250);
    }

    private void emitSend(String text, String shotJson) {
        try {
            JSONObject o = new JSONObject().put("text", text).put("live", live != null && live.isChecked());
            if (shotJson != null) o.put("shot", new JSONObject(shotJson));
            if (MainActivity.current != null) {
                MainActivity.current.emit("overlaySend", o.toString());
                if (status != null) status.setText("Sending…");
                // No confirmation within 8 s: the text comes back to the box.
                svc.runOnMainDelayed(notDelivered, 8000);
            } else {
                svc.runOnMain(notDelivered);
            }
        } catch (Exception e) {
            svc.runOnMain(notDelivered);
            if (status != null) status.setText(String.valueOf(e.getMessage()));
        }
    }

    // ---- voice ---------------------------------------------------------------------

    private void listen() {
        if (!SpeechRecognizer.isRecognitionAvailable(svc)) { if (status != null) status.setText("No speech recognition on this phone"); return; }
        if (svc.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            if (status != null) status.setText("Allow the microphone in Chat Fusion first (tap the mic in the app)");
            return;
        }
        stopListening();
        recognizer = SpeechRecognizer.createSpeechRecognizer(svc);
        recognizer.setRecognitionListener(new RecognitionListener() {
            @Override public void onReadyForSpeech(Bundle b) { if (status != null) status.setText("Listening…"); }
            @Override public void onBeginningOfSpeech() { }
            @Override public void onRmsChanged(float v) { }
            @Override public void onBufferReceived(byte[] b) { }
            @Override public void onEndOfSpeech() { if (status != null) status.setText("…"); }
            @Override public void onError(int e) { listening = false; if (micBtn != null) micBtn.setText("🎤"); if (status != null) status.setText(e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT ? "Didn't catch that" : "Mic error " + e); }
            @Override public void onResults(Bundle b) {
                listening = false;
                if (micBtn != null) micBtn.setText("🎤");
                ArrayList<String> r = b.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
                if (r == null || r.isEmpty() || input == null) return;
                input.setText(r.get(0));
                send();
            }
            @Override public void onPartialResults(Bundle b) {
                ArrayList<String> r = b.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
                if (r != null && !r.isEmpty() && input != null) input.setText(r.get(0));
            }
            @Override public void onEvent(int t, Bundle b) { }
        });
        Intent i = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
        i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
        i.putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true);
        listening = true;
        if (micBtn != null) micBtn.setText("■");
        recognizer.startListening(i);
    }

    private void stopListening() {
        listening = false;
        if (micBtn != null) micBtn.setText("🎤");
        if (recognizer != null) { try { recognizer.destroy(); } catch (Exception ignored) { } recognizer = null; }
    }

    // ---- helpers -------------------------------------------------------------------

    private WindowManager.LayoutParams overlayParams(int w, int h, boolean focusable) {
        int flags = WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL;
        if (!focusable) flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
        return new WindowManager.LayoutParams(w, h, WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, flags, PixelFormat.TRANSLUCENT);
    }

    private LinearLayout row() { LinearLayout r = new LinearLayout(svc); r.setGravity(Gravity.CENTER_VERTICAL); return r; }

    private TextView text(String s, float size, String color) {
        TextView t = new TextView(svc);
        t.setText(s); t.setTextSize(size); t.setTextColor(Color.parseColor(color));
        t.setPadding(0, (int) (3 * d), 0, (int) (3 * d));
        return t;
    }

    private CheckBox check(String label, boolean on) {
        CheckBox c = new CheckBox(svc);
        c.setText(label); c.setChecked(on); c.setTextColor(Color.parseColor("#b5b7b3")); c.setTextSize(13);
        return c;
    }

    private TextView button(String label, String color, View.OnClickListener l) {
        TextView b = new TextView(svc);
        b.setText(label); b.setTextColor(Color.parseColor(color)); b.setTextSize(14);
        b.setPadding((int) (10 * d), (int) (8 * d), (int) (10 * d), (int) (8 * d));
        b.setOnClickListener(l);
        return b;
    }
}
