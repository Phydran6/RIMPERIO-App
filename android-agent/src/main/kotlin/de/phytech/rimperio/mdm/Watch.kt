/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Watch.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.31.12.30.00
 * Beschreibung: Sagt dem Server, was hier gerade passiert, damit man beim Sichern, Zurückholen und Umziehen live zusehen kann.
 */
package de.phytech.rimperio.mdm

import org.json.JSONArray
import org.json.JSONObject
import kotlin.concurrent.thread

/**
 * Nur zum Ansehen: Geht hier etwas schief oder kennt der Server das nicht (vor 0.98.0), läuft die Arbeit ungestört weiter.
 * Gesendet wird nebenher und höchstens alle [every] Millisekunden, immer das Neueste.
 */
object Watch {
    const val PATH = "/api/mdm/android/live"
    const val BACKUP = "backup"
    /** Zurückgeholt wird auch beim Umzug. */
    val RESTORE get() = if (Transfer.running) "transfer" else "restore"
    @Volatile var every = 2000L
    /** Nach einem Fehler ist so lange Ruhe: eine Minute, bei einem alten Server eine Stunde. */
    @Volatile private var quiet = 0L

    private val sending = Any()
    private var next: JSONObject? = null
    /** Wohin [next] gehört. Der Sender überlebt einen Auftrag kurz und darf sich darum nicht den ersten merken. */
    private var target: Store? = null
    private var lines = JSONArray()
    private var worker: Thread? = null
    /** Zuletzt Gemeldetes: Zweimal dasselbe braucht niemand. */
    private var said = ""

    /** Neuer Schritt, auf Wunsch mit Balken ([done] von [total]). */
    fun step(store: Store, what: String, text: String, done: Int = 0, total: Int = 0) {
        val now = "$what $done $total $text"
        synchronized(this) { if (now == said) return; said = now }
        put(store, what) {
            it.put("step", text.take(200))
            if (total > 0) it.put("done", done).put("total", total) else { it.remove("done"); it.remove("total") }
        }
    }

    /** Neue Zeile im Protokoll. [level]: info, success, warning, error */
    fun line(store: Store, what: String, text: String, level: String = "info") = put(store, what) {
        if (lines.length() < 50) lines.put(JSONObject().put("text", text.take(300)).put("level", level))
    }

    private fun put(store: Store, what: String, change: (JSONObject) -> Unit) {
        if (System.currentTimeMillis() < quiet) return
        synchronized(this) {
            target = store
            change(next?.takeIf { it.optString("what") == what } ?: JSONObject().put("what", what).also { next = it })
            if (worker == null) worker = thread(name = "live", isDaemon = true) { work() }
        }
    }

    private fun work() {
        var idle = 0
        while (true) {
            if (send()) idle = 0 else idle++
            synchronized(this) { if (next == null && idle > 5) { worker = null; return } }
            Thread.sleep(every)
        }
    }

    private fun send(): Boolean = synchronized(sending) {
        val (store, body) = synchronized(this) {
            val found = next ?: return false
            next = null
            // Kam dazu, während die letzte Meldung abgelehnt wurde
            if (System.currentTimeMillis() < quiet) { lines = JSONArray(); return false }
            if (lines.length() > 0) { found.put("lines", lines); lines = JSONArray() }
            target!! to found
        }
        try {
            Api(store).post(PATH, body, 5_000)
        } catch (error: Exception) {
            quiet = System.currentTimeMillis() + if (error is Refused && error.status in listOf(404, 405, 409)) 3_600_000 else 60_000
        }
        true
    }

    /** Vor der Abschlussmeldung: schickt den Rest. Danach kommt nichts mehr nach, was den Lauf beim Server wieder öffnen würde. */
    fun end() {
        send()
        synchronized(this) { said = "" }
    }

    /** Für Prüfungen: von vorn. */
    fun reset() = synchronized(sending) { synchronized(this) { next = null; lines = JSONArray(); said = ""; quiet = 0 } }
}
