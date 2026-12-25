/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Admin.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.15.00.00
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
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import kotlin.concurrent.thread

class Admin : DeviceAdminReceiver() {
    /** Vor Android 12 meldet sich das System hier, wenn die Einrichtung fertig ist. */
    override fun onProfileProvisioningComplete(context: Context, intent: Intent) {
        val store = Store(context)
        Setup.remember(store, Setup.extras(intent))
        if (store.enrolled) return
        context.startActivity(Intent(context, MainActivity::class.java).putExtra("setup", true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    companion object {
        fun component(context: Context) = ComponentName(context.packageName, Admin::class.java.name)
    }
}

/** Neustart oder neue Fassung der App: weitermachen, wo sie aufgehört hat. */
class Restart : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) return
        val store = Store(context)
        if (!store.enrolled) return
        store.log(if (intent.action == Intent.ACTION_BOOT_COMPLETED) "Gerät gestartet" else "Neue Fassung ${BuildInfo.version(context)} läuft")
        Schedule.start(context)
        val pending = goAsync()
        thread {
            try {
                Kiosk.resume(context)
                Engine.sync(context)
            } finally {
                pending.finish()
            }
        }
    }
}

/** Angaben aus QR-Code oder Link, bis die Anmeldung geklappt hat. */
object Setup {
    fun extras(intent: Intent): PersistableBundle? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, PersistableBundle::class.java)
        else @Suppress("DEPRECATION") intent.getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE)

    fun remember(store: Store, extras: PersistableBundle?) {
        val server = extras?.getString("server").orEmpty()
        val code = extras?.getString("code").orEmpty()
        if (server.isEmpty() || code.isEmpty() || store.enrolled) return
        store.server = server
        store.code = code
        store.pin = extras?.getString("pin").orEmpty()
    }
}

/** Android 10 und neuer fragt: ganzes Gerät oder nur ein Arbeitsprofil? */
class ProvisioningModeActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val extras = Setup.extras(intent)
        val allowed = intent.getIntegerArrayListExtra("android.app.extra.PROVISIONING_ALLOWED_PROVISIONING_MODES")
        val wanted = if (extras?.getString("mode") == "work") DevicePolicyManager.PROVISIONING_MODE_MANAGED_PROFILE
            else DevicePolicyManager.PROVISIONING_MODE_FULLY_MANAGED_DEVICE
        val mode = if (allowed.isNullOrEmpty() || wanted in allowed) wanted else allowed.first()
        setResult(RESULT_OK, Intent().putExtra(DevicePolicyManager.EXTRA_PROVISIONING_MODE, mode)
            .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras))
        finish()
    }
}
