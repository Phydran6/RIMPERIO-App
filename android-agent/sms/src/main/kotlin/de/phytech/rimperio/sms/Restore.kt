/*
 * Datei:        android-agent/sms/src/main/kotlin/de/phytech/rimperio/sms/Restore.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Zurückholen: Den Stand bringt „RIMPERIO Verwaltung“ (Door.kt), los geht es erst, wenn die Person auf „Zurückholen“ tippt (SmsActivity.kt).
 */
package de.phytech.rimperio.sms

import android.content.Context
import android.os.Bundle
import android.os.ParcelFileDescriptor
import de.phytech.rimperio.mdm.Problem
import java.io.File
import kotlin.concurrent.thread

object Restore {
    @Volatile var running = false
        private set
    /** So viele SMS sind durch. */
    @Volatile var done = 0
        private set
    /** Wie es ausging: „12 neu, 199 schon da“ oder warum nicht. Beides leer: noch nicht angefangen. */
    @Volatile var result = ""
        private set
    @Volatile var trouble = ""
        private set
    /** Die Person hat gelesen, wie es ausging. */
    @Volatile var seen = false
    /** Inzwischen angekommen: SMS, und MMS, die Android nicht abgeholt hat. */
    @Volatile var arrived = 0
        private set
    @Volatile var missed = 0
        private set
    /** Zeichnet die offene Seite neu. null = die Seite ist zu. */
    @Volatile var page: (() -> Unit)? = null

    private fun store(context: Context) = context.getSharedPreferences("zurueck", Context.MODE_PRIVATE)
    private fun file(context: Context) = File(context.filesDir, "zurueck.gz")

    fun pending(context: Context) = file(context).exists()
    fun total(context: Context) = store(context).getInt("total", 0)

    /** Diese App war vorher für SMS zuständig. */
    fun before(context: Context): String = store(context).getString("before", "").orEmpty()
    fun remember(context: Context, name: String) = store(context).edit().putString("before", name).apply()

    /** Beim Start der App: Was noch läuft, kann nicht von hier sein. Liegengebliebene SMS sind nach einem Tag weg. */
    fun tidy(context: Context) {
        Role.parts(context, false)
        file(context).takeIf { it.lastModified() < System.currentTimeMillis() - 24 * 3_600_000 }?.delete()
        val kept = store(context)
        result = kept.getString("result", "").orEmpty()
        trouble = kept.getString("trouble", "").orEmpty()
        arrived = kept.getInt("arrived", 0)
        missed = kept.getInt("missed", 0)
        seen = true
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

    fun take(context: Context, source: ParcelFileDescriptor): Int {
        if (running) throw Problem("Es läuft schon ein Zurückholen")
        clear(context)
        val file = file(context)
        try {
            ParcelFileDescriptor.AutoCloseInputStream(source).use { input -> file.outputStream().use { input.copyTo(it) } }
            return Messages.count(file).also { store(context).edit().putInt("total", it).apply() }
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    fun state(context: Context) = Bundle().apply {
        putBoolean("open", page != null)
        putBoolean("pending", pending(context))
        putBoolean("running", running)
        putInt("done", done)
        putInt("total", total(context))
        putString("result", result)
        putString("trouble", trouble)
        putString("note", note())
    }

    private fun clear(context: Context) {
        file(context).delete()
        done = 0
        result = ""
        trouble = ""
        seen = false
        arrived = 0
        missed = 0
        keep(context)
    }

    /** Die Person möchte nicht. */
    fun drop(context: Context) {
        if (running || !pending(context)) return
        val why = trouble.ifEmpty { "Am Handy abgebrochen" }
        clear(context)
        trouble = why
        keep(context)
        Role.parts(context, false)
    }

    /** Erst aufrufen, wenn diese App die SMS-App ist. Danach ist sie es noch: Die Seite gibt es zurück. Ist die Seite zu, geschieht das hier. */
    fun start(context: Context) {
        synchronized(this) {
            if (running) return
            running = true
        }
        trouble = ""
        thread(name = "zurueck") {
            try {
                result = Messages.restore(context, file(context)) { done = it; page?.invoke() }
                file(context).delete()
            } catch (error: Exception) {
                trouble = (error as? Problem)?.message ?: "Die SMS ließen sich nicht eintragen (${error.message ?: error.javaClass.simpleName})"
            }
            keep(context)
            running = false
            page?.invoke() ?: Role.parts(context, false)
        }
    }
}
