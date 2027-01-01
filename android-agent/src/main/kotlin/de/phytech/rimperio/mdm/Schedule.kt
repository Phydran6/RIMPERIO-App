/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Schedule.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Wann sich das Gerät meldet: kurz alle 15 Minuten. Dauerhaft läuft die App nur, wenn eine Vorgabe es verlangt (offene Verbindung, Kindersicherung, festgehaltene Einstellungen).
 */
package de.phytech.rimperio.mdm

import android.app.Service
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
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.database.ContentObserver
import android.net.ConnectivityManager
import android.net.Network
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

object Schedule {
    private const val JOB = 1
    private const val BACKUP = 2
    const val SOON = 3

    fun start(context: Context) {
        val job = JobInfo.Builder(JOB, ComponentName(context, SyncJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).setPeriodic(15 * 60_000L).build()
        context.getSystemService(JobScheduler::class.java).schedule(job)
        services(context)
    }

    /** Einmal melden, sobald Netz da ist. Nach dem Einschalten fehlt es meist noch; klappt es nicht, versucht Android es von selbst wieder. */
    fun soon(context: Context) {
        context.getSystemService(JobScheduler::class.java).schedule(JobInfo.Builder(SOON, ComponentName(context, SyncJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).build())
    }

    /** Dauerhaft laufende Dienste nur, solange es etwas zu bewachen gibt. Sonst beendet Android die App zwischen zwei Meldungen. */
    fun services(context: Context) {
        Live.plan(context)
        Stay.plan(context)
        Loop.kick()
    }

    /** „Beenden erzwingen“ und manche Akku-Sparfunktion verwerfen alles Geplante. Beim nächsten Öffnen der App steht es wieder. */
    fun keep(context: Context) {
        if (context.getSystemService(JobScheduler::class.java).getPendingJob(JOB) == null) start(context)
        backup(context, Store(context).policy.has("app_backup"))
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
            // Hält der Dienst die Verbindung und war gerade erst dran, gibt es nichts Neues zu sagen.
            val done = params.jobId != Schedule.SOON && Loop.fresh(applicationContext) || runCatching { Engine.sync(applicationContext) }.onFailure { Store(applicationContext).log("Melden: $it") }.getOrDefault(false)
            Schedule.services(applicationContext)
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

/**
 * Offene Verbindung zum Server, Kindersicherung und festgehaltene Einstellungen. Läuft in dem Dienst, den Android gerade am Leben
 * lässt: [Live] auf verwalteten Geräten, sonst [Stay].
 *
 * [thrifty]: Die Verbindung hält nur, solange jemand das Handy benutzt, es lädt oder im WLAN ist. Sonst meldet es sich alle 15 Minuten.
 * Auf Kindergeräten sagt der Server `awake`: dann nur bei eingeschaltetem Bildschirm, vorher gibt es nichts zu sperren.
 */
class Loop(private val service: Service, private val thrifty: Boolean) {
    @Volatile private var running = false
    private val signal = Semaphore(0)
    private val clock = Semaphore(0)
    @Volatile private var counting = false
    private val checking = AtomicBoolean()
    private val arriving = AtomicBoolean()
    @Volatile private var holding = false
    private var watching = false
    private val restored = mutableListOf<Long>()

    private val events = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_USER_PRESENT -> {
                    clock.release()
                    background("Sperrtext") { restoreLockText() }
                }
                Intent.ACTION_SCREEN_ON, Intent.ACTION_SCREEN_OFF, Intent.ACTION_POWER_CONNECTED -> {
                    clock.release()
                    signal.release()
                }
                // Neue App: Sperren und Rechte gelten auch für sie, und der Server soll davon erfahren.
                Intent.ACTION_PACKAGE_ADDED, Intent.ACTION_PACKAGE_REMOVED ->
                    if (!intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) {
                        Family.forget()
                        clock.release()                 // neue Apps warten auf die Eltern
                        arrived()
                    }
            }
        }
    }

    /** Zehn Apps auf einmal (neues Handy, Google Play) sind ein Anlass, nicht zehn: Sonst stellte das Handy zehnmal hintereinander alles neu ein. */
    internal fun arrived() {
        if (!arriving.compareAndSet(false, true)) return
        background("Neue App") {
            Thread.sleep(2_000)
            Engine.exclusive {                          // läuft gerade ein Abgleich, sammelt sich bis zu seinem Ende weiter an
                arriving.set(false)
                val store = Store(service)
                if (store.policy.has("app_rules") || store.policy.has("apps")) Engine.apply(service, store)
            }
            Engine.sync(service)
        }
    }

    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = signal.release()
    }

    /** Hat jemand eine Einstellung verstellt, die festgehalten werden soll? */
    private val settings = object : ContentObserver(null) {
        override fun onChange(self: Boolean) {
            if (!holding || !checking.compareAndSet(false, true)) return
            background("Festhalten") {
                Thread.sleep(3_000)                     // bis die Person den Regler losgelassen hat
                checking.set(false)
                val store = Store(service)
                if (store.enrolled) Engine.exclusive { hold(Controls(service, store), System.currentTimeMillis()) }
            }
        }
    }

    /** Hält eine andere App dauernd dagegen, reicht der Takt von 15 Minuten. Sonst liefe das Handy leer. */
    internal fun hold(controls: Controls, now: Long) {
        restored.removeAll { now - it !in 0..RECENT }
        if (restored.size < OFTEN && controls.step(guard = true)) restored += now
    }

    fun start() {
        instance = this
        val packages = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply { addAction(Intent.ACTION_PACKAGE_REMOVED); addDataScheme("package") }
        service.registerReceiver(events, packages)
        service.registerReceiver(events, IntentFilter(Intent.ACTION_USER_PRESENT).apply {
            addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_SCREEN_OFF); addAction(Intent.ACTION_POWER_CONNECTED)
        })
        runCatching { service.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(network) }
        begin()
    }

    /** Nur hinhören, wenn etwas festzuhalten ist: Android ändert in seinen Tabellen dauernd etwas und weckte die App sonst jedes Mal. */
    private fun watch(on: Boolean) {
        if (on == watching) return
        watching = on
        if (on) for (table in listOf(Settings.System.CONTENT_URI, Settings.Secure.CONTENT_URI, Settings.Global.CONTENT_URI))
            runCatching { service.contentResolver.registerContentObserver(table, true, settings) }
        else runCatching { service.contentResolver.unregisterContentObserver(settings) }
    }

    @Synchronized fun stop() {
        if (instance === this) instance = null
        running = false
        counting = false
        signal.release()
        clock.release()
        runCatching { service.unregisterReceiver(events) }
        runCatching { service.getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(network) }
        watch(false)
    }

    private fun background(name: String, work: () -> Unit) {
        thread { runCatching(work).onFailure { Store(service).log("$name: $it") } }
    }

    /** Kindersicherung: alle paar Sekunden nachsehen, solange der Bildschirm an ist. Braucht kein Netz. */
    @Synchronized private fun count() {
        if (counting || Family.plan(Store(service)) == null) return
        counting = true
        thread(name = "family") {
            while (counting && Family.plan(Store(service)) != null) {
                val news = runCatching { Family.step(service) }.onFailure { Store(service).log("Familie: $it") }.getOrDefault(false)
                if (news) background("Familie melden") { Engine.sync(service) }
                clock.tryAcquire(if (Family.active(service)) 15 else 900, TimeUnit.SECONDS)
                clock.drainPermits()
            }
            counting = false
        }
    }

    internal fun affordable(): Boolean {
        val store = Store(service)
        if (service.getSystemService(PowerManager::class.java).isInteractive) return true
        if (!store.lost.optBoolean("on") && store.policy.optJSONObject("report")?.optBoolean("awake") == true) return false
        return !thrifty || service.getSystemService(BatteryManager::class.java).isCharging || !service.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered
    }

    @Synchronized private fun begin() {
        count()
        holding = Store(service).let { it.enrolled && Controls.holding(it) }
        watch(holding)
        if (running || !instant(Store(service))) return
        running = true
        thread(name = "live") {
            var pause = 5L
            var quick = 0
            while (running && instant(Store(service))) {
                signal.drainPermits()                   // erst leeren, dann nachsehen: So geht kein Zeichen verloren
                if (!affordable()) {
                    signal.tryAcquire(15, TimeUnit.MINUTES)
                    continue
                }
                val fine = try {
                    if (System.currentTimeMillis() - Store(service).lastContact > 10 * 60_000) sync()
                    else {
                        val asked = SystemClock.elapsedRealtime()
                        val work = Engine.wait(service)
                        quick = if (SystemClock.elapsedRealtime() - asked < 10_000) quick + 1 else 0
                        if (work) sync() else true
                    }
                } catch (error: Refused) {
                    if (error.status == 410) sync() else false
                } catch (_: Exception) {
                    false
                }
                pause = if (fine) 5 else (pause * 2).coerceAtMost(300)
                val rest = if (fine) rest(quick) else 0
                if (rest > 0) signal.tryAcquire(rest, TimeUnit.SECONDS)
                if (!fine) {
                    signal.drainPermits()
                    signal.tryAcquire(pause, TimeUnit.SECONDS)      // endet früher, sobald wieder Netz da ist
                }
            }
            running = false
        }
    }

    /** Bei ausgeschaltetem Bildschirm schliefe das Handy sonst mitten in der Arbeit ein. */
    private fun sync(): Boolean {
        val awake = service.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rimperio:abgleich")
        awake.acquire(3 * 60_000L)
        try { return Engine.sync(service) } finally { if (awake.isHeld) awake.release() }
    }

    /** „Sperren“ mit Text überschreibt den Hinweis der Richtlinie nur, bis jemand entsperrt. */
    private fun restoreLockText() {
        val dpm = service.getSystemService(android.app.admin.DevicePolicyManager::class.java)
        if (!Setup.owner(service) || Store(service).lost.optBoolean("on")) return
        dpm.setDeviceOwnerLockScreenInfo(Admin.component(service), Store(service).policy.optJSONObject("device")?.optString("lock_text")?.ifEmpty { null })
        if (!Store(service).json(LOCK_TEXT).has("on")) return
        Store(service).putJson(LOCK_TEXT, JSONObject())
        Schedule.services(service)                  // darauf hat [Live] womöglich nur gewartet
    }

    companion object {
        /** So oft innerhalb von [RECENT] ms stellt die App Verstelltes sofort zurück. */
        private const val OFTEN = 10
        private const val RECENT = 10 * 60_000L
        /** Merker: Der Text auf dem Sperrbildschirm kommt von einem Befehl und muss nach dem Entsperren weg. */
        const val LOCK_TEXT = "lock_text"
        @Volatile private var instance: Loop? = null
        /**
         * Sekunden Pause, wenn der Server [quick] Mal hintereinander sofort geantwortet hat statt zu warten. Ein paar Befehle nacheinander
         * sind normal; hört es nicht auf, liefe das Handy sonst ohne Pause im Kreis und würde heiß.
         */
        internal fun rest(quick: Int): Long = if (quick <= 5) 0 else (5L shl (quick - 6).coerceAtMost(6)).coerceAtMost(300)
        fun fresh(context: Context): Boolean = Store(context).let { instance != null && instant(it) && System.currentTimeMillis() - it.lastContact in 0..10 * 60_000L }
        fun kick() { instance?.begin() }
        /** Neuer Plan: sofort prüfen, nicht erst beim nächsten Schritt. */
        fun plan() { instance?.let { it.begin(); it.clock.release() } }
        fun instant(store: Store) = store.enrolled &&
            (store.lost.optBoolean("on") || store.policy.optJSONObject("report")?.optBoolean("instant", true) != false)
    }
}

/**
 * Diesen Dienst hält Android selbst am Leben, solange die App das Gerät oder Profil verwaltet – und er eingeschaltet ist. Gibt es nichts
 * zu bewachen, schaltet ihn [plan] aus, und Android lädt die App nur noch für die Meldung alle 15 Minuten.
 */
class Live : DeviceAdminService() {
    private val loop by lazy { Loop(this, thrifty = false) }

    override fun onCreate() { super.onCreate(); loop.start() }
    override fun onDestroy() { loop.stop(); super.onDestroy() }

    companion object {
        fun wanted(store: Store): Boolean = store.enrolled && (Loop.instant(store) || Family.plan(store) != null || Controls.holding(store) ||
            store.policy.has("app_rules") || store.json(Loop.LOCK_TEXT).has("on"))

        fun plan(context: Context) {
            if (!Setup.manages(context)) return
            val name = ComponentName(context, Live::class.java)
            val state = if (wanted(Store(context))) PackageManager.COMPONENT_ENABLED_STATE_DEFAULT else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            if (context.packageManager.getComponentEnabledSetting(name) != state)
                context.packageManager.setComponentEnabledSetting(name, state, PackageManager.DONT_KILL_APP)
        }
    }
}

/**
 * Ohne Verwaltungsrechte: Dienst mit sichtbarer Benachrichtigung. Nur so legt Android die App nicht schlafen, und Änderungen kommen
 * sofort an statt nach Minuten.
 */
class Stay : Service() {
    private val loop by lazy { Loop(this, thrifty = true) }
    private var up = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        // Neu gestartet hat ihn vielleicht das System, und im Hintergrund erlaubt Android das nicht immer. Dann übernimmt der 15-Minuten-Takt.
        val shown = runCatching {
            val note = Notify.connected(this)
            if (Build.VERSION.SDK_INT >= 34) startForeground(Notify.STAY, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(Notify.STAY, note)
        }.isSuccess
        if (!shown || !wanted(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!up) loop.start()
        up = true
        return START_STICKY
    }

    override fun onDestroy() {
        if (up) loop.stop()
        super.onDestroy()
    }

    companion object {
        fun wanted(context: Context): Boolean = Unlock.running || Store(context).let { store ->
            !Setup.manages(context) && store.enrolled && (store.policy.has("controls") && Loop.instant(store) || Family.plan(store) != null)
        }

        /** Einschalten oder beenden, je nach Vorgabe. */
        fun plan(context: Context) {
            val app = context.applicationContext
            val service = Intent(app, Stay::class.java)
            if (!wanted(app)) { app.stopService(service); return }
            runCatching { app.startForegroundService(service) }
        }
    }
}
