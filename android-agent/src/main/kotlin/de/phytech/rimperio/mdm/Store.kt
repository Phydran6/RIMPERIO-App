/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Store.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Was sich die App merkt: Server, Geräteschlüssel, Soll-Zustand, Protokoll.
 */
package de.phytech.rimperio.mdm

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant

/** Liegt im privaten Speicher der App; andere Apps kommen nicht heran. */
class Store(val context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences("agent", Context.MODE_PRIVATE)

    /** Android schreibt eine Datei immer ganz neu. Was sich alle paar Sekunden ändert, liegt darum nicht neben dem großen Soll-Zustand. */
    private val busy: SharedPreferences = context.getSharedPreferences("agent_busy", Context.MODE_PRIVATE)

    private fun text(key: String): String = (if (key in BUSY) busy.getString(key, null) else null) ?: prefs.getString(key, "") ?: ""
    private fun put(key: String, value: String) {
        if (text(key) == value) return                      // steht schon so da
        (if (key in BUSY) busy else prefs).edit().putString(key, value).commit()
    }

    var server: String get() = text("server"); set(v) { put("server", v) }
    var code: String get() = text("code"); set(v) { put("code", v) }
    var pin: String get() = text("pin"); set(v) { put("pin", v) }
    var ca: String get() = text("ca"); set(v) { put("ca", v) }
    /** Art der Einladung laut Server: „owner“, „work“ oder „app“ (ohne Arbeitsprofil). "" = noch nicht gefragt. */
    var channel: String get() = text("channel"); set(v) { put("channel", v) }
    /** Wofür der Server da ist: „home“ (Familie) oder „company“ (Enterprise). "" = älterer Server, der es nicht sagt. */
    var mode: String get() = text("mode"); set(v) { put("mode", v) }
    /** Als was das Handy angemeldet ist: „owner“, „work“ oder „app“. Fassungen vor 1.9.0 haben es nicht notiert – dann gilt, was heute ist. */
    var kind: String
        get() = text("kind").ifEmpty {
            val dpm = context.getSystemService(android.app.admin.DevicePolicyManager::class.java)
            val now = if (dpm.isDeviceOwnerApp(context.packageName)) "owner" else if (dpm.isProfileOwnerApp(context.packageName)) "work" else "app"
            if (enrolled) put("kind", now)
            now
        }
        set(v) { put("kind", v) }
    var token: String get() = text("token"); set(v) { put("token", v) }
    var org: String get() = text("org"); set(v) { put("org", v) }
    var ident: String get() = text("ident"); set(v) { put("ident", v) }
    var error: String get() = text("error"); set(v) { put("error", v) }
    var lastContact: Long get() = busy.getLong("contact", prefs.getLong("contact", 0)); set(v) { busy.edit().putLong("contact", v).apply() }

    val enrolled: Boolean get() = token.isNotEmpty()

    /** Soll-Zustand, wie ihn der Server zuletzt geschickt hat. Nur zum Lesen: Alle teilen sich dasselbe Objekt, bis ein neuer kommt. */
    var policy: JSONObject
        get() {
            val now = text("policy")
            parsed?.let { (text, value) -> if (text == now) return value }
            return json("policy").also { parsed = now to it }
        }
        set(v) { put("policy", v.toString()) }
    /** Rückmeldung dazu: Teil -> "" (geklappt) oder Fehlertext. */
    var report: JSONObject get() = json("report"); set(v) { put("report", v.toString()) }
    /** Was wirklich gesetzt ist – damit es sich später wieder entfernen lässt. */
    var applied: JSONObject get() = json("applied"); set(v) { put("applied", v.toString()) }
    var appStates: JSONObject get() = json("app_states"); set(v) { put("app_states", v.toString()) }
    var lost: JSONObject get() = json("lost"); set(v) { put("lost", v.toString()) }

    /** Ergebnisse von Befehlen, die der Server noch nicht hat. */
    var results: JSONArray get() = list("results"); set(v) { put("results", v.toString()) }
    /** Erledigte Befehle: Kommt einer doppelt (Antwort ging verloren), läuft er nicht noch einmal. */
    var done: JSONArray get() = list("done"); set(v) { put("done", v.toString()) }

    var resetToken: ByteArray?
        get() = text("reset").takeIf { it.isNotEmpty() }?.let { java.util.Base64.getDecoder().decode(it) }
        set(v) { put("reset", v?.let { java.util.Base64.getEncoder().encodeToString(it) } ?: "") }

    fun json(key: String): JSONObject = runCatching { JSONObject(text(key)) }.getOrDefault(JSONObject())
    fun putJson(key: String, value: JSONObject) { put(key, value.toString()) }
    private fun list(key: String): JSONArray = runCatching { JSONArray(text(key)) }.getOrDefault(JSONArray())

    fun clear() { prefs.edit().clear().commit(); busy.edit().clear().commit() }

    // --- Protokoll: für „Protokoll des Agents holen“ --------------------------------------
    private val file get() = File(context.filesDir, "agent.log")

    fun log(message: String) {
        android.util.Log.i("RimperioMdm", message)
        synchronized(LOCK) {
            if (file.length() > 200_000) file.writeText(file.readText().takeLast(100_000))
            file.appendText("${Instant.now().toString().take(19)}Z $message\n")
        }
        Logs.add(context, listOf(Logs.Line(System.currentTimeMillis(), "info", "agent", message)))
    }

    fun logText(): String = synchronized(LOCK) { if (file.exists()) file.readText().takeLast(50_000) else "" }

    private companion object {
        val LOCK = Any()
        val BUSY = setOf("family_use", "family_state")
        @Volatile var parsed: Pair<String, JSONObject>? = null
    }
}

// --- Kleine Helfer für JSON ---------------------------------------------------------------
fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { getString(it) }
fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONObject.keyList(): List<String> = keys().asSequence().toList()
