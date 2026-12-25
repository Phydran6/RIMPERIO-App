/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Screens.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.21.00.00
 * Beschreibung: Oberfläche der Verwaltungs-App: einrichten, Stand sehen, Apps holen, Verwaltung beenden.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.Settings
import android.text.InputType
import android.text.format.DateUtils
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.EditText
import android.widget.FrameLayout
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
            if (contact != 0L) row("Zuletzt", if (System.currentTimeMillis() - contact < DateUtils.MINUTE_IN_MILLIS) "gerade eben"
                else DateUtils.getRelativeTimeSpanString(contact, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString())
            row("Server", Uri.parse(store.server).host.orEmpty())
            if (report.length() > 0) row("Vorgaben", "${report.length() - problems} von ${report.length()} aktiv", if (problems == 0) R.color.ink else R.color.warn)
            else row("Vorgaben", "noch keine")
            if (problems > 0) text("Was fehlt, passt nicht zu diesem Gerät. Die Verwaltung sieht das.")
            button("Jetzt abgleichen", main = false) { background { Engine.sync(applicationContext) } }
        }
        shop(page)
        sees(page, whole)
        help(page)
        page.text("RIMPERIO Verwaltung ${BuildInfo.version(this)}", size = 13f, top = 20).gravity = Gravity.CENTER
        if (dpm.isProfileOwnerApp(packageName)) page.button("Verwaltung beenden", main = false, tone = R.color.bad) { confirmLeave() }
    }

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
        point("–", if (whole) "Nicht: Fotos, Nachrichten, Anrufe, Passwörter und Inhalte von Apps"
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
