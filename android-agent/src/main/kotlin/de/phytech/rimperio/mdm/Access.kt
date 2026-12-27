/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Access.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.27.20.00.00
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
import android.os.PowerManager
import android.provider.Settings
import org.json.JSONObject

/** Ist eine Seite dieser App offen? Nur dann darf Android nach einer Installation fragen. */
object Front {
    private var count = 0
    @Volatile var open = false
        private set

    fun start() { count++; open = true }
    fun stop() { count = (count - 1).coerceAtLeast(0); open = count > 0 }
}

/** [open] führt zur richtigen Stelle; einschalten kann nur die Person. */
class Grant(val title: String, val why: String, val given: Boolean, val open: (Activity) -> Unit)

@SuppressLint("BatteryLife")
object Access {
    private fun has(context: Context, name: String) = context.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED

    private fun precise(context: Context) = has(context, Manifest.permission.ACCESS_FINE_LOCATION) || has(context, Manifest.permission.ACCESS_COARSE_LOCATION)

    /** Der Befehl kommt, wenn die App nicht offen ist – darum zählt „Immer zulassen“. */
    fun location(context: Context) = precise(context) && (Build.VERSION.SDK_INT < 29 || Front.open || has(context, "android.permission.ACCESS_BACKGROUND_LOCATION"))

    fun all(context: Context): List<Grant> {
        val self = Uri.parse("package:${context.packageName}")
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        return listOfNotNull(
            Grant("Benachrichtigungen", "Sagt Bescheid, wenn eine App wartet oder eine Nachricht kommt.",
                context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()) { activity ->
                ask(activity, listOf("android.permission.POST_NOTIFICATIONS").filter { Build.VERSION.SDK_INT >= 33 }) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                }
            },
            Grant("Apps installieren", "Android fragt trotzdem bei jeder App nach.", context.packageManager.canRequestPackageInstalls()) {
                it.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, self))
            },
            Grant("Im Hintergrund melden", "Sonst legt Android die App schlafen, und Aufträge kommen erst nach Stunden an.",
                context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)) {
                it.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, self))
            },
            Grant("Bildschirm sperren", "Für ein verlorenes Handy. Löschen kann die Verwaltung damit nichts. Lehnt Android ab: Einstellungen → Apps → " +
                "RIMPERIO Verwaltung → ⋮ → „Eingeschränkte Einstellungen zulassen“.", dpm.isAdminActive(Locker.component(context))) {
                it.startActivity(Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN).putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, Locker.component(context))
                    .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, "Damit lässt sich der Bildschirm aus der Ferne sperren."))
            },
            if (Store(context).policy.optJSONObject("report")?.optBoolean("locate") != true) null
            else Grant("Standort", "Zum Wiederfinden. Bitte „Immer zulassen“ wählen.",
                precise(context) && (Build.VERSION.SDK_INT < 29 || has(context, "android.permission.ACCESS_BACKGROUND_LOCATION"))) { activity ->
                // Android will zwei Schritte: erst der Standort, dann „Immer“.
                ask(activity, if (!precise(context)) listOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION)
                    else listOf("android.permission.ACCESS_BACKGROUND_LOCATION")) { Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self) }
            })
    }

    /** Nach einer Ablehnung zeigt Android die Frage nicht mehr – dann hilft nur die Seite in den Einstellungen. */
    private fun ask(activity: Activity, names: List<String>, settings: () -> Intent) {
        val store = Store(activity)
        val asked = store.json("asked")
        if (names.isEmpty() || names.all { asked.optBoolean(it) }) return activity.startActivity(settings())
        store.putJson("asked", JSONObject(asked.toString()).apply { names.forEach { put(it, true) } })
        activity.requestPermissions(names.toTypedArray(), 2)
    }
}
