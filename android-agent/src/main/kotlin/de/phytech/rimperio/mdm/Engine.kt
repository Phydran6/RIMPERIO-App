/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Engine.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Der Ablauf: registrieren, melden, Soll-Zustand anwenden, Befehle ausführen, abmelden.
 */
package de.phytech.rimperio.mdm

import android.app.admin.DevicePolicyManager
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.UUID
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

object Engine {
    private val lock = ReentrantLock()

    /** Mit den Angaben aus QR-Code oder Link anmelden. Wirft einen Fehler mit Klartext. */
    fun enroll(context: Context, server: String, code: String, pin: String) = lock.withLock {
        val store = Store(context)
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val owner = dpm.isDeviceOwnerApp(context.packageName)
        val managed = Setup.manages(context)
        if (!managed && store.channel != "app") throw Problem("Die App verwaltet dieses Gerät noch nicht")
        store.server = server.trimEnd('/')
        store.pin = pin
        store.token = ""
        store.ca = if (pin.isEmpty()) "" else Api(store).fetchCa(code, pin)
        // Ohne Arbeitsprofil dieselbe Kennung auch nach einer Neuinstallation: Sonst stünde das Gerät doppelt da.
        if (store.ident.isEmpty()) store.ident = (if (managed) "" else Setup.stableId(context)).ifEmpty { UUID.randomUUID().toString() }
        if (owner) for (permission in Policy.OWN) runCatching {          // sonst fehlt die Seriennummer
            dpm.setPermissionGrantState(Admin.component(context), context.packageName, permission, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
        }
        val out = Api(store).json("/api/mdm/android/enroll", JSONObject().put("code", code)
            .put("mode", if (owner) "owner" else if (managed) "work" else "app").put("ident", store.ident).put("info", Info(context).collect()))
        store.token = out.getString("token")
        store.kind = if (owner) "owner" else if (managed) "work" else "app"
        store.org = out.optString("org")
        store.error = ""
        store.log("Angemeldet bei ${store.server}")
        if (!owner) Setup.open(context)           // jetzt mit dem richtigen Namen
        Schedule.start(context)
    }

    /** Fehler beim Anmelden in einem Satz, mit dem die Person etwas anfangen kann. */
    fun explain(error: Throwable): String = when (error) {
        is Problem, is Refused -> error.message.orEmpty()
        is java.net.UnknownHostException -> "Der Server ist nicht zu finden. Hat das Gerät Internet?"
        is javax.net.ssl.SSLException -> "Die Verbindung ist nicht sicher: Android kennt das Zertifikat des Servers nicht. (${error.message})"
        is IOException -> "Der Server ist nicht zu erreichen. (${error.message})"
        else -> "Unerwarteter Fehler: $error"
    }

    /** Melden, bis nichts mehr zu tun ist. Gibt false zurück, wenn der Server nicht zu erreichen war. */
    fun sync(context: Context): Boolean = lock.withLock {
        val store = Store(context)
        if (!store.enrolled) return true
        store.json("wipe").takeIf { it.has("external") }?.let {      // beim ersten Versuch gescheitert
            Commands.wipe(context, it.optBoolean("external"), it.optBoolean("lift"))
            return true
        }
        try {
            var apps = false
            var details = false
            var again = ""
            steer(context, store)
            // Auch ohne neue Vorgabe: Android nimmt Rechte wieder weg, wenn die App lange nicht offen war.
            Notify.saves(context, Saves(context, store).missing())
            repeat(8) {
                val body = JSONObject().put("mode", store.kind).put("info", Info(context).collect()).put("app_states", store.appStates)
                    .put("can", JSONArray().put("details"))
                runCatching { Controls(context, store).report() }.onFailure { store.log("Einstellungen melden: $it") }.getOrNull()?.let { body.put("controls", it) }
                val saves = Saves(context, store).report()
                if (saves.length() > 0) body.put("saves", saves)
                val sent = store.results
                body.put("results", sent)
                if (store.policy.has("token")) body.put("policy", store.policy.getString("token")).put("report", store.report).put("applied", again)
                val everything = store.policy.optJSONObject("report")?.optString("apps") == "all"
                Family.report(context, store)?.let { report -> body.put("family", report) }
                if (apps) body.put("apps", Apps(context, store).inventory(!everything))
                if (details) body.put("details", Details(context).collect())
                val answer = Api(store).json("/api/mdm/android/checkin", body, 120_000)
                delivered(store, sent)
                store.lastContact = System.currentTimeMillis()
                store.error = ""
                body.optJSONObject("controls")?.optJSONObject("access")?.let { access -> store.putJson("access_told", access) }
                store.putJson(Saves.TOLD, saves)
                if (answer.optBoolean("released")) return released(context)

                val after = mutableListOf<() -> Unit>()
                val commands = answer.optJSONArray("commands").objects()
                for (command in commands) command(context, store, command)?.let { after += it }
                val fresh = answer.optJSONObject("policy")
                if (fresh != null) {
                    if (fresh.has("tls_ca")) store.ca = fresh.getString("tls_ca")
                    store.policy = fresh
                    again = fresh.optString("again")
                }
                when {
                    fresh != null || Certs.anyDue(store.applied) -> apply(context, store, Certs.anyDue(store.applied) || again.isNotEmpty() || core(store.policy) != store.json(CORE).optString("sum"))
                    it == 0 && refused(store) -> apply(context, store)
                    it == 0 && waiting(store) -> {
                        val before = store.appStates.toString()
                        apps(context, store)
                        if (store.appStates.toString() != before) apply(context, store)         // etwa ein VPN, dessen App jetzt da ist
                    }
                }
                if (after.isNotEmpty()) {
                    // Erst Bescheid geben, dann handeln: Danach ist die App oder das ganze Gerät weg.
                    report(store)
                    after.forEach { it() }
                    return true
                }
                apps = "apps" in answer.optJSONArray("want").strings() || fresh != null || commands.any { it.optString("kind") == "refresh" }
                details = "details" in answer.optJSONArray("want").strings() ||
                    commands.any { it.optString("kind") == "refresh" } && store.policy.optJSONObject("report")?.optBoolean("details") == true
                if (fresh == null && commands.isEmpty() && !apps && !details) {
                    Logs.send(context, store)
                    Addon.drop(context, store)
                    Apps(context, store).updateSelf(store.policy.optJSONObject("agent"))
                    return true
                }
            }
            true
        } catch (error: Refused) {
            if (error.status == 410) return released(context)
            store.error = error.message.orEmpty()
            store.log("Server: ${error.message}")
            false
        } catch (error: IOException) {
            store.error = "Keine Verbindung zum Server"
            store.log("Verbindung: ${error.message}")
            false
        } catch (error: Exception) {                // sonst stünde „Verbunden“ da, obwohl seitdem nichts mehr ankommt
            store.error = explain(error)
            store.log("Abgleich: $error")
            false
        }
    }

    private fun released(context: Context): Boolean {
        Store(context).log("Der Server verwaltet dieses Gerät nicht mehr")
        Leaving.leave(context)
        return true
    }

    private const val CORE = "applied_core"
    /** Danach muss die App womöglich wach bleiben oder darf wieder ruhen. */
    private val WATCHED = setOf("lock", "lost_on", "lost_off")
    private const val RETRY = 60 * 60_000L
    /** Diese Teile des Soll-Zustands gehen die Richtlinie nichts an. Die Minuten der Kindersicherung etwa ändern sich dauernd. */
    private val ASIDE = setOf("token", "again", "tls_ca", "family", "controls", "app_backup", "transfer", "agent", "sms", "obsolete")

    /** Prüfsumme über alles, was [Apps] und [Policy] umsetzen. */
    internal fun core(policy: JSONObject): String =
        Backup.digest(policy.keyList().filter { it !in ASIDE }.sorted().joinToString("\n") { "$it ${policy.get(it)}" })

    /**
     * Ging beim letzten Mal ein Teil der Richtlinie nicht? Dann stündlich noch einmal: Was ein Gerät nicht kann, kann es auch in zehn
     * Minuten nicht, und jeder Versuch stellt alles neu ein. „Jetzt abgleichen“ gilt sofort.
     */
    private fun refused(store: Store): Boolean = store.report.let { report -> report.keyList().any { report.optString(it).isNotEmpty() } } &&
        System.currentTimeMillis() - store.json(CORE).optLong("at") !in 0..RETRY

    /** Apps, die noch nicht so sind wie gewünscht: bei jeder Meldung nachsehen. */
    private fun waiting(store: Store): Boolean = store.appStates.let { states -> states.keyList().any { states.getJSONObject(it).optString("state") in setOf("prompting", "installing", "failed") } }

    private fun apps(context: Context, store: Store) =
        Apps(context, store).apply(store.policy.optJSONArray("apps").objects()) { runCatching { report(store) } }

    /** [whole] = false: An Apps und Richtlinie hat sich nichts geändert, nur drum herum. */
    fun apply(context: Context, store: Store = Store(context), whole: Boolean = true) = lock.withLock {
        val policy = store.policy
        if (policy.optString("again").let { it.isNotEmpty() && it != store.json("tries").optString("again") })
            store.putJson("tries", JSONObject().put("again", policy.optString("again")))
        if (whole) {
            apps(context, store)
            store.report = Policy(context, store).apply(policy)
            store.putJson(CORE, JSONObject().put("sum", core(policy)).put("at", System.currentTimeMillis()))
        }
        steer(context, store)
        Schedule.services(context)
        Loop.plan()
        Schedule.backup(context, policy.has("app_backup"))
        Notify.saves(context, Saves(context, store).missing())
        Notify.transfer(context, policy.optJSONObject("transfer"))
        Family.step(context, force = true)          // die Richtlinie hat gerade womöglich etwas freigegeben
        Notify.passcode(context)
    }

    private fun steer(context: Context, store: Store) { runCatching { Controls(context, store).step() }.onFailure { store.log("Einstellungen: $it") } }

    private fun report(store: Store) {
        val sent = store.results
        Api(store).post("/api/mdm/android/checkin", JSONObject().put("partial", true).put("results", sent).put("app_states", store.appStates))
        delivered(store, sent)
    }

    private fun delivered(store: Store, sent: JSONArray) {
        val gone = sent.objects().map { it.getString("uuid") }.toSet()
        store.results = JSONArray(store.results.objects().filter { it.getString("uuid") !in gone })
    }

    private fun command(context: Context, store: Store, command: JSONObject): (() -> Unit)? {
        val uuid = command.getString("uuid")
        if (uuid in store.done.strings()) return null
        val kind = command.getString("kind")
        val values = command.optJSONObject("values") ?: JSONObject()
        if (kind in Backup.LONG) {                  // dauert – das Ergebnis kommt nach
            store.log("Befehl: $kind")
            Backup.command(context.applicationContext, uuid, kind, values)
            return null
        }
        val outcome = Commands(context, store).run(kind, values)
        note(store, uuid, outcome)
        if (kind in WATCHED) Schedule.services(context)
        return outcome.after
    }

    /** Ergebnis eines Befehls, der nebenher lief. */
    fun finish(context: Context, uuid: String, outcome: Outcome) = lock.withLock {
        val store = Store(context)
        if (store.enrolled) note(store, uuid, outcome)
    }

    /** Apps und Rechte ändern, ohne dass gleichzeitig ein Abgleich läuft. */
    fun <T> exclusive(work: () -> T): T = lock.withLock(work)

    private fun note(store: Store, uuid: String, outcome: Outcome) {
        val row = JSONObject().put("uuid", uuid).put("error", outcome.error)
        outcome.result?.let { row.put("result", it) }
        store.results = store.results.put(row)
        store.done = JSONArray((store.done.strings() + uuid).takeLast(200))
    }

    /** Wartet auf Arbeit. Rückgabe: true = jetzt melden. */
    fun wait(context: Context): Boolean = Api(Store(context)).json("/api/mdm/android/wait", JSONObject(), 75_000).optBoolean("work")
}

/** Verwaltung beenden: alles zurücknehmen, Firmen-Apps entfernen, Rechte abgeben. Private Daten bleiben. */
object Leaving {
    fun leave(context: Context) {
        depart(context)
        Unlock.use(context, false)              // gegolten hat sie nur für diese Verwaltung
    }

    private fun depart(context: Context) {
        val store = Store(context)
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        store.log("Verwaltung wird beendet")
        Schedule.stop(context)
        Unlock.stop(context)
        if (!Setup.manages(context)) {          // ohne Arbeitsprofil: Eingestelltes bleibt, wie es ist, Apps auch
            runCatching { dpm.removeActiveAdmin(Locker.component(context)) }
            store.clear()
            Stay.plan(context)
            Notify.clear(context)
            Logs.clear(context)
            @Suppress("DEPRECATION")
            if (dpm.isDeviceOwnerApp(context.packageName)) runCatching { dpm.clearDeviceOwnerApp(context.packageName) }
            return
        }
        if (dpm.isProfileOwnerApp(context.packageName)) {
            store.clear()
            Logs.clear(context)
            dpm.wipeData(0)                 // entfernt nur das Arbeitsprofil
            return
        }
        if (store.lost.optBoolean("on")) runCatching { Lost.leave(context) }
        val apps = store.json("leaving").optJSONArray("apps").strings()
        store.policy = JSONObject()
        Family.step(context)
        runCatching { Policy(context, store).apply(JSONObject()) }.onFailure { store.log("Zurücknehmen: ${it.message}") }
        for (name in apps + Addon.NAME) if (Apps.info(context, name)?.let { !Apps.system(it) } == true)
            runCatching { Apps(context, store).uninstall(name) }.onFailure { store.log("$name: ${it.message}") }
        store.clear()
        Logs.clear(context)
        @Suppress("DEPRECATION")
        runCatching { dpm.clearDeviceOwnerApp(context.packageName) }
    }
}
