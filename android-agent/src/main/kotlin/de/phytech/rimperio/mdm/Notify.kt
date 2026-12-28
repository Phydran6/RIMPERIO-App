/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Notify.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.01.00
 * Beschreibung: Benachrichtigungen: Nachrichten der Verwaltung, offene Apps, fehlende Freigaben, Sicherung, fehlender Gerätecode.
 */
package de.phytech.rimperio.mdm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import org.json.JSONObject

object Notify {
    private const val APPS = 2
    private const val PASSCODE = 3
    private const val FAMILY = 4
    private const val GRANTS = 5
    private const val UNLOCK = 6
    private const val CONSENT = 8
    private const val SAVES = 9
    private const val TRANSFER = 10
    const val STAY = 7

    private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java).also {
        it.createNotificationChannel(NotificationChannel("agent", "Verwaltung", NotificationManager.IMPORTANCE_HIGH))
    }

    private fun show(context: Context, id: Int, title: String, text: String, target: Intent, ongoing: Boolean = false, quiet: Boolean = false) {
        val open = PendingIntent.getActivity(context, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager(context).notify(id, Notification.Builder(context, "agent").setSmallIcon(R.drawable.ic_agent).setContentTitle(title)
            .setContentText(text).setStyle(Notification.BigTextStyle().bigText(text)).setContentIntent(open)
            .setAutoCancel(!ongoing).setOngoing(ongoing).setOnlyAlertOnce(quiet).build())
    }

    fun clear(context: Context) = manager(context).cancelAll()

    private fun page(context: Context) = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Leise Dauer-Benachrichtigung des Dienstes [Stay] – Android verlangt sie, und niemand soll sich wundern, warum die App läuft. */
    fun connected(context: Context): Notification {
        manager(context).createNotificationChannel(NotificationChannel("live", "Verbindung", NotificationManager.IMPORTANCE_MIN).apply { setShowBadge(false) })
        val open = PendingIntent.getActivity(context, STAY, page(context), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(context, "live").setSmallIcon(R.drawable.ic_agent).setContentTitle("Verbunden mit ${Store(context).org.ifEmpty { "RIMPERIO" }}")
            .setContentText("Änderungen der Verwaltung kommen sofort an.").setContentIntent(open).setOngoing(true).setShowWhen(false).build()
    }

    /** Eine Einstellung wartet auf eine Freigabe. Einmal Bescheid sagen, nicht bei jeder Meldung. */
    fun grants(context: Context, missing: List<String>) {
        val store = Store(context)
        val names = missing.sorted().joinToString(",")
        if (names == store.json("grants_asked").optString("names")) return
        store.putJson("grants_asked", JSONObject().put("names", names))
        if (missing.isEmpty()) return manager(context).cancel(GRANTS)
        show(context, GRANTS, "Eine Freigabe fehlt", "${store.org.ifEmpty { "Die Verwaltung" }} möchte eine Einstellung ändern. Tippen, um sie freizugeben: " +
            missing.joinToString(", ") { "„${Access.TITLES[it] ?: it}“" } + ".", page(context))
    }

    /** Die Verwaltung möchte etwas sichern, das die Person noch nicht erlaubt hat. Je Punkt einmal Bescheid sagen. */
    fun saves(context: Context, missing: List<String>) {
        val store = Store(context)
        val asked = store.json("saves_asked").optString("names")
        val names = missing.joinToString(",")
        if (names == asked) return
        store.putJson("saves_asked", JSONObject().put("names", names))
        if (missing.isEmpty()) return manager(context).cancel(SAVES)
        // Weniger als vorher: nur den Text kürzen, und auch das nur, wenn der Hinweis noch da ist.
        val fresh = missing.any { it !in asked.split(",") }
        if (fresh || manager(context).activeNotifications.any { it.id == SAVES }) show(context, SAVES, "Sicherung: Ihre Erlaubnis fehlt", "${store.org.ifEmpty { "Die Verwaltung" }} möchte sichern: " +
            missing.joinToString(", ") { Saves.label(it) } + ". Tippen, um zu entscheiden.", Intent(context, SavesActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), quiet = !fresh)
    }

    /** Ein gesicherter Stand liegt zum Zurückholen bereit ([Transfer]). */
    fun transfer(context: Context, order: JSONObject?) {
        val store = Store(context)
        val uuid = order?.optString("uuid").orEmpty()
        if (uuid == store.json("transfer_told").optString("uuid")) return
        store.putJson("transfer_told", JSONObject().put("uuid", uuid))
        if (uuid.isEmpty()) return manager(context).cancel(TRANSFER)
        show(context, TRANSFER, "Daten zurückholen", "Der Stand von „${order?.optString("name")}“ steht bereit. Tippen, um ihn auf dieses Handy zu holen.",
            Intent(context, TransferActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Freischaltung: Den Code trägt die Person direkt hier ein – wechselte sie die App, schlösse Android das Fenster mit dem Code. */
    fun unlock(context: Context, title: String, text: String, ask: Boolean) {
        val open = PendingIntent.getActivity(context, UNLOCK, Intent(context, UnlockActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val note = Notification.Builder(context, "agent").setSmallIcon(R.drawable.ic_agent).setContentTitle(title).setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setContentIntent(open).setAutoCancel(!ask).setOngoing(ask)
        if (ask) {
            val reply = PendingIntent.getBroadcast(context, UNLOCK, Intent(context, CodeReceiver::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0))
            note.addAction(Notification.Action.Builder(Icon.createWithResource(context, R.drawable.ic_agent), "Code eintragen", reply)
                .addRemoteInput(RemoteInput.Builder(Unlock.CODE).setLabel("Sechsstelliger Code").build()).setAllowGeneratedReplies(false).build())
        }
        manager(context).notify(UNLOCK, note.build())
    }

    fun unlocked(context: Context) = manager(context).cancel(UNLOCK)

    /** Jemand hat am PC die volle Verwaltung eingerichtet. */
    fun consent(context: Context) = show(context, CONSENT, "Volle Verwaltung bestätigen", "Auf diesem Handy ist die volle Verwaltung eingerichtet worden. " +
        "Tippen, um zuzustimmen oder abzulehnen. Bis dahin ändert sich nichts.", page(context))

    fun consented(context: Context) = manager(context).cancel(CONSENT)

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
            "Bitte installieren oder entfernen: $text", page(context))
        show(context, APPS, if (open.size == 1) "Bitte App installieren" else "Bitte ${open.size} Apps installieren", text,
            if (open.size == 1) Apps.store(open[0].second) else page(context))
    }

    /** Kindersicherung: bald ist Schluss oder jetzt. Bei [stop] erscheint gleich die Seite dazu statt einer Fehlermeldung der App. */
    fun family(context: Context, title: String, text: String, stop: Boolean = false) {
        if (title.isEmpty()) return manager(context).cancel(FAMILY)
        show(context, FAMILY, title, text, page(context))
        if (stop) runCatching { context.startActivity(page(context)) }
    }

    fun passcode(context: Context) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val fine = !Store(context).policy.has("passcode") || runCatching {
            dpm.isActivePasswordSufficient && (Setup.owner(context) ||
                dpm.getParentProfileInstance(Admin.component(context)).isActivePasswordSufficient)
        }.getOrDefault(true)
        if (fine) return manager(context).cancel(PASSCODE)
        show(context, PASSCODE, "Bitte einen sicheren Code einrichten", "Die Verwaltung verlangt einen Gerätecode. Tippen, um ihn jetzt festzulegen.",
            Intent(DevicePolicyManager.ACTION_SET_NEW_PASSWORD).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), ongoing = true)
    }
}
