/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Notify.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.27.20.00.00
 * Beschreibung: Benachrichtigungen: Nachrichten der Verwaltung, offene Apps, fehlender Gerätecode.
 */
package de.phytech.rimperio.mdm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent

object Notify {
    private const val APPS = 2
    private const val PASSCODE = 3
    private const val FAMILY = 4

    private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java).also {
        it.createNotificationChannel(NotificationChannel("agent", "Verwaltung", NotificationManager.IMPORTANCE_HIGH))
    }

    private fun show(context: Context, id: Int, title: String, text: String, target: Intent, ongoing: Boolean = false) {
        val open = PendingIntent.getActivity(context, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager(context).notify(id, Notification.Builder(context, "agent").setSmallIcon(R.drawable.ic_agent).setContentTitle(title)
            .setContentText(text).setStyle(Notification.BigTextStyle().bigText(text)).setContentIntent(open)
            .setAutoCancel(!ongoing).setOngoing(ongoing).build())
    }

    fun clear(context: Context) = manager(context).cancelAll()

    fun message(context: Context, title: String, text: String) {
        val id = 1000 + ((System.currentTimeMillis() / 1000) % 100_000).toInt()
        show(context, id, title, text, Intent(context, MainActivity::class.java).putExtra("message", text).putExtra("title", title)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Apps aus Google Play: Die Person muss sie einmal selbst installieren. */
    fun apps(context: Context, open: List<Pair<String, String>>) {
        if (open.isEmpty()) return manager(context).cancel(APPS)
        val text = open.joinToString(", ") { it.first.ifEmpty { it.second } }
        if (!Setup.manages(context)) return show(context, APPS, if (open.size == 1) "Eine App wartet auf Sie" else "${open.size} Apps warten auf Sie",
            "Bitte installieren oder entfernen: $text", Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        show(context, APPS, if (open.size == 1) "Bitte App installieren" else "Bitte ${open.size} Apps installieren", text,
            if (open.size == 1) Apps.store(open[0].second) else Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Kindersicherung: bald ist Schluss oder jetzt. Bei [stop] erscheint gleich die Seite dazu statt einer Fehlermeldung der App. */
    fun family(context: Context, title: String, text: String, stop: Boolean = false) {
        if (title.isEmpty()) return manager(context).cancel(FAMILY)
        val page = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        show(context, FAMILY, title, text, page)
        if (stop) runCatching { context.startActivity(page) }
    }

    fun passcode(context: Context) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val fine = !Store(context).policy.has("passcode") || runCatching {
            dpm.isActivePasswordSufficient && (dpm.isDeviceOwnerApp(context.packageName) ||
                dpm.getParentProfileInstance(Admin.component(context)).isActivePasswordSufficient)
        }.getOrDefault(true)
        if (fine) return manager(context).cancel(PASSCODE)
        show(context, PASSCODE, "Bitte einen sicheren Code einrichten", "Die Verwaltung verlangt einen Gerätecode. Tippen, um ihn jetzt festzulegen.",
            Intent(DevicePolicyManager.ACTION_SET_NEW_PASSWORD).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), ongoing = true)
    }
}
