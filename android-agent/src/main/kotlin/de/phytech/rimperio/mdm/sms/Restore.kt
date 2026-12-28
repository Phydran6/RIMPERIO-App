/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/sms/Restore.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.22.05.00
 * Beschreibung: Zurückholen: Den Stand bringt Sms.kt, los geht es erst, wenn die Person auf „Zurückholen“ tippt (SmsActivity.kt).
 */
package de.phytech.rimperio.mdm.sms

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.provider.Settings
import de.phytech.rimperio.mdm.Apps
import de.phytech.rimperio.mdm.Page
import de.phytech.rimperio.mdm.Problem
import de.phytech.rimperio.mdm.R
import de.phytech.rimperio.mdm.Sms
import java.io.File
import kotlin.concurrent.thread

object Restore {
    @Volatile var running = false
        private set
    /** Ein Stand liegt bereit, und jemand wartet darauf ([Sms.restore]). */
    @Volatile var pending = false
        private set
    /** So viele SMS sind durch. */
    @Volatile var done = 0
        private set
    /** Wie es ausging: „12 neu, 199 schon da“ oder warum nicht. Beides leer: noch nicht angefangen. */
    @Volatile var result = ""
        private set
    @Volatile var trouble = ""
        private set
    /** Das Ergebnis ist gespeichert: Jetzt darf die SMS-App von vorher wieder dran. Dabei beendet Android diese App. */
    @Volatile var free = true
        private set
    /** Inzwischen angekommen: SMS, und MMS, die Android nicht abgeholt hat. */
    @Volatile var arrived = 0
        private set
    @Volatile var missed = 0
        private set
    /** Zeichnet die offene Seite neu. null = die Seite ist zu. */
    @Volatile var page: (() -> Unit)? = null

    private fun store(context: Context) = context.getSharedPreferences("zurueck", Context.MODE_PRIVATE)
    private fun file(context: Context) = File(context.filesDir, "zurueck.gz")

    fun total(context: Context) = store(context).getInt("total", 0)

    /** Diese App war vorher für SMS zuständig. */
    fun before(context: Context): String = store(context).getString("before", "").orEmpty()
    fun remember(context: Context, name: String) = store(context).edit().putString("before", name).apply()

    /** Beim Start der App: Was vorher lief, ist abgebrochen. Liegengebliebene SMS kommen weg. */
    fun tidy(context: Context) {
        Role.parts(context, false)
        file(context).delete()
        pending = false
        val kept = store(context)
        result = kept.getString("result", "").orEmpty()
        trouble = kept.getString("trouble", "").orEmpty()
        arrived = kept.getInt("arrived", 0)
        missed = kept.getInt("missed", 0)
        free = true
    }

    /** Wechselt die SMS-App zurück, beendet Android diese hier. Wie es ausging, muss danach noch zu erfahren sein. */
    private fun keep(context: Context) {
        store(context).edit().putString("result", result).putString("trouble", trouble).putInt("arrived", arrived).putInt("missed", missed).commit()
    }

    fun arrived(context: Context, lost: Boolean = false) {
        synchronized(this) { if (lost) missed++ else arrived++ }
        keep(context)
    }

    /** Was inzwischen kam. Geklingelt hat dabei nichts, darum erfährt es die Person so. */
    fun note() = listOfNotNull(
        when (arrived) {
            0 -> null
            1 -> "Inzwischen ist eine SMS angekommen. Sie steht ungelesen im Eingang."
            else -> "Inzwischen sind $arrived SMS angekommen. Sie stehen ungelesen im Eingang."
        },
        if (missed == 0) null else "Inzwischen wollte eine MMS ankommen. Sie ließ sich nicht abholen, bitte noch einmal schicken lassen.").joinToString(" ")

    fun take(context: Context, source: File): Int {
        if (running) throw Problem("Es läuft schon ein Zurückholen")
        clear(context)
        val file = file(context)
        try {
            source.copyTo(file, overwrite = true)
            return Messages.count(file).also { store(context).edit().putInt("total", it).apply(); pending = true }
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    private fun clear(context: Context) {
        file(context).delete()
        pending = false
        done = 0
        result = ""
        trouble = ""
        arrived = 0
        missed = 0
        free = true
        keep(context)
    }

    /** Die Person möchte nicht. */
    fun drop(context: Context) {
        if (running || !pending) return
        val why = trouble.ifEmpty { "Am Handy abgebrochen" }
        clear(context)
        trouble = why
        keep(context)
        Role.parts(context, false)
    }

    /** Erst aufrufen, wenn diese App die SMS-App ist. Danach ist sie es noch, bis [release] kommt. */
    fun start(context: Context) {
        synchronized(this) {
            if (running) return
            running = true
        }
        trouble = ""
        free = false
        thread(name = "zurueck") {
            try {
                result = Messages.restore(context, file(context)) { done = it; page?.invoke() }
            } catch (error: Exception) {
                trouble = (error as? Problem)?.message ?: "Die SMS ließen sich nicht eintragen (${error.message ?: error.javaClass.simpleName})"
            }
            file(context).delete()
            keep(context)
            pending = false
            running = false
            page?.invoke()
        }
    }

    /** Wie es ausging, ist notiert. Die offene Seite gibt die Aufgabe zurück, sonst geschieht es hier. [said]: Das soll danach noch dastehen. */
    fun release(context: Context, said: String) {
        store(context).edit().putBoolean("told", false).putString("said", said).commit()
        free = true
        page?.invoke() ?: Role.parts(context, false)
    }

    /** Was nach dem Zurückholen noch offen ist: wie es ausging, die gewohnte SMS-App wieder einstellen, und was inzwischen ankam. */
    fun after(page: Page, activity: Activity, redraw: () -> Unit) {
        val kept = store(activity)
        // Solange Android noch wechselt, stimmt die Auskunft über die SMS-App nicht.
        if (kept.getBoolean("told", true) || Role.held(activity) || Role.holder(activity).isEmpty()) return
        // Ist die gewohnte wieder dran, ist das erledigt: Wer später selbst wechselt, will keine Erinnerung.
        if (before(activity) == Role.holder(activity)) remember(activity, "")
        val name = before(activity).takeIf { it.isNotEmpty() && Apps.installed(activity, it) }?.let { Role.label(activity, it) }
        val said = kept.getString("said", "").orEmpty()
        val note = note()
        fun told() { kept.edit().putBoolean("told", true).putString("before", "").commit() }
        if (name == null && said.isEmpty() && note.isEmpty()) return told()
        page.card(if (name == null) R.color.good else R.color.warn) {
            if (said.isNotEmpty()) { heading("SMS zurückgeholt"); text("$said. In der SMS-App dauert es manchmal einen Moment, bis alles zu sehen ist.", R.color.ink) }
            if (name != null) {
                heading("Ihre SMS-App ist gerade eine andere")
                text("Vor dem Zurückholen war es „$name“. Zum Ändern auf der nächsten Seite „SMS-App“ antippen.", R.color.ink)
                button("Einstellungen öffnen") { runCatching { activity.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)) } }
            }
            if (note.isNotEmpty()) text(note, R.color.ink, top = 14)
            button(if (name == null) "Verstanden" else "So lassen", main = false) { told(); redraw() }
        }
    }
}
