package io.chatfusion.flutter.live

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import io.chatfusion.flutter.MainActivity

/**
 * The visible sign that Live Assist is on: an ongoing notification ("sharing your screen and
 * microphone") with an End action, as a foreground service of type microphone so listening keeps
 * working while another app is in front. It holds no capture itself; ending it ends the session.
 */
class LiveService : Service() {
    companion object {
        private const val END = "io.chatfusion.flutter.END_LIVE"
        @Volatile var running = false
            private set

        fun start(c: Context, on: Boolean) {
            val i = Intent(c, LiveService::class.java)
            try {
                if (!on) { c.stopService(i); return }
                c.startForegroundService(i)
            } catch (e: Exception) {
                // Android can refuse a foreground start from the background; the session still runs
                // with its on-screen controls, only background listening may stop.
                Log.w("ChatFusion", "live service", e)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == END) {
            LiveSession.end("notification")
            stopSelf()
            return START_NOT_STICKY
        }
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("live", "Live Assist", NotificationManager.IMPORTANCE_LOW))
        val imm = PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(this, 10, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT), imm)
        val end = PendingIntent.getService(this, 11, Intent(this, LiveService::class.java).setAction(END), imm)
        val mic = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED && !LiveSession.muted
        val n = Notification.Builder(this, "live")
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setContentTitle("Live Assist is on")
            .setContentText(if (mic) "Chat Fusion can see your screen and hear you" else "Chat Fusion can see your screen")
            .setContentIntent(open).setOngoing(true)
            .addAction(Notification.Action.Builder(null, "End", end).build())
            .build()
        try {
            when {
                Build.VERSION.SDK_INT >= 34 && mic -> startForeground(8, n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                Build.VERSION.SDK_INT >= 34 -> startForeground(8, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                Build.VERSION.SDK_INT >= 30 && mic -> startForeground(8, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
                else -> startForeground(8, n)
            }
        } catch (e: Exception) {
            Log.w("ChatFusion", "live foreground", e)
            if (Build.VERSION.SDK_INT >= 34) runCatching { startForeground(8, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) }
        }
        running = true
        if (!LiveSession.active) { stopSelf(); running = false }
        return START_NOT_STICKY
    }

    override fun onDestroy() { running = false; super.onDestroy() }
    override fun onBind(i: Intent?): IBinder? = null
}
