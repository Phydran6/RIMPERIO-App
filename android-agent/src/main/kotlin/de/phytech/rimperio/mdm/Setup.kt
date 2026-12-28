/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Setup.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.00.00
 * Beschreibung: Der Weg bis zur Anmeldung: Einladung merken, Arbeitsprofil sichtbar machen und wiederfinden, Hindernisse benennen, Stand melden.
 */
package de.phytech.rimperio.mdm

import android.app.admin.DevicePolicyManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.CrossProfileApps
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.os.UserManager
import org.json.JSONArray
import org.json.JSONObject

object Setup {
    const val SCHEME = "rimperio-mdm"
    /** Zwischen privatem Bereich und Arbeitsprofil weiterreichen: eine Einladung oder „bitte entfernen“. */
    private const val CONTINUE = "de.phytech.rimperio.mdm.CONTINUE"
    /** Bitte an die App im Arbeitsprofil, das Entfernen anzubieten. */
    val REMOVE: Uri = Uri.parse("$SCHEME://leave")
    /** Der Server sagt nicht, ob es um die Familie oder eine Firma geht. */
    private const val OLD = "old"

    enum class Way { ASK, PLAIN, OWNER, PROFILE, OUTDATED }

    /**
     * Wie geht es mit der gemerkten Einladung weiter? Ein Arbeitsprofil gibt es nur, wenn der Server beides sagt: Arbeitsprofil
     * und Enterprise. Schweigt er dazu, bleibt das Gerät, wie es ist.
     */
    fun way(store: Store) = when (store.channel) {
        "" -> Way.ASK
        "app" -> Way.PLAIN
        "owner" -> Way.OWNER
        "work" -> if (store.mode == "company") Way.PROFILE else Way.OUTDATED
        else -> Way.OUTDATED
    }

    // --- Einladung: aus QR-Code oder Link, bis die Anmeldung geklappt hat ---------------------
    fun extras(intent: Intent): PersistableBundle? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, PersistableBundle::class.java)
        else @Suppress("DEPRECATION") intent.getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE)

    fun remember(store: Store, extras: PersistableBundle?) =
        remember(store, extras?.getString("server").orEmpty(), extras?.getString("code").orEmpty(), extras?.getString("pin").orEmpty())

    fun remember(store: Store, server: String, code: String, pin: String): Boolean {
        if (!server.startsWith("https://") || code.isEmpty() || store.enrolled) return false
        store.server = server.trimEnd('/')
        store.code = code
        store.pin = pin
        store.ca = ""
        again(store)
        store.error = ""
        return true
    }

    /** Den Server noch einmal nach der Art der Einladung fragen. */
    fun again(store: Store) { store.channel = ""; store.mode = "" }

    /** Sehr alte Server kennen die Frage gar nicht. */
    fun outdated(store: Store) { store.channel = OLD; store.mode = "" }

    /** Beide Formen: rimperio-mdm://enroll?… aus dem Knopf der Seite und die Adresse der Seite selbst. */
    fun remember(store: Store, link: Uri): Boolean = when (link.scheme) {
        SCHEME -> remember(store, link.getQueryParameter("s").orEmpty(), link.getQueryParameter("c").orEmpty(), link.getQueryParameter("p").orEmpty())
        "https" -> PAGE.matchEntire(link.toString().trim())?.let { remember(store, it.groupValues[1], it.groupValues[2], "") } ?: false
        else -> false
    }

    private val PAGE = Regex("(https://[^?#]+)/api/mdm/enroll/([A-Za-z0-9-]+)/?")

    // --- Arbeitsprofil -------------------------------------------------------------------------
    private fun dpm(context: Context) = context.getSystemService(DevicePolicyManager::class.java)

    /** Bleibt gleich, solange das Gerät nicht zurückgesetzt wird – und gilt nur für diese App. */
    @android.annotation.SuppressLint("HardwareIds")
    fun stableId(context: Context): String =
        android.provider.Settings.Secure.getString(context.contentResolver, android.provider.Settings.Secure.ANDROID_ID).orEmpty().let { if (it.isEmpty()) "" else "app-$it" }

    fun manages(context: Context) = owner(context) || dpm(context).isProfileOwnerApp(context.packageName)

    /** Vollständig verwaltet – und die Person weiß davon. */
    fun owner(context: Context) = dpm(context).isDeviceOwnerApp(context.packageName) && !pending(context)

    /** Angemeldet als gewöhnliche App, seitdem hat jemand die volle Verwaltung eingerichtet. Bis die Person am Handy zustimmt, ändert sich nichts. */
    fun pending(context: Context) = dpm(context).isDeviceOwnerApp(context.packageName) && Store(context).let { it.enrolled && it.kind == "app" }

    /** Die Person hat der vollen Verwaltung zugestimmt. Der Server erfährt es mit der nächsten Meldung. */
    fun promote(context: Context) {
        if (!pending(context)) return
        val store = Store(context)
        store.kind = "owner"
        store.channel = "owner"
        store.log("Volle Verwaltung bestätigt")
        Notify.consented(context)
        // Android schaltet dabei die Google-Sicherung ab. Eingeschaltet war sie zum Nutzen der Person, also wieder an.
        runCatching { dpm(context).setBackupServiceEnabled(Admin.component(context), true) }.onFailure { store.log("Google-Sicherung: ${it.message}") }
    }

    /** Die Person will keine volle Verwaltung: Die App gibt sie sofort zurück und bleibt, was sie war. */
    @Suppress("DEPRECATION")
    fun decline(context: Context) {
        if (!pending(context)) return
        dpm(context).clearDeviceOwnerApp(context.packageName)
        Store(context).log("Volle Verwaltung abgelehnt")
        Notify.consented(context)
    }

    /**
     * Profil sichtbar machen – VOR der Anmeldung beim Server. Sonst bleibt nach einem Fehler ein unsichtbares Profil
     * zurück: Niemand kann es öffnen, und ein zweites lässt Android nicht zu.
     */
    fun open(context: Context) {
        val dpm = dpm(context)
        if (!dpm.isProfileOwnerApp(context.packageName)) return
        val admin = Admin.component(context)
        val store = Store(context)
        fun step(work: () -> Unit) { runCatching(work).onFailure { store.log("Profil öffnen: $it") } }
        step { dpm.setProfileEnabled(admin) }
        step { dpm.setProfileName(admin, store.org.ifEmpty { "Arbeit" }) }
        step { dpm.addCrossProfileIntentFilter(admin, passing(), DevicePolicyManager.FLAG_PARENT_CAN_ACCESS_MANAGED) }
    }

    private fun passing() = IntentFilter(CONTINUE).apply { addDataScheme(SCHEME); addCategory(Intent.CATEGORY_DEFAULT) }

    private fun neighbour(context: Context) = runCatching { context.getSystemService(CrossProfileApps::class.java).targetUserProfiles.firstOrNull() }.getOrNull()

    /** Gibt es auf der anderen Seite schon unser eigenes Arbeitsprofil? */
    fun hasProfile(context: Context) = !manages(context) && neighbour(context) != null

    private fun link(store: Store): Uri = Uri.Builder().scheme(SCHEME).authority("enroll").appendQueryParameter("s", store.server)
        .appendQueryParameter("c", store.code).appendQueryParameter("p", store.pin).build()

    /** Zum Arbeitsprofil wechseln und die offene Einladung mitnehmen. false = die Einladung ließ sich nicht übergeben. */
    fun enter(context: Context): Boolean {
        val store = Store(context)
        if (store.code.isNotEmpty()) return pass(context, link(store))
        jump(context)
        return true
    }

    /** Einen Link drüben öffnen. false = Android bietet den Wechsel nicht an. */
    fun pass(context: Context, link: Uri): Boolean {
        val intent = Intent(CONTINUE, link).addCategory(Intent.CATEGORY_DEFAULT)
        // Android bietet den Wechsel als eigenes Ziel an; das Paket heißt „android“.
        val door = context.packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .firstOrNull { it.activityInfo.packageName == "android" }?.activityInfo
        if (door != null && runCatching { context.startActivity(intent.setComponent(ComponentName(door.packageName, door.name))) }.isSuccess) return true
        Store(context).log("Android übergibt den Link nicht: ${link.host}")
        return false
    }

    /**
     * Family: aus einem alten Arbeitsprofil in den privaten Bereich umziehen. Der Server gibt dafür eine Einladung heraus; meldet
     * sich das Handy damit an, verschwindet das Arbeitsprofil. Rückgabe: "" oder was die Person noch von Hand tut.
     */
    fun move(context: Context): String {
        val out = Api(Store(context)).json("/api/mdm/android/move", JSONObject())
        runCatching { dpm(context).addCrossProfileIntentFilter(Admin.component(context), passing(), DevicePolicyManager.FLAG_MANAGED_CAN_ACCESS_PARENT) }
        if (pass(context, Uri.parse(out.getString("link")))) return ""
        clip(context, out.getString("url"))
        return if (neighbour(context) != null) "Der Link ist kopiert. Bitte die App „RIMPERIO Verwaltung“ ohne Koffer im Symbol öffnen und dort „Link einfügen“ antippen."
            else "Der Link ist kopiert. Bitte im privaten Bereich im Browser einfügen und den Schritten auf der Seite folgen."
    }

    /** Nur wechseln, ohne Einladung. */
    fun jump(context: Context) {
        val user = neighbour(context) ?: throw Problem("Das Arbeitsprofil ist gerade nicht zu erreichen. Ist es pausiert?")
        context.getSystemService(CrossProfileApps::class.java).startMainActivity(ComponentName(context, MainActivity::class.java), user)
    }

    /** Einladung für „Link einfügen“ im Arbeitsprofil – der Weg, wenn Android sie nicht übergibt. */
    fun copy(context: Context) = clip(context, link(Store(context)).toString())

    private fun clip(context: Context, text: String) =
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Einladung", text))

    /** Liegt eine Einladung in der Zwischenablage? Sonst "". */
    fun copied(context: Context): String = runCatching {
        context.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.text?.toString()?.trim()
    }.getOrNull().orEmpty().takeIf { it.startsWith("$SCHEME://enroll?") || PAGE.matches(it) }.orEmpty()

    /** Warum lässt Android kein Arbeitsprofil zu? "" = es geht. Android selbst sagt nur ja oder nein. */
    @Suppress("DEPRECATION")
    fun obstacle(context: Context): String {
        if (dpm(context).isProvisioningAllowed(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)) return ""
        val users = context.getSystemService(UserManager::class.java)
        return when {
            !context.packageManager.hasSystemFeature(PackageManager.FEATURE_MANAGED_USERS) -> "Dieses Gerät unterstützt keine Arbeitsprofile."
            Build.VERSION.SDK_INT >= 30 && users.isManagedProfile ->
                "Die App läuft in einem Arbeitsprofil, das eine andere App verwaltet. Bitte im privaten Bereich installieren und öffnen."
            users.userProfiles.size > 1 -> "Auf dem Gerät gibt es schon ein Arbeitsprofil oder einen ähnlichen getrennten Bereich. Android erlaubt nur einen."
            users.hasUserRestriction(UserManager.DISALLOW_ADD_MANAGED_PROFILE) ->
                "Das Gerät verbietet neue Arbeitsprofile – es wird schon verwaltet, oder dies ist nicht der Hauptbenutzer."
            else -> "Android lehnt ein neues Arbeitsprofil ab, nennt aber keinen Grund. Meist liegt noch ein angefangenes oder altes Arbeitsprofil auf dem Gerät."
        }
    }

    // --- Stand an den Server ----------------------------------------------------------------------
    /**
     * Damit im Web steht, wie weit das Gerät ist. Wirft [Refused] mit 403, wenn die Einladung nicht mehr gilt;
     * ältere Server kennen die Adresse nicht (404).
     */
    fun report(context: Context, step: String, text: String = "") {
        val store = Store(context)
        if (store.code.isEmpty() || store.enrolled) return
        if (store.pin.isNotEmpty() && store.ca.isEmpty()) store.ca = Api(store).fetchCa(store.code, store.pin)
        val info = JSONObject().put("manufacturer", Build.MANUFACTURER).put("model", Build.MODEL).put("os_version", Build.VERSION.RELEASE)
        val out = Api(store).json("/api/mdm/android/progress", JSONObject().put("code", store.code).put("step", step).put("text", text).put("info", info)
            .put("can", JSONArray().put("app")), 20_000)
        store.org = out.optString("org").ifEmpty { store.org }
        store.mode = out.optString("mode")
        store.channel = out.optString("channel").ifEmpty { OLD }
    }

    /** Wie [report], aber ohne Folgen, wenn es nicht klappt. Nicht auf dem Haupt-Thread aufrufen. */
    fun mention(context: Context, step: String, text: String = "") {
        runCatching { report(context, step, text) }.onFailure { Store(context).log("Stand melden: ${it.message}") }
    }

    /** Profil da, Anmeldung offen: Profil öffnen und mit der gemerkten Einladung weitermachen. */
    fun resume(context: Context) {
        val store = Store(context)
        if (store.enrolled || !manages(context)) return
        open(context)
        val code = store.code
        if (code.isEmpty()) return
        try {
            Engine.enroll(context, store.server, code, store.pin)
            store.code = ""
            Engine.sync(context)
        } catch (error: Exception) {
            failed(context, error, code)
        }
    }

    /** Anmeldung gescheitert: Grund merken und melden. Eine Einladung, die der Server ablehnt, wird vergessen – sonst versucht es die App ewig mit ihr. */
    fun failed(context: Context, error: Exception, code: String) {
        val store = Store(context)
        store.log("Anmelden: $error")
        if (store.code != code) return                  // inzwischen kam eine neue Einladung
        store.error = Engine.explain(error)
        mention(context, "failed", store.error)
        if ((error as? Refused)?.status == 403) store.code = ""
    }
}
