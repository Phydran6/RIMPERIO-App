/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Screens.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.27.18.30.00
 * Beschreibung: Oberfläche der Verwaltungs-App: einrichten, Stand sehen, Apps holen, Apps und Bilder wiederherstellen, Verwaltung beenden.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.Settings
import android.text.InputType
import android.text.format.DateUtils
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.CheckBox
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import kotlin.concurrent.thread

open class MainActivity : Activity() {
    private val dpm by lazy { getSystemService(DevicePolicyManager::class.java) }
    private val store by lazy { Store(this) }
    @Volatile private var working = false
    /** Zuletzt gemeldeter Stand: Derselbe geht nicht bei jedem Öffnen noch einmal hinaus. */
    private var told = ""
    private var notice = ""

    protected val managing get() = Setup.manages(this)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null) take(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        take(intent)
    }

    override fun onResume() {
        super.onResume()
        if (!working) show()
    }

    protected open fun take(intent: Intent) {
        intent.data?.takeIf { it.scheme == Setup.SCHEME && !store.enrolled }?.let {
            notice = ""
            told = ""
            if (!Setup.remember(store, it)) store.error = "Der Link ist unvollständig. Bitte noch einmal aus der Einladung öffnen."
        }
        if (intent.getBooleanExtra("setup", false) && store.code.isNotEmpty() && managing) enroll()
        intent.getStringExtra("message")?.let {
            AlertDialog.Builder(this).setTitle(intent.getStringExtra("title")).setMessage(it).setPositiveButton("OK", null).show()
        }
    }

    protected fun show() {
        val page = Page(this)
        when {
            store.enrolled -> status(page)
            store.code.isEmpty() -> welcome(page)
            else -> invitation(page)
        }
    }

    // --- Vor der Anmeldung ---------------------------------------------------------------------
    private fun problem(page: Page, title: String) {
        if (store.error.isNotEmpty()) page.card(R.color.bad) { text(title, R.color.bad, 17f).typeface = Box.MEDIUM; text(store.error, R.color.ink) }
    }

    private fun welcome(page: Page) {
        page.head("RIMPERIO Verwaltung", if (managing) "Noch nicht angemeldet" else "Verbindet dieses Gerät mit Ihrer Firma oder Familie")
        if (Setup.hasProfile(this)) {
            page.card(R.color.good) {
                heading("Das Arbeitsprofil ist da")
                text(notice.ifEmpty { "Diese App hat auf dem Gerät ein Arbeitsprofil eingerichtet. Stand, Apps und Hilfe stehen dort." })
                text("Firmen-Apps tragen einen kleinen Koffer im Symbol.")
                button("Arbeitsprofil öffnen") { enter() }
            }
            return
        }
        problem(page, "Das hat nicht geklappt")
        if (notice.isNotEmpty()) page.card(R.color.good) { text(notice, R.color.ink) }
        page.card {
            heading("So geht es los")
            point("1", "Den Link aus der Einladung auf diesem Gerät öffnen.")
            point("2", "Auf der Seite „Jetzt anmelden“ antippen.")
            button("Link einfügen", main = false) { askLink() }
        }
        page.card {
            heading("Keine Einladung?")
            text("Die gibt es bei der Person, die Ihre Geräte verwaltet. In RIMPERIO steht sie unter Mobilgeräte → Registrieren.")
        }
        if (managing) later(page)
    }

    private fun askLink() {
        val field = EditText(this).apply { hint = "https://…"; inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI }
        val side = Ui.dp(this, 22)
        AlertDialog.Builder(this).setTitle("Link aus der Einladung")
            .setView(FrameLayout(this).apply { setPadding(side, 0, side, 0); addView(field) })
            .setNegativeButton("Abbrechen", null)
            .setPositiveButton("Weiter") { _, _ ->
                told = ""
                if (!Setup.remember(store, Uri.parse(field.text.toString().trim()))) store.error = "Das ist kein Link aus einer Einladung."
                show()
            }.show()
    }

    private fun invitation(page: Page) {
        val host = Uri.parse(store.server).host.orEmpty()
        page.head("Gerät anmelden", if (store.org.isEmpty()) host else "${store.org} · $host")
        problem(page, "Das hat nicht geklappt")
        when {
            managing -> {
                page.card {
                    heading("Fast geschafft")
                    text(if (dpm.isDeviceOwnerApp(packageName)) "Nach dem Anmelden verwaltet dieser Server das Gerät."
                        else "Das Arbeitsprofil ist eingerichtet. Jetzt fehlt nur noch die Anmeldung beim Server.")
                    button(if (store.error.isEmpty()) "Jetzt anmelden" else "Noch einmal versuchen") { enroll() }
                }
                later(page)
            }
            Setup.hasProfile(this) -> {
                page.card {
                    heading("Weiter im Arbeitsprofil")
                    text("Das Arbeitsprofil gibt es auf diesem Gerät schon. Die Anmeldung geht dort weiter.")
                    button("Zum Arbeitsprofil") { enter() }
                }
            }
            else -> fresh(page)
        }
    }

    /** Noch kein eigenes Arbeitsprofil: einrichten – oder sagen, was im Weg ist. */
    private fun fresh(page: Page) {
        val obstacle = Setup.obstacle(this)
        // Ein frischer Fehler soll im Web stehen bleiben.
        if (obstacle.isNotEmpty()) tell("blocked", obstacle) else if (store.error.isEmpty()) tell("app", "")
        if (obstacle.isNotEmpty()) {
            page.card(R.color.warn) {
                text("Android lässt kein neues Arbeitsprofil zu", R.color.warn, 17f).typeface = Box.MEDIUM
                text(obstacle, R.color.ink)
            }
            if (packageManager.hasSystemFeature(PackageManager.FEATURE_MANAGED_USERS)) page.card {
                heading("Das hilft")
                point("1", "In den Einstellungen „Arbeitsprofil“ suchen (je nach Gerät unter Konten oder Sicherheit).")
                point("2", "Das alte Arbeitsprofil entfernen. Achtung: Alle Apps und Daten darin werden gelöscht. Gehört es noch zu einer Firma, bitte erst dort fragen.")
                point("3", "Hierher zurückkommen – die Einladung bleibt gemerkt.")
                button("Einstellungen öffnen") { runCatching { startActivity(Intent(Settings.ACTION_SETTINGS)) } }
                button("Noch einmal prüfen", main = false) { told = ""; show() }
            }
            return
        }
        page.card {
            heading("So geht es weiter")
            point("1", "Android richtet ein Arbeitsprofil ein – einen getrennten Bereich mit eigenen Apps.")
            point("2", "Das Gerät meldet sich beim Server an.")
            point("3", "Firmen-Apps erscheinen mit einem kleinen Koffer im Symbol.")
            button("Arbeitsprofil einrichten") { provision() }
        }
        sees(page, false)
    }

    /** Stand an den Server. Dabei zeigt sich auch, ob die Einladung noch gilt – bevor ein Profil entsteht. */
    private fun tell(step: String, text: String) {
        if (told == step + text) return
        told = step + text
        val code = store.code
        val org = store.org
        thread {
            val refused = runCatching { Setup.report(applicationContext, step, text) }.exceptionOrNull()
                ?.also { store.log("Stand melden: ${it.message}") }.let { it as? Refused }?.takeIf { it.status == 403 }
            runOnUiThread {
                if (isDestroyed || working || store.code != code) return@runOnUiThread
                if (refused != null) { store.code = ""; store.error = refused.message.orEmpty() }
                if (refused != null || store.org != org) show()
            }
        }
    }

    protected open fun later(page: Page) = Unit

    private fun enter() {
        runCatching { Setup.enter(this) }.onFailure {
            store.log("Wechsel ins Arbeitsprofil: $it")
            AlertDialog.Builder(this).setTitle("Das geht gerade nicht").setMessage("Bitte die App „RIMPERIO Verwaltung“ mit dem Koffer im Symbol öffnen. " +
                "Ist das Arbeitsprofil pausiert, zuerst wieder einschalten.").setPositiveButton("OK", null).show()
        }
    }

    @Suppress("DEPRECATION")
    private fun provision() {
        store.error = ""
        val extras = PersistableBundle().apply { putString("server", store.server); putString("code", store.code); putString("pin", store.pin); putString("mode", "work") }
        val intent = Intent(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME, Admin.component(this))
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras)
        tell("provisioning", "")
        runCatching { startActivityForResult(intent, 1) }.onFailure {
            store.error = "Android kann kein Arbeitsprofil einrichten"
            tell("failed", store.error)
            show()
        }
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        super.onActivityResult(request, result, data)
        if (request != 1) return
        if (result == RESULT_OK) {
            store.code = ""
            store.error = ""
            notice = "Fertig. Diese App gibt es jetzt auch im Arbeitsprofil – dort stehen Stand, Apps und Hilfe."
        } else if (!Setup.hasProfile(this)) {
            store.error = "Android hat die Einrichtung des Arbeitsprofils abgebrochen."
            tell("failed", store.error)
        }
        show()
    }

    protected fun enroll() {
        if (working) return
        working = true
        Page(this).apply {
            head("Gerät wird angemeldet", Uri.parse(store.server).host.orEmpty())
            text("Das dauert einen Moment.").gravity = Gravity.CENTER
            busy()
        }
        thread {
            Setup.open(applicationContext)
            Setup.mention(applicationContext, "profile")
            val fine = try {
                Engine.enroll(applicationContext, store.server, store.code, store.pin)
                store.code = ""
                true
            } catch (error: Exception) {
                store.log("Anmelden: $error")
                store.error = Engine.explain(error)
                Setup.mention(applicationContext, "failed", store.error)
                false
            }
            // Angemeldet ist angemeldet: Hakt es beim ersten Abgleich, holt der nächste es nach.
            if (fine) runCatching { Engine.sync(applicationContext) }.onFailure { store.log("Erster Abgleich: $it") }
            runOnUiThread {
                working = false
                if (isDestroyed) return@runOnUiThread
                show()
                if (fine) enrolled()
            }
        }
    }

    protected open fun enrolled() = Unit

    // --- Angemeldet -----------------------------------------------------------------------------
    private fun status(page: Page) {
        val whole = dpm.isDeviceOwnerApp(packageName)
        page.head(store.org.ifEmpty { "RIMPERIO Verwaltung" }, if (whole) "Vollständig verwaltetes Gerät" else "Arbeitsprofil auf Ihrem Gerät")
        family(page)
        val contact = store.lastContact
        val report = store.report
        val problems = report.keyList().count { report.optString(it).isNotEmpty() }
        page.card(if (store.error.isEmpty()) R.color.line else R.color.bad) {
            val (tone, word) = when {
                store.error.isNotEmpty() -> R.color.bad to "Keine Verbindung"
                contact == 0L -> R.color.warn to "Noch keine Verbindung"
                else -> R.color.good to "Verbunden"
            }
            text("●  $word", tone, 17f).typeface = Box.MEDIUM
            if (store.error.isNotEmpty()) text(store.error, R.color.ink)
            if (contact != 0L) row("Zuletzt", ago(contact))
            row("Server", Uri.parse(store.server).host.orEmpty())
            if (report.length() > 0) row("Vorgaben", "${report.length() - problems} von ${report.length()} aktiv", if (problems == 0) R.color.ink else R.color.warn)
            else row("Vorgaben", "noch keine")
            if (problems > 0) text("Was fehlt, passt nicht zu diesem Gerät. Die Verwaltung sieht das.")
            button("Jetzt abgleichen", main = false) { background { Engine.sync(applicationContext) } }
        }
        backup(page)
        shop(page)
        sees(page, whole)
        help(page)
        page.text("RIMPERIO Verwaltung ${BuildInfo.version(this)}", size = 13f, top = 20).gravity = Gravity.CENTER
        if (dpm.isProfileOwnerApp(packageName)) page.button("Verwaltung beenden", main = false, tone = R.color.bad) { confirmLeave() }
    }

    private fun ago(at: Long) = if (System.currentTimeMillis() - at < DateUtils.MINUTE_IN_MILLIS) "gerade eben"
        else DateUtils.getRelativeTimeSpanString(at, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString()

    private fun help(page: Page) {
        val org = store.policy.optJSONObject("org") ?: JSONObject()
        val help = listOf("Telefon" to org.optString("phone"), "E-Mail" to org.optString("email"), "Internet" to org.optString("support_url")).filter { it.second.isNotEmpty() }
        val note = org.optString("note")
        if (help.isEmpty() && note.isEmpty()) return
        page.card {
            heading("Hilfe")
            if (note.isNotEmpty()) text(note, R.color.ink)
            help.forEach { (label, value) -> row(label, value) }
        }
    }

    /** Dieselben Aussagen wie auf der Seite der Einladung (Server: mdm/enroll.py, privacy). */
    private fun sees(page: Page, whole: Boolean) = page.card {
        heading("Was die Verwaltung sieht")
        point("✓", "Modell, Android-Version, Speicher, Akku und ob ein Code gesetzt ist", R.color.good)
        point("✓", if (whole) "Einstellungen, Apps und – je nach Vorgabe – der Standort" else "Einstellungen und Apps im Arbeitsprofil", R.color.good)
        if (whole) point("✓", "Technische Daten: Netz, SIM, Sensoren, Konten, Geräteeinstellungen, Rechte der Apps", R.color.good)
        val logs = Logs.sources(store)
        if ("security" in logs) point("✓", "Protokolle: zum Beispiel Entsperren und App-Starts", R.color.good)
        if ("network" in logs) point("✓", "Welche App sich mit welcher Adresse im Internet verbindet", R.color.good)
        val saving = store.policy.optJSONObject("app_backup")
        if (saving != null) point("✓", "Sicherungen: Ihre Apps, deren Rechte" + if (saving.optBoolean("files")) " und Dateien, die Apps ablegen – zum Beispiel die verschlüsselte Chat-Sicherung von WhatsApp" else "", R.color.good)
        val media = saving?.optJSONArray("media").strings()
        if (media.isNotEmpty()) point("✓", "Ihre Bilder und Videos aus ${media.joinToString(", ")} – sie werden gesichert, die Verwaltung kann sie ansehen", R.color.good)
        point("–", if (whole) "Nicht: ${if (media.isEmpty()) "Fotos, " else ""}Nachrichten, Anrufe, Passwörter und was Sie in Apps tun"
            else "Nicht: private Apps, Fotos, Nachrichten, Anrufe, Standort", R.color.soft)
    }

    /** Seite des Kindes: wie viel Zeit ist noch, mehr Zeit erbitten. */
    private fun family(page: Page) {
        val now = Family.verdict(store) ?: return
        page.card(if (now.blocked) R.color.warn else R.color.good) {
            text(Family.title(now), R.color.ink, 20f).apply { typeface = Box.MEDIUM; isAccessibilityHeading = true }
            Family.hint(now).takeIf { it.isNotEmpty() }?.let { text(it) }
            if (now.mode != "open" || now.left != null) {
                val asked = store.json("family_asked")
                if (System.currentTimeMillis() - asked.optLong("at") < 15 * 60_000)
                    text("Du hast nach ${asked.optInt("minutes")} Minuten mehr gefragt. Deine Eltern haben eine Nachricht bekommen.", R.color.ink)
                else for (minutes in listOf(15, 30, 60)) button("$minutes Minuten mehr?", main = false) {
                    background {
                        Api(store).post("/api/mdm/android/family/ask", JSONObject().put("minutes", minutes))
                        store.putJson("family_asked", JSONObject().put("at", System.currentTimeMillis()).put("minutes", minutes))
                    }
                }
            }
            // Einmal nötig, damit die Zeit je App zählt. Android lässt das nur von Hand zu.
            if (!Family.usageAccess(this@MainActivity)) {
                text("Für die Zeit je App fehlt noch eine Freigabe – bitte von den Eltern einschalten lassen.", top = 14)
                button("Nutzungsdatenzugriff öffnen", main = false) { runCatching { startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)) } }
            }
        }
    }

    /** Nur Family: letzte Sicherung, von Hand sichern, eigene Apps zurückholen. */
    private fun backup(page: Page) {
        val rules = store.policy.optJSONObject("app_backup") ?: return
        val last = store.json("backup_last")
        val media = rules.optJSONArray("media").strings().isNotEmpty()
        val files = (rules.optBoolean("files") || media) && Build.VERSION.SDK_INT >= 30
        page.card(if (files && !Backup.access()) R.color.warn else R.color.line) {
            heading(if (media) "Sicherung von Apps und Bildern" else "App-Sicherung")
            text("Einmal am Tag, im WLAN und am Ladekabel.")
            row("Zuletzt", if (last.has("at")) ago(last.getLong("at")) else "noch nie")
            last.optString("error").takeIf { it.isNotEmpty() }?.let { text(it, R.color.warn) }
            last.optJSONArray("failed").objects().firstOrNull { it.optString("package").isEmpty() }?.let { text("Bilder: ${it.optString("text")}", R.color.warn) }
            last.optJSONArray("failed").objects().count { it.optString("package").isNotEmpty() }.takeIf { it > 0 }?.let { text(if (it == 1) "Eine App ist nicht vollständig gesichert." else "$it Apps sind nicht vollständig gesichert.", R.color.warn) }
            if (files && !Backup.access()) {
                text("Bitte einmal den Dateizugriff einschalten. Dann werden auch Dateien der Apps gesichert, etwa die Chats von WhatsApp${if (media) ", und Ihre Bilder" else ""}.", R.color.ink, top = 14)
                button("Dateizugriff einschalten") {
                    runCatching { startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName"))) }
                        .onFailure { runCatching { startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)) } }
                }
            }
            if (rules.optBoolean("self")) button("Apps wiederherstellen", main = !files || Backup.access()) { startActivity(Intent(this@MainActivity, BackupActivity::class.java)) }
            if (rules.optBoolean("self") && media && files) button("Gelöschte Bilder zurückholen", main = false) { startActivity(Intent(this@MainActivity, MediaActivity::class.java)) }
            button("Jetzt sichern", main = false) {
                if (!Backup.unmetered(this@MainActivity)) say("Kein WLAN", "Gesichert wird nur im WLAN, damit es kein Datenvolumen kostet.")
                else {
                    thread { runCatching { Backup(applicationContext).run() }; runOnUiThread { if (!isDestroyed && !working) show() } }
                    say("Sicherung läuft", "Das Gerät lässt sich dabei normal benutzen. Beim ersten Mal kann es länger dauern.")
                }
            }
        }
    }

    private fun say(title: String, text: String) { AlertDialog.Builder(this).setTitle(title).setMessage(text).setPositiveButton("OK", null).show() }

    private fun shop(page: Page) {
        lateinit var box: Box
        lateinit var place: TextView
        page.card {
            box = this
            heading("Apps")
            place = text("Wird geladen …")
        }
        thread {
            val apps = runCatching { Api(store).list("/api/mdm/android/shop").objects() }.getOrNull()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                when {
                    apps == null -> place.text = "Die Liste der Apps ist gerade nicht zu erreichen."
                    apps.isEmpty() -> place.text = "Für dieses Gerät sind noch keine Apps freigegeben."
                    else -> { box.column.removeView(place); apps.forEach { offer(box, it) } }
                }
            }
        }
    }

    private fun offer(box: Box, app: JSONObject) {
        val name = app.getString("package")
        val here = Apps.installed(this, name)
        val trouble = app.optString("problem")
        val state = when {
            trouble.isNotEmpty() -> trouble
            here -> "Installiert"
            app.optString("state") == "installing" -> "Wird installiert …"
            else -> "Verfügbar"
        }
        box.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
            texts.text(app.getString("name"), R.color.ink, 16f).typeface = Box.MEDIUM
            texts.text(state, if (trouble.isNotEmpty()) R.color.warn else R.color.soft, 14f, 2)
            addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginEnd = Ui.dp(context, 12) })
            if (trouble.isEmpty() && (here || app.optString("state") != "installing"))
                addView(box.press(if (here) "Öffnen" else "Laden", !here) { choose(app, name, here) }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT))
        }, 14)
    }

    private fun choose(app: JSONObject, name: String, here: Boolean) {
        if (here) {
            packageManager.getLaunchIntentForPackage(name)?.let { startActivity(it) }
            return
        }
        background {
            Api(store).post("/api/mdm/android/shop/${app.getInt("id")}", JSONObject())
            Engine.sync(applicationContext)
            if (app.optString("kind") != "enterprise") runOnUiThread { runCatching { startActivity(Apps.store(name)) } }
        }
    }

    private fun background(work: () -> Unit) {
        if (working) return
        working = true
        Page(this).apply { head("Einen Moment"); busy() }
        thread {
            runCatching(work).onFailure { store.error = it.message.orEmpty(); store.log(it.toString()) }
            working = false
            runOnUiThread { if (!isDestroyed) show() }
        }
    }

    private fun confirmLeave() {
        AlertDialog.Builder(this).setTitle("Verwaltung beenden?")
            .setMessage("Das Arbeitsprofil und alle Firmen-Apps darin werden gelöscht. Private Daten bleiben.")
            .setNegativeButton("Abbrechen", null)
            .setPositiveButton("Löschen") { _, _ ->
                background {
                    runCatching { Api(store).post("/api/mdm/android/gone", JSONObject()) }
                    Leaving.leave(applicationContext)
                }
            }.show()
    }
}

/** Letzter Schritt der Einrichtung ab Android 10: Das System wartet, bis diese Seite „fertig“ sagt. */
@SuppressLint("CustomSplashScreen")
class PolicyComplianceActivity : MainActivity() {
    override fun take(intent: Intent) {
        Setup.remember(Store(this), Setup.extras(intent))
        Setup.open(this)
        if (Store(this).enrolled) return leave()
        if (Store(this).code.isNotEmpty()) enroll()
    }

    override fun enrolled() = leave()

    /** Ein Arbeitsprofil darf auch ohne Anmeldung stehen bleiben; die App darin macht später weiter. */
    override fun later(page: Page) {
        if (getSystemService(DevicePolicyManager::class.java).isProfileOwnerApp(packageName)) page.button("Später anmelden", main = false) { leave() }
    }

    private fun leave() {
        setResult(RESULT_OK)
        finish()
    }
}

/** „Apps wiederherstellen“: Die Person holt sich eine ihrer Apps selbst zurück. */
class BackupActivity : Activity() {
    private val store by lazy { Store(this) }
    @Volatile private var working = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        load()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION", "GestureBackNavigation")
    override fun onBackPressed() { if (!working) super.onBackPressed() }

    private fun load() {
        Page(this).apply { head("Apps wiederherstellen"); busy() }
        thread {
            val found = runCatching { Api(store).list("${Backup.PATH}/list").objects() }
            runOnUiThread { if (!isDestroyed) show(found.getOrNull(), found.exceptionOrNull()?.let { Engine.explain(it) }.orEmpty()) }
        }
    }

    private fun show(rows: List<JSONObject>?, trouble: String) {
        val page = Page(this)
        page.head("Apps wiederherstellen", "Gesicherte Apps dieses Geräts")
        when {
            rows == null -> page.card(R.color.bad) { text(trouble, R.color.ink); button("Noch einmal versuchen") { load() } }
            rows.isEmpty() -> page.card { text("Noch keine Sicherung. Das Gerät sichert einmal am Tag im WLAN am Ladekabel.", R.color.ink) }
            else -> page.card {
                val apps = rows.groupBy { it.getString("package") }.values.sortedBy { it[0].getString("name").lowercase() }
                for (versions in apps) entry(this, versions)
            }
        }
        page.text("Zurück kommen die App, ihre Rechte und gesicherte Dateien. Anmeldungen und Einstellungen innerhalb einer App gibt Android nicht heraus – die bringt die Google-Sicherung des Geräts mit, wenn sie eingeschaltet ist.", size = 13f, top = 20)
        page.button("Zurück", main = false) { finish() }
    }

    private fun entry(box: Box, versions: List<JSONObject>) {
        val newest = versions[0]
        val here = Apps.installed(this, newest.getString("package"))
        box.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
            texts.text(newest.getString("name"), R.color.ink, 16f).typeface = Box.MEDIUM
            texts.text((if (here) "" else "Fehlt auf dem Gerät · ") + "gesichert ${moment(newest)}", if (here) R.color.soft else R.color.warn, 14f, 2)
            addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginEnd = Ui.dp(context, 12) })
            addView(box.press("Zurückholen", !here) { if (versions.size == 1) choose(newest) else pick(versions) }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT))
        }, 14)
    }

    private fun moment(row: JSONObject) = runCatching {
        DateUtils.formatDateTime(this, java.time.Instant.parse(row.getString("created_at")).toEpochMilli(), DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_ALL)
    }.getOrDefault("")

    private fun pick(versions: List<JSONObject>) {
        AlertDialog.Builder(this).setTitle("Welcher Stand?")
            .setItems(versions.map { "${moment(it)} · Version ${it.optString("version")}" }.toTypedArray()) { _, index -> choose(versions[index]) }
            .setNegativeButton("Abbrechen", null).show()
    }

    private fun choose(row: JSONObject) {
        val files = row.optInt("files") > 0
        val here = Apps.installed(this, row.getString("package"))
        val ways = listOfNotNull(
            "App installieren" to { app(row, false) },
            if (files) "App und ihre Dateien" to { app(row, true) } else null,
            if (files && here) "Nur die Dateien" to { ask(row, "Gleichnamige Dateien am Gerät werden überschrieben.", app = false, files = true, replace = false) } else null)
        AlertDialog.Builder(this).setTitle("${row.getString("name")}: Was soll zurück?")
            .setItems(ways.map { it.first }.toTypedArray()) { _, index -> ways[index].second() }.setNegativeButton("Abbrechen", null).show()
    }

    private fun app(row: JSONObject, files: Boolean) {
        val current = Apps.info(this, row.getString("package"))
        val newer = current != null && current.longVersionCode > (row.optString("version_code").toLongOrNull() ?: 0)
        val text = if (newer) "Auf dem Gerät ist eine neuere Fassung (${current?.versionName}). Sie wird dafür entfernt. Alles, was nur in der App gespeichert ist, geht verloren – Anmeldungen, Chats, Spielstände."
            else "Version ${row.optString("version")} wird installiert." + if (current != null) " Die Daten in der App bleiben." else ""
        ask(row, text, app = true, files = files, replace = newer)
    }

    private fun ask(row: JSONObject, text: String, app: Boolean, files: Boolean, replace: Boolean) {
        val load = if (Backup.unmetered(this)) "" else "\n\nAchtung: kein WLAN. Bis zu ${row.optLong("size") / 1_000_000 + 1} MB gehen über das Datenvolumen."
        AlertDialog.Builder(this).setTitle("${row.getString("name")} zurückholen?").setMessage(text + load).setNegativeButton("Abbrechen", null)
            .setPositiveButton(if (replace) "Entfernen und zurückholen" else "Zurückholen") { _, _ -> work(row, app, files, replace) }.show()
    }

    private fun work(row: JSONObject, app: Boolean, files: Boolean, replace: Boolean) {
        if (working) return
        working = true
        val name = row.getString("name")
        Page(this).apply { head("$name wird zurückgeholt"); text("Bitte das Gerät nicht ausschalten."); busy() }
        thread {
            val trouble = runCatching { Backup(applicationContext).restore(row.getInt("id"), app, app, files, replace) }.exceptionOrNull()
                ?.also { store.log("Zurückholen: $it") }?.let { Engine.explain(it) }.orEmpty()
            runCatching { Api(store).post("${Backup.PATH}/report", JSONObject().put("restored", JSONObject().put("name", name).put("error", trouble))) }
            runOnUiThread {
                working = false
                if (isDestroyed) return@runOnUiThread
                load()
                AlertDialog.Builder(this).setTitle(if (trouble.isEmpty()) "$name ist wieder da" else "Das hat nicht geklappt")
                    .setMessage(trouble.ifEmpty { "Beim ersten Öffnen fragt die App vielleicht nach der Anmeldung." }).setPositiveButton("OK", null).show()
            }
        }
    }
}

/** Gelöschte Bilder und Videos dieses Geräts, neueste zuerst. Zurück kommt, was die Person ankreuzt. */
class MediaActivity : Activity() {
    private val store by lazy { Store(this) }
    private val chosen = linkedMapOf<Int, Long>()
    @Volatile private var working = false
    @Volatile private var shown = 0

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        load(0)
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION", "GestureBackNavigation")
    override fun onBackPressed() { if (!working) super.onBackPressed() }

    private fun load(offset: Int) {
        shown++
        chosen.clear()
        Page(this).apply { head(TITLE); busy() }
        thread {
            val found = runCatching { JSONObject(Api(store).get("${Media.PATH}/list?offset=$offset")) }
            runOnUiThread { if (!isDestroyed) show(found.getOrNull(), offset, found.exceptionOrNull()?.let { Engine.explain(it) }.orEmpty()) }
        }
    }

    private fun show(answer: JSONObject?, offset: Int, trouble: String) {
        val page = Page(this)
        page.head(TITLE, "Was auf diesem Gerät gelöscht wurde")
        val rows = answer?.optJSONArray("rows").objects()
        when {
            answer == null -> page.card(R.color.bad) { text(trouble, R.color.ink); button("Noch einmal versuchen") { load(offset) } }
            rows.isEmpty() -> page.card { text("Nichts zum Zurückholen. Gelöschtes erscheint hier nach der nächsten Sicherung – einmal am Tag im WLAN am Ladekabel.", R.color.ink) }
            else -> {
                val boxes = mutableListOf<CheckBox>()
                val pictures = mutableListOf<Pair<Int, ImageView>>()
                page.card {
                    button("Alle auf dieser Seite auswählen", main = false) { val all = boxes.any { !it.isChecked }; boxes.forEach { it.isChecked = all } }
                    for (row in rows) entry(this, row, boxes, pictures)
                }
                page.button("Ausgewählte zurückholen") { ask() }
                val more = offset + rows.size
                if (more < answer.optInt("total")) page.button("Ältere zeigen (${answer.optInt("total") - more})", main = false) { load(more) }
                previews(pictures)
            }
        }
        if (offset > 0) page.button("Zum Anfang", main = false) { load(0) }
        page.text("Die Bilder kommen an ihren alten Platz. Liegt dort inzwischen ein anderes, bleibt es, und das alte bekommt den Zusatz „(RIMPERIO)“.", size = 13f, top = 20)
        page.button("Zurück", main = false) { finish() }
    }

    private fun entry(box: Box, row: JSONObject, boxes: MutableList<CheckBox>, pictures: MutableList<Pair<Int, ImageView>>) {
        val id = row.getInt("id")
        box.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            val side = Ui.dp(context, 64)
            val check = CheckBox(context).apply {
                contentDescription = row.getString("name")
                setOnCheckedChangeListener { _, on -> if (on) chosen[id] = row.optLong("size") else chosen.remove(id) }
            }
            boxes += check
            addView(check)
            val image = ImageView(context).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                background = Ui.shape(context, getColor(R.color.line), 8)
                setOnClickListener { check.toggle() }
            }
            if (row.optBoolean("preview")) pictures += id to image
            addView(image, LinearLayout.LayoutParams(side, side).apply { marginEnd = Ui.dp(context, 12) })
            val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
            texts.text(row.getString("name"), R.color.ink, 15f).typeface = Box.MEDIUM
            texts.text("${if (row.optString("kind") == "video") "Video · " else ""}${row.optString("folder")}", size = 13f, top = 2)
            texts.text("${if (row.optBoolean("replaced")) "Frühere Fassung" else "Gelöscht"} ${moment(row)}", size = 13f, top = 2)
            texts.column.setOnClickListener { check.toggle() }
            addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        }, 14)
    }

    private fun moment(row: JSONObject) = runCatching {
        DateUtils.formatDateTime(this, java.time.Instant.parse(row.getString("deleted_at")).toEpochMilli(), DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_ALL)
    }.getOrDefault("")

    private fun previews(pictures: List<Pair<Int, ImageView>>) {
        val mine = shown
        thread {
            for ((id, view) in pictures) {
                if (isDestroyed || mine != shown) return@thread
                val raw = runCatching { Api(store).bytes("${Media.PATH}/$id/thumb") }.getOrNull() ?: continue
                val image = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: continue
                runOnUiThread { if (!isDestroyed && mine == shown) view.setImageBitmap(image) }
            }
        }
    }

    private fun ask() {
        if (chosen.isEmpty()) { AlertDialog.Builder(this).setTitle("Nichts ausgewählt").setMessage("Bitte erst Bilder ankreuzen.").setPositiveButton("OK", null).show(); return }
        val load = "${chosen.values.sum() / 1_000_000 + 1} MB werden geladen." + if (Backup.unmetered(this)) "" else "\n\nAchtung: kein WLAN. Das geht über das Datenvolumen."
        AlertDialog.Builder(this).setTitle(if (chosen.size == 1) "Ein Bild zurückholen?" else "${chosen.size} Bilder zurückholen?").setMessage(load)
            .setNegativeButton("Abbrechen", null).setPositiveButton("Zurückholen") { _, _ -> work(chosen.keys.toList()) }.show()
    }

    private fun work(ids: List<Int>) {
        if (working) return
        working = true
        shown++
        Page(this).apply { head("Bilder werden zurückgeholt"); text("Bitte das Gerät nicht ausschalten."); busy() }
        thread {
            var trouble = ""
            val text = runCatching { Media(applicationContext).restore(ids) }.getOrElse { store.log("Bilder zurückholen: $it"); trouble = Engine.explain(it); trouble }
            runCatching {
                Api(store).post("${Backup.PATH}/report", JSONObject().put("restored", JSONObject().put("name", if (ids.size == 1) "1 Bild" else "${ids.size} Bilder").put("error", trouble)))
            }
            runOnUiThread {
                working = false
                if (isDestroyed) return@runOnUiThread
                load(0)
                AlertDialog.Builder(this).setTitle(if (trouble.isEmpty()) "Fertig" else "Das hat nicht geklappt").setMessage("$text.").setPositiveButton("OK", null).show()
            }
        }
    }

    private companion object { const val TITLE = "Gelöschte Bilder" }
}
