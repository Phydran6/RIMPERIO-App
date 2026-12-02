// ---------------------------------------------------------------------------
// Datei:        scripts/android/TunnelService.kt  (Vorlage)
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.4.0
//
// Beschreibung: Vordergrunddienst für den RDP-Tunnel (lib/core/rdp_tunnel.dart).
//               scripts/setup_platforms.sh kopiert diese Vorlage neben die
//               MainActivity und trägt den Dienst ins Manifest ein.
//
//               Warum: Während die RDP-App („Windows App“) vorne ist, liegt
//               RIMPERIO im Hintergrund. Android friert solche Apps nach
//               kurzer Zeit ein (cached apps freezer) – dann stünde der
//               Tunnel auf 127.0.0.1. Ein Vordergrunddienst mit sichtbarer
//               Benachrichtigung hält den Prozess wach; die Arbeit selbst
//               (Sockets, WebSockets) macht weiter die Dart-Seite.
//
//               Gesteuert über den Kanal "de.phytech.rimperio/tunnel"
//               (start/stop) in der MainActivity.
// ---------------------------------------------------------------------------
package __PACKAGE__

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class TunnelService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "RDP-Tunnel aktiv"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "RIMPERIO leitet die RDP-Verbindung weiter."
        val notification = buildNotification(title, text)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        // Wird der Prozess beendet, ist auch der Tunnel weg – nicht neu starten.
        return START_NOT_STICKY
    }

    private fun buildNotification(title: String, text: String): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(CHANNEL_ID, "RDP-Tunnel", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Zeigt an, solange RIMPERIO eine RDP-Verbindung durch den Agent-Tunnel weiterleitet."
            channel.setShowBadge(false)
            manager.createNotificationChannel(channel)
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)
            ?.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        var piFlags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) piFlags = piFlags or PendingIntent.FLAG_IMMUTABLE
        val content = open?.let { PendingIntent.getActivity(this, 0, it, piFlags) }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(applicationInfo.icon)
            .setOngoing(true)
            .setShowWhen(false)
        if (content != null) builder.setContentIntent(content)
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    companion object {
        private const val CHANNEL_ID = "rimperio_tunnel"
        private const val NOTIFICATION_ID = 4711
        private const val ACTION_STOP = "de.phytech.rimperio.TUNNEL_STOP"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"

        fun start(context: Context, title: String?, text: String?) {
            val intent = Intent(context, TunnelService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            // stopService reicht: der Dienst ist nur gestartet, nicht gebunden.
            context.stopService(Intent(context, TunnelService::class.java))
        }
    }
}
