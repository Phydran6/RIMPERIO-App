/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Transfer.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.31.12.00.00
 * Beschreibung: Umzug (nur Family): alles Gesicherte eines Handys auf dieses holen – Kontakte, SMS und Ähnliches, Apps, Dateien.
 */
package de.phytech.rimperio.mdm

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/**
 * Die Verwaltung stellt den Auftrag (Server: mdm/transfer.py), los geht es erst, wenn die Person hier auf „Jetzt zurückholen“ tippt.
 * Läuft weiter, wenn die Seite zugeht. Nach einer Unterbrechung geht es dort weiter, wo es war.
 */
object Transfer {
    const val PATH = "/api/mdm/android/transfer"
    private const val STORE = "transfer"
    /** So steht ein ganz gescheitertes Stück im Fortschritt: „SMS: nicht möglich (…)“ */
    private const val FAILED = ": nicht möglich ("
    /** Vor dem nächsten Versuch, in Millisekunden. */
    @Volatile var pause = 3000L

    @Volatile var running = false
        private set
    /** Was gerade passiert, in einem Satz. */
    @Volatile var step = ""
        private set
    /** Warum es nicht weitergeht. "" = angehalten oder fertig. */
    @Volatile var trouble = ""
        private set
    @Volatile private var halt = false
    @Volatile private var reported = 0L
    /** Zeichnet die offene Seite neu. */
    @Volatile var page: (() -> Unit)? = null

    private class Halt : Exception()

    fun plan(store: Store) = JSONObject(Api(store).get(PATH))

    /** Was von diesem Auftrag schon erledigt ist. */
    class Progress(private val store: Store, uuid: String) {
        private val state = store.json(STORE).takeIf { it.optString("uuid") == uuid } ?: JSONObject().put("uuid", uuid)
        /** Nummer des Stands -> „Kontakte: 12 neu“ */
        val data = part("data")
        /** App -> "" (geklappt) oder warum nicht */
        val apps = part("apps")
        val begun get() = data.length() + apps.length() + after > 0 || complete
        val complete get() = state.optBoolean("complete")
        val after get() = state.optInt("after")
        val got get() = state.optInt("got")
        val there get() = state.optInt("there")
        val failed get() = state.optInt("failed")
        val why get() = state.optString("why")

        private fun part(name: String) = state.optJSONObject(name) ?: JSONObject().also { state.put(name, it) }
        fun keep() = store.putJson(STORE, state)
        /** Nach den SMS beendet Android die App. Dann geht es beim nächsten Öffnen von selbst weiter. */
        val resume get() = state.optBoolean("resume")
        fun resume(on: Boolean) { state.put("resume", on); keep() }
        fun complete(on: Boolean) { state.put("complete", on); keep() }
        fun files(after: Int, got: Int, there: Int, failed: Int, why: String) {
            state.put("after", after).put("got", this.got + got).put("there", this.there + there).put("failed", this.failed + failed)
            if (this.why.isEmpty()) state.put("why", why)
            keep()
        }

        /** Was nicht gekommen ist. */
        private fun lost() = data.keyList().filter { FAILED in data.optString(it) } to apps.keyList().filter { apps.optString(it).isNotEmpty() }
        /** Fehlt noch etwas? */
        val open get() = lost().let { it.first.isNotEmpty() || it.second.isNotEmpty() }

        /** Das Fehlende noch einmal versuchen. */
        fun retry() { lost().let { it.first.forEach(data::remove); it.second.forEach(apps::remove) }; complete(false) }

        fun said() = lines().joinToString(". ") { it.first }.take(480)

        /** Je Teil ein Satz, und ob dabei alles geklappt hat. */
        fun lines(): List<Pair<String, Boolean>> {
            val fine = apps.keyList().count { apps.optString(it).isEmpty() }
            return data.keyList().sortedBy { it.toIntOrNull() ?: 0 }.map { data.optString(it) }.map { it to ("nicht möglich" !in it) } + listOfNotNull(
                if (apps.length() == 0) null else "Apps: $fine von ${apps.length()}" to (fine == apps.length()),
                if (got + there + failed == 0) null else "Dateien: " + listOfNotNull("$got zurückgeholt", if (there > 0) "$there schon da" else null,
                    if (failed > 0) "$failed nicht möglich ($why)" else null).joinToString(", ") to (failed == 0))
        }
    }

    private fun tell(store: Store, text: String) {
        step = text
        page?.invoke()
        Watch.step(store, Watch.RESTORE, text)
        if (System.currentTimeMillis() - reported < 20_000) return
        reported = System.currentTimeMillis()
        runCatching { Api(store).post(PATH, JSONObject().put("state", "running").put("text", text)) }
    }

    /** Hält nach dem laufenden Schritt an. */
    fun halt() { halt = true; step = "Wird angehalten …"; page?.invoke() }

    fun start(context: Context, plan: JSONObject) {
        synchronized(this) {
            if (running) return
            running = true
        }
        halt = false
        trouble = ""
        reported = 0
        step = "Wird vorbereitet"
        val app = context.applicationContext
        thread(name = "umzug") {
            val store = Store(app)
            try {
                // Die Seite fragt den Server selbst. Hat das Handy den Auftrag noch nicht bekommen, sähe er sonst abgebrochen aus.
                if (!known(store, plan.getString("uuid"))) Engine.sync(app)
                work(app, store, plan)
            } catch (_: Halt) {
            } catch (error: Exception) {
                store.log("Umzug: $error")
                trouble = Engine.explain(error)
                Watch.line(store, Watch.RESTORE, "Unterbrochen: $trouble", "warning")
            }
            Watch.end(store)
            running = false
            page?.invoke()
        }
    }

    private fun known(store: Store, uuid: String) = store.policy.optJSONObject("transfer")?.optString("uuid") == uuid

    private fun check(store: Store, uuid: String) {
        if (halt) throw Halt()
        if (!known(store, uuid)) throw Problem("Die Verwaltung hat den Auftrag abgebrochen")
    }

    /** Fragen darf Android nur, solange die Seite offen ist. */
    private fun page(context: Context, store: Store, uuid: String, then: String, always: Boolean = false) {
        while ((always || !Setup.manages(context)) && !Front.open) {
            tell(store, "Bitte diese Seite wieder öffnen. $then")
            Thread.sleep(1000)
            check(store, uuid)
        }
    }

    private fun work(context: Context, store: Store, plan: JSONObject) {
        val uuid = plan.getString("uuid")
        val progress = Progress(store, uuid)
        val records = Records(context, store)
        progress.resume(false)
        // SMS zuletzt: Danach beendet Android die App (Sms.release), und dann soll nichts anderes mehr laufen.
        for (row in plan.optJSONArray("data").objects().sortedBy { it.optString("kind") == Sms.key }) {
            val id = row.getInt("id").toString()
            val label = row.optString("label")
            if (progress.data.has(id)) continue
            check(store, uuid)
            val sms = row.optString("kind") == Sms.key
            if (sms) page(context, store, uuid, "Für SMS braucht es dort Ihre Zustimmung.", always = true)
            tell(store, "$label: Stand wird geholt")
            try {
                progress.data.put(id, label + attempt(store, label) { records.restore(row.getInt("id"), asked = true) }.let { (text, why) -> if (text != null) ": $text" else "$FAILED$why)" })
                if (sms) progress.resume(true) else progress.keep()
            } finally {
                if (sms) { step = "Ihre SMS-App wird wieder eingesetzt"; Sms.release(context) }
            }
            if (sms) progress.resume(false)
        }
        val apps = plan.optJSONArray("apps").objects()
        apps.forEachIndexed { index, app ->
            val name = app.getString("package")
            val title = app.optString("name").ifEmpty { name }
            if (progress.apps.has(name)) return@forEachIndexed
            check(store, uuid)
            page(context, store, uuid, "Android fragt dort nach den nächsten Apps.")
            tell(store, "App ${index + 1} von ${apps.size}: $title")
            progress.apps.put(name, attempt(store, title) { app(context, store, app); "" }.second)
            progress.keep()
        }
        val total = plan.optJSONObject("files")?.optInt("count") ?: 0
        if (total > 0) files(context, store, uuid, progress, total)
        progress.complete(true)
        Watch.end(store)
        // Fehlt noch etwas, bleibt der Auftrag offen, bis die Person „Fertig“ antippt: Nur solange gibt der Server etwas heraus.
        if (!progress.open) finish(context, progress, true)
        else runCatching { Api(store).post(PATH, JSONObject().put("state", "running").put("text", progress.said())) }
    }

    /** (Ergebnis, Grund). Ist der Server weg, bricht es hier ab. Liegt es nur an diesem einen Stück, geht es mit dem nächsten weiter. */
    private fun attempt(store: Store, title: String, work: () -> String): Pair<String?, String> {
        var round = 0
        while (true) try {
            return work() to ""
        } catch (error: Exception) {
            store.log("Umzug, $title: $error")
            if (error is IOException && error !is Refused) {
                if (halt) throw error
                if (++round < 3) { Thread.sleep(pause); continue }
                Api(store).get(PATH)                                // wirft, wenn der Server nicht antwortet
            }
            return null to Engine.explain(error).ifEmpty { "Unbekannter Fehler" }
        }
    }

    private fun app(context: Context, store: Store, app: JSONObject) {
        val name = app.getString("package")
        val current = Apps.info(context, name)
        val install = current == null || current.longVersionCode < (app.optString("version_code").toLongOrNull() ?: 0)
        val files = app.optBoolean("files") && Backup.access()
        if (!install && !files) return
        Backup(context, store).restore(app.getInt("id"), install, install && app.optBoolean("permissions"), files, replace = false, keep = true)
    }

    private fun files(context: Context, store: Store, uuid: String, progress: Progress, total: Int) {
        if (!Media.readable()) throw Problem("Für die Dateien fehlt der Dateizugriff")
        val media = Media(context, store)
        val pool = Executors.newFixedThreadPool(3)              // viele kleine Dateien: Die Wartezeit zählt, nicht die Leitung
        try {
            while (true) {
                check(store, uuid)
                val rows = JSONArray(Api(store).get("$PATH/files?after=${progress.after}")).objects()
                if (rows.isEmpty()) return
                for (part in rows.chunked(30)) {
                    check(store, uuid)
                    tell(store, "Dateien: ${(progress.got + progress.there + progress.failed).coerceAtMost(total)} von $total")
                    val results = try {
                        pool.invokeAll(part.map { row -> Callable { attempt(store, row.optString("path")) { if (media.fetch(row)) "neu" else "da" } } }).map { it.get() }
                    } catch (error: ExecutionException) {
                        throw error.cause as? Exception ?: error
                    }
                    progress.files(part.last().getInt("id"), results.count { it.first == "neu" }, results.count { it.first == "da" }, results.count { it.first == null },
                        results.firstOrNull { it.first == null }?.second.orEmpty())
                }
            }
        } finally {
            pool.shutdownNow()
        }
    }

    /** Dem Server sagen, dass der Auftrag erledigt ist ([done]) oder die Person ihn nicht will. */
    fun finish(context: Context, progress: Progress, done: Boolean) {
        val store = Store(context)
        Api(store).post(PATH, JSONObject().put("state", if (done) "done" else "stopped").put("text", progress.said()))
        Engine.sync(context)
    }
}
