/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Unlock.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.00.00
 * Beschreibung: Freischaltung am Handy selbst: Rechte für alle Einstellungen und, wenn gewünscht, die volle Verwaltung – ohne PC, ohne Zurücksetzen.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.RemoteInput
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.provider.Settings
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
    /** Was der vollen Verwaltung im Weg steht: Konten und weitere Benutzer. */
    @Volatile var hurdles: List<String> = emptyList(); private set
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

    /** Weiter, nachdem die Person Konten entfernt hat. */
    fun resume(context: Context) {
        val app = context.applicationContext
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
            if (!Access.unlocked(app)) grant(app, adb)
            if (full && !store.context.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(app.packageName) && !own(app, adb)) return
        }
        restore(app)
        done(app, if (full) "Dieses Handy ist jetzt vollständig verwaltet." else "RIMPERIO kann jetzt alle Einstellungen steuern.")
    }

    private fun done(app: Context, said: String) {
        Store(app).log("Freischalten: $said")
        text = said
        finished(app, Stage.DONE)
        Notify.unlock(app, "Fertig", said, ask = false)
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

    /** Volle Verwaltung einrichten. false = Konten oder Benutzer stehen im Weg. */
    private fun own(app: Context, adb: Adb): Boolean {
        val found = Hurdles.accounts(adb.attempt("dumpsys account").second) + Hurdles.users(adb.attempt("pm list users").second)
        if (found.isNotEmpty()) {
            hurdles = found
            text = ""
            stage = Stage.BLOCKED
            Notify.unlock(app, "Noch ein Schritt", "Vor der vollen Verwaltung müssen Konten vom Handy. Tippen, um zu sehen, welche.", ask = false)
            return false
        }
        val answer = adb.attempt("dpm set-device-owner ${app.packageName}/.Admin").second
        val dpm = app.getSystemService(DevicePolicyManager::class.java)
        if (!dpm.isDeviceOwnerApp(app.packageName)) {
            Store(app).log("dpm: $answer")
            throw Problem(Hurdles.explain(answer))
        }
        Setup.promote(app)                      // zugestimmt hat die Person auf der Seite davor
        return true
    }

    /** Alles wieder so, wie es war: Debugging aus, Entwickleroptionen aus, falls sie vorher aus waren. */
    private fun restore(app: Context) {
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
}

/** Liest, was der vollen Verwaltung im Weg steht: Android lässt sie nur ohne Konten und ohne weitere Benutzer zu. */
object Hurdles {
    private val KNOWN = mapOf("com.google" to "Google", "com.google.work" to "Google (Arbeit)", "com.osp.app.signin" to "Samsung", "com.whatsapp" to "WhatsApp",
        "com.xiaomi" to "Xiaomi", "org.telegram.messenger" to "Telegram", "org.thoughtcrime.securesms" to "Signal", "com.microsoft.office.outlook.USER_ACCOUNT" to "Outlook",
        "com.facebook.auth.login" to "Facebook", "com.huawei.hwid" to "Huawei", "com.oneplus.account" to "OnePlus", "com.heytap.account" to "HeyTap")

    /** Aus `dumpsys account`: „Account {name=…, type=…}“. */
    fun accounts(text: String): List<String> = Regex("Account \\{name=(.*?), type=(.*?)\\}").findAll(text).map { it.groupValues[1] to it.groupValues[2] }.distinct()
        .map { (name, type) -> "Konto ${KNOWN[type] ?: type}" + if (name.isEmpty() || name == KNOWN[type]) "" else ": $name" }.toList()

    /** Aus `pm list users`: „UserInfo{0:Owner:c13} running“. */
    fun users(text: String): List<String> = Regex("UserInfo\\{(\\d+):(.*?):[0-9a-fA-F]+\\}").findAll(text).filter { it.groupValues[1] != "0" }
        .map { "Weiterer Bereich: ${it.groupValues[2]}" }.toList()

    fun explain(answer: String): String = when {
        "already some accounts" in answer || "accounts on the device" in answer -> "Auf dem Handy sind noch Konten angemeldet. Bitte alle entfernen."
        "already several users" in answer || "users on the device" in answer -> "Auf dem Handy gibt es weitere Benutzer, ein Arbeitsprofil oder einen sicheren Ordner. Bitte zuerst entfernen."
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
