/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Unlock.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.18.10.00
 * Beschreibung: Freischaltung am Handy selbst: Rechte für alle Einstellungen und, wenn gewünscht, die volle Verwaltung – ohne PC, ohne Zurücksetzen, ohne Konten abzumelden. Bereiche im Weg (Sicherer Ordner u. a.) entfernt die App auf Wunsch selbst.
 */
package de.phytech.rimperio.mdm

import android.accounts.AbstractAccountAuthenticator
import android.accounts.Account
import android.accounts.AccountAuthenticatorResponse
import android.accounts.AccountManager
import android.annotation.SuppressLint
import android.app.RemoteInput
import android.app.Service
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.Collections
import kotlin.concurrent.thread

/**
 * Android gibt einer App die meisten Einstellungen nur, wenn jemand sie einmal über die Debug-Schnittstelle freischaltet – gedacht für
 * einen Computer am Kabel. Ab Android 12 geht das am Handy allein: Die Person schaltet „Debugging über WLAN“ ein und koppelt diese App mit
 * dem Code, den Android anzeigt. Die App erteilt sich genau die Rechte, die vorher auf der Seite standen, und schaltet alles wieder aus.
 */
@SuppressLint("NewApi")                 // nur ab Android 12 aufgerufen, siehe [possible]
object Unlock {
    /** OFF: nichts läuft. WAIT: Die Person ist dran. WORK: Die App arbeitet. BLOCKED: Konten oder Benutzer stehen der vollen Verwaltung im Weg. */
    enum class Stage { OFF, WAIT, WORK, BLOCKED, DONE, FAILED }

    const val CODE = "code"
    val possible get() = Build.VERSION.SDK_INT >= 31

    @Volatile var stage = Stage.OFF; private set
    /** Was dazu zu sagen ist: der Fehler oder das Ergebnis. */
    @Volatile var text = ""; private set
    /** Was der vollen Verwaltung im Weg steht: Konten oder weitere Benutzer. */
    @Volatile var hurdles: List<String> = emptyList(); private set
    /** AREAS: Bereiche muss die Person entfernen. PAUSE: Konten dürfen bleiben, ihre Apps müssen kurz ruhen. REMOVE: Das hat nicht gereicht. */
    enum class Way { AREAS, PAUSE, REMOVE }
    @Volatile var way = Way.PAUSE; private set
    /** Android zeigt gerade einen Kopplungscode. */
    @Volatile var asking = false; private set
    @Volatile private var finder: Finder? = null
    @Volatile private var key: AdbKey? = null
    val running get() = stage in setOf(Stage.WAIT, Stage.WORK, Stage.BLOCKED)

    private fun memory(store: Store) = store.json("unlock")
    fun full(store: Store) = memory(store).optBoolean("full")

    private fun global(context: Context, name: String) = runCatching { Settings.Global.getString(context.contentResolver, name) }.getOrNull() == "1"
    fun developer(context: Context) = global(context, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED)
    fun wireless(context: Context) = global(context, WIRELESS) || (finder?.port(Finder.CONNECT) ?: 0) != 0

    /** Los geht es – [full]: gleich die volle Verwaltung einrichten. Merkt sich, was vorher an war, um es danach wiederherzustellen. */
    fun begin(context: Context, full: Boolean) {
        val app = context.applicationContext
        halt()
        val store = Store(app)
        store.putJson("unlock", JSONObject().put("full", full).put("developer", developer(app)).put("usb", global(app, Settings.Global.ADB_ENABLED))
            .put("off", memory(store).optBoolean("off")))
        text = ""
        hurdles = emptyList()
        stage = Stage.WAIT
        search(app)
        Stay.plan(app)                  // sonst friert Android die App ein, während die Person in den Einstellungen ist
    }

    private fun search(app: Context) {
        finder = Finder(app) {
            val now = finder?.port(Finder.PAIRING) ?: 0
            if (stage != Stage.WAIT || (now != 0) == asking) return@Finder
            asking = now != 0
            if (asking) ask(app)
        }.also { it.start() }
    }

    private fun ask(app: Context, title: String = "Kopplungscode eintragen") =
        Notify.unlock(app, title, "Hier die sechs Ziffern eintragen. Das Fenster mit dem Code dabei offen lassen.", ask = true)

    /** Der Code, aus der Benachrichtigung oder von der Seite. Davor darf der Anschluss stehen: „41235 123456“. */
    fun code(context: Context, entered: String) {
        val app = context.applicationContext
        if (stage != Stage.WAIT) return
        val (port, code) = read(entered) ?: return ask(app, "Der Code hat sechs Ziffern")
        stage = Stage.WORK
        text = ""
        Notify.unlock(app, "Einen Moment", "RIMPERIO koppelt sich mit dem Handy.", ask = false)
        thread(name = "freischalten") {
            try {
                val mine = AdbKey.create()
                pair(port.takeIf { it != 0 } ?: finder?.port(Finder.PAIRING) ?: 0, code, mine)
                key = mine
                Store(app).let { store -> store.putJson("unlock", memory(store).put("key", mine.text)) }
                work(app)
            } catch (error: Problem) {
                Store(app).log("Freischalten: ${error.message}")
                text = error.message.orEmpty()
                asking = false
                stage = if (key == null) Stage.WAIT else Stage.FAILED       // falscher Code: gleich noch einmal
                if (key == null) ask(app, text) else Notify.unlock(app, "Das hat nicht geklappt", text, ask = false)
            } catch (error: Exception) {
                failed(app, error)
            }
        }
    }

    /** (Anschluss oder 0, Code) */
    fun read(entered: String): Pair<Int, String>? {
        val parts = Regex("\\d+").findAll(entered).map { it.value }.toList()
        val whole = parts.joinToString("")
        if (whole.length == 6) return 0 to whole                                // auch „123 456“
        val code = parts.lastOrNull()?.takeIf { it.length == 6 } ?: return null
        return (parts.dropLast(1).lastOrNull()?.toIntOrNull()?.takeIf { it in 1024..65535 } ?: 0) to code
    }

    private fun failed(app: Context, error: Exception) {
        Store(app).log("Freischalten: $error")
        text = if (error is Problem) error.message.orEmpty() else "Die Verbindung zum Handy selbst kam nicht zustande. Bitte „Debugging über WLAN“ aus- und wieder einschalten und noch einmal versuchen."
        Pause.warning(app)?.let { text += " $it" }
        stage = Stage.FAILED
        Notify.unlock(app, "Das hat nicht geklappt", text, ask = false)
    }

    private fun pair(known: Int, code: String, mine: AdbKey) {
        if (known != 0) return Pairing.pair(known, code, mine)
        // Kein Anschluss gefunden und keiner genannt: An welchem offenen Anschluss des Handys wartet jemand auf diesen Code?
        for (port in Finder.scan()) try {
            return Pairing.pair(port, code, mine, SHORT)
        } catch (_: IOException) {
            // Dort wartet etwas anderes.
        }
        throw Problem("Kein Kopplungsfenster gefunden. Bitte das Fenster mit dem Code offen lassen.")
    }

    /** Weiter. [pause]: Die Apps mit Konten dürfen kurz ruhen. [clear]: RIMPERIO darf die Bereiche im Weg selbst entfernen. */
    fun resume(context: Context, pause: Boolean = false, clear: Boolean = false) {
        val app = context.applicationContext
        Store(app).let { store -> store.putJson("unlock", memory(store).put("pause", pause).put("clear", clear)) }
        stage = Stage.WORK
        if (finder == null) search(app)
        Stay.plan(app)
        thread(name = "freischalten") { try { work(app) } catch (error: Exception) { failed(app, error) } }
    }

    /** Doch keine volle Verwaltung: Die Einstellungen sind schon freigeschaltet. */
    fun settle(context: Context) {
        val app = context.applicationContext
        Store(app).let { store -> store.putJson("unlock", memory(store).put("full", false)) }
        hurdles = emptyList()
        restore(app)
        done(app, "RIMPERIO kann jetzt alle Einstellungen steuern.")
    }

    private fun connect(app: Context): Adb {
        val mine = key ?: memory(Store(app)).optString("key").takeIf { it.isNotEmpty() }?.let { AdbKey.load(it) }?.also { key = it }
            ?: throw Problem("Die Kopplung ist verloren gegangen. Bitte noch einmal beginnen.")
        val end = System.currentTimeMillis() + patience
        while (System.currentTimeMillis() < end) {
            val port = finder?.port(Finder.CONNECT) ?: 0
            if (port != 0) runCatching { return Adb.connect(port, mine) }
            Thread.sleep(300)
        }
        for (port in Finder.scan()) runCatching { return Adb.connect(port, mine, SHORT) }
        throw IOException("Kein Anschluss gefunden")
    }

    private fun work(app: Context) {
        val store = Store(app)
        val full = full(store)
        connect(app).use { adb ->
            if (Pause.names(store).isNotEmpty()) Pause.end(app, adb)            // Rest eines abgerissenen Versuchs
            if (!Access.unlocked(app)) grant(app, adb)
            if (full && !store.context.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(app.packageName) && !own(app, adb)) return
        }
        restore(app)
        done(app, if (full) "Dieses Handy ist jetzt vollständig verwaltet." else "RIMPERIO kann jetzt alle Einstellungen steuern.")
    }

    private fun done(app: Context, said: String) {
        Store(app).log("Freischalten: $said")
        text = listOfNotNull(said, Pause.warning(app)).joinToString(" ")
        finished(app, Stage.DONE)
        Notify.unlock(app, "Fertig", text, ask = false)
        thread(name = "freigeschaltet") { runCatching { Engine.sync(app) } }
    }

    /** Dieselben Rechte, die auf der Seite stehen. Nur das erste muss gelingen, die übrigen kann die Person auch von Hand einschalten. */
    private fun grant(app: Context, adb: Adb) {
        val name = app.packageName
        val (code, answer) = adb.attempt("pm grant $name android.permission.WRITE_SECURE_SETTINGS")
        if (!Access.unlocked(app)) {
            Store(app).log("pm grant: $code $answer")
            throw Problem(refused(Build.MANUFACTURER))
        }
        for (command in listOf("appops set $name WRITE_SETTINGS allow", "cmd notification allow_dnd $name", "dumpsys deviceidle whitelist +$name",
            "appops set $name ACCESS_RESTRICTED_SETTINGS allow"))
            adb.attempt(command).let { (result, said) -> if (result != 0) Store(app).log("$command: $said") }
    }

    /** Volle Verwaltung einrichten. false = Bereiche oder Konten stehen im Weg, die Person ist dran. */
    private fun own(app: Context, adb: Adb): Boolean {
        // Erst Android fragen: Was es selbst nicht stört, soll auch die Person nicht aufräumen müssen.
        val first = appoint(app, adb, 0)
        if (owner(app)) { Setup.promote(app); return true }
        if (!Hurdles.accountsLeft(first) && !Hurdles.usersLeft(first)) { Store(app).log("dpm: ${first.take(300)}"); throw Problem(Hurdles.explain(first)) }
        val areas = Hurdles.areas(adb.attempt("pm list users").second)
        if (areas.isNotEmpty() && !clear(app)) return blocked(app, Way.AREAS, areas.map { it.text },
            "Vor der vollen Verwaltung muss ein weiterer Bereich vom Handy. Tippen, um zu sehen, welcher.")
        if (areas.isNotEmpty() && !drop(app, adb, areas)) return false
        val holders = Hurdles.holders(adb.attempt("dumpsys account").second)
        val agreed = memory(Store(app)).optBoolean("pause")
        if (holders.isNotEmpty() && !agreed)
            return blocked(app, Way.PAUSE, Hurdles.accounts(holders) { label(app, it) }, "Ihre Konten können bleiben. Tippen, um weiterzumachen.")
        val resting = holders.map { it.app }.filter { Pause.allowed(app, it) }
        val answer = try {
            if (resting.isNotEmpty()) Pause.begin(app, adb, resting)
            appoint(app, adb, stubborn)
        } finally {
            if (resting.isNotEmpty()) runCatching { Pause.end(app, adb) }.recoverCatching { connect(app).use { Pause.end(app, it) } }
                .onFailure { Store(app).log("Apps wecken: ${it.message}") }
        }
        if (!owner(app)) {
            Store(app).log("dpm: ${answer.take(300)}")
            if (Hurdles.accountsLeft(answer) && holders.isNotEmpty())
                return blocked(app, Way.REMOVE, Hurdles.accounts(holders) { label(app, it) }, "Android besteht darauf, dass Konten vom Handy verschwinden. Tippen, um zu sehen, welche.")
            throw Problem(Hurdles.explain(answer))
        }
        Setup.promote(app)                      // zugestimmt hat die Person auf der Seite davor
        return true
    }

    private fun blocked(app: Context, now: Way, found: List<String>, said: String, note: String? = null): Boolean {
        hurdles = found
        way = now
        text = note ?: Pause.warning(app).orEmpty()
        stage = Stage.BLOCKED
        Notify.unlock(app, "Noch ein Schritt", said, ask = false)
        return false
    }

    /** Hat die Person auf „Bereich jetzt entfernen“ getippt? Gilt nur einmal, damit es nicht von selbst wieder löscht. */
    private fun clear(app: Context): Boolean {
        val store = Store(app)
        if (!memory(store).optBoolean("clear")) return false
        store.putJson("unlock", memory(store).put("clear", false))
        return true
    }

    /**
     * Entfernt die Bereiche selbst über die Debug-Verbindung, statt sie die Person von Hand löschen zu lassen. Was danach noch da ist –
     * etwa ein Sicherer Ordner, den der Hersteller schützt – bleibt der Person überlassen. true = der Weg ist frei.
     */
    private fun drop(app: Context, adb: Adb, areas: List<Hurdles.Area>): Boolean {
        for (area in areas) adb.attempt("pm remove-user ${area.id}").let { (code, said) -> if (code != 0) Store(app).log("Bereich ${area.id} bleibt: ${said.take(200)}") }
        val left = Hurdles.areas(adb.attempt("pm list users").second)
        if (left.isEmpty()) return true
        blocked(app, Way.AREAS, left.map { it.text }, "Dieser Bereich muss von Hand weg. Tippen, um zu sehen, welcher.",
            note = "Diesen Bereich konnte RIMPERIO nicht selbst entfernen – das lässt der Hersteller nur von Hand zu. Bitte wie beschrieben entfernen und dann weitermachen.")
        return false
    }

    /** Android merkt erst nach ein paar Sekunden, dass keine Konten mehr da sind. Darum mehrere Versuche. Rückgabe: seine letzte Antwort. */
    private fun appoint(app: Context, adb: Adb, millis: Long): String {
        val end = System.currentTimeMillis() + millis
        while (true) {
            val answer = adb.attempt("dpm set-device-owner ${app.packageName}/.Admin").second
            if (owner(app) || !Hurdles.accountsLeft(answer) || System.currentTimeMillis() >= end) return answer
            Nudge.now(app)
            Thread.sleep(1_000)
        }
    }

    private fun owner(app: Context) = app.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(app.packageName)

    internal fun label(app: Context, name: String): String? = runCatching { app.packageManager.run { getApplicationLabel(getApplicationInfo(name, 0)).toString() } }.getOrNull()

    /** Alles wieder so, wie es war: Debugging aus, Entwickleroptionen aus, falls sie vorher aus waren. */
    private fun restore(app: Context) {
        if (Pause.warning(app) != null) return      // Ohne Debugging bekäme die Notbremse die Apps nicht mehr wach.
        val before = memory(Store(app))
        fun off(name: String) = runCatching { Settings.Global.putInt(app.contentResolver, name, 0) }.onFailure { Store(app).log("$name: ${it.message}") }
        off(WIRELESS)
        if (!before.optBoolean("usb")) off(Settings.Global.ADB_ENABLED)
        if (!before.optBoolean("developer")) off(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED)
    }

    private fun finished(app: Context, now: Stage) {
        halt()
        stage = now
        val store = Store(app)
        // Samt Schlüssel: Verbinden kann sich die App danach nicht mehr. Stillgelegtes bleibt nach einem Abbruch stillgelegt.
        store.putJson("unlock", JSONObject().put("off", now != Stage.DONE && memory(store).optBoolean("off")))
        Stay.plan(app)
    }

    private fun halt() {
        finder?.stop()
        finder = null
        key = null
        asking = false
    }

    /** Abbrechen. Was die Person an Debugging eingeschaltet hat, schaltet die App wieder aus, wenn sie es schon darf. */
    fun stop(context: Context) {
        if (stage == Stage.OFF) return
        val app = context.applicationContext
        if (running && Access.unlocked(app)) restore(app)
        text = ""
        finished(app, Stage.OFF)
        Notify.unlocked(app)
    }

    /** Erweiterte Freigabe stilllegen oder wieder nutzen. Das Recht selbst nimmt Android erst beim Entfernen der App zurück. */
    fun use(context: Context, on: Boolean) {
        if (!Access.unlocked(context)) return
        val store = Store(context)
        store.putJson("unlock", JSONObject().put("off", !on))
        store.log(if (on) "Erweiterte Freigabe wieder genutzt" else "Erweiterte Freigabe stillgelegt")
    }

    /** Manche Hersteller verlangen einen zweiten Schalter. */
    fun refused(maker: String): String = "Android hat die Freigabe abgelehnt. " + when (maker.lowercase()) {
        "xiaomi", "redmi", "poco" -> "Bei Xiaomi bitte in den Entwickleroptionen zusätzlich „USB-Debugging (Sicherheitseinstellungen)“ einschalten."
        "oppo", "realme", "oneplus" -> "Bitte in den Entwickleroptionen zusätzlich „Berechtigungsüberwachung deaktivieren“ einschalten."
        else -> "In den Entwickleroptionen gibt es dafür vielleicht einen eigenen Schalter mit „Sicherheit“ oder „Berechtigungen“ im Namen."
    } + " Danach noch einmal beginnen."

    private const val WIRELESS = "adb_wifi_enabled"
    /** So lange (ms) darf ein fremder Anschluss beim Suchen schweigen. */
    private const val SHORT = 3_000
    /** So lange (ms) wartet die App auf Androids Ankündigung, bevor sie selbst sucht. */
    @Volatile internal var patience = 12_000L
    /** So lange (ms) versucht es die App, während die Apps mit Konten ruhen. Muss deutlich unter [Pause.LIMIT] bleiben. */
    @Volatile internal var stubborn = 40_000L
}

/**
 * Lässt Apps kurz ruhen. Android zählt nur Konten, deren App gerade aktiv ist: Ruht sie, bleibt das Konto gespeichert, steht der vollen
 * Verwaltung aber nicht im Weg. Damit keine App liegen bleibt, stellt zuerst das Handy selbst einen Wecker – er klingelt auch dann, wenn
 * diese App oder die Verbindung abbricht.
 */
internal object Pause {
    /** Ohne diese Apps ist das Handy nicht zu bedienen. */
    private val NEVER = setOf("android", "com.android.systemui", "com.android.settings", "com.android.phone", "com.android.shell", "com.android.server.telecom",
        "com.android.providers.settings", "com.android.providers.contacts", "com.android.permissioncontroller", "com.google.android.permissioncontroller")
    private val NAME = Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)*")
    /** Sekunden, bis das Handy die Apps von selbst weckt. */
    const val LIMIT = 150

    fun allowed(app: Context, name: String): Boolean {
        val keyboard = Settings.Secure.getString(app.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD).orEmpty().substringBefore('/')
        val home = app.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)?.activityInfo?.packageName
        return NAME.matches(name) && name !in NEVER && name != app.packageName && name != keyboard && name != home
    }

    fun names(store: Store): List<String> = store.json("pause").optJSONArray("apps")?.let { list -> (0 until list.length()).map { list.getString(it) } }.orEmpty()

    fun begin(app: Context, adb: Adb, apps: List<String>) {
        Store(app).putJson("pause", JSONObject().put("apps", JSONArray(apps)))
        val wake = apps.joinToString("; ") { "pm enable --user 0 $it" }
        val (code, said) = adb.attempt("(setsid sh -c 'sleep $LIMIT; $wake' </dev/null >/dev/null 2>/dev/null &)")
        if (code != 0) {
            Store(app).putJson("pause", JSONObject())
            throw Problem("Die Apps lassen sich auf diesem Handy nicht sicher pausieren: ${said.take(200)}")
        }
        for (name in apps) adb.attempt("pm disable-user --user 0 $name").let { (result, answer) -> if (result != 0) Store(app).log("$name ruht nicht: ${answer.take(200)}") }
    }

    /** Alle wecken und nachsehen, ob es geklappt hat. */
    fun end(app: Context, adb: Adb) {
        var left = names(Store(app))
        for (round in 1..3) {
            for (name in left) adb.attempt("pm enable --user 0 $name")
            val (code, list) = adb.attempt("pm list packages -d --user 0")
            if (code != 0) continue
            val off = list.lines().map { it.trim().removePrefix("package:") }.toSet()
            left = left.filter { it in off }
            if (left.isEmpty()) break
        }
        Store(app).putJson("pause", if (left.isEmpty()) JSONObject() else JSONObject().put("apps", JSONArray(left)))
    }

    /** Was noch ruht, für die Person. null = alles wach. */
    fun warning(app: Context): String? {
        val off = names(Store(app)).filter { name -> runCatching { !app.packageManager.getApplicationInfo(name, 0).enabled }.getOrDefault(false) }
        if (off.isEmpty()) return null
        return "Noch pausiert: ${off.joinToString(", ") { Unlock.label(app, it) ?: it }}. Das Handy weckt sie nach spätestens drei Minuten von selbst. " +
            "Falls nicht: Einstellungen → Apps → App antippen → „Aktivieren“."
    }
}

/**
 * Neuere Android-Fassungen merken sich, ob es Konten gibt, und zählen erst neu, wenn eines dazukommt oder verschwindet. Diese App legt
 * dafür kurz ein eigenes, leeres Konto an und nimmt es sofort wieder weg.
 */
internal object Nudge {
    private const val TYPE = "de.phytech.rimperio.mdm.nudge"

    fun now(app: Context) {
        val part = ComponentName(app, NudgeService::class.java)
        fun show(state: Int) = app.packageManager.setComponentEnabledSetting(part, state, PackageManager.DONT_KILL_APP)
        val manager = AccountManager.get(app)
        val mine = Account("RIMPERIO", TYPE)
        runCatching {
            show(PackageManager.COMPONENT_ENABLED_STATE_ENABLED)
            val end = System.currentTimeMillis() + 3_000             // Android braucht einen Moment, bis es die Kontoart kennt
            while (runCatching { manager.addAccountExplicitly(mine, null, null) }.getOrDefault(false).not() && System.currentTimeMillis() < end) Thread.sleep(200)
        }
        runCatching { manager.removeAccountExplicitly(mine) }
        runCatching { show(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT) }
    }
}

/** Kontoart für [Nudge]. Sonst abgeschaltet, damit sie nirgends in den Einstellungen auftaucht. */
class NudgeService : Service() {
    override fun onBind(intent: Intent?): IBinder = object : AbstractAccountAuthenticator(this) {
        override fun editProperties(response: AccountAuthenticatorResponse?, type: String?): Bundle? = null
        override fun addAccount(response: AccountAuthenticatorResponse?, type: String?, token: String?, features: Array<out String>?, options: Bundle?): Bundle? = null
        override fun confirmCredentials(response: AccountAuthenticatorResponse?, account: Account?, options: Bundle?): Bundle? = null
        override fun getAuthToken(response: AccountAuthenticatorResponse?, account: Account?, token: String?, options: Bundle?): Bundle? = null
        override fun getAuthTokenLabel(token: String?): String? = null
        override fun updateCredentials(response: AccountAuthenticatorResponse?, account: Account?, token: String?, options: Bundle?): Bundle? = null
        override fun hasFeatures(response: AccountAuthenticatorResponse?, account: Account?, features: Array<out String>?) =
            Bundle().apply { putBoolean(AccountManager.KEY_BOOLEAN_RESULT, false) }
    }.iBinder
}

/** Liest, was der vollen Verwaltung im Weg steht: Android lässt sie nur ohne Konten und ohne weitere Benutzer zu. */
object Hurdles {
    /** Eine App und die Konten, die ihr gehören. */
    class Holder(val app: String, val accounts: List<String>)

    /**
     * Aus `dumpsys account`: nur das Handy selbst (Benutzer 0), nur Konten, deren App aktiv ist. Alles andere zählt Android hier nicht mit –
     * Konten im Arbeitsprofil, im sicheren Ordner oder von stillgelegten Apps fände die Person in den Einstellungen auch gar nicht.
     */
    fun holders(text: String): List<Holder> {
        val own = Regex("(?m)^\\s*User UserInfo\\{(\\d+):").findAll(text).toList().let { parts ->
            val at = parts.indexOfFirst { it.groupValues[1] == "0" }
            if (at < 0) text else text.substring(parts[at].range.first, parts.getOrNull(at + 1)?.range?.first ?: text.length)
        }
        val apps = Regex("AuthenticatorDescription \\{type=(.*?)\\}, ComponentInfo\\{([^/}]+)/").findAll(own).associate { it.groupValues[1] to it.groupValues[2] }
        // Nur der Abschnitt „Accounts: 3“ mit seinen drei Zeilen. Weiter unten stehen Verlauf und offene Anfragen, auch zu längst gelöschten Konten.
        val lines = own.lines()
        val head = lines.indexOfFirst { it.trim().matches(Regex("Accounts: \\d+")) }
        val now = if (head < 0) "" else lines.drop(head + 1).take(lines[head].substringAfter(':').trim().toInt()).joinToString("\n")
        return Regex("(?m)^\\s*Account \\{name=(.*), type=(.*?)\\}").findAll(now).map { it.groupValues[1] to it.groupValues[2] }.distinct()
            .mapNotNull { (name, type) -> apps[type]?.let { it to name } }.groupBy({ it.first }, { it.second }).map { Holder(it.key, it.value) }
    }

    private val KNOWN = mapOf("com.google.android.gms" to "Google", "com.osp.app.signin" to "Samsung")

    /** So, wie die Person die App kennt: „WhatsApp“, „Google: mutter@example.org“. */
    fun accounts(holders: List<Holder>, label: (String) -> String?): List<String> = holders.map { holder ->
        val title = KNOWN[holder.app] ?: label(holder.app) ?: holder.app
        val names = holder.accounts.filter { it.isNotBlank() && it != title }
        if (names.isEmpty()) title else "$title: ${names.joinToString(", ")}"
    }.sortedBy { it.lowercase() }

    /** Ein weiterer Bereich am Handy: seine Benutzer-Nummer [id] und der Text für die Person. */
    class Area(val id: Int, val text: String)

    /** Aus `pm list users`: „UserInfo{10:Work profile:1030} running“ – mit Benutzer-Nummer und dem Weg, wie man den Bereich loswird. */
    fun areas(text: String): List<Area> = Regex("UserInfo\\{(\\d+):(.*?):([0-9a-fA-F]+)\\}").findAll(text).filter { it.groupValues[1] != "0" }.map {
        val (number, name, flags) = it.destructured
        val (kind, how) = when {
            number.toInt() in 150..160 -> "Sicherer Ordner" to "Sicheren Ordner öffnen → ⋮ → Einstellungen → Weitere Einstellungen → Deinstallieren"
            number.toInt() == 95 -> "Dual Messenger" to "Einstellungen → Erweiterte Funktionen → Dual Messenger → alle ausschalten"
            flags.toLong(16) and MANAGED != 0L -> "Arbeitsprofil" to "Einstellungen → Konten und Sicherung → Konten verwalten → Arbeit → Arbeitsprofil deinstallieren"
            else -> "Weiterer Benutzer oder Bereich" to "Einstellungen → nach „Benutzer“ oder „Vertrauliches Profil“ suchen → löschen"
        }
        Area(number.toInt(), (if (name.isBlank() || name == kind) kind else "$kind „$name“") + ". Entfernen: $how")
    }.toList()

    /** Nur die Texte, wie die Person sie liest. */
    fun users(text: String): List<String> = areas(text).map { it.text }

    /** UserInfo.FLAG_MANAGED_PROFILE */
    private const val MANAGED = 0x20L

    fun usersLeft(answer: String) = "already several users" in answer || "users on the device" in answer
    fun accountsLeft(answer: String) = "already some accounts" in answer || "accounts on the device" in answer

    fun explain(answer: String): String = when {
        accountsLeft(answer) -> "Auf dem Handy sind noch Konten angemeldet. Bitte alle entfernen."
        usersLeft(answer) -> "Auf dem Handy gibt es weitere Benutzer, ein Arbeitsprofil oder einen sicheren Ordner. Bitte zuerst entfernen."
        "device owner is already set" in answer -> "Eine andere App verwaltet das Handy schon vollständig."
        else -> "Android lehnt die volle Verwaltung ab: ${answer.lineSequence().firstOrNull { it.isNotBlank() }.orEmpty().take(200)}"
    }
}

/** Sucht die Anschlüsse, die Android im eigenen Netz ankündigt: zum Koppeln und zum Verbinden. */
class Finder(context: Context, private val changed: () -> Unit) {
    private val manager = context.getSystemService(NsdManager::class.java)
    private val ports = Collections.synchronizedMap(mutableMapOf<String, Pair<String, Int>>())
    private val listeners = mutableListOf<NsdManager.DiscoveryListener>()
    @Volatile private var on = false

    fun port(type: String): Int = ports[type]?.second ?: 0

    fun start() {
        on = true
        for (type in listOf(PAIRING, CONNECT)) {
            val listener = object : NsdManager.DiscoveryListener {
                override fun onServiceFound(info: NsdServiceInfo) = resolve(type, info, 5)
                override fun onServiceLost(info: NsdServiceInfo) {
                    if (ports[type]?.first != info.serviceName) return
                    ports.remove(type)
                    changed()
                }
                override fun onDiscoveryStarted(type: String?) = Unit
                override fun onDiscoveryStopped(type: String?) = Unit
                override fun onStartDiscoveryFailed(type: String?, code: Int) { on = false }
                override fun onStopDiscoveryFailed(type: String?, code: Int) = Unit
            }
            listeners += listener
            runCatching { manager.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, listener) }
        }
    }

    fun stop() {
        on = false
        listeners.forEach { runCatching { manager.stopServiceDiscovery(it) } }
        listeners.clear()
        ports.clear()
    }

    @Suppress("DEPRECATION")
    private fun resolve(type: String, info: NsdServiceInfo, tries: Int) {
        manager.resolveService(info, object : NsdManager.ResolveListener {
            override fun onServiceResolved(found: NsdServiceInfo) {
                // Im selben WLAN kann noch ein anderes Handy koppeln wollen.
                if (!on || found.host?.hostAddress !in addresses() || !listening(found.port)) return
                ports[type] = found.serviceName to found.port
                changed()
            }
            override fun onResolveFailed(info: NsdServiceInfo, code: Int) {
                if (!on || tries == 0) return               // Android löst immer nur einen Namen auf einmal auf
                thread { Thread.sleep(400); if (on) runCatching { resolve(type, info, tries - 1) } }
            }
        })
    }

    private fun addresses() = NetworkInterface.getNetworkInterfaces().asSequence().flatMap { it.inetAddresses.asSequence() }.map { it.hostAddress }.toSet()

    companion object {
        const val PAIRING = "_adb-tls-pairing._tcp"
        const val CONNECT = "_adb-tls-connect._tcp"

        @Volatile internal var scan: () -> List<Int> = ::open

        fun listening(port: Int, millis: Int = 500) = runCatching { Socket().use { it.connect(InetSocketAddress(AdbKey.HOST, port), millis) } }.isSuccess

        /** Alle offenen Anschlüsse des eigenen Handys, für den Fall, dass die Ankündigung ausbleibt. Dauert ein, zwei Sekunden. */
        fun open(): List<Int> {
            val found = Collections.synchronizedList(mutableListOf<Int>())
            (0 until 8).map { part -> thread { for (port in 30_000 + part..65_535 step 8) if (listening(port, 200)) found += port } }.forEach { it.join() }
            return found.sorted()
        }
    }
}

/** Antwort auf die Benachrichtigung „Kopplungscode eintragen“. */
class CodeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Unlock.code(context, RemoteInput.getResultsFromIntent(intent)?.getCharSequence(Unlock.CODE)?.toString().orEmpty())
    }
}
