/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Calm.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.21.00.00
 * Beschreibung: Schont das Handy bei langer Arbeit: niedriger Vorrang, und Pause, solange es warm ist.
 */
package de.phytech.rimperio.mdm

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.Process

object Calm {
    private const val WARM = 400                // Zehntelgrad: ab hier Pause …
    private const val COOL = 380                // … und erst darunter weiter, sonst ginge es dauernd hin und her
    private const val STEP = 30_000L
    private const val PATIENCE = 30 * 60_000L

    /** Hintergrund-Vorrang: Android rechnet dann auf den sparsamen Kernen, und alles andere geht vor. */
    fun <T> background(work: () -> T): T {
        val before = Process.getThreadPriority(Process.myTid())
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        try { return work() } finally { Process.setThreadPriority(before) }
    }

    /** [limit]: Zehntelgrad des Akkus. Ab Android 10 sagt auch das System selbst, wenn es drosselt. */
    fun hot(context: Context, limit: Int = WARM): Boolean {
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        return battery >= limit ||
            Build.VERSION.SDK_INT >= 29 && context.getSystemService(PowerManager::class.java).currentThermalStatus >= PowerManager.THERMAL_STATUS_MODERATE
    }

    /** Wartet, bis das Handy abgekühlt ist. Dauert das zu lange, geht es beim nächsten Mal weiter: Was schon gesichert ist, bleibt es. */
    fun cool(context: Context, sleep: (Long) -> Unit = { Thread.sleep(it) }) {
        if (!hot(context)) return
        var waited = 0L
        while (hot(context, COOL)) {
            if (waited >= PATIENCE) throw Problem("Das Handy ist zu warm. Die Sicherung macht beim nächsten Mal weiter")
            sleep(STEP)
            waited += STEP
        }
    }
}
