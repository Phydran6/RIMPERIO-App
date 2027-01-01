/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Admin.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Einstiegspunkte des Systems: Geräteverwaltung, Neustart, Update, Einrichtung.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import kotlin.concurrent.thread

class Admin : DeviceAdminReceiver() {
    /** Volle Verwaltung, eingerichtet vom PC aus: Gelten soll sie erst, wenn die Person am Handy zustimmt. */
    override fun onEnabled(context: Context, intent: Intent) {
        val pending = goAsync()
        thread {
            try {
                Thread.sleep(2_000)                 // Android ruft hier an, bevor es fertig ist
                if (Setup.pending(context)) Notify.consent(context)
                Front.refresh()
            } finally { pending.finish() }
        }
    }

    /** Vor Android 12 meldet sich das System hier, wenn die Einrichtung fertig ist. */
    override fun onProfileProvisioningComplete(context: Context, intent: Intent) {
        val store = Store(context)
        Setup.remember(store, Setup.extras(intent))
        if (store.enrolled) return
        Setup.open(context)
        context.startActivity(Intent(context, MainActivity::class.java).putExtra("setup", true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun onSecurityLogsAvailable(context: Context, intent: Intent) = collect(context) { Logs.security(context) }

    override fun onNetworkLogsAvailable(context: Context, intent: Intent, batchToken: Long, networkLogsCount: Int) =
        collect(context) { Logs.network(context, batchToken) }

    /** Android hält die Logs nur kurz bereit – sofort abholen, verschickt werden sie mit der nächsten Meldung. */
    private fun collect(context: Context, work: () -> Unit) {
        val pending = goAsync()
        thread { try { runCatching(work).onFailure { Store(context).log("Logs von Android: ${it.message}") } } finally { pending.finish() } }
    }

    companion object {
        fun component(context: Context) = ComponentName(context.packageName, Admin::class.java.name)
    }
}

/** Nur „Bildschirm sperren“ – für Geräte ohne Arbeitsprofil. Mehr Rechte verlangt die App dort nicht. */
class Locker : DeviceAdminReceiver() {
    companion object {
        fun component(context: Context) = ComponentName(context.packageName, Locker::class.java.name)
    }
}

/** Neustart oder neue Fassung der App: weitermachen, wo sie aufgehört hat. */
class Restart : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) return
        val store = Store(context)
        if (!store.enrolled) {
            // Angefangene Einrichtung (z. B. war der Server nicht zu erreichen): Profil sichtbar machen und weitermachen.
            if (!Setup.manages(context)) return
            val pending = goAsync()
            thread { try { Setup.resume(context) } finally { pending.finish() } }
            return
        }
        store.log(if (intent.action == Intent.ACTION_BOOT_COMPLETED) "Gerät gestartet" else "Neue Fassung ${BuildInfo.version(context)} läuft")
        Schedule.start(context)
        Schedule.soon(context)                      // als Auftrag: Ein Empfänger darf nur Sekunden laufen, sonst beendet Android die App
        // Das Handy wurde ausgeschaltet, während Apps ruhten: Der Wecker ist weg, das kann nur noch die Person.
        Pause.warning(context)?.let { Notify.message(context, "Apps sind noch pausiert", it.replace(Regex(" Das Handy weckt.*? Falls nicht:"), " Bitte wieder einschalten:")) }
        val pending = goAsync()
        thread {
            try {
                runCatching { Kiosk.resume(context) }.onFailure { store.log("Kiosk: $it") }
            } finally {
                pending.finish()
            }
        }
    }
}

/** Android 10 und neuer fragt: ganzes Gerät oder nur ein Arbeitsprofil? Geht das Gewünschte nicht, bricht die Einrichtung ab. */
class ProvisioningModeActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val extras = Setup.extras(intent)
        val allowed = intent.getIntegerArrayListExtra("android.app.extra.PROVISIONING_ALLOWED_PROVISIONING_MODES")
        val wanted = if (extras?.getString("mode") == "work") DevicePolicyManager.PROVISIONING_MODE_MANAGED_PROFILE
            else DevicePolicyManager.PROVISIONING_MODE_FULLY_MANAGED_DEVICE
        if (allowed.isNullOrEmpty() || wanted in allowed) setResult(RESULT_OK, Intent().putExtra(DevicePolicyManager.EXTRA_PROVISIONING_MODE, wanted)
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras))
        else setResult(RESULT_CANCELED)             // nie ersatzweise ein Arbeitsprofil
        finish()
    }
}
