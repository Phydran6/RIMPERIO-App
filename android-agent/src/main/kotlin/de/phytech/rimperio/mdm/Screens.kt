/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Screens.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.15.00.00
 * Beschreibung: Oberfläche der Verwaltungs-App: einrichten, Stand sehen, Apps holen, Verwaltung beenden.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.text.format.DateUtils
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.Window
import android.view.WindowInsets
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject
import kotlin.concurrent.thread

object Ui {
    fun dp(context: Context, value: Int) = (value * context.resources.displayMetrics.density).toInt()

    @Suppress("DEPRECATION")
    fun fullscreen(window: Window) {
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.hide(WindowInsets.Type.systemBars())
            window.insetsController?.systemBarsBehavior = android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        } else window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
    }
}

/** Schlichte Seite: Überschrift, Absätze, Knöpfe – untereinander und in jeder Schriftgröße lesbar. */
@Suppress("DEPRECATION")
class Page(private val activity: Activity) {
    private val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }

    init {
        val space = Ui.dp(activity, 24)
        val scroll = ScrollView(activity).apply { addView(column); isFillViewport = true }
        scroll.setOnApplyWindowInsetsListener { view, insets ->
            view.setPadding(insets.systemWindowInsetLeft + space, insets.systemWindowInsetTop + space,
                insets.systemWindowInsetRight + space, insets.systemWindowInsetBottom + space)
            insets
        }
        scroll.clipToPadding = false
        activity.setContentView(scroll)
    }

    fun title(value: String) = text(value, 26f)
    fun heading(value: String) = text(value, 18f, top = 24).also { it.isAccessibilityHeading = true }

    fun text(value: String, size: Float = 16f, top: Int = 8, alpha: Float = 1f) = TextView(activity).apply {
        text = value
        textSize = size
        this.alpha = alpha
        column.addView(this, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = Ui.dp(activity, top) })
    }

    fun button(value: String, work: () -> Unit) = Button(activity).apply {
        text = value
        isAllCaps = false
        setOnClickListener { work() }
        column.addView(this, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = Ui.dp(activity, 12) })
    }

    fun busy() = column.addView(ProgressBar(activity), LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = Ui.dp(activity, 24) })
}

open class MainActivity : Activity() {
    private val dpm by lazy { getSystemService(DevicePolicyManager::class.java) }
    private val store by lazy { Store(this) }
    @Volatile private var working = false

    protected val managing get() = dpm.isDeviceOwnerApp(packageName) || dpm.isProfileOwnerApp(packageName)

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
        val link = intent.data
        if (link != null && link.scheme == "rimperio-mdm" && !store.enrolled) {
            val server = link.getQueryParameter("s").orEmpty()
            val code = link.getQueryParameter("c").orEmpty()
            if (server.startsWith("https://") && code.isNotEmpty()) {
                store.server = server
                store.code = code
                store.pin = link.getQueryParameter("p").orEmpty()
                store.error = ""
            } else store.error = "Der Link ist unvollständig"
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
            store.code.isEmpty() -> {
                page.title("RIMPERIO Verwaltung")
                page.text("Diese App verbindet das Gerät mit der Verwaltung Ihrer Firma oder Familie. Zum Anmelden brauchen Sie eine Einladung: " +
                    "Öffnen Sie den Link aus der Einladung auf diesem Gerät.")
                if (store.error.isNotEmpty()) page.text(store.error)
            }
            else -> invitation(page)
        }
    }

    private fun invitation(page: Page) {
        page.title("Gerät anmelden")
        page.text("Server: ${Uri.parse(store.server).host}")
        if (store.error.isNotEmpty()) page.text("Hat nicht geklappt: ${store.error}")
        if (managing) {
            page.text("Danach verwaltet dieser Server das Gerät.")
            page.button("Anmelden") { enroll() }
            return
        }
        page.text("Android richtet ein Arbeitsprofil ein: einen getrennten Bereich mit eigenen Apps. Ihre privaten Apps, Fotos und Nachrichten " +
            "bleiben außerhalb – die Verwaltung sieht sie nicht.")
        if (!dpm.isProvisioningAllowed(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)) {
            page.text("Auf diesem Gerät geht das gerade nicht: Es hat schon ein Arbeitsprofil oder wird bereits verwaltet.")
            return
        }
        page.button("Arbeitsprofil einrichten") { provision() }
    }

    @Suppress("DEPRECATION")
    private fun provision() {
        val extras = PersistableBundle().apply { putString("server", store.server); putString("code", store.code); putString("pin", store.pin); putString("mode", "work") }
        val intent = Intent(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME, Admin.component(this))
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras)
        runCatching { startActivityForResult(intent, 1) }.onFailure {
            store.error = "Android kann kein Arbeitsprofil einrichten"
            show()
        }
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        super.onActivityResult(request, result, data)
        if (request == 1 && result == RESULT_OK) {
            store.code = ""
            store.error = "Fertig. Die Firmen-Apps tragen einen kleinen Koffer im Symbol."
            show()
        }
    }

    protected fun enroll(done: () -> Unit = {}) {
        if (working) return
        working = true
        Page(this).apply {
            title("Gerät wird angemeldet")
            text("Das dauert einen Moment.")
            busy()
        }
        thread {
            val fine = try {
                Engine.enroll(applicationContext, store.server, store.code, store.pin)
                store.code = ""
                Engine.sync(applicationContext)
                true
            } catch (error: Exception) {
                store.log("Anmelden: $error")
                store.error = if (error is Problem || error is Refused) error.message.orEmpty() else "Der Server ist nicht zu erreichen (${error.message})"
                false
            }
            runOnUiThread {
                working = false
                if (!isDestroyed) if (fine) done() else show()
                if (!isDestroyed && fine) show()
            }
        }
    }

    private fun status(page: Page) {
        page.title(store.org.ifEmpty { "RIMPERIO Verwaltung" })
        page.text(if (dpm.isDeviceOwnerApp(packageName)) "Dieses Gerät wird vollständig verwaltet." else "Verwaltet wird nur dieses Arbeitsprofil. Private Apps und Daten bleiben unsichtbar.")
        val contact = store.lastContact
        page.text(if (contact == 0L) "Noch keine Verbindung" else "Zuletzt verbunden: ${DateUtils.getRelativeTimeSpanString(contact)}", alpha = 0.7f)
        if (store.error.isNotEmpty()) page.text(store.error)
        family(page)
        page.button("Jetzt abgleichen") { background { Engine.sync(applicationContext) } }

        val org = store.policy.optJSONObject("org") ?: JSONObject()
        val help = listOf(org.optString("phone"), org.optString("email"), org.optString("support_url")).filter { it.isNotEmpty() }
        if (help.isNotEmpty()) {
            page.heading("Hilfe")
            help.forEach { page.text(it).setTextIsSelectable(true) }
        }
        if (org.optString("note").isNotEmpty()) page.text(org.optString("note"), alpha = 0.8f)
        shop(page)
        val problems = store.report.let { report -> report.keyList().filter { report.optString(it).isNotEmpty() }.size }
        if (problems > 0) page.text("$problems Vorgaben passen nicht zu diesem Gerät. Die Verwaltung sieht das.", alpha = 0.7f, top = 24)
        page.text("Version ${BuildInfo.version(this)}", 13f, top = 24, alpha = 0.6f)
        if (dpm.isProfileOwnerApp(packageName)) page.button("Verwaltung beenden") { confirmLeave() }
    }

    /** Seite des Kindes: wie viel Zeit ist noch, mehr Zeit erbitten. */
    private fun family(page: Page) {
        val now = Family.verdict(store) ?: return
        page.heading(Family.title(now))
        page.text(Family.hint(now))
        if (now.mode == "open" && now.left == null) return needsUsage(page)
        val asked = store.json("family_asked")
        if (System.currentTimeMillis() - asked.optLong("at") < 15 * 60_000) page.text("Du hast nach ${asked.optInt("minutes")} Minuten mehr gefragt. Deine Eltern haben eine Nachricht bekommen.")
        else for (minutes in listOf(15, 30, 60)) page.button("$minutes Minuten mehr?") {
            background {
                Api(store).post("/api/mdm/android/family/ask", JSONObject().put("minutes", minutes))
                store.putJson("family_asked", JSONObject().put("at", System.currentTimeMillis()).put("minutes", minutes))
            }
        }
        needsUsage(page)
    }

    /** Einmal nötig, damit die Zeit je App zählt. Android lässt das nur von Hand zu. */
    private fun needsUsage(page: Page) {
        if (Family.usageAccess(this)) return
        page.text("Für die Zeit je App fehlt noch eine Freigabe – bitte von den Eltern einschalten lassen.", alpha = 0.7f)
        page.button("Nutzungsdatenzugriff öffnen") { runCatching { startActivity(Intent(android.provider.Settings.ACTION_USAGE_ACCESS_SETTINGS)) } }
    }

    private fun shop(page: Page) {
        val heading = page.heading("Apps")
        val place = page.text("Wird geladen …", alpha = 0.7f)
        thread {
            val apps = runCatching { Api(store).list("/api/mdm/android/shop").objects() }
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                val list = apps.getOrNull()
                when {
                    list == null -> place.text = "Die Liste der Apps ist gerade nicht zu erreichen."
                    list.isEmpty() -> { heading.visibility = View.GONE; place.visibility = View.GONE }
                    else -> { place.visibility = View.GONE; rows(place.parent as LinearLayout, place, list) }
                }
            }
        }
    }

    private fun rows(column: LinearLayout, after: View, apps: List<JSONObject>) {
        var index = column.indexOfChild(after)
        for (app in apps) {
            val name = app.getString("package")
            val here = Apps.installed(this, name)
            val label = when {
                app.optString("problem").isNotEmpty() -> "${app.getString("name")}: ${app.getString("problem")}"
                here -> "${app.getString("name")} öffnen"
                app.optString("state") == "installing" -> "${app.getString("name")} wird installiert …"
                else -> "${app.getString("name")} installieren"
            }
            column.addView(Button(this).apply {
                text = label
                isAllCaps = false
                isEnabled = app.optString("problem").isEmpty()
                setOnClickListener { choose(app, name, here) }
            }, ++index, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = Ui.dp(this@MainActivity, 8) })
        }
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
        Page(this).apply { title("Einen Moment"); busy() }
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

/** Letzter Schritt der Einrichtung ab Android 10: Das System wartet, bis die Anmeldung fertig ist. */
@SuppressLint("CustomSplashScreen")
class PolicyComplianceActivity : MainActivity() {
    override fun take(intent: Intent) {
        Setup.remember(Store(this), Setup.extras(intent))
        if (Store(this).enrolled) return leave()
        enroll { leave() }
    }

    private fun leave() {
        setResult(RESULT_OK)
        finish()
    }
}
