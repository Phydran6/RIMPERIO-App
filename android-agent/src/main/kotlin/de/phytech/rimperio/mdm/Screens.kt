/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Screens.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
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
    /** Auf diesem Stand beruht die Seite. Eine verspätete Antwort kann ihn ändern, während sie entsteht. */
    private var seen = ""
    private var notice = ""
    private var unreachable = false

    protected val managing get() = Setup.manages(this)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (managing && !store.enrolled) Setup.open(this)       // damit die Einladung aus dem privaten Bereich ankommt
        if (state == null) take(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        take(intent)
    }

    private val redraw: () -> Unit = { if (!isDestroyed && !working) show() }

    override fun onStart() { super.onStart(); Front.start(); Front.page = redraw }
    override fun onStop() { if (Front.page === redraw) Front.page = null; Front.stop(); super.onStop() }

    override fun onResume() {
        super.onResume()
        if (working) return
        show()
        catchUp()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) { if (!working) show() }

    /** Ohne Arbeitsprofil hält niemand die Verbindung offen: Wer die App öffnet, will den aktuellen Stand sehen. */
    private fun catchUp() {
        if (!store.enrolled) return
        Schedule.keep(applicationContext)
        // Gerade eine Freigabe erteilt? Darauf wartet vielleicht eine Einstellung oder die Sicherung.
        val granted = store.policy.has("controls") && Access.state(this).toString() != store.json("access_told").toString() ||
            Saves(this, store).report().toString() != store.json(Saves.TOLD).toString()
        if (!granted && (managing || System.currentTimeMillis() - store.lastContact < 10_000)) return
        thread {
            runCatching { Engine.sync(applicationContext) }.onFailure { store.log("Abgleich beim Öffnen: $it") }
            runOnUiThread { if (!isDestroyed && !working) show() }
        }
    }

    protected open fun take(intent: Intent) {
        intent.data?.takeIf { it.scheme == Setup.SCHEME && !store.enrolled }?.let {
            notice = ""
            told = ""
            if (!Setup.remember(store, it)) store.error = "Der Link ist unvollständig. Bitte noch einmal aus der Einladung öffnen."
        }
        if (intent.data == Setup.REMOVE && inProfile()) confirmLeave()          // Bitte aus dem privaten Bereich; entscheiden muss die Person
        if (intent.getBooleanExtra("setup", false) && store.code.isNotEmpty() && managing) enroll()
        intent.getStringExtra("message")?.let {
            AlertDialog.Builder(this).setTitle(intent.getStringExtra("title")).setMessage(it).setPositiveButton("OK", null).show()
        }
    }

    protected fun show() {
        val page = Page(this, if (store.enrolled) "stand" else "")
        when {
            store.enrolled -> status(page)
            store.code.isEmpty() -> welcome(page)
            else -> invitation(page)
        }
        if (!store.enrolled) page.version()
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
            if (store.error.isEmpty()) return page.card {
                heading("Einladung für die Familie?")
                text("Dafür braucht es kein Arbeitsprofil: Den Link aus der neuen Einladung öffnen oder hier einfügen. Die App meldet das Handy im privaten Bereich an und hilft danach, das Arbeitsprofil zu entfernen.")
                button("Link einfügen", main = false) { askLink() }
            }.let { }
        }
        problem(page, "Das hat nicht geklappt")
        if (notice.isNotEmpty()) page.card(R.color.good) { text(notice, R.color.ink) }
        page.card {
            heading("So geht es los")
            if (inProfile()) {
                point("1", "Im privaten Bereich den Link aus der neuesten Einladung öffnen und „Jetzt anmelden“ antippen.")
                point("2", "Oder den Link dort kopieren und hier einfügen.")
            } else {
                point("1", "Den Link aus der Einladung auf diesem Gerät öffnen.")
                point("2", "Auf der Seite „Jetzt anmelden“ antippen.")
            }
            button("Link einfügen", main = false) { askLink() }
        }
        page.card {
            heading("Keine Einladung?")
            text("Die gibt es bei der Person, die Ihre Geräte verwaltet. In RIMPERIO steht sie unter Mobilgeräte → Registrieren.")
        }
        if (managing) later(page)
        discard(page)
        spare(page)
    }

    private fun askLink() {
        val field = EditText(this).apply { hint = "https://…"; inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI; setText(Setup.copied(this@MainActivity)) }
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
        seen = known()
        val way = Setup.way(store)
        page.head("Gerät anmelden", if (store.org.isEmpty()) host else "${store.org} · $host")
        problem(page, "Das hat nicht geklappt")
        when {
            managing -> {
                page.card {
                    heading("Fast geschafft")
                    text(if (Setup.owner(this@MainActivity)) "Nach dem Anmelden verwaltet dieser Server das Gerät."
                        else "Das Arbeitsprofil ist eingerichtet. Jetzt fehlt nur noch die Anmeldung beim Server.")
                    button(if (store.error.isEmpty()) "Jetzt anmelden" else "Noch einmal versuchen") { enroll() }
                }
                page.button("Anderen Link einfügen", main = false) { askLink() }
                later(page)
                discard(page)
            }
            // Erst der Server weiß, ob die Einladung ein Arbeitsprofil will.
            way == Setup.Way.ASK -> {
                tell("app", if (Setup.hasProfile(this)) "Auf dem Gerät gibt es schon ein Arbeitsprofil." else "")
                if (unreachable) page.card(R.color.bad) {
                    heading("Der Server ist nicht zu erreichen")
                    text("Bitte die Internetverbindung prüfen.")
                    button("Noch einmal prüfen") { told = ""; unreachable = false; show() }
                } else page.card { heading("Einladung wird geprüft"); busy() }
            }
            way == Setup.Way.PLAIN -> plain(page)
            way == Setup.Way.OUTDATED -> page.card(R.color.warn) {
                tell("blocked", OUTDATED)
                heading("Der Server braucht erst ein Update")
                text(OUTDATED, R.color.ink)
                text("Die Einladung bleibt gemerkt.")
                button("Noch einmal prüfen") { told = ""; Setup.again(store); show() }
                button("Anderen Link einfügen", main = false) { askLink() }
            }
            way == Setup.Way.OWNER -> page.card(R.color.warn) {
                heading("Diese Einladung geht hier nicht")
                text("Sie ist für ein vollständig verwaltetes Gerät. Das richtet man beim ersten Einschalten mit dem QR-Code ein.", R.color.ink)
                button("Anderen Link einfügen", main = false) { askLink() }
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

    private fun inProfile() = dpm.isProfileOwnerApp(packageName)

    /** Angefangenes Arbeitsprofil wieder loswerden – sonst steht es dem nächsten Versuch im Weg. */
    private fun discard(page: Page) {
        if (inProfile()) page.button("Arbeitsprofil entfernen", main = false, tone = R.color.bad) { confirmLeave() }
    }

    /** Ohne Arbeitsprofil: Die App bleibt, wo sie ist, und meldet das Gerät von hier aus an. */
    private fun plain(page: Page) {
        page.card {
            heading("So geht es weiter")
            point("1", "Das Gerät meldet sich beim Server an. Es entsteht kein Arbeitsprofil, Ihre Apps und Daten bleiben, wie sie sind.")
            point("2", "Danach zeigt die App, welche Freigaben sie braucht. Sie entscheiden bei jeder einzeln.")
            button(if (store.error.isEmpty()) "Jetzt anmelden" else "Noch einmal versuchen") { enroll() }
        }
        leftover(page)
        sees(page)
    }

    /** Im privaten Bereich: Von einem früheren Versuch liegt noch ein Arbeitsprofil dieser App auf dem Handy. */
    private fun leftover(page: Page) {
        if (!Setup.hasProfile(this)) return
        page.card(R.color.warn) {
            heading("Altes Arbeitsprofil")
            text("Auf dem Handy liegt noch ein Arbeitsprofil dieser App. ${if (store.enrolled) "Es wird nicht mehr gebraucht." else "Nach dem Anmelden wird es nicht mehr gebraucht."} " +
                "Gelöscht wird nur, was darin liegt. Gehört es zu einer Firma, bitte behalten.", R.color.ink)
            button("Arbeitsprofil entfernen", main = false) {
                if (!runCatching { Setup.pass(this@MainActivity, Setup.REMOVE) }.getOrDefault(false)) switchTo()
            }
        }
    }

    /** Im Arbeitsprofil: Der Server ist jetzt für die Familie da und braucht es nicht mehr. */
    private fun obsolete(page: Page) {
        if (!inProfile() || !store.policy.optBoolean("obsolete")) return
        page.card(R.color.warn) {
            heading("Dieses Arbeitsprofil braucht es nicht mehr")
            text("In der Familie läuft RIMPERIO im privaten Bereich. Beim Umzug meldet sich das Handy dort an, danach verschwindet das Arbeitsprofil mit den Apps darin. Private Apps und Daten bleiben, wie sie sind.", R.color.ink)
            button("Jetzt umziehen") {
                background {
                    val left = runCatching { Setup.move(this@MainActivity) }.getOrElse { store.log("Umzug: $it"); Engine.explain(it) }
                    if (left.isNotEmpty()) runOnUiThread { if (!isDestroyed) say("Ein Schritt von Hand", left) }
                }
            }
        }
    }

    /** Noch kein eigenes Arbeitsprofil: einrichten – oder sagen, was im Weg ist. */
    private fun fresh(page: Page) {
        val obstacle = Setup.obstacle(this)
        // Ein frischer Fehler soll im Web stehen bleiben.
        if (obstacle.isNotEmpty()) tell("blocked", obstacle)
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
        sees(page)
    }

    private fun known() = "${store.org}|${store.channel}|${store.mode}"

    /** Stand an den Server. Dabei zeigt sich auch, ob die Einladung noch gilt – bevor ein Profil entsteht. */
    private fun tell(step: String, text: String) {
        if (told == step + text) return
        told = step + text
        val code = store.code
        thread {
            val error = runCatching { Setup.report(applicationContext, step, text) }.exceptionOrNull()?.also { store.log("Stand melden: ${it.message}") }
            val refused = (error as? Refused)?.takeIf { it.status == 403 }
            // Nur die Antwort auf die Frage selbst zählt. Eine spätere Meldung käme sonst einem neuen Versuch in die Quere.
            if ((error as? Refused)?.status == 404 && step == "app" && store.code == code) Setup.outdated(store)
            runOnUiThread {
                if (isDestroyed || working || store.code != code) return@runOnUiThread
                if (refused != null) { store.code = ""; store.error = refused.message.orEmpty() }
                val stuck = error != null && refused == null && store.channel.isEmpty()
                if (stuck) unreachable = true
                if (refused != null || stuck || known() != seen) show()
            }
        }
    }

    protected open fun later(page: Page) = Unit

    private fun enter() {
        val passed = runCatching { Setup.enter(this) }.onFailure { failedSwitch(it) }.getOrDefault(true)
        if (passed) return
        // Ohne Übergabe stünde dort noch die Einladung vom letzten Mal.
        runCatching { Setup.copy(this) }
        AlertDialog.Builder(this).setTitle("Ein Schritt von Hand").setMessage("Android gibt die Einladung nicht von selbst weiter. Sie ist kopiert: " +
            "Im Arbeitsprofil bitte „Link einfügen“ antippen.").setPositiveButton("Weiter") { _, _ -> switchTo() }.setNegativeButton("Abbrechen", null).show()
    }

    private fun switchTo() { runCatching { Setup.jump(this) }.onFailure { failedSwitch(it) } }

    private fun failedSwitch(error: Throwable) {
        store.log("Wechsel ins Arbeitsprofil: $error")
        AlertDialog.Builder(this).setTitle("Das geht gerade nicht").setMessage("Bitte die App „RIMPERIO Verwaltung“ mit dem Koffer im Symbol öffnen. " +
            "Ist das Arbeitsprofil pausiert, zuerst wieder einschalten.").setPositiveButton("OK", null).show()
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
            if (Setup.manages(applicationContext)) Setup.mention(applicationContext, "profile")
            val code = store.code
            val fine = try {
                Engine.enroll(applicationContext, store.server, code, store.pin)
                store.code = ""
                true
            } catch (error: Exception) {
                Setup.failed(applicationContext, error, code)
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
        val whole = Setup.owner(this)
        page.head(store.org.ifEmpty { "RIMPERIO Verwaltung" }, if (whole) "Vollständig verwaltetes Gerät" else if (managing) "Arbeitsprofil auf Ihrem Gerät" else "Verwaltet, ohne Arbeitsprofil")
        family(page)
        obsolete(page)
        consent(page)
        moving(page)
        Addon.after(page, this, store, ::show)
        if (!managing) { leftover(page); waiting(page) }
        grants(page)
        steering(page)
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
            else if (managing) row("Vorgaben", "noch keine")
            if (problems > 0) text("Was fehlt, passt nicht zu diesem Gerät. Die Verwaltung sieht das.")
            button("Jetzt abgleichen", main = false) { background { Engine.sync(applicationContext) } }
        }
        backup(page)
        spare(page)
        shop(page)
        sees(page)
        help(page)
        page.version()
        if (!whole) page.button("Verwaltung beenden", main = false, tone = R.color.bad) { confirmLeave() }
    }

    /** Ohne Arbeitsprofil: Was die Verwaltung an Apps vorschlägt, bestätigt die Person hier. */
    private fun waiting(page: Page) {
        val states = store.appStates
        val waiting = store.policy.optJSONArray("apps").objects().filter { states.optJSONObject(it.getString("package"))?.optString("state") == "prompting" }
        val agent = store.policy.optJSONObject("agent")?.takeIf { it.optLong("version_code") > BuildInfo.code(this) }
        if (waiting.isEmpty() && agent == null) return
        page.card(R.color.warn) {
            heading("Wartet auf Sie")
            if (agent != null) task("RIMPERIO Verwaltung ${agent.optString("version")}", "Neue Fassung dieser App", "Aktualisieren") {
                Apps(applicationContext, store).updateSelf(agent, byHand = true)
            }
            for (entry in waiting) {
                val name = entry.getString("package")
                val title = entry.optString("name").ifEmpty { name }
                val remove = entry.getString("intent") == "remove"
                val update = !remove && Apps.installed(this@MainActivity, name)
                task(title, if (remove) "Soll entfernt werden, samt ihren Daten" else if (update) "Neue Fassung" else "Soll installiert werden",
                    if (remove) "Entfernen" else if (update) "Aktualisieren" else "Installieren") {
                    if (remove || entry.getString("kind") == "enterprise") Apps(applicationContext, store).byHand(entry)
                    else runOnUiThread { runCatching { startActivity(Apps.store(name)) } }
                }
            }
        }
    }

    private fun Box.task(title: String, below: String, action: String, work: () -> Unit) = add(LinearLayout(column.context).apply {
        gravity = Gravity.CENTER_VERTICAL
        val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
        texts.text(title, R.color.ink, 16f).typeface = Box.MEDIUM
        texts.text(below, R.color.soft, 14f, 2)
        addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginEnd = Ui.dp(context, 12) })
        addView(press(action, true) { confirmed(title, work) }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT))
    }, 14)

    /** Laden, Android fragen lassen, Ergebnis melden. */
    private fun confirmed(title: String, work: () -> Unit) {
        if (working) return
        working = true
        Page(this).apply { head(title); text("Android fragt gleich nach. Bitte dort bestätigen."); busy() }
        thread {
            val trouble = runCatching(work).exceptionOrNull()?.also { store.log("$title: $it") }?.let { Engine.explain(it) }.orEmpty()
            runCatching { Engine.sync(applicationContext) }
            runOnUiThread {
                working = false
                if (isDestroyed) return@runOnUiThread
                show()
                if (trouble.isNotEmpty()) say("Das hat nicht geklappt", trouble)
            }
        }
    }

    /** Jemand hat die volle Verwaltung eingerichtet, etwa am PC. Sie gilt erst, wenn die Person hier zustimmt. */
    private fun consent(page: Page) {
        if (!Setup.pending(this)) return
        page.card(R.color.warn) {
            heading("Volle Verwaltung bestätigen")
            text("Auf diesem Handy ist die volle Verwaltung eingerichtet worden. Noch ändert sich nichts.", R.color.ink)
            terms(store.org.ifEmpty { "RIMPERIO" })
            button("Zustimmen") { background { Setup.promote(applicationContext); Engine.sync(applicationContext) } }
            button("Ablehnen", main = false) { background { Setup.decline(applicationContext) } }
        }
    }

    /** Was die Verwaltung an den Einstellungen vorgibt – und der Weg zu denen, die Android erst nach einer Freischaltung hergibt. */
    private fun steering(page: Page) {
        if (!store.policy.has("controls")) return
        val steps = Controls.steps(store)
        val org = store.org.ifEmpty { "Die Verwaltung" }
        page.card {
            heading("Einstellungen")
            if (steps.isEmpty()) text("$org gibt zurzeit keine Einstellungen vor.") else text("Das hat $org eingestellt:")
            for (step in steps.take(MANY)) {
                val trouble = Controls.trouble(store, step.getString("key"))
                row(step.optString("title"), step.optString("text") + if (step.optBoolean("hold")) " · fest" else "", if (trouble.isEmpty()) R.color.ink else R.color.warn)
                if (trouble.isNotEmpty()) text(if (trouble.startsWith("need:")) "Wartet auf eine Freigabe." else trouble, R.color.warn, 14f, 2)
            }
            if (steps.size > MANY) text("und ${steps.size - MANY} weitere")
            if (steps.any { it.optBoolean("hold") }) text("„Fest“ heißt: Wer es am Handy ändert, bekommt es wieder zurückgestellt.", size = 14f, top = 12)
            if (Unlock.running) {
                text("Die Freischaltung läuft noch.", R.color.ink, top = 14)
                button("Weiter mit der Freischaltung") { startActivity(Intent(this@MainActivity, UnlockActivity::class.java)) }
                return@card
            }
            when {
                Access.secure(this@MainActivity) -> {
                    point("✓", "Alle Einstellungen sind freigeschaltet", R.color.good)
                    button("Freischaltung stilllegen", main = false) { background { Unlock.use(applicationContext, false); Engine.sync(applicationContext) } }
                }
                Access.unlocked(this@MainActivity) -> {
                    text("Die Freischaltung ist stillgelegt. $org ändert nur noch einfache Einstellungen.", top = 14)
                    button("Freischaltung wieder nutzen", main = false) { background { Unlock.use(applicationContext, true); Engine.sync(applicationContext) } }
                }
                else -> {
                    text("Mehr Einstellungen, zum Beispiel Nachtlicht, Energiesparen oder ein Filter fürs Internet, gehen erst nach einer einmaligen Freischaltung.", top = 14)
                    button("Alle Einstellungen freischalten", main = false) { startActivity(Intent(this@MainActivity, UnlockActivity::class.java)) }
                }
            }
            if (Access.unlocked(this@MainActivity) && !managing && !Setup.pending(this@MainActivity) && store.policy.optJSONObject("report")?.optBoolean("full") == true)
                button("Volle Verwaltung einrichten", main = false) { startActivity(Intent(this@MainActivity, UnlockActivity::class.java).putExtra(UnlockActivity.FULL, true)) }
        }
    }

    private fun grants(page: Page) {
        val (given, missing) = Access.all(this).partition { it.given }
        if (given.isEmpty() && missing.isEmpty()) return
        page.card(if (missing.isEmpty()) R.color.line else R.color.warn) {
            heading("Freigaben")
            if (missing.isNotEmpty()) text("Ohne diese Freigaben geht der jeweilige Punkt nicht. Sie lassen sich jederzeit wieder entziehen.")
            for (grant in missing) {
                text(grant.title, R.color.ink, 16f, 16).typeface = Box.MEDIUM
                text(grant.why, size = 14f, top = 2)
                button("Einschalten", main = false) {
                    runCatching { grant.open(this@MainActivity) }.onFailure { say("Das geht hier nicht", "Bitte in den Einstellungen des Geräts bei „RIMPERIO Verwaltung“ einschalten.") }
                }
            }
            for (grant in given) point("✓", grant.title, R.color.good)
        }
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
    private fun sees(page: Page) = page.card {
        val whole = Setup.owner(this@MainActivity)
        val plain = !managing && store.channel == "app"
        heading("Was die Verwaltung sieht")
        point("✓", "Modell, Android-Version, Speicher, Akku und ob ein Code gesetzt ist", R.color.good)
        point("✓", if (whole) "Einstellungen, Apps und – je nach Vorgabe – der Standort"
            else if (plain) "Je nach Vorgabe: welche Apps installiert sind, technische Daten und der Standort, wenn Sie ihn freigeben"
            else "Einstellungen und Apps im Arbeitsprofil", R.color.good)
        if (store.policy.has("controls") || plain && !store.enrolled) point("✓", if (whole) "Die Einstellungen des Handys – und ändert sie, wenn nötig"
            else "Die Einstellungen des Handys – und ändert sie, soweit Sie das hier freigeben", R.color.good)
        if (whole) point("✓", "Technische Daten: Netz, SIM, Sensoren, Konten, Geräteeinstellungen, Rechte der Apps", R.color.good)
        val logs = Logs.sources(store)
        if ("security" in logs) point("✓", "Protokolle: zum Beispiel Entsperren und App-Starts", R.color.good)
        if ("network" in logs) point("✓", "Welche App sich mit welcher Adresse im Internet verbindet", R.color.good)
        val saving = store.policy.optJSONObject("app_backup")
        if (saving != null) point("✓", "Sicherungen: Ihre Apps, deren Rechte" + if (saving.optBoolean("files")) " und Dateien, die Apps ablegen – zum Beispiel die verschlüsselte Chat-Sicherung von WhatsApp" else "", R.color.good)
        // Nur was die Person erlaubt hat. Was sie noch nicht entschieden hat, steht auf der Karte „Sicherung“.
        val saves = Saves(this@MainActivity, store)
        val media = saves.media()
        if (media == listOf("")) point("✓", "Alle Dateien im gemeinsamen Speicher – sie werden gesichert, die Verwaltung kann sie ansehen", R.color.good)
        else if (media.isNotEmpty()) point("✓", "Ihre Bilder und Videos aus ${media.joinToString(", ")} – sie werden gesichert, die Verwaltung kann sie ansehen", R.color.good)
        val data = Record.ALL.filter { it.key in saves.wanted() && saves.state(it.key) == Saves.OK }
        if (data.isNotEmpty()) point("✓", "${data.joinToString(", ") { it.label }}: verschlüsselt gesichert, zu sehen ist nur die Anzahl", R.color.good)
        val open = plain && !store.enrolled            // vor der Anmeldung sind die Vorgaben noch nicht da
        if (open) point("✓", "Je nach Vorgabe: Sicherungen Ihrer Apps, Dateien, Kontakte, Termine, Anrufliste und SMS – soweit Sie das hier erlauben", R.color.good)
        point("–", if (whole || plain) "Nicht: ${if (media.isEmpty() && !open) "Fotos, " else ""}${if (Sms in data || open) "Chats" else "Nachrichten"}, ${if (Calls in data || open) "" else "Anrufe, "}Passwörter und was Sie in Apps tun"
            else "Nicht: private Apps, Fotos, Nachrichten, Anrufe, Standort", R.color.soft)
    }

    private fun spare(page: Page) = Addon.card(page, this, store) {
        background {
            val trouble = runCatching { Apps(applicationContext, store).uninstall(Addon.NAME) }.exceptionOrNull() ?: return@background
            runOnUiThread { if (!isDestroyed) say("Das hat nicht geklappt", Engine.explain(trouble)) }
        }
    }

    /** Die Verwaltung hat einen gesicherten Stand für dieses Handy bereitgelegt. */
    private fun moving(page: Page) {
        val order = store.policy.optJSONObject("transfer") ?: return
        page.card(R.color.accent) {
            heading("Daten zurückholen")
            text(if (Transfer.running) Transfer.step else "Der Stand von „${order.optString("name")}“ steht bereit. Sie sehen vorher, was kommt.", R.color.ink)
            button(if (Transfer.running) "Fortschritt ansehen" else "Ansehen") { startActivity(Intent(this@MainActivity, TransferActivity::class.java)) }
        }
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

    /** Nur Family: letzte Sicherung, was noch fehlt, von Hand sichern, Eigenes zurückholen. */
    private fun backup(page: Page) {
        val rules = store.policy.optJSONObject("app_backup") ?: return
        val last = store.json("backup_last")
        val saves = Saves(this, store)
        val wanted = saves.wanted()
        val missing = saves.missing()
        val files = rules.optBoolean("files") && Build.VERSION.SDK_INT >= 30
        val blind = files && !Backup.access()
        page.card(if (blind || missing.isNotEmpty()) R.color.warn else R.color.line) {
            heading("Sicherung")
            text("Einmal am Tag, im WLAN und am Ladekabel.")
            row("Zuletzt", if (last.has("at")) ago(last.getLong("at")) else "noch nie")
            last.optString("error").takeIf { it.isNotEmpty() }?.let { text(it, R.color.warn) }
            last.optJSONArray("failed").objects().firstOrNull { it.optString("package").isEmpty() }?.let { text("${it.optString("name")}: ${it.optString("text")}", R.color.warn) }
            last.optJSONArray("failed").objects().count { it.optString("package").isNotEmpty() }.takeIf { it > 0 }?.let { text(if (it == 1) "Eine App ist nicht vollständig gesichert." else "$it Apps sind nicht vollständig gesichert.", R.color.warn) }
            val data = last.optJSONObject("data") ?: JSONObject()
            for (key in wanted) data.optJSONObject(key)?.optString("error").orEmpty().takeIf { it.isNotEmpty() }?.let { text("${Saves.label(key)}: $it", R.color.warn) }
            point("✓", if (files && !blind) "Apps, ihre Rechte und Dateien" else "Apps und ihre Rechte", R.color.good)
            for ((state, mark) in listOf(Saves.OK to "✓", Saves.OFF to "–")) wanted.filter { saves.state(it) == state }.takeIf { it.isNotEmpty() }?.let { keys ->
                point(mark, keys.joinToString(", ") { Saves.label(it) } + if (state == Saves.OFF) " – ausgeschaltet" else "", if (state == Saves.OK) R.color.good else R.color.soft)
            }
            if (missing.isNotEmpty()) {
                text("Wartet auf Ihre Erlaubnis: ${missing.joinToString(", ") { Saves.label(it) }}.", R.color.ink, top = 14)
                button("Ansehen und entscheiden") { startActivity(Intent(this@MainActivity, SavesActivity::class.java)) }
            }
            // Steht noch etwas zur Entscheidung an, fragt dieselbe Seite auch nach dem Dateizugriff.
            if (blind && missing.isEmpty()) {
                text("Bitte einmal den Dateizugriff einschalten. Dann werden auch Dateien der Apps gesichert, etwa die Chats von WhatsApp.", R.color.ink, top = 14)
                button("Dateizugriff einschalten") { Access.files(this@MainActivity) }
            }
            if (missing.isEmpty() && wanted.isNotEmpty()) button("Was gesichert wird", main = false) { startActivity(Intent(this@MainActivity, SavesActivity::class.java)) }
            if (rules.optBoolean("self")) button("Apps wiederherstellen", main = false) { startActivity(Intent(this@MainActivity, BackupActivity::class.java)) }
            if (rules.optBoolean("self") && saves.media().isNotEmpty()) button("Gelöschte Dateien zurückholen", main = false) { startActivity(Intent(this@MainActivity, MediaActivity::class.java)) }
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
            if (app.optString("kind") == "enterprise" && !managing) store.policy.optJSONArray("apps").objects().firstOrNull { it.getString("package") == name }
                ?.let { Apps(applicationContext, store).byHand(it); Engine.sync(applicationContext) }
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
            .setMessage(if (inProfile()) "Das Arbeitsprofil und alle Firmen-Apps darin werden gelöscht. Private Daten bleiben." else "Das Gerät meldet sich beim Server ab. Ihre Apps und Daten bleiben.")
            .setNegativeButton("Abbrechen", null)
            .setPositiveButton(if (inProfile()) "Löschen" else "Beenden") { _, _ ->
                background {
                    if (store.enrolled) runCatching { Api(store).post("/api/mdm/android/gone", JSONObject()) }
                    Leaving.leave(applicationContext)
                }
            }.show()
    }

    private companion object {
        /** So viele Einstellungen zeigt die Seite einzeln. */
        const val MANY = 15
        const val OUTDATED = "Der RIMPERIO-Server sagt nicht, ob dieses Handy zur Familie oder zu einer Firma gehört. Ohne diese Angabe legt die App kein " +
            "Arbeitsprofil an. Bitte den Server auf 0.84.0 oder neuer bringen."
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

    override fun onStart() { super.onStart(); Front.start() }
    override fun onStop() { Front.stop(); super.onStop() }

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

/** Gelöschte Bilder, Videos und andere Dateien dieses Geräts, neueste zuerst. Zurück kommt, was die Person ankreuzt. */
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
        page.text("Alles kommt an seinen alten Platz. Liegt dort inzwischen etwas anderes, bleibt es, und das Alte bekommt den Zusatz „(RIMPERIO)“.", size = 13f, top = 20)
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
        if (chosen.isEmpty()) { AlertDialog.Builder(this).setTitle("Nichts ausgewählt").setMessage("Bitte erst etwas ankreuzen.").setPositiveButton("OK", null).show(); return }
        val load = "${chosen.values.sum() / 1_000_000 + 1} MB werden geladen." + if (Backup.unmetered(this)) "" else "\n\nAchtung: kein WLAN. Das geht über das Datenvolumen."
        AlertDialog.Builder(this).setTitle(if (chosen.size == 1) "Eine Datei zurückholen?" else "${chosen.size} Dateien zurückholen?").setMessage(load)
            .setNegativeButton("Abbrechen", null).setPositiveButton("Zurückholen") { _, _ -> work(chosen.keys.toList()) }.show()
    }

    private fun work(ids: List<Int>) {
        if (working) return
        working = true
        shown++
        Page(this).apply { head("Dateien werden zurückgeholt"); text("Bitte das Gerät nicht ausschalten."); busy() }
        thread {
            var trouble = ""
            val text = runCatching { Media(applicationContext).restore(ids) }.getOrElse { store.log("Dateien zurückholen: $it"); trouble = Engine.explain(it); trouble }
            runCatching {
                Api(store).post("${Backup.PATH}/report", JSONObject().put("restored", JSONObject().put("name", if (ids.size == 1) "1 Datei" else "${ids.size} Dateien").put("error", trouble)))
            }
            runOnUiThread {
                working = false
                if (isDestroyed) return@runOnUiThread
                load(0)
                AlertDialog.Builder(this).setTitle(if (trouble.isEmpty()) "Fertig" else "Das hat nicht geklappt").setMessage("$text.").setPositiveButton("OK", null).show()
            }
        }
    }

    private companion object { const val TITLE = "Gelöschte Dateien" }
}
