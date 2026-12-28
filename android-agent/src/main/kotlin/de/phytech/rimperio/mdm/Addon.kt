/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Addon.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: SMS sichern und zurückholen (nur Family) über die Zusatz-App „RIMPERIO SMS“ (android-agent/sms): installieren, fragen, abholen, entfernen.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.Settings
import android.provider.Telephony
import org.json.JSONObject
import java.io.File

/**
 * SMS liest eine eigene App: Play Protect sperrt Apps, die SMS lesen wollen und nicht aus dem Play Store kommen. Trifft es die Zusatz-App, fehlen
 * nur die SMS; die Verwaltung läuft weiter. Sie hat kein Internet, verschickt nichts und spricht nur mit dieser App (sms/…/Door.kt).
 */
object Addon {
    const val NAME = "de.phytech.rimperio.sms"
    const val TITLE = "RIMPERIO SMS"
    private const val FILE = "sms.apk"
    private const val AFTER = "sms_after"
    private val DOOR: Uri = Uri.parse("content://$NAME")

    fun here(context: Context) = Apps.installed(context, NAME)

    /** Nur die echte: Eine fremde App gleichen Namens bekäme beim Zurückholen sonst die SMS. */
    private fun genuine(context: Context) = context.packageManager.checkSignatures(context.packageName, NAME) == PackageManager.SIGNATURE_MATCH

    /** Hat die Person ihr erlaubt, SMS zu lesen? */
    fun allowed(context: Context) = genuine(context) && context.packageManager.checkPermission(Manifest.permission.READ_SMS, NAME) == PackageManager.PERMISSION_GRANTED

    /** Sie ist noch da, wird hier aber nicht (mehr) gebraucht. */
    fun spare(context: Context, store: Store) = here(context) && Saves(context, store).let { Sms.key !in it.wanted() || it.state(Sms.key) == Saves.OFF } && !store.policy.has("transfer")

    /** Dann steht auf der Seite, wie man sie loswird. */
    fun card(page: Page, context: Context, store: Store, remove: () -> Unit) {
        if (spare(context, store)) page.card {
            heading("Zusatz-App „$TITLE“")
            text("SMS werden nicht gesichert. Die App wird nicht mehr gebraucht.")
            button("Zusatz-App entfernen", main = false, work = remove)
        }
    }

    /** Die SMS-App des Handys. "" = die Zusatz-App ist es noch, oder Android wechselt gerade. */
    fun texting(context: Context) = Telephony.Sms.getDefaultSmsPackage(context).orEmpty().let { if (it == NAME) "" else it }

    /**
     * Die SMS sind eingetragen. Jetzt nimmt Android der Zusatz-App die Aufgabe wieder ab, beendet sie dabei und setzt die SMS-App ein, die ab
     * Werk dafür da ist. Das dauert ein paar Sekunden. War es vorher eine andere ([before]), erfährt es die Person hier ([after]).
     */
    fun settle(context: Context, before: String) {
        var round = 0
        while (texting(context).isEmpty() && round++ < 60) Thread.sleep(Sms.pause)
        val store = Store(context)
        val note = runCatching { call(context, "state").getString("note") }.getOrNull().orEmpty()
        val app = before.ifEmpty { store.json(AFTER).optString("app") }
        store.putJson(AFTER, JSONObject().put("app", if (app == texting(context)) "" else app).put("note", note))
    }

    /** Was nach dem Zurückholen noch offen ist: die gewohnte SMS-App wieder einstellen, und was inzwischen ankam. */
    fun after(page: Page, activity: Activity, store: Store, redraw: () -> Unit) {
        val left = store.json(AFTER)
        if (left.length() == 0) return
        // Ist die gewohnte wieder dran, ist das erledigt: Wer später selbst wechselt, will keine Erinnerung.
        if (left.optString("app") == texting(activity)) store.putJson(AFTER, left.put("app", ""))
        val note = left.optString("note")
        val name = Apps.info(activity, left.optString("app"))?.applicationInfo?.loadLabel(activity.packageManager)
        if (name == null && note.isEmpty()) return store.putJson(AFTER, JSONObject())
        page.card(R.color.warn) {
            if (name != null) {
                heading("Ihre SMS-App ist gerade eine andere")
                text("Vor dem Zurückholen war es „$name“. Zum Ändern auf der nächsten Seite „SMS-App“ antippen.", R.color.ink)
                button("Einstellungen öffnen") { runCatching { activity.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)) } }
            }
            if (note.isNotEmpty()) text(note, R.color.ink, top = if (name == null) 0 else 14)
            button(if (name == null) "Verstanden" else "So lassen", main = false) { store.putJson(AFTER, JSONObject()); redraw() }
        }
    }

    fun call(context: Context, method: String, file: ParcelFileDescriptor? = null): Bundle {
        if (!here(context)) throw Problem("Auf dem Handy fehlt die Zusatz-App „$TITLE“")
        if (!genuine(context)) throw Problem("Die App „$TITLE“ auf diesem Handy stammt nicht von RIMPERIO")
        val more = Bundle().apply { if (file != null) putParcelable("file", file) }
        // „Unstable“: Beendet Android die Zusatz-App mittendrin, nimmt es sonst diese hier mit.
        val answer = runCatching { context.contentResolver.acquireUnstableContentProviderClient(DOOR)?.use { it.call(method, null, more) } }.onFailure { Store(context).log("$TITLE, $method: $it") }.getOrNull()
            ?: throw Problem("„$TITLE“ antwortet nicht. Bitte die App am Handy einmal öffnen")
        answer.getString("problem")?.let { throw Problem(it) }
        return answer
    }

    /** Vom eigenen Server holen und installieren. Das bestätigt die Person, außer bei voller Verwaltung. */
    fun install(context: Context, store: Store) {
        val offer = store.policy.optJSONObject("sms") ?: throw Problem("Die Zusatz-App „$TITLE“ liegt noch nicht auf dem Server. Er holt sie von selbst, bitte später noch einmal versuchen")
        try {
            Apps(context, store).renew(NAME, FILE, offer, byHand = true)
        } catch (error: Problem) {
            throw if (error.message != Apps.PROTECT) error else Problem("${Apps.PROTECT}. Alles andere wird trotzdem gesichert. Für SMS bleibt die Sicherung von Google: " +
                "Einstellungen → Google → Alle Dienste → Sicherung & Wiederherstellung")
        }
    }

    /** Neue Fassung, wenn sie sich still installieren lässt. Von selbst kommt die App nie auf das Handy. */
    fun update(context: Context, store: Store) { if (here(context)) Apps(context, store).renew(NAME, FILE, store.policy.optJSONObject("sms"), byHand = false) }

    /** Seite der Zusatz-App. [allow]: Es geht nur um die Erlaubnis, danach schließt sie sich selbst. */
    fun open(context: Context, allow: Boolean) =
        context.startActivity(Intent().setClassName(NAME, "$NAME.SmsActivity").putExtra("allow", allow).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

object Sms : Record("sms", "SMS", "Textnachrichten aus Eingang und Gesendet, ohne Bilder. Dafür kommt die kleine Zusatz-App „${Addon.TITLE}“ dazu; sie hat keinen Zugang zum Internet.") {
    /** Wie oft [restore] nachsieht, und wie lange die Person dafür Zeit hat, in Millisekunden. */
    @Volatile var pause = 500L
    @Volatile var patience = 120_000L

    override fun obstacle(context: Context) = if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)) "" else "Dieses Gerät hat keine SMS"
    override fun permitted(context: Context) = Addon.allowed(context)

    /** Zum Zurückholen fragt die Zusatz-App selbst. */
    override fun ready(context: Context) = true

    override fun write(context: Context, target: File): Written {
        val mode = ParcelFileDescriptor.MODE_WRITE_ONLY or ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE
        return Written(ParcelFileDescriptor.open(target, mode).use { Addon.call(context, "save", it) }.getInt("count"))
    }

    /** Eintragen lässt Android nur die SMS-App des Handys. Darum geht es auf der Seite der Zusatz-App weiter: Dort stimmt die Person zu. */
    override fun restore(context: Context, source: File): String {
        if (!Addon.here(context)) Addon.install(context, Store(context))
        val before = Addon.texting(context)
        ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY).use { Addon.call(context, "take", it) }
        runCatching { Addon.open(context, allow = false) }
        var seen = System.currentTimeMillis()
        while (true) {
            Thread.sleep(pause)
            val now = Addon.call(context, "state")
            now.getString("result").orEmpty().takeIf { it.isNotEmpty() }?.let { Addon.settle(context, before); return it }
            // Auf der offenen Seite kann die Person es noch einmal versuchen.
            if (now.getBoolean("open") && now.getBoolean("pending") || now.getBoolean("running")) { seen = System.currentTimeMillis(); continue }
            val trouble = now.getString("trouble").orEmpty()
            if (trouble.isNotEmpty()) throw Problem(trouble)
            if (now.getBoolean("pending") && System.currentTimeMillis() - seen < patience) continue
            runCatching { Addon.call(context, "drop") }
            throw Problem("Am Handy nicht bestätigt")
        }
    }
}
