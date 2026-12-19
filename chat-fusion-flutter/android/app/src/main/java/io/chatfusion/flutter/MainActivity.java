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
        // A WebView renderer that crashed or was killed no longer ends the app: the page is
        // reopened by the engine (see the patched webview_flutter_android, RenderGone).
        io.flutter.plugins.webviewflutter.RenderGone.listener = (url, crashed) -> {
            try {
                emit("pageGone", new org.json.JSONObject().put("url", url).put("crashed", crashed).toString());
            } catch (org.json.JSONException ignored) {}
        };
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
            if (pool.isShutdown()) { result.error("native", "The app is closing", null); return; }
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

    private String pendingShare;

    /** Android's "share your screen" prompt for Live Assist; replies {ok, shared}. */
    void shareScreen(String cb) {
        runOnUiThread(() -> {
            if (io.chatfusion.flutter.live.ScreenShare.getActive()) { reply(cb, "{\"ok\":true,\"shared\":true}"); return; }
            if (pendingShare != null) reply(pendingShare, "{\"ok\":false,\"error\":\"Replaced by a new request\"}");
            pendingShare = cb;
            try { startActivityForResult(io.chatfusion.flutter.live.ScreenShare.consentIntent(this), io.chatfusion.flutter.live.ScreenShare.REQUEST); }
            catch (Exception e) { pendingShare = null; reply(cb, "{\"ok\":false,\"error\":\"Screen sharing is not available on this phone\"}"); }
        });
    }

    @Override
    public void onActivityResult(int req, int res, Intent data) {
        if (req == io.chatfusion.flutter.live.ScreenShare.REQUEST) {
            String cb = pendingShare; pendingShare = null;
            if (cb == null) return;
            io.chatfusion.flutter.live.ScreenShare.consented(this, res, data, (ok, why) -> {
                reply(cb, ok ? "{\"ok\":true,\"shared\":true}" : "{\"ok\":false,\"shared\":false,\"error\":" + org.json.JSONObject.quote(why) + "}");
                return kotlin.Unit.INSTANCE;
            });
            return;
        }
        if (req == TAKE_PHOTO) {
            String cb = pendingPhoto; pendingPhoto = null;
            java.io.File f = photoFile; photoFile = null;
            if (cb == null) return;
            if (res != RESULT_OK || f == null || !f.exists() || f.length() == 0) {
                if (f != null) //noinspection ResultOfMethodCallIgnored
                    f.delete();
                reply(cb, "{\"ok\":false,\"cancelled\":true,\"error\":\"No photo was taken\"}");
                return;
            }
            try {
                pool.execute(() -> {
                    String r = copyPicked(java.util.Collections.singletonList(CameraOutput.uriFor(f.getName())));
                    //noinspection ResultOfMethodCallIgnored
                    f.delete();
                    reply(cb, r);
                });
            } catch (java.util.concurrent.RejectedExecutionException e) { reply(cb, "{\"ok\":false,\"error\":\"The app is closing\"}"); }
            return;
        }
        if (req == PICK_MEDIA) {
            String cb = pendingMedia; pendingMedia = null;
            if (cb == null) return;
            Uri u = res == RESULT_OK && data != null ? data.getData() : null;
            if (u == null) { reply(cb, "{\"ok\":false,\"cancelled\":true,\"error\":\"Nothing was picked\"}"); return; }
            try { pool.execute(() -> reply(cb, MediaAccess.copyUri(this, u, MediaAccess.mediaDir(this)))); }
            catch (java.util.concurrent.RejectedExecutionException e) { reply(cb, "{\"ok\":false,\"error\":\"The app is closing\"}"); }
            return;
        }
        if (req == PICK_FILES) {
            String cb = pendingPick; pendingPick = null;
            if (cb == null) return;
            java.util.List<Uri> uris = new java.util.ArrayList<>();
            if (res == RESULT_OK && data != null) {
                if (data.getClipData() != null) for (int i = 0; i < data.getClipData().getItemCount(); i++) uris.add(data.getClipData().getItemAt(i).getUri());
                else if (data.getData() != null) uris.add(data.getData());
            }
            try { pool.execute(() -> reply(cb, copyPicked(uris))); }
            catch (java.util.concurrent.RejectedExecutionException e) { reply(cb, "{\"ok\":false,\"error\":\"The app is closing\"}"); }
            return;
        }
        super.onActivityResult(req, res, data);
    }

    // ---- camera: a new photo, attached like a picked file ----
    static final int TAKE_PHOTO = 15;
    private String pendingPhoto;
    private java.io.File photoFile;

    void takePhoto(String cb) {
        runOnMain(() -> {
            if (pendingPhoto != null) { reply(cb, "{\"ok\":false,\"busy\":true,\"error\":\"The camera is already open\"}"); return; }
            String name = "cam-" + System.currentTimeMillis() + ".jpg";
            java.io.File f = new java.io.File(CameraOutput.dir(this), name);
            Uri out = CameraOutput.uriFor(name);
            Intent i = new Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE);
            i.putExtra(android.provider.MediaStore.EXTRA_OUTPUT, out);
            i.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
            i.setClipData(android.content.ClipData.newRawUri("photo", out));
            pendingPhoto = cb;
            photoFile = f;
            try { startActivityForResult(i, TAKE_PHOTO); }
            catch (ActivityNotFoundException | SecurityException e) { pendingPhoto = null; photoFile = null; reply(cb, "{\"ok\":false,\"error\":\"No camera app is available\"}"); }
        });
    }

    // ---- photo / video picker: one file, kept in the app's media folder (backgrounds etc.) ----
    static final int PICK_MEDIA = 14;
    private String pendingMedia;

    /** kind: image | video | any (photos and videos). */
    void pickMedia(String kind, String cb) {
        runOnMain(() -> {
            if (pendingMedia != null) { reply(cb, "{\"ok\":false,\"busy\":true,\"error\":\"A picker is already open\"}"); return; }
            pendingMedia = cb;
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            if ("image".equals(kind)) i.setType("image/*");
            else if ("video".equals(kind)) i.setType("video/*");
            else { i.setType("*/*"); i.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"image/*", "video/*"}); }
            try { startActivityForResult(i, PICK_MEDIA); }
            catch (ActivityNotFoundException e) { pendingMedia = null; reply(cb, "{\"ok\":false,\"error\":\"No picker on this phone\"}"); }
        });
    }

    // ---- file picker: copies picked files into the app cache so they can go to ChatGPT ----
    static final int PICK_FILES = 13;
    private String pendingPick;

    void pickFiles(String cb) {
        runOnMain(() -> {
            // One picker at a time: a second request is refused instead of taking over the
            // first one's result slot.
            if (pendingPick != null) { reply(cb, "{\"ok\":false,\"busy\":true,\"error\":\"A file picker is already open\"}"); return; }
            pendingPick = cb;
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            try { startActivityForResult(i, PICK_FILES); }
            catch (ActivityNotFoundException e) { pendingPick = null; reply(cb, "{\"ok\":false,\"error\":\"No file picker on this phone\"}"); }
        });
    }

    /** Attaches photos / videos chosen in the in-app gallery ("image:123"), like picked files. */
    String attachMedia(org.json.JSONArray ids) {
        java.util.List<Uri> uris = new java.util.ArrayList<>();
        try { for (int i = 0; i < ids.length(); i++) uris.add(MediaAccess.uriOf(ids.getString(i))); }
        catch (Exception e) { return "{\"ok\":false,\"error\":\"bad id\"}"; }
        return copyPicked(uris);
    }

    static final int MAX_PICK = 10;
    static final long MAX_FILE = 25L * 1024 * 1024;

    /**
     * Copies each picked file on its own: one unreadable file is reported and skipped, the
     * others still go. More than MAX_PICK files are listed as skipped, never dropped silently.
     */
    private String copyPicked(java.util.List<Uri> uris) {
        java.io.File dir = new java.io.File(getCacheDir(), "attach");
        //noinspection ResultOfMethodCallIgnored
        dir.mkdirs();
        NativeUtil.evictAttachments(dir);
        org.json.JSONArray out = new org.json.JSONArray(), skipped = new org.json.JSONArray();
        long ts = System.currentTimeMillis();
        int n = 0;
        for (int k = 0; k < uris.size(); k++) {
            Uri u = uris.get(k);
            String name = "file";
            if (n >= MAX_PICK) {
                try { skipped.put(new JSONObject().put("name", displayName(u)).put("error", "more than " + MAX_PICK + " files at once")); } catch (Exception ignored) { }
                continue;
            }
            String id = "file-" + ts + "-" + k;
            java.io.File f = new java.io.File(dir, id + ".bin"), tmp = new java.io.File(dir, id + ".part");
            try {
                String mime = getContentResolver().getType(u);
                long size = -1;
                try (android.database.Cursor c = getContentResolver().query(u, null, null, null, null)) {
                    if (c != null && c.moveToFirst()) {
                        int ni = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME), si = c.getColumnIndex(android.provider.OpenableColumns.SIZE);
                        if (ni >= 0 && c.getString(ni) != null) name = c.getString(ni);
                        if (si >= 0) size = c.getLong(si);
                    }
                }
                if (size > MAX_FILE) throw new IOException("larger than 25 MB");
                try (InputStream in = getContentResolver().openInputStream(u); java.io.FileOutputStream o = new java.io.FileOutputStream(tmp)) {
                    if (in == null) throw new IOException("could not be opened");
                    byte[] buf = new byte[65536]; int r; long total = 0;
                    while ((r = in.read(buf)) > 0) { total += r; if (total > MAX_FILE) throw new IOException("larger than 25 MB"); o.write(buf, 0, r); }
                }
                if (!tmp.renameTo(f)) throw new IOException("could not be saved");
                JSONObject meta = new JSONObject().put("id", id).put("name", name).put("type", mime == null ? "application/octet-stream" : mime).put("size", f.length());
                try (java.io.FileOutputStream o = new java.io.FileOutputStream(new java.io.File(dir, id + ".json"))) { o.write(meta.toString().getBytes(StandardCharsets.UTF_8)); }
                if (mime != null && mime.startsWith("image/")) {
                    String thumb = thumbOf(f);
                    if (thumb != null) meta.put("thumb", thumb);
                }
                out.put(meta.put("ok", true));
                n++;
            } catch (Exception e) {
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
                //noinspection ResultOfMethodCallIgnored
                f.delete();
                try { skipped.put(new JSONObject().put("name", name).put("error", String.valueOf(e.getMessage()))); } catch (Exception ignored) { }
            }
        }
        try {
            JSONObject r = new JSONObject().put("ok", true).put("files", out);
            if (skipped.length() > 0) r.put("skipped", skipped);
            return r.toString();
        } catch (Exception e) { return "{\"ok\":false}"; }
    }

    private String displayName(Uri u) {
        try (android.database.Cursor c = getContentResolver().query(u, new String[]{android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst() && c.getString(0) != null) return c.getString(0);
        } catch (Exception ignored) { }
        return String.valueOf(u.getLastPathSegment());
    }

    private static String thumbOf(java.io.File f) {
        android.graphics.BitmapFactory.Options op = new android.graphics.BitmapFactory.Options();
        op.inSampleSize = 8;
        android.graphics.Bitmap bm = android.graphics.BitmapFactory.decodeFile(f.getPath(), op), t = null;
        if (bm == null) return null;
        try {
            ByteArrayOutputStream tb = new ByteArrayOutputStream();
            t = android.graphics.Bitmap.createScaledBitmap(bm, 160, Math.max(1, Math.round(bm.getHeight() * 160f / bm.getWidth())), true);
            t.compress(android.graphics.Bitmap.CompressFormat.JPEG, 70, tb);
            return "data:image/jpeg;base64," + android.util.Base64.encodeToString(tb.toByteArray(), android.util.Base64.NO_WRAP);
        } finally {
            if (t != null && t != bm) t.recycle();
            bm.recycle();
        }
    }


    // ---- voice: speech-to-text for the composer, text-to-speech for replies ----------
    private android.webkit.PermissionRequest pendingWebMic;
    private Runnable afterMicGrant;
    private android.speech.tts.TextToSpeech tts;
    private boolean ttsReady;
    private android.speech.SpeechRecognizer recognizer;

    private Runnable onMicDenied;

    boolean ensureMic(Runnable then) { return ensureMic(then, null); }

    /** Asks for the microphone once; [denied] runs if the person says no, so no request hangs. */
    boolean ensureMic(Runnable then, Runnable denied) {
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return true;
        Runnable prev = onMicDenied;
        if (prev != null) prev.run(); // an earlier request that never got an answer
        afterMicGrant = then;
        onMicDenied = denied;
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
            Runnable r = afterMicGrant, d = onMicDenied;
            afterMicGrant = null; onMicDenied = null;
            if (granted && r != null) r.run();
            else if (!granted) { if (d != null) d.run(); emit("micDenied", "{}"); }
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
            if (!ensureMic(() -> listen(cb), () -> reply(cb, "{\"ok\":false,\"denied\":true,\"error\":\"Microphone permission denied\"}"))) return;
            if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) { reply(cb, "{\"ok\":false,\"error\":\"No speech recognition on this phone\"}"); return; }
            if (recognizer != null) recognizer.destroy();
            if (listenCb != null && !listenCb.equals(cb)) reply(listenCb, "{\"ok\":false,\"cancelled\":true,\"error\":\"Listening restarted\"}");
            recognizer = android.speech.SpeechRecognizer.createSpeechRecognizer(this);
            listenCb = cb;
            recognizer.setRecognitionListener(new android.speech.RecognitionListener() {
                boolean done;
                private void finish(String json) { if (done) return; done = true; if (cb.equals(listenCb)) listenCb = null; reply(cb, json); }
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

    private String listenCb;

    /** Stops the recognizer and answers the pending listen request, so the composer never stays stuck. */
    void stopListening() {
        runOnMain(() -> {
            if (recognizer != null) { recognizer.destroy(); recognizer = null; }
            String cb = listenCb; listenCb = null;
            if (cb != null) reply(cb, "{\"ok\":false,\"cancelled\":true,\"error\":\"Stopped listening\"}");
        });
    }

    /**
     * Speaks text; then runs onDone (on the main thread). Long text is split at sentence ends
     * into pieces the engine accepts, so nothing is cut off. Policy: a new request replaces the
     * one playing; the replaced request still gets its onDone, exactly once.
     */
    private Runnable speakingDone;
    private String speakingLast;

    void speak(String text, Runnable onDone) {
        runOnMain(() -> {
            Runnable go = () -> {
                Runnable prev = speakingDone;
                speakingDone = null;
                if (prev != null) prev.run();
                java.util.List<String> parts = NativeUtil.chunks(text == null ? "" : text, Math.min(3800, android.speech.tts.TextToSpeech.getMaxSpeechInputLength() - 1));
                if (parts.isEmpty()) { if (onDone != null) onDone.run(); return; }
                String base = "u" + System.nanoTime() + "-";
                String last = base + (parts.size() - 1);
                speakingLast = last;
                speakingDone = () -> { emit("spoke", "{}"); if (onDone != null) onDone.run(); };
                tts.setOnUtteranceProgressListener(new android.speech.tts.UtteranceProgressListener() {
                    @Override public void onStart(String u) { }
                    @Override public void onDone(String u) { if (u.equals(speakingLast)) runOnMain(MainActivity.this::finishSpeaking); }
                    @Override public void onError(String u) { if (u.startsWith(base)) runOnMain(MainActivity.this::finishSpeaking); }
                    @Override public void onStop(String u, boolean interrupted) { }
                });
                for (int i = 0; i < parts.size(); i++)
                    tts.speak(parts.get(i), i == 0 ? android.speech.tts.TextToSpeech.QUEUE_FLUSH : android.speech.tts.TextToSpeech.QUEUE_ADD, null, base + i);
            };
            if (tts != null && ttsReady) { go.run(); return; }
            if (tts != null) { // still starting: replace the queued request
                pendingSpeak = go;
                return;
            }
            pendingSpeak = go;
            tts = new android.speech.tts.TextToSpeech(this, st -> runOnMain(() -> {
                ttsReady = st == android.speech.tts.TextToSpeech.SUCCESS;
                Runnable g = pendingSpeak; pendingSpeak = null;
                if (ttsReady && g != null) g.run();
                else if (!ttsReady) { tts = null; if (onDone != null) onDone.run(); }
            }));
        });
    }
    private Runnable pendingSpeak;

    private void finishSpeaking() {
        Runnable d = speakingDone;
        speakingDone = null;
        speakingLast = null;
        if (d != null) d.run();
    }


    void stopSpeaking() { runOnMain(() -> { pendingSpeak = null; if (tts != null) tts.stop(); finishSpeaking(); }); }

    @Override
    protected void onDestroy() {
        if (current == this) current = null;
        if (tts != null) tts.shutdown();
        if (recognizer != null) recognizer.destroy();
        // Close the workers: nothing new starts, and running calls finish on their own.
        pool.shutdown();
        if (bridge != null) bridge.shutdown();
        super.onDestroy();
    }
}
