package io.chatfusion.flutter;

/** Plain Java helpers with no Android dependency, so they can be unit-tested on the JVM. */
final class NativeUtil {
    private NativeUtil() { }

    /** Splits at sentence or line ends, each piece at most [max] characters. */
    static java.util.List<String> chunks(String text, int max) {
        java.util.List<String> out = new java.util.ArrayList<>();
        String t = text.trim();
        if (max < 100) max = 3800;
        while (t.length() > max) {
            int cut = -1;
            for (String sep : new String[]{"\n\n", "\n", ". ", "! ", "? ", "; ", ", ", " "}) {
                int i = t.lastIndexOf(sep, max - sep.length());
                if (i > max / 3) { cut = i + sep.length(); break; }
            }
            if (cut <= 0) cut = max;
            out.add(t.substring(0, cut).trim());
            t = t.substring(cut).trim();
        }
        if (!t.isEmpty()) out.add(t);
        return out;
    }

    /**
     * Attachments older than a day go, and beyond 300 MB the oldest go first. A file from the
     * last hour is kept whatever the size: it may still be on its way to ChatGPT.
     */
    static void evictAttachments(java.io.File dir) {
        java.io.File[] all = dir.listFiles();
        if (all == null) return;
        long now = System.currentTimeMillis(), total = 0;
        java.util.Arrays.sort(all, (a, b) -> Long.compare(b.lastModified(), a.lastModified()));
        for (java.io.File f : all) {
            long age = now - f.lastModified();
            total += f.length();
            boolean stale = age > 24 * 3600_000L || (f.getName().endsWith(".part") && age > 3600_000L);
            if (age > 3600_000L && (stale || total > 300L * 1024 * 1024)) //noinspection ResultOfMethodCallIgnored
                f.delete();
        }
    }

    /**
     * Keeps the newest 40 screenshots. Older ones go oldest first, but a shot from the last
     * 10 minutes is never removed: it may still be on its way to ChatGPT.
     */
    static void evictShots(java.io.File dir) {
        java.io.File[] all = dir.listFiles();
        if (all == null || all.length <= 40) return;
        java.util.Arrays.sort(all, (a, b) -> Long.compare(b.lastModified(), a.lastModified()));
        long fresh = System.currentTimeMillis() - 10 * 60_000L;
        for (int i = 40; i < all.length; i++) {
            if (all[i].lastModified() > fresh) continue;
            //noinspection ResultOfMethodCallIgnored
            all[i].delete();
        }
    }
}
