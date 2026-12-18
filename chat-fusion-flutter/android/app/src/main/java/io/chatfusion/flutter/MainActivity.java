package io.chatfusion.flutter;

import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.webkit.CookieManager;

import androidx.annotation.NonNull;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * Hosts the Flutter UI and the native side of Chat Fusion: the same NativeBridge, phone control
 * (accessibility), Shizuku, MCP server, Termux tunnel, persistent mode and voice as the web-view
 * app. Dart calls NativeBridge methods by name over "chatfusion/native"; asynchronous results
 * come back as "reply" and native events as "event" on the same channel.
 */
public class MainActivity extends FlutterActivity {
    static MainActivity current;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService pool = Executors.newCachedThreadPool();
    private MethodChannel channel;
    private NativeBridge bridge;

    @Override
    protected void onCreate(Bundle b) {
        CrashLog.install(this);
        super.onCreate(b);
        current = this;
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        current = this;
        bridge = new NativeBridge(this);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "chatfusion/system")
                .setMethodCallHandler((call, result) -> {
                    if ("accent".equals(call.method)) {
                        // Material You: the wallpaper-derived accent (Android 12+).
                        if (Build.VERSION.SDK_INT >= 31) result.success(getColor(android.R.color.system_accent1_500));
                        else result.success(null);
                    } else result.notImplemented();
                });
        channel = new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "chatfusion/native");
        channel.setMethodCallHandler((call, result) -> {
            if (!"call".equals(call.method)) { result.notImplemented(); return; }
            String name = call.argument("m");
            List<Object> args = call.argument("a");
            pool.execute(() -> {
                try {
                    Object r = invoke(name, args);
                    main.post(() -> result.success(r));
                } catch (Throwable e) {
                    Throwable c = e instanceof java.lang.reflect.InvocationTargetException && e.getCause() != null ? e.getCause() : e;
                    main.post(() -> result.error("native", String.valueOf(c.getMessage()), null));
                }
            });
        });
        main.postDelayed(() -> handleLink(getIntent()), 1500);
    }

    /** Calls the NativeBridge method with this name and argument count, converting Dart numbers. */
    private Object invoke(String name, List<Object> args) throws Exception {
        int n = args == null ? 0 : args.size();
        for (Method m : NativeBridge.class.getMethods()) {
            if (!m.getName().equals(name) || m.getParameterCount() != n) continue;
            Class<?>[] t = m.getParameterTypes();
            Object[] v = new Object[n];
            for (int i = 0; i < n; i++) {
                Object a = args.get(i);
                if (t[i] == int.class) v[i] = a == null ? 0 : ((Number) a).intValue();
                else if (t[i] == double.class) v[i] = a == null ? 0.0 : ((Number) a).doubleValue();
                else if (t[i] == boolean.class) v[i] = a != null && (Boolean) a;
                else v[i] = a == null ? null : String.valueOf(a);
            }
            return m.invoke(bridge, v);
        }
        throw new NoSuchMethodException(name + "/" + n);
    }

    static boolean hasSession() {
        String c = CookieManager.getInstance().getCookie("https://chatgpt.com");
        return c != null && c.matches("(?s).*(__Secure-next-auth|__Secure-authjs)\\.session-token[.0-9]*=[^;\\s].*");
    }

    void bringToFront() {
        Intent i = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT | Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivity(i);
    }

    void reply(String callbackId, String json) {
        main.post(() -> { if (channel != null) channel.invokeMethod("reply", java.util.Map.of("cb", callbackId, "json", json == null ? "{}" : json)); });
    }

    void emit(String type, String json) {
        main.post(() -> { if (channel != null) channel.invokeMethod("event", java.util.Map.of("type", type, "json", json == null ? "{}" : json)); });
    }

    void runOnMain(Runnable r) { main.post(r); }

    @Override
    protected void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleLink(intent);
    }

    /**
     * chatfusion://tunnel?url=https://NAME.trycloudflare.com — sent by the cloudflared script
     * started in Termux. Any app can send this link, so the UI only offers the URL and checks it
     * reaches this phone (X-Chat-Fusion-Instance) before using it.
     */
    private void handleLink(Intent intent) {
        if (intent == null || intent.getData() == null) return;
        Uri d = intent.getData();
        if (!"chatfusion".equals(d.getScheme()) || !"tunnel".equals(d.getHost())) return;
        String url = d.getQueryParameter("url");
        intent.setData(null);
        if (url == null || !url.matches("https://[a-z0-9-]{3,80}\\.trycloudflare\\.com/?")) return;
        try { emit("tunnelUrl", new JSONObject().put("url", url.replaceAll("/$", "")).toString()); } catch (Exception ignored) { }
    }

    @Override
    protected void onResume() {
        super.onResume();
        emit("resume", "{}");
    }

    @Override
    protected void onPause() {
        super.onPause();
        CookieManager.getInstance().flush();
    }

    @Override
    public void onActivityResult(int req, int res, Intent data) {
        if (req == PICK_FILES) {
            String cb = pendingPick; pendingPick = null;
            if (cb == null) return;
            java.util.List<Uri> uris = new java.util.ArrayList<>();
            if (res == RESULT_OK && data != null) {
                if (data.getClipData() != null) for (int i = 0; i < data.getClipData().getItemCount(); i++) uris.add(data.getClipData().getItemAt(i).getUri());
                else if (data.getData() != null) uris.add(data.getData());
            }
            new Thread(() -> reply(cb, copyPicked(uris))).start();
            return;
        }
        super.onActivityResult(req, res, data);
    }

    // ---- file picker: copies picked files into the app cache so they can go to ChatGPT ----
    static final int PICK_FILES = 13;
    private String pendingPick;

    void pickFiles(String cb) {
        runOnMain(() -> {
            if (pendingPick != null) reply(pendingPick, "{\"ok\":true,\"files\":[]}");
            pendingPick = cb;
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            try { startActivityForResult(i, PICK_FILES); }
            catch (ActivityNotFoundException e) { pendingPick = null; reply(cb, "{\"ok\":false,\"error\":\"No file picker on this phone\"}"); }
        });
    }

    private String copyPicked(java.util.List<Uri> uris) {
        try {
            java.io.File dir = new java.io.File(getCacheDir(), "attach");
            //noinspection ResultOfMethodCallIgnored
            dir.mkdirs();
            org.json.JSONArray out = new org.json.JSONArray();
            long ts = System.currentTimeMillis();
            int n = 0;
            for (Uri u : uris) {
                if (n >= 10) break;
                String name = "file", mime = getContentResolver().getType(u);
                long size = -1;
                try (android.database.Cursor c = getContentResolver().query(u, null, null, null, null)) {
                    if (c != null && c.moveToFirst()) {
                        int ni = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME), si = c.getColumnIndex(android.provider.OpenableColumns.SIZE);
                        if (ni >= 0) name = c.getString(ni);
                        if (si >= 0) size = c.getLong(si);
                    }
                }
                if (size > 25L * 1024 * 1024) { out.put(new JSONObject().put("ok", false).put("name", name).put("error", "larger than 25 MB")); continue; }
                String id = "file-" + ts + "-" + n++;
                java.io.File f = new java.io.File(dir, id + ".bin");
                try (InputStream in = getContentResolver().openInputStream(u); java.io.FileOutputStream o = new java.io.FileOutputStream(f)) {
                    byte[] buf = new byte[65536]; int r; long total = 0;
                    while ((r = in.read(buf)) > 0) { total += r; if (total > 25L * 1024 * 1024) throw new IOException("larger than 25 MB"); o.write(buf, 0, r); }
                }
                JSONObject meta = new JSONObject().put("id", id).put("name", name).put("type", mime == null ? "application/octet-stream" : mime).put("size", f.length());
                try (java.io.FileOutputStream o = new java.io.FileOutputStream(new java.io.File(dir, id + ".json"))) { o.write(meta.toString().getBytes(StandardCharsets.UTF_8)); }
                if (mime != null && mime.startsWith("image/")) {
                    android.graphics.BitmapFactory.Options op = new android.graphics.BitmapFactory.Options();
                    op.inSampleSize = 8;
                    android.graphics.Bitmap bm = android.graphics.BitmapFactory.decodeFile(f.getPath(), op);
                    if (bm != null) {
                        ByteArrayOutputStream tb = new ByteArrayOutputStream();
                        android.graphics.Bitmap t = android.graphics.Bitmap.createScaledBitmap(bm, 160, Math.max(1, Math.round(bm.getHeight() * 160f / bm.getWidth())), true);
                        t.compress(android.graphics.Bitmap.CompressFormat.JPEG, 70, tb);
                        meta.put("thumb", "data:image/jpeg;base64," + android.util.Base64.encodeToString(tb.toByteArray(), android.util.Base64.NO_WRAP));
                    }
                }
                out.put(meta.put("ok", true));
            }
            return new JSONObject().put("ok", true).put("files", out).toString();
        } catch (Exception e) {
            try { return new JSONObject().put("ok", false).put("error", String.valueOf(e.getMessage())).toString(); } catch (Exception x) { return "{\"ok\":false}"; }
        }
    }

    // ---- voice: speech-to-text for the composer, text-to-speech for replies ----------
    private android.webkit.PermissionRequest pendingWebMic;
    private Runnable afterMicGrant;
    private android.speech.tts.TextToSpeech tts;
    private boolean ttsReady;
    private android.speech.SpeechRecognizer recognizer;

    boolean ensureMic(Runnable then) {
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return true;
        afterMicGrant = then;
        requestPermissions(new String[]{android.Manifest.permission.RECORD_AUDIO}, 8);
        return false;
    }

    @Override
    public void onRequestPermissionsResult(int code, @NonNull String[] perms, @NonNull int[] res) {
        super.onRequestPermissionsResult(code, perms, res);
        boolean granted = res.length > 0 && res[0] == PackageManager.PERMISSION_GRANTED;
        if (code == 9 && pendingWebMic != null) {
            if (granted) pendingWebMic.grant(new String[]{android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE}); else pendingWebMic.deny();
            pendingWebMic = null;
        }
        if (code == 8) {
            Runnable r = afterMicGrant; afterMicGrant = null;
            if (granted && r != null) r.run();
            else if (!granted) emit("micDenied", "{}");
        }
        if (code == 14 && !granted) {
            // No dialog was shown (or it was refused): App info lists it under Additional permissions.
            try { startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + getPackageName()))); } catch (Exception ignored) { }
            emit("toast", "{\"text\":\"Allow \\\"Run commands in Termux environment\\\" under Permissions → Additional permissions\"}");
        }
        emit("permsChanged", "{}");
    }

    /** One utterance; the result goes to the app UI as callback {ok, text}. */
    void listen(String cb) {
        runOnMain(() -> {
            if (!ensureMic(() -> listen(cb))) return;
            if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) { reply(cb, "{\"ok\":false,\"error\":\"No speech recognition on this phone\"}"); return; }
            if (recognizer != null) recognizer.destroy();
            recognizer = android.speech.SpeechRecognizer.createSpeechRecognizer(this);
            recognizer.setRecognitionListener(new android.speech.RecognitionListener() {
                boolean done;
                private void finish(String json) { if (done) return; done = true; reply(cb, json); }
                @Override public void onReadyForSpeech(Bundle b) { emit("listening", "{\"state\":\"ready\"}"); }
                @Override public void onBeginningOfSpeech() { }
                @Override public void onRmsChanged(float v) { }
                @Override public void onBufferReceived(byte[] b) { }
                @Override public void onEndOfSpeech() { emit("listening", "{\"state\":\"end\"}"); }
                @Override public void onError(int e) {
                    finish("{\"ok\":false,\"error\":\"" + (e == android.speech.SpeechRecognizer.ERROR_NO_MATCH || e == android.speech.SpeechRecognizer.ERROR_SPEECH_TIMEOUT ? "Didn't catch that" : "Mic error " + e) + "\",\"code\":" + e + "}");
                }
                @Override public void onResults(Bundle b) {
                    java.util.ArrayList<String> r = b.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION);
                    try { finish(new JSONObject().put("ok", true).put("text", r == null || r.isEmpty() ? "" : r.get(0)).toString()); } catch (Exception ignored) { }
                }
                @Override public void onPartialResults(Bundle b) {
                    java.util.ArrayList<String> r = b.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION);
                    if (r != null && !r.isEmpty()) emit("partialSpeech", "{\"text\":" + JSONObject.quote(r.get(0)) + "}");
                }
                @Override public void onEvent(int t, Bundle b) { }
            });
            Intent i = new Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            i.putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            i.putExtra(android.speech.RecognizerIntent.EXTRA_PARTIAL_RESULTS, true);
            recognizer.startListening(i);
        });
    }

    void stopListening() { runOnMain(() -> { if (recognizer != null) { recognizer.destroy(); recognizer = null; } }); }

    /** Speaks text; then runs onDone (on the main thread). */
    void speak(String text, Runnable onDone) {
        runOnMain(() -> {
            Runnable go = () -> {
                String id = "u" + System.nanoTime();
                tts.setOnUtteranceProgressListener(new android.speech.tts.UtteranceProgressListener() {
                    @Override public void onStart(String u) { }
                    @Override public void onDone(String u) { if (id.equals(u)) { emit("spoke", "{}"); if (onDone != null) runOnMain(onDone); } }
                    @Override public void onError(String u) { if (id.equals(u)) { emit("spoke", "{}"); if (onDone != null) runOnMain(onDone); } }
                });
                String t = text.length() > 3800 ? text.substring(0, 3800) : text;
                tts.speak(t, android.speech.tts.TextToSpeech.QUEUE_FLUSH, null, id);
            };
            if (tts != null && ttsReady) { go.run(); return; }
            tts = new android.speech.tts.TextToSpeech(this, st -> {
                ttsReady = st == android.speech.tts.TextToSpeech.SUCCESS;
                if (ttsReady) runOnMain(go); else if (onDone != null) runOnMain(onDone);
            });
        });
    }

    void stopSpeaking() { runOnMain(() -> { if (tts != null) tts.stop(); }); }

    @Override
    protected void onDestroy() {
        if (current == this) current = null;
        if (tts != null) tts.shutdown();
        if (recognizer != null) recognizer.destroy();
        super.onDestroy();
    }
}
