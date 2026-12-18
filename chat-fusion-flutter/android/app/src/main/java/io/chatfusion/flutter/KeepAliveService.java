package io.chatfusion.flutter;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

/**
 * Persistent mode: a foreground service with an ongoing notification so Android keeps the app
 * (its ChatGPT pages, the MCP server and the check-in timer) alive while it is in the background.
 * The notification has a Stop action; nothing runs once the user stops it.
 */
public class KeepAliveService extends Service {
    static final String STOP = "io.chatfusion.flutter.STOP_PERSISTENT";
    static volatile boolean running;
    private PowerManager.WakeLock lock;

    static void start(Context c, boolean on) {
        Intent i = new Intent(c, KeepAliveService.class);
        if (!on) { c.stopService(i); return; }
        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && STOP.equals(intent.getAction())) {
            // Stop means stop the work, not only the notification: the app cancels every task,
            // and whatever runs without it (the MCP server, Live Assist, the phone pill) ends here.
            MainActivity a = MainActivity.current;
            if (a != null) a.emit("persistentStopped", "{}");
            McpServer.stop();
            io.chatfusion.flutter.live.LiveSession.end("notification");
            PhoneControlService p = PhoneControlService.instance;
            if (p != null) p.hideBar();
            running = false;
            stopForeground(true);
            stopSelf();
            return START_NOT_STICKY;
        }
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= 26)
            nm.createNotificationChannel(new NotificationChannel("persistent", "Persistent mode", NotificationManager.IMPORTANCE_LOW));
        int imm = Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0;
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT), imm);
        PendingIntent stop = PendingIntent.getService(this, 1, new Intent(this, KeepAliveService.class).setAction(STOP), imm);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(this, "persistent") : new Notification.Builder(this);
        Notification n = b.setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentTitle("Chat Fusion is running")
                .setContentText(McpServer.running() ? "Working · MCP server on · tap to open" : "Keeping your task running · tap to open")
                .setContentIntent(open).setOngoing(true)
                .addAction(new Notification.Action.Builder(null, "Stop", stop).build())
                .build();
        if (Build.VERSION.SDK_INT >= 34) startForeground(7, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
        else startForeground(7, n);
        if (lock == null) {
            lock = ((PowerManager) getSystemService(POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "chatfusion:persistent");
            lock.setReferenceCounted(false);
            lock.acquire(25 * 60 * 60 * 1000L); // capped at 25 hours per start (Persistent runs last up to 24 h)
        }
        running = true;
        return START_STICKY;
    }

    @Override public void onDestroy() {
        running = false;
        if (lock != null && lock.isHeld()) lock.release();
        super.onDestroy();
    }

    @Override public IBinder onBind(Intent i) { return null; }
}
