/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Logs.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.21.00.00
 * Beschreibung: Logs für den Server: eigenes Protokoll, Sicherheitsprotokoll von Android, auf Wunsch Netzwerkverbindungen.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.admin.ConnectEvent
import android.app.admin.DevicePolicyManager
import android.app.admin.DnsEvent
import android.app.admin.SecurityLog
import android.content.Context
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.UUID

/** Zeilen warten in einer Datei, bis der Server sie bestätigt hat. Die Schalter dafür stehen im Soll-Zustand (`report.logs`). */
object Logs {
    private const val LIMIT = 8_000_000L
    private const val BATCH = 1000
    private val lock = Any()

    class Line(val at: Long, val level: String, val source: String, val message: String)

    private fun file(context: Context) = File(context.filesDir, "logs.jsonl")
    /** Was gerade hinausgeht. Neues landet derweil in [file]; so muss nicht nach jedem Paket alles neu geschrieben werden. */
    private fun outgoing(context: Context) = File(context.filesDir, "logs-sending.jsonl")

    fun sources(store: Store): Set<String> = store.policy.optJSONObject("report")?.optJSONArray("logs").strings().toSet()

    fun add(context: Context, lines: List<Line>) {
        val wanted = sources(Store(context))
        val text = buildString {
            for (line in lines) if (line.source in wanted) append(JSONObject().put("key", UUID.randomUUID().toString()).put("at", line.at)
                .put("level", line.level).put("source", line.source).put("message", line.message.take(4000))).append('\n')
        }
        if (text.isEmpty()) return
        synchronized(lock) {
            val file = file(context)
            // Lange ohne Server: Die ältesten Zeilen weichen, das Handy läuft nicht voll.
            if (file.length() > LIMIT) file.readLines().let { old -> file.writeText(old.drop(old.size / 2).joinToString("") { "$it\n" }) }
            file.appendText(text)
        }
    }

    /** Alles Wartende schicken. Klappt es nicht, bleibt es liegen – das Melden selbst stört das nicht. */
    fun send(context: Context, store: Store) {
        if (sources(store).isEmpty()) return clear(context)
        try {
            if (outgoing(context).exists()) ship(context, store)            // Rest vom letzten Mal
            if (!synchronized(lock) { file(context).let { it.length() > 0 && !outgoing(context).exists() && it.renameTo(outgoing(context)) } }) return
            ship(context, store)
        } catch (error: IOException) {
            android.util.Log.w("RimperioMdm", "Logs: ${error.message}")      // nicht ins eigene Protokoll, sonst wächst es daran
        }
    }

    private fun ship(context: Context, store: Store) {
        val source = outgoing(context)
        var sent = 0
        try {
            source.useLines { all ->
                for (part in all.chunked(BATCH).take(20)) {
                    val lines = JSONArray()
                    for (line in part) runCatching { JSONObject(line) }.getOrNull()?.let { lines.put(it) }
                    Api(store).post("/api/mdm/android/logs", JSONObject().put("lines", lines))
                    sent += part.size
                }
            }
        } finally {
            if (sent > 0 || source.length() == 0L) {
                val rest = File(context.filesDir, "logs-rest.jsonl")
                val left = source.useLines { all -> rest.bufferedWriter().use { out -> all.drop(sent).onEach { out.append(it).append('\n') }.count() } }
                if (left == 0) { rest.delete(); source.delete() } else rest.renameTo(source)
            }
        }
    }

    fun clear(context: Context) { synchronized(lock) { file(context).delete(); outgoing(context).delete() } }

    // --- Was Android mitschreibt ------------------------------------------------------------
    /** Mitschreiben ein- oder ausschalten. Nur auf vollständig verwalteten Geräten. */
    fun switch(context: Context, store: Store, applied: JSONObject) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        if (!Setup.owner(context)) return
        val wanted = sources(store)
        val before = applied.optJSONArray("logs").strings().toSet()
        val now = mutableListOf<String>()
        for ((name, set) in listOf<Pair<String, (Boolean) -> Unit>>("security" to { dpm.setSecurityLoggingEnabled(Admin.component(context), it) },
            "network" to { dpm.setNetworkLoggingEnabled(Admin.component(context), it) })) {
            if (name !in wanted && name !in before) continue
            if (name in wanted && name in before) { now += name; continue }
            runCatching { set(name in wanted) }
                .onSuccess { if (name in wanted) now += name }
                // Zum Beispiel, solange es weitere Benutzer oder einen „sicheren Ordner“ gibt.
                .onFailure { store.log("Android schreibt nicht mit ($name): ${it.message}") }
        }
        applied.put("logs", JSONArray(now))
    }

    fun security(context: Context) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        add(context, dpm.retrieveSecurityLogs(Admin.component(context)).orEmpty().map { event ->
            val data = flat(event.data)
            Line(event.timeNanos / 1_000_000, level(event.tag, data), "security", text(event.tag, data))
        })
    }

    fun network(context: Context, token: Long) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        add(context, dpm.retrieveNetworkLogs(Admin.component(context), token).orEmpty().mapNotNull { event ->
            when (event) {
                is DnsEvent -> "${event.packageName} fragt nach ${event.hostname}"
                is ConnectEvent -> "${event.packageName} verbindet sich mit ${event.inetAddress.hostAddress}:${event.port}"
                else -> null
            }?.let { Line(event.timestamp, "debug", "network", it) }
        })
    }

    private fun flat(data: Any?): List<String> = when (data) {
        null -> emptyList()
        is Array<*> -> data.flatMap { flat(it) }
        else -> listOf(data.toString())
    }

    @SuppressLint("InlinedApi")
    fun level(tag: Int, data: List<String>): String = when (tag) {
        SecurityLog.TAG_KEYGUARD_DISMISS_AUTH_ATTEMPT -> if (data.firstOrNull() == "0") "warning" else "info"
        SecurityLog.TAG_APP_PROCESS_START -> "debug"
        SecurityLog.TAG_ADB_SHELL_INTERACTIVE, SecurityLog.TAG_ADB_SHELL_CMD, SecurityLog.TAG_CERT_AUTHORITY_INSTALLED,
        SecurityLog.TAG_CERT_VALIDATION_FAILURE, SecurityLog.TAG_LOG_BUFFER_SIZE_CRITICAL -> "warning"
        SecurityLog.TAG_WIPE_FAILURE, SecurityLog.TAG_KEY_INTEGRITY_VIOLATION -> "error"
        else -> "info"
    }

    fun text(tag: Int, data: List<String>): String = when {
        tag == SecurityLog.TAG_KEYGUARD_DISMISS_AUTH_ATTEMPT -> if (data.firstOrNull() == "0") "Entsperren fehlgeschlagen" else "Entsperren: Code oder Fingerabdruck stimmt"
        tag == SecurityLog.TAG_APP_PROCESS_START -> "App gestartet: ${data.firstOrNull().orEmpty()}"
        else -> (NAMES[tag] ?: "Ereignis $tag") + if (data.isEmpty()) "" else ": ${data.joinToString(", ")}"
    }

    @SuppressLint("InlinedApi")
    private val NAMES = mapOf(
        SecurityLog.TAG_ADB_SHELL_INTERACTIVE to "USB-Debugging: Konsole geöffnet", SecurityLog.TAG_ADB_SHELL_CMD to "USB-Debugging: Befehl",
        SecurityLog.TAG_SYNC_RECV_FILE to "USB-Debugging: Datei vom Gerät geholt", SecurityLog.TAG_SYNC_SEND_FILE to "USB-Debugging: Datei aufs Gerät kopiert",
        SecurityLog.TAG_KEYGUARD_DISMISSED to "Bildschirm entsperrt", SecurityLog.TAG_KEYGUARD_SECURED to "Bildschirm gesperrt",
        SecurityLog.TAG_OS_STARTUP to "Android gestartet", SecurityLog.TAG_OS_SHUTDOWN to "Android heruntergefahren",
        SecurityLog.TAG_LOGGING_STARTED to "Mitschreiben begonnen", SecurityLog.TAG_LOGGING_STOPPED to "Mitschreiben beendet",
        SecurityLog.TAG_MEDIA_MOUNT to "Speicher eingelegt", SecurityLog.TAG_MEDIA_UNMOUNT to "Speicher entfernt",
        SecurityLog.TAG_LOG_BUFFER_SIZE_CRITICAL to "Protokoll von Android fast voll", SecurityLog.TAG_REMOTE_LOCK to "Aus der Ferne gesperrt",
        SecurityLog.TAG_WIPE_FAILURE to "Zurücksetzen fehlgeschlagen", SecurityLog.TAG_KEY_GENERATED to "Schlüssel erzeugt",
        SecurityLog.TAG_KEY_IMPORT to "Schlüssel eingespielt", SecurityLog.TAG_KEY_DESTRUCTION to "Schlüssel gelöscht",
        SecurityLog.TAG_KEY_INTEGRITY_VIOLATION to "Schlüssel beschädigt", SecurityLog.TAG_USER_RESTRICTION_ADDED to "Einschränkung gesetzt",
        SecurityLog.TAG_USER_RESTRICTION_REMOVED to "Einschränkung aufgehoben", SecurityLog.TAG_CERT_AUTHORITY_INSTALLED to "Zertifizierungsstelle installiert",
        SecurityLog.TAG_CERT_AUTHORITY_REMOVED to "Zertifizierungsstelle entfernt", SecurityLog.TAG_CERT_VALIDATION_FAILURE to "Zertifikat abgelehnt",
        SecurityLog.TAG_CRYPTO_SELF_TEST_COMPLETED to "Selbsttest der Verschlüsselung", SecurityLog.TAG_CAMERA_POLICY_SET to "Vorgabe Kamera",
        SecurityLog.TAG_PASSWORD_CHANGED to "Gerätecode geändert", SecurityLog.TAG_WIFI_CONNECTION to "WLAN verbunden",
        SecurityLog.TAG_WIFI_DISCONNECTION to "WLAN getrennt", SecurityLog.TAG_BLUETOOTH_CONNECTION to "Bluetooth verbunden",
        SecurityLog.TAG_BLUETOOTH_DISCONNECTION to "Bluetooth getrennt", SecurityLog.TAG_PACKAGE_INSTALLED to "App installiert",
        SecurityLog.TAG_PACKAGE_UPDATED to "App aktualisiert", SecurityLog.TAG_PACKAGE_UNINSTALLED to "App entfernt",
        SecurityLog.TAG_BACKUP_SERVICE_TOGGLED to "Sicherungsdienst umgeschaltet",
        SecurityLog.TAG_MAX_PASSWORD_ATTEMPTS_SET to "Vorgabe Fehlversuche", SecurityLog.TAG_MAX_SCREEN_LOCK_TIMEOUT_SET to "Vorgabe Sperrzeit",
        SecurityLog.TAG_PASSWORD_COMPLEXITY_SET to "Vorgabe Gerätecode", SecurityLog.TAG_PASSWORD_COMPLEXITY_REQUIRED to "Vorgabe Gerätecode",
        SecurityLog.TAG_PASSWORD_EXPIRATION_SET to "Vorgabe Ablauf des Codes", SecurityLog.TAG_PASSWORD_HISTORY_LENGTH_SET to "Vorgabe alte Codes",
        SecurityLog.TAG_KEYGUARD_DISABLED_FEATURES_SET to "Vorgabe Sperrbildschirm",
    )
}
