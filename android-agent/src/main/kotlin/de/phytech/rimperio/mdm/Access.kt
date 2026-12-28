/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Access.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.01.00
 * Beschreibung: Freigaben für Geräte ohne Arbeitsprofil: was die App dort braucht und wo die Person es einschaltet.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import org.json.JSONObject

/** Ist eine Seite dieser App offen? Nur dann darf Android nach einer Installation fragen. */
object Front {
    private var count = 0
    @Volatile var open = false
        private set
    /** Zeichnet die offene Startseite neu. */
    @Volatile var page: (() -> Unit)? = null

    fun start() { count++; open = true }
    fun stop() { count = (count - 1).coerceAtLeast(0); open = count > 0 }
    fun refresh() { page?.let { Handler(Looper.getMainLooper()).post(it) } }
}

/** [open] führt zur richtigen Stelle; einschalten kann nur die Person. */
class Grant(val title: String, val why: String, val given: Boolean, val open: (Activity) -> Unit)

@SuppressLint("BatteryLife")
object Access {
    /** Freigaben, auf die eine Einstellung warten kann ([Need]). */
    val TITLES = mapOf("write" to "Systemeinstellungen ändern", "dnd" to "Bitte nicht stören", "bluetooth" to "Geräte in der Nähe", "secure" to "Alle Einstellungen")

    const val NOTES = "Benachrichtigungen"

    private fun has(context: Context, name: String) = context.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED

    /** Erweiterte Freigabe: einmal am Handy ([Unlock]) oder am PC erteilt. Die Person kann sie in der App wieder stilllegen. */
    fun secure(context: Context) = unlocked(context) && !Store(context).json("unlock").optBoolean("off")
    fun unlocked(context: Context) = has(context, Manifest.permission.WRITE_SECURE_SETTINGS)

    private fun write(context: Context) = Settings.System.canWrite(context) || secure(context)
    private fun quiet(context: Context) = context.getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted
    private fun notify(context: Context) = context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
    private fun battery(context: Context) = context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)
    private fun lock(context: Context) = context.getSystemService(DevicePolicyManager::class.java).isAdminActive(Locker.component(context))
    private fun always(context: Context) = precise(context) && (Build.VERSION.SDK_INT < 29 || has(context, "android.permission.ACCESS_BACKGROUND_LOCATION"))
    private fun nearby(context: Context) = Build.VERSION.SDK_INT < 31 || has(context, Manifest.permission.BLUETOOTH_CONNECT)

    /** Stand aller Freigaben, benannt wie auf dem Server (mdm/controls.py, GRANTS). */
    fun state(context: Context): JSONObject = JSONObject().put("write", write(context)).put("dnd", quiet(context)).put("secure", secure(context))
        .put("battery", battery(context)).put("notify", notify(context)).put("lock", lock(context)).put("install", context.packageManager.canRequestPackageInstalls())
        .put("files", Backup.access()).put("usage", Family.usageAccess(context)).put("location", always(context))

    private fun precise(context: Context) = has(context, Manifest.permission.ACCESS_FINE_LOCATION) || has(context, Manifest.permission.ACCESS_COARSE_LOCATION)

    /** Der Befehl kommt, wenn die App nicht offen ist – darum zählt „Immer zulassen“. */
    fun location(context: Context) = precise(context) && (Build.VERSION.SDK_INT < 29 || Front.open || has(context, "android.permission.ACCESS_BACKGROUND_LOCATION"))

    fun all(context: Context): List<Grant> {
        val self = Uri.parse("package:${context.packageName}")
        val store = Store(context)
        val steering = store.policy.has("controls")
        val settings = if (!steering) emptyList() else listOfNotNull(
            Grant(TITLES.getValue("write"), "Helligkeit, Schriftgröße, Klingelton und andere einfache Einstellungen.", write(context)) {
                it.startActivity(Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, self))
            },
            if (Setup.owner(context)) null
            else Grant(TITLES.getValue("dnd"), "Das Handy stumm oder wieder laut stellen, auch wenn es verlegt ist. In der Liste „RIMPERIO Verwaltung“ einschalten.", quiet(context)) {
                it.startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
            },
            if (nearby(context) || Controls.steps(store).none { it.getString("key") == "bluetooth" }) null
            else Grant(TITLES.getValue("bluetooth"), "Bluetooth ein- und ausschalten.", false) { activity ->
                ask(activity, listOf(Manifest.permission.BLUETOOTH_CONNECT)) { Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self) }
            })
        if (Setup.manages(context)) return settings             // den Rest hat eine volle Verwaltung schon
        return listOfNotNull(
            Grant(NOTES, "Sagt Bescheid, wenn eine App wartet oder eine Nachricht kommt.", notify(context)) { activity ->
                ask(activity, listOf("android.permission.POST_NOTIFICATIONS").filter { Build.VERSION.SDK_INT >= 33 }) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                }
            },
            Grant("Im Hintergrund melden", "Sonst legt Android die App schlafen, und Aufträge kommen erst nach Stunden an.", battery(context)) {
                it.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, self))
            }) + settings + listOfNotNull(
            Grant("Apps installieren", "Android fragt trotzdem bei jeder App nach.", context.packageManager.canRequestPackageInstalls()) {
                it.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, self))
            },
            Grant("Bildschirm sperren", "Für ein verlorenes Handy. Löschen kann die Verwaltung damit nichts. Lehnt Android ab: Einstellungen → Apps → " +
                "RIMPERIO Verwaltung → ⋮ → „Eingeschränkte Einstellungen zulassen“.", lock(context)) {
                it.startActivity(Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN).putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, Locker.component(context))
                    .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, "Damit lässt sich der Bildschirm aus der Ferne sperren."))
            },
            if (kept(context) || Saves(context, store).wanted().isEmpty()) null
            else Grant("Freigaben behalten", "Sonst nimmt Android sie nach ein paar Monaten wieder weg, wenn Sie diese App nicht öffnen. Dort den Schalter für nicht genutzte Apps ausschalten.", false) {
                it.startActivity(Intent(Intent.ACTION_AUTO_REVOKE_PERMISSIONS, self))
            },
            if (store.policy.optJSONObject("report")?.optBoolean("locate") != true) null
            else Grant("Standort", "Zum Wiederfinden. Bitte „Immer zulassen“ wählen.", always(context)) { activity ->
                // Android will zwei Schritte: erst der Standort, dann „Immer“.
                ask(activity, if (!precise(context)) listOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION)
                    else listOf("android.permission.ACCESS_BACKGROUND_LOCATION")) { Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self) }
            })
    }

    private fun kept(context: Context) = Build.VERSION.SDK_INT < 30 || runCatching { context.packageManager.isAutoRevokeWhitelisted }.getOrDefault(true)

    /** Nach zwei Ablehnungen zeigt Android die Frage nicht mehr – dann hilft nur die Seite in den Einstellungen. */
    fun ask(activity: Activity, names: List<String>, settings: () -> Intent = { details(activity) }) {
        val store = Store(activity)
        val asked = store.json("asked")
        if (names.all { asked.optBoolean(it) && !activity.shouldShowRequestPermissionRationale(it) }) return activity.startActivity(settings())
        store.putJson("asked", JSONObject(asked.toString()).apply { names.forEach { put(it, true) } })
        activity.requestPermissions(names.toTypedArray(), 2)
    }

    private fun details(context: Context) = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))

    /** „Dateizugriff“: Manche Handys kennen nur die Liste aller Apps. */
    fun files(activity: Activity) {
        runCatching { activity.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${activity.packageName}"))) }
            .onFailure { runCatching { activity.startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)) } }
    }
}
