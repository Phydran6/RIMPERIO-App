// ---------------------------------------------------------------------------
// Datei:        scripts/android/AppUpdater.kt  (Vorlage)
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.09.18.30.00
//
// Beschreibung: App-Update, das ohne geöffnete App zu Ende läuft.
//               scripts/setup_platforms.sh kopiert diese Vorlage neben die
//               MainActivity (dort nicht von Hand ändern).
//
//               * Download über den DownloadManager von Android: läuft im
//                 Systemdienst weiter, auch wenn RIMPERIO geschlossen oder
//                 aus der Übersicht gewischt wird, setzt nach Netzwechseln
//                 selbst wieder auf und zeigt den Fortschritt in der
//                 Benachrichtigung.
//               * UpdateReceiver: nimmt „Download fertig“ entgegen, prüft die
//                 Prüfsumme (SHA-256 aus dem Release) und übergibt die APK
//                 dem PackageInstaller. Ab Android 12 spielt Android das
//                 Update ohne Rückfrage ein, wenn RIMPERIO die App zuletzt
//                 selbst installiert hat; sonst fragt Android einmal nach –
//                 bei geöffneter App sofort, sonst per Benachrichtigung
//                 „Tippen zum Installieren“.
//               * Nach dem Update (MY_PACKAGE_REPLACED) meldet eine
//                 Benachrichtigung die neue Version; Tippen öffnet die App.
//
//               Den Zustand hält eine SharedPreferences-Datei, damit die App
//               nach dem Öffnen wieder sieht, wie weit das Update ist.
//               Hängengebliebene Zustände (Rückfrage weggewischt oder nach dem
//               Schließen der App verloren, Abbruch beim Einspielen) erkennt
//               progress() an der Installer-Sitzung bzw. an der Zeit und gibt
//               den Weg für „Erneut versuchen“ frei; ein neuer Start verwirft
//               die alte Sitzung.
//               Die Empfänger stehen nur in der APK im Manifest
//               (scripts/self_update_permission.sh), nicht im Play-Bundle.
// ---------------------------------------------------------------------------
package __PACKAGE__

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import java.io.File
import java.lang.ref.WeakReference
import java.security.MessageDigest

object AppUpdater {
    private const val PREFS = "rimperio_app_update"
    private const val FILE_NAME = "rimperio-update.apk"
    private const val CHANNEL_ID = "app_update"
    private const val NOTIFY_ID = 7301

    /** Länger „installing“ heißt: unterwegs abgebrochen (App beendet o. ä.). */
    private const val INSTALL_STALE_MS = 3 * 60 * 1000L
    const val ACTION_INSTALL_STATUS = "de.phytech.rimperio.UPDATE_INSTALL_STATUS"

    /** Sichtbare MainActivity (für die Rückfrage von Android und Statusmeldungen). */
    @Volatile
    var foreground: WeakReference<Activity>? = null

    /** Meldet Zustandswechsel an die Dart-Seite, solange die App offen ist. */
    @Volatile
    var listener: ((Map<String, Any?>) -> Unit)? = null

    /** Rückfrage von Android, die noch angezeigt werden muss (nur im Speicher). */
    @Volatile
    private var pendingConfirm: Intent? = null

    private val main = Handler(Looper.getMainLooper())

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun file(ctx: Context): File =
        File(ctx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: ctx.filesDir, FILE_NAME)

    // --- Start -----------------------------------------------------------------

    /** Download anstoßen. Ein laufender Download derselben Adresse läuft weiter. */
    fun start(ctx: Context, url: String, sha256: String?, version: String?, size: Long) {
        require(url.startsWith("https://")) { "Die Download-Adresse ist nicht sicher (kein https)." }
        val p = prefs(ctx)
        val running = p.getLong("id", -1L)
        if (running >= 0 && p.getString("url", null) == url && p.getString("state", null) == "downloading") {
            val st = query(ctx, running)
            if (st != null && st.status != DownloadManager.STATUS_FAILED) {
                publish(ctx)
                return
            }
        }
        val dm = ctx.getSystemService(DownloadManager::class.java)
        if (running >= 0) runCatching { dm.remove(running) }
        // Alte Installer-Sitzung (z. B. eine nie beantwortete Rückfrage) verwerfen.
        abandonSession(ctx)
        pendingConfirm = null
        val target = file(ctx)
        if (target.exists()) target.delete()

        val req = DownloadManager.Request(Uri.parse(url))
            .setTitle("RIMPERIO ${version ?: ""}".trim())
            .setDescription("App-Update wird geladen")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setMimeType("application/vnd.android.package-archive")
            .addRequestHeader("User-Agent", "RIMPERIO-App")
            .setDestinationInExternalFilesDir(ctx, Environment.DIRECTORY_DOWNLOADS, FILE_NAME)
        val id = dm.enqueue(req)
        p.edit()
            .putLong("id", id)
            .putString("url", url)
            .putString("sha256", sha256?.trim()?.lowercase())
            .putString("version", version)
            .putLong("size", size)
            .putString("state", "downloading")
            .remove("message")
            .remove("status")
            .remove("since")
            .apply()
        cancelNotification(ctx)
        publish(ctx)
    }

    /** Download abbrechen und alles zurücksetzen. */
    fun cancel(ctx: Context) {
        val p = prefs(ctx)
        val id = p.getLong("id", -1L)
        if (id >= 0) runCatching { ctx.getSystemService(DownloadManager::class.java).remove(id) }
        file(ctx).delete()
        abandonSession(ctx)
        pendingConfirm = null
        p.edit().clear().apply()
        cancelNotification(ctx)
        publish(ctx)
    }

    // --- Zustand -----------------------------------------------------------------

    private class DlState(
        val status: Int, val received: Long, val total: Long, val reason: Int, val local: String?,
    )

    private fun query(ctx: Context, id: Long): DlState? {
        val dm = ctx.getSystemService(DownloadManager::class.java)
        var c: Cursor? = null
        return try {
            c = dm.query(DownloadManager.Query().setFilterById(id))
            if (c == null || !c.moveToFirst()) return null
            DlState(
                c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)),
                c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)),
                c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI)),
            )
        } catch (e: Exception) {
            null
        } finally {
            c?.close()
        }
    }

    /** Stand für die Dart-Seite: state, received, total, message, status, version. */
    fun progress(ctx: Context): Map<String, Any?> {
        val p = prefs(ctx)
        var state = p.getString("state", null) ?: "idle"
        var received = 0L
        var total = p.getLong("size", 0L)
        if (state == "downloading") {
            val st = query(ctx, p.getLong("id", -1L))
            when {
                st == null -> {
                    // Download verschwunden (z. B. vom Nutzer in der Benachrichtigung abgebrochen).
                    fail(ctx, "Download abgebrochen.", null, notify = false)
                    state = "failed"
                }
                st.status == DownloadManager.STATUS_SUCCESSFUL -> {
                    // Den „fertig“-Broadcast verpasst? Dann hier weitermachen
                    // (Prüfsumme und Übergabe nicht auf dem UI-Thread).
                    received = st.received
                    val id = p.getLong("id", -1L)
                    Thread { onDownloadComplete(ctx.applicationContext, id) }.start()
                    state = "installing"
                }
                st.status == DownloadManager.STATUS_FAILED -> {
                    fail(ctx, downloadFailure(st.reason), null, notify = false)
                    state = "failed"
                }
                else -> {
                    received = st.received
                    if (st.total > 0) total = st.total
                }
            }
        }
        if (state == "confirm" || state == "installing") {
            val stale = stuck(ctx, state)
            if (stale != null) {
                fail(ctx, stale.first, stale.second, notify = false)
                state = "failed"
            }
        }
        val waiting = state == "downloading" &&
            query(ctx, p.getLong("id", -1L))?.status.let {
                it == DownloadManager.STATUS_PAUSED || it == DownloadManager.STATUS_PENDING
            }
        return mapOf(
            "state" to state,
            "received" to received,
            "total" to total,
            "waiting" to waiting,
            "message" to p.getString("message", null),
            "status" to (if (p.contains("status")) p.getInt("status", 0) else null),
            "version" to p.getString("version", null),
        )
    }

    /**
     * Hängt das Update fest? Dann Meldung und Statuscode, sonst null.
     *  * „confirm“: Android hat die Sitzung verworfen (Rückfrage abgebrochen
     *    oder weggewischt, ohne dass eine Rückmeldung kam).
     *  * „installing“: die Sitzung gibt es nicht (mehr) und es dauert schon
     *    zu lange – die App wurde unterwegs beendet.
     */
    private fun stuck(ctx: Context, state: String): Pair<String, Int?>? {
        val p = prefs(ctx)
        val id = p.getInt("session", -1)
        val alive = id >= 0 && runCatching {
            ctx.packageManager.packageInstaller.getSessionInfo(id) != null
        }.getOrDefault(true)
        return when (state) {
            "confirm" -> if (alive) null
                else Pair("Installation abgebrochen.", PackageInstaller.STATUS_FAILURE_ABORTED)
            "installing" -> {
                val since = p.getLong("since", 0L)
                val old = since > 0 && System.currentTimeMillis() - since > INSTALL_STALE_MS
                if (old && !alive) Pair("Update unterbrochen – bitte erneut versuchen.", null) else null
            }
            else -> null
        }
    }

    /** Offene Installer-Sitzung dieses Updates verwerfen (falls es eine gibt). */
    private fun abandonSession(ctx: Context) {
        val p = prefs(ctx)
        val id = p.getInt("session", -1)
        if (id >= 0) {
            runCatching { ctx.packageManager.packageInstaller.abandonSession(id) }
            p.edit().remove("session").apply()
        }
    }

    private fun publish(ctx: Context) {
        val l = listener ?: return
        val map = progress(ctx)
        main.post { l(map) }
    }

    private fun downloadFailure(reason: Int): String = when (reason) {
        DownloadManager.ERROR_INSUFFICIENT_SPACE -> "Zu wenig Speicherplatz für das Update."
        DownloadManager.ERROR_HTTP_DATA_ERROR, DownloadManager.ERROR_CANNOT_RESUME ->
            "Download unterbrochen – bitte erneut versuchen."
        DownloadManager.ERROR_TOO_MANY_REDIRECTS, DownloadManager.ERROR_UNHANDLED_HTTP_CODE ->
            "GitHub hat den Download abgelehnt."
        in 400..599 -> "Download fehlgeschlagen (HTTP $reason)."
        else -> "Download fehlgeschlagen ($reason)."
    }

    private fun fail(ctx: Context, message: String, status: Int?, notify: Boolean = true) {
        val e = prefs(ctx).edit().putString("state", "failed").putString("message", message)
        if (status != null) e.putInt("status", status) else e.remove("status")
        e.apply()
        file(ctx).delete()
        abandonSession(ctx)
        if (notify && foreground?.get() == null) {
            notify(ctx, "App-Update fehlgeschlagen", message, null)
        }
        publish(ctx)
    }

    // --- Download fertig → prüfen → installieren ------------------------------

    /** Läuft im Hintergrund-Thread (UpdateReceiver.goAsync). */
    fun onDownloadComplete(ctx: Context, id: Long) {
        val p = prefs(ctx)
        synchronized(this) {
            if (id < 0 || p.getLong("id", -2L) != id || p.getString("state", null) != "downloading") return
            p.edit().putString("state", "installing").putLong("since", System.currentTimeMillis()).commit()
        }
        publish(ctx)
        val st = query(ctx, id)
        if (st == null || st.status != DownloadManager.STATUS_SUCCESSFUL) {
            fail(ctx, if (st == null) "Download abgebrochen." else downloadFailure(st.reason), null)
            return
        }
        // Wo der DownloadManager die Datei wirklich abgelegt hat (bei einem
        // Namenskonflikt hängt er „-1“ an).
        val f = st.local?.let { Uri.parse(it).path }?.let { File(it) } ?: file(ctx)
        try {
            if (!f.isFile) throw IllegalStateException("Download nicht gefunden.")
            val size = p.getLong("size", 0L)
            if (size > 0 && f.length() != size) {
                throw IllegalStateException("Download unvollständig (${f.length()} von $size Bytes).")
            }
            val expected = p.getString("sha256", null)
            if (!expected.isNullOrBlank() && !sha256(f).equals(expected, ignoreCase = true)) {
                throw IllegalStateException("Prüfsumme stimmt nicht – Download beschädigt oder verändert.")
            }
            install(ctx, f)
        } catch (e: Exception) {
            fail(ctx, e.message ?: e.javaClass.simpleName, null)
        } finally {
            // Der Installer hat seine eigene Kopie: Datei und Eintrag in der
            // Download-Liste (samt „Download abgeschlossen“) wegräumen.
            runCatching { ctx.getSystemService(DownloadManager::class.java).remove(id) }
            f.delete()
        }
    }

    private fun sha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun install(ctx: Context, file: File) {
        val installer = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(ctx.packageName)
        if (Build.VERSION.SDK_INT >= 31) {
            // Ohne Rückfrage, wenn Android es erlaubt (RIMPERIO hat die App
            // zuletzt selbst installiert). Sonst fragt Android wie gewohnt.
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val sessionId = installer.createSession(params)
        // Merken, damit progress() eine verworfene Sitzung erkennt und ein
        // neuer Versuch sie aufräumen kann.
        prefs(ctx).edit().putInt("session", sessionId).commit()
        installer.openSession(sessionId).use { session ->
            file.inputStream().use { input ->
                session.openWrite("rimperio.apk", 0, file.length()).use { out ->
                    input.copyTo(out, 1 shl 16)
                    session.fsync(out)
                }
            }
            // Nicht exportierter Empfänger: nur Android (über diesen
            // PendingIntent) kann die Rückfrage liefern, keine fremde App.
            val status = Intent(ctx, UpdateStatusReceiver::class.java).setAction(ACTION_INSTALL_STATUS)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= 31) flags = flags or PendingIntent.FLAG_MUTABLE
            val pending = PendingIntent.getBroadcast(ctx, sessionId, status, flags)
            session.commit(pending.intentSender)
        }
    }

    /** Rückmeldung des PackageInstallers. */
    fun onInstallStatus(ctx: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm: Intent? = if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm == null) {
                    fail(ctx, "Android hat keine Rückfrage geliefert.", status)
                    return
                }
                prefs(ctx).edit().putString("state", "confirm").apply()
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                val act = foreground?.get()
                if (act != null && !act.isFinishing) {
                    main.post {
                        try {
                            act.startActivity(confirm)
                        } catch (e: Exception) {
                            pendingConfirm = confirm
                        }
                    }
                } else {
                    // App geschlossen: Android lässt aus dem Hintergrund keine
                    // Rückfrage öffnen – Tippen auf die Benachrichtigung tut es.
                    pendingConfirm = confirm
                    var flags = PendingIntent.FLAG_UPDATE_CURRENT
                    if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
                    val tap = PendingIntent.getActivity(ctx, NOTIFY_ID, confirm, flags)
                    val v = prefs(ctx).getString("version", null)
                    notify(ctx, "RIMPERIO ${v ?: ""} ist bereit".replace("  ", " "),
                        "Tippen, um das Update zu installieren.", tap)
                }
                publish(ctx)
            }
            PackageInstaller.STATUS_SUCCESS -> {
                // Meist kommt das nicht mehr an: Android beendet die App beim
                // Ersetzen. Die neue Version meldet sich über MY_PACKAGE_REPLACED.
                prefs(ctx).edit().putString("state", "done").apply()
                file(ctx).delete()
                publish(ctx)
            }
            else -> fail(
                ctx,
                intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "Installation fehlgeschlagen.",
                status,
            )
        }
    }

    /** Die App wurde ersetzt (läuft schon in der neuen Version). */
    fun onReplaced(ctx: Context) {
        val p = prefs(ctx)
        val wasOurs = p.getString("state", null) != null
        file(ctx).delete()
        p.edit().clear().apply()
        if (!wasOurs) return
        val version = runCatching {
            ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName
        }.getOrNull()
        val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
        val tap = open?.let { PendingIntent.getActivity(ctx, NOTIFY_ID + 1, it, flags) }
        notify(ctx, "RIMPERIO aktualisiert", "Version ${version ?: "neu"} ist installiert – tippen zum Öffnen.", tap)
    }

    /** MainActivity wieder vorne: offene Rückfrage zeigen, verpassten Abschluss nachholen. */
    fun onResume(act: Activity) {
        foreground = WeakReference(act)
        val confirm = pendingConfirm
        if (confirm != null && prefs(act).getString("state", null) == "confirm") {
            pendingConfirm = null
            cancelNotification(act)
            try {
                act.startActivity(confirm)
            } catch (_: Exception) {
            }
        }
        if (prefs(act).getString("state", null) == "downloading") {
            val app = act.applicationContext
            Thread { progress(app) }.start()
        }
    }

    // --- Benachrichtigung ------------------------------------------------------

    private fun notify(ctx: Context, title: String, text: String, tap: PendingIntent?) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "App-Update", NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val b = if (Build.VERSION.SDK_INT >= 26) {
            android.app.Notification.Builder(ctx, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            android.app.Notification.Builder(ctx)
        }
        b.setSmallIcon(ctx.applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(android.app.Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
        if (tap != null) b.setContentIntent(tap)
        try {
            nm.notify(NOTIFY_ID, b.build())
        } catch (_: SecurityException) {
        }
    }

    private fun cancelNotification(ctx: Context) {
        ctx.getSystemService(NotificationManager::class.java)?.cancel(NOTIFY_ID)
    }
}

/**
 * Download fertig (vom DownloadManager, deshalb exportiert – der Auftrag wird
 * über seine gemerkte ID beim DownloadManager nachgeprüft) und App ersetzt.
 */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val ctx = context.applicationContext
        when (intent.action) {
            DownloadManager.ACTION_DOWNLOAD_COMPLETE -> {
                val id = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
                val done = goAsync()
                Thread {
                    try {
                        AppUpdater.onDownloadComplete(ctx, id)
                    } finally {
                        done.finish()
                    }
                }.start()
            }
            Intent.ACTION_MY_PACKAGE_REPLACED -> AppUpdater.onReplaced(ctx)
        }
    }
}

/** Rückmeldung des PackageInstallers (nicht exportiert). */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == AppUpdater.ACTION_INSTALL_STATUS) {
            AppUpdater.onInstallStatus(context.applicationContext, intent)
        }
    }
}
