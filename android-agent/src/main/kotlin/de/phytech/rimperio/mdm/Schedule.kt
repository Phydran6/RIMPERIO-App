/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Schedule.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.22.30.00
 * Beschreibung: Wann sich das Gerät meldet: offene Verbindung für sofortige Befehle, dazu alle 15 Minuten als Rückfall.
 */
package de.phytech.rimperio.mdm

import android.app.admin.DeviceAdminService
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

object Schedule {
    private const val JOB = 1
    private const val BACKUP = 2

    fun start(context: Context) {
        val job = JobInfo.Builder(JOB, ComponentName(context, SyncJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).setPeriodic(15 * 60_000L).build()
        context.getSystemService(JobScheduler::class.java).schedule(job)
        Live.kick()
    }

    /** Einmal am Tag Apps sichern: im WLAN und am Ladekabel, also meist nachts. */
    fun backup(context: Context, on: Boolean) {
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (!on) return jobs.cancel(BACKUP)
        if (jobs.getPendingJob(BACKUP) != null) return              // neu planen finge die Frist von vorn an
        jobs.schedule(JobInfo.Builder(BACKUP, ComponentName(context, BackupJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setRequiresCharging(true).setPersisted(true).setPeriodic(24 * 3_600_000L).build())
    }

    fun stop(context: Context) = context.getSystemService(JobScheduler::class.java).cancelAll()
}

class SyncJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread {
            val done = runCatching { Engine.sync(applicationContext) }.onFailure { Store(applicationContext).log("Melden: $it") }.getOrDefault(false)
            jobFinished(params, !done)
        }
        return true
    }

    override fun onStopJob(params: JobParameters) = true
}

class BackupJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread {
            runCatching { Backup(applicationContext).run() }.onFailure { Store(applicationContext).log("Tägliche Sicherung: ${it.message}") }
            jobFinished(params, false)
        }
        return true
    }

    /** Android beendet lange Aufträge nach zehn Minuten. Die Übertragung läuft weiter, solange die App lebt; sonst holt der nächste Tag den Rest. */
    override fun onStopJob(params: JobParameters) = false
}

/** Diesen Dienst hält Android selbst am Leben, solange die App das Gerät oder Profil verwaltet. */
class Live : DeviceAdminService() {
    @Volatile private var running = false
    private val signal = Semaphore(0)
    private val clock = Semaphore(0)
    @Volatile private var counting = false

    private val events = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_USER_PRESENT -> {
                    clock.release()
                    background("Sperrtext") { restoreLockText() }
                }
                Intent.ACTION_SCREEN_ON, Intent.ACTION_SCREEN_OFF -> clock.release()
                // Neue App: Sperren und Rechte gelten auch für sie, und der Server soll davon erfahren.
                Intent.ACTION_PACKAGE_ADDED, Intent.ACTION_PACKAGE_REMOVED ->
                    if (!intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) background("Neue App") {
                        val store = Store(context)
                        clock.release()                 // neue Apps warten auf die Eltern
                        if (store.policy.has("app_rules") || store.policy.has("apps")) Engine.apply(context, store)
                        Engine.sync(context)
                    }
            }
        }
    }

    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = signal.release()
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        val packages = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply { addAction(Intent.ACTION_PACKAGE_REMOVED); addDataScheme("package") }
        registerReceiver(events, packages)
        registerReceiver(events, IntentFilter(Intent.ACTION_USER_PRESENT).apply { addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_SCREEN_OFF) })
        runCatching { getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(network) }
        begin()
    }

    override fun onDestroy() {
        instance = null
        running = false
        counting = false
        signal.release()
        clock.release()
        runCatching { unregisterReceiver(events) }
        runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(network) }
        super.onDestroy()
    }

    private fun background(name: String, work: () -> Unit) {
        thread { runCatching(work).onFailure { Store(this).log("$name: $it") } }
    }

    private fun wanted(store: Store) = store.enrolled && store.policy.optJSONObject("report")?.optBoolean("instant", true) != false

    /** Kindersicherung: alle paar Sekunden nachsehen, solange der Bildschirm an ist. Braucht kein Netz. */
    @Synchronized private fun count() {
        if (counting || Family.plan(Store(this)) == null) return
        counting = true
        thread(name = "family") {
            while (counting && Family.plan(Store(this)) != null) {
                val news = runCatching { Family.step(this) }.onFailure { Store(this).log("Familie: $it") }.getOrDefault(false)
                if (news) background("Familie melden") { Engine.sync(this) }
                clock.tryAcquire(if (Family.active(this)) 15 else 900, TimeUnit.SECONDS)
                clock.drainPermits()
            }
            counting = false
        }
    }

    @Synchronized private fun begin() {
        count()
        if (running || !wanted(Store(this))) return
        running = true
        thread(name = "live") {
            var pause = 5L
            while (running && wanted(Store(this))) {
                val fine = try {
                    if (System.currentTimeMillis() - Store(this).lastContact > 10 * 60_000) Engine.sync(this)
                    else if (Engine.wait(this)) Engine.sync(this) else true
                } catch (error: Refused) {
                    if (error.status == 410) Engine.sync(this) else false
                } catch (_: Exception) {
                    false
                }
                pause = if (fine) 5 else (pause * 2).coerceAtMost(300)
                if (!fine) {
                    signal.drainPermits()
                    signal.tryAcquire(pause, TimeUnit.SECONDS)      // endet früher, sobald wieder Netz da ist
                }
            }
            running = false
        }
    }

    /** „Sperren“ mit Text überschreibt den Hinweis der Richtlinie nur, bis jemand entsperrt. */
    private fun restoreLockText() {
        val dpm = getSystemService(android.app.admin.DevicePolicyManager::class.java)
        if (!dpm.isDeviceOwnerApp(packageName) || Store(this).lost.optBoolean("on")) return
        dpm.setDeviceOwnerLockScreenInfo(Admin.component(this), Store(this).policy.optJSONObject("device")?.optString("lock_text")?.ifEmpty { null })
    }

    companion object {
        @Volatile private var instance: Live? = null
        fun kick() { instance?.begin() }
        /** Neuer Plan: sofort prüfen, nicht erst beim nächsten Schritt. */
        fun plan() { instance?.let { it.count(); it.clock.release() } }
    }
}
