package io.chatfusion.flutter;

import android.content.Context;

import java.io.File;
import java.io.FileOutputStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** Keeps the last Java crash on disk so the app can show it after the next launch. */
final class CrashLog {
    private CrashLog() { }

    static void install(Context ctx) {
        final File f = new File(ctx.getFilesDir(), "last-crash.txt");
        final Thread.UncaughtExceptionHandler prev = Thread.getDefaultUncaughtExceptionHandler();
        if (prev instanceof Handler) return;
        Thread.setDefaultUncaughtExceptionHandler(new Handler(f, prev));
    }

    static String takeLast(Context ctx) {
        File f = new File(ctx.getFilesDir(), "last-crash.txt");
        if (!f.exists()) return "";
        try {
            String s = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
            //noinspection ResultOfMethodCallIgnored
            f.delete();
            return s;
        } catch (Exception e) { return ""; }
    }

    private static final class Handler implements Thread.UncaughtExceptionHandler {
        private final File file;
        private final Thread.UncaughtExceptionHandler prev;
        Handler(File file, Thread.UncaughtExceptionHandler prev) { this.file = file; this.prev = prev; }

        @Override public void uncaughtException(Thread t, Throwable e) {
            try (FileOutputStream o = new FileOutputStream(file)) {
                StringWriter sw = new StringWriter();
                e.printStackTrace(new PrintWriter(sw));
                String head = "Android " + android.os.Build.VERSION.RELEASE + " · " + android.os.Build.MODEL + " · thread " + t.getName() + "\n";
                o.write((head + sw).getBytes(StandardCharsets.UTF_8));
            } catch (Exception ignored) { }
            if (prev != null) prev.uncaughtException(t, e);
        }
    }
}
