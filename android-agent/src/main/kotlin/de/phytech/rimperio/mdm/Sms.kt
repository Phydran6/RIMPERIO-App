/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Sms.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.19.40.00
 * Beschreibung: SMS sichern und zurückholen (nur Family), und die frühere Zusatz-App „RIMPERIO SMS“ wieder loswerden.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import de.phytech.rimperio.mdm.sms.Messages
import de.phytech.rimperio.mdm.sms.Restore
import de.phytech.rimperio.mdm.sms.Role
import de.phytech.rimperio.mdm.sms.SmsActivity
import java.io.File

/** Beim Start: Wurde die App beendet, während sie die SMS-App war, gibt sie die Aufgabe jetzt zurück. */
class App : Application() {
    override fun onCreate() { super.onCreate(); Restore.tidy(this) }
}

object Sms : Record("sms", "SMS", "Textnachrichten aus Eingang und Gesendet, ohne Bilder. RIMPERIO verschickt keine SMS. Android fragt trotzdem nach „senden und ansehen“, weil beides zusammengehört.",
                    listOf(Manifest.permission.READ_SMS)) {
    /** Wie oft [restore] nachsieht, und wie lange die Person dafür Zeit hat, in Millisekunden. */
    @Volatile var pause = 500L
    @Volatile var patience = 120_000L

    /** Nur Fassungen mit „-Psms“ haben die Rechte dafür (build.gradle.kts). */
    override fun obstacle(context: Context) = when {
        !context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY) -> "Dieses Gerät hat keine SMS"
        !BuildConfig.SMS -> "Diese Fassung von MDM RIMPERIO sichert keine SMS"
        else -> ""
    }

    /** Zum Zurückholen fragt Android auf der Seite dafür. */
    override fun ready(context: Context) = true

    override fun write(context: Context, target: File) = Written(Messages.save(context, target))

    /**
     * Eintragen lässt Android nur die SMS-App des Handys. Darum geht es auf einer eigenen Seite weiter: Dort stimmt die Person zu.
     * Danach muss [release] folgen, auch wenn es nicht geklappt hat.
     */
    override fun restore(context: Context, source: File): String {
        Restore.take(context, source)
        runCatching { context.startActivity(Intent(context, SmsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        var seen = System.currentTimeMillis()
        while (true) {
            Thread.sleep(pause)
            if (Restore.running) { seen = System.currentTimeMillis(); continue }
            if (Restore.result.isNotEmpty()) return Restore.result
            if (Restore.trouble.isNotEmpty()) throw Problem(Restore.trouble)
            // Auf der offenen Seite kann die Person es noch einmal versuchen.
            if (Restore.page != null) seen = System.currentTimeMillis()
            if (System.currentTimeMillis() - seen < patience) continue
            Restore.drop(context)
            throw Problem("Am Handy nicht bestätigt")
        }
    }

    /**
     * Die SMS-App von vorher kommt wieder dran. Dabei beendet Android diese App nach ein paar Sekunden – was danach noch gebraucht wird, muss
     * vorher gespeichert sein. [said] steht beim nächsten Öffnen da ([Restore.after]). Kehrt zurück, falls Android sie doch weiterlaufen lässt.
     */
    fun release(context: Context, said: String = "") {
        Restore.release(context, said)
        var round = 0
        while (Role.held(context) && round++ < 60) Thread.sleep(pause)
    }
}

/** Version 1.11.0 bis 1.13.0 hat SMS über eine zweite App gelesen. Die braucht es nicht mehr. */
object Addon {
    const val NAME = "de.phytech.rimperio.sms"

    fun here(context: Context) = Apps.installed(context, NAME)

    /** Bei voller Verwaltung geht sie still. Sonst fragt Android, darum nur über den Knopf auf der Karte. */
    fun drop(context: Context, store: Store) {
        if (Setup.owner(context) && here(context)) runCatching { Apps(context, store).uninstall(NAME) }.onFailure { store.log("$NAME: ${it.message}") }
    }

    fun card(page: Page, context: Context, remove: () -> Unit) {
        if (here(context)) page.card(R.color.warn) {
            heading("„RIMPERIO SMS“ kann weg")
            text("Die zweite App wird nicht mehr gebraucht. Schon gesicherte SMS bleiben auf dem Server.", R.color.ink)
            button("„RIMPERIO SMS“ entfernen", work = remove)
        }
    }
}
