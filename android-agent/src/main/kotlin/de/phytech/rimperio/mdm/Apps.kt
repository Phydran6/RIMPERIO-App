/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Apps.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.22.30.00
 * Beschreibung: Apps verteilen, entfernen und auflisten – eigene Apps still, Apps aus Google Play über den Store.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.UserManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Antwort des Systems auf eine Installation. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val key = intent.getStringExtra("key") ?: return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        Apps.results[key] = if (status == PackageInstaller.STATUS_SUCCESS) "" else Apps.explain(status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
        Apps.waiting.remove(key)?.countDown()
    }
}

class Apps(private val context: Context, private val store: Store) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)
    private val installer = context.packageManager.packageInstaller

    /** Aufträge abarbeiten; [changed] meldet Zwischenstände an den Server. */
    fun apply(wanted: List<JSONObject>, changed: () -> Unit) {
        val states = JSONObject()
        val before = store.appStates
        for (entry in wanted) {
            val name = entry.getString("package")
            val state = JSONObject()
            try {
                one(entry, name, state) {
                    states.put(name, JSONObject().put("state", "installing"))
                    store.appStates = states
                    changed()
                }
            } catch (error: Exception) {
                store.log("App $name: ${error.message}")
                store.putJson("failures", store.json("failures").put(name, error.message.orEmpty()))
                state.put("state", "failed").put("error", error.message.orEmpty().take(300).ifEmpty { error.javaClass.simpleName })
            }
            states.put(name, state)
        }
        // Nicht mehr zugewiesen: Vorgaben wegnehmen, die App selbst bleibt.
        val names = wanted.map { it.getString("package") }.toSet()
        for (name in before.keyList()) if (name !in names) runCatching { dpm.setApplicationRestrictions(admin, name, null) }
        store.appStates = states
        val leaving = JSONArray(wanted.filter { it.optBoolean("remove_on_unenroll") }.map { it.getString("package") })
        store.putJson("leaving", JSONObject().put("apps", leaving))
        val open = wanted.filter { states.getJSONObject(it.getString("package")).optString("state") == "prompting" }
        Notify.apps(context, open.map { it.optString("name") to it.getString("package") })
    }

    private fun one(entry: JSONObject, name: String, state: JSONObject, begin: () -> Unit) {
        val current = info(context, name)
        if (entry.getString("intent") == "remove") {
            if (current != null && !system(current)) {
                begin()
                free(UserManager.DISALLOW_UNINSTALL_APPS) { runCatching { dpm.setUninstallBlocked(admin, name, false) }; uninstall(name) }
            } else if (current != null) dpm.setApplicationHidden(admin, name, true)
            state.put("state", "missing")
            return
        }
        // Vorgaben zuerst: So findet die App sie schon beim ersten Start.
        dpm.setApplicationRestrictions(admin, name, entry.optJSONObject("config")?.let { bundle(it) })
        if (runCatching { dpm.isApplicationHidden(admin, name) }.getOrDefault(false)) dpm.setApplicationHidden(admin, name, false)
        if (entry.getString("kind") == "enterprise") {
            val wanted = entry.getLong("version_code")
            if (current == null || current.longVersionCode < wanted) {
                attempt(name, wanted)
                begin()
                val file = File(context.cacheDir, "app-${entry.getInt("id")}.apk")
                try {
                    Api(store).download(entry.getString("url"), file, entry.getString("sha256"))
                    free(UserManager.DISALLOW_INSTALL_APPS) { install(name, file) }
                } finally {
                    file.delete()
                }
            }
        } else if (current == null) {
            // Ohne Google-Vertrag darf niemand still aus dem Play Store installieren – die Person tippt einmal.
            if (runCatching { dpm.enableSystemApp(admin, name); installed(context, name) }.getOrDefault(false)) {
                store.log("$name: war schon auf dem Gerät und ist jetzt eingeschaltet")
            } else {
                state.put("state", "prompting")
                return
            }
        }
        store.putJson("tries", store.json("tries").apply { remove(name) })
        val now = info(context, name) ?: throw Problem("Die App ist nach der Installation nicht da")
        state.put("state", "installed").put("version", now.versionName.orEmpty()).put("version_code", now.longVersionCode.toString())
    }

    /** Eine App, die sich nicht installieren lässt, nicht alle 15 Minuten neu laden. „Jetzt abgleichen“ versucht es sofort. */
    private fun attempt(name: String, version: Long) {
        val tries = store.json("tries")
        val before = tries.optJSONObject(name)
        if (before != null && before.optLong("version") == version && System.currentTimeMillis() - before.optLong("at") < 6 * 3_600_000)
            throw Problem(store.json("failures").optString(name).ifEmpty { "Installation fehlgeschlagen" })
        store.putJson("tries", tries.put(name, JSONObject().put("version", version).put("at", System.currentTimeMillis())))
    }

    /** Diese Einschränkungen gelten auch für die Verwaltung selbst – für den Moment aufheben. */
    private fun free(restriction: String, work: () -> Unit) {
        val active = dpm.getUserRestrictions(admin).getBoolean(restriction)
        if (active) dpm.clearUserRestriction(admin, restriction)
        try {
            work()
        } finally {
            if (active) dpm.addUserRestriction(admin, restriction)
        }
    }

    /** Gesicherte App einspielen, auch wenn Installieren gerade gesperrt ist. */
    fun place(name: String, parts: List<Pair<String, File>>) = free(UserManager.DISALLOW_INSTALL_APPS) { install(name, parts) }

    /** App entfernen, auch wenn das gerade gesperrt ist. Die Sperre gilt danach wieder. */
    fun remove(name: String) {
        val blocked = runCatching { dpm.isUninstallBlocked(admin, name) }.getOrDefault(false)
        if (blocked) dpm.setUninstallBlocked(admin, name, false)
        try {
            free(UserManager.DISALLOW_UNINSTALL_APPS) { uninstall(name) }
        } finally {
            if (blocked) runCatching { dpm.setUninstallBlocked(admin, name, true) }
        }
    }

    fun install(name: String, file: File) = install(name, listOf("base.apk" to file))

    /** [parts]: base.apk und – bei Apps aus Google Play – die Teile für Sprache, Bildschirm und Prozessor. */
    private fun install(name: String, parts: List<Pair<String, File>>) {
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(name)
        params.setSize(parts.sumOf { it.second.length() })
        if (Build.VERSION.SDK_INT >= 31) params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                for ((title, file) in parts) session.openWrite(title, 0, file.length()).use { output ->
                    file.inputStream().use { it.copyTo(output) }
                    session.fsync(output)
                }
                await("install-$id") { session.commit(it) }
            }
        } catch (error: Exception) {
            runCatching { installer.abandonSession(id) }
            throw error
        }
    }

    fun uninstall(name: String) = await("uninstall-$name") { installer.uninstall(name, it) }

    @SuppressLint("MissingPermission")
    private fun await(key: String, start: (IntentSender) -> Unit) {
        val latch = CountDownLatch(1)
        waiting[key] = latch
        results.remove(key)
        val intent = Intent(context, InstallReceiver::class.java).setAction(key).putExtra("key", key)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        start(PendingIntent.getBroadcast(context, key.hashCode(), intent, flags).intentSender)
        if (!latch.await(5, TimeUnit.MINUTES)) throw Problem("Android hat nicht geantwortet")
        results.remove(key)?.takeIf { it.isNotEmpty() }?.let { throw Problem(it) }
    }

    /** Neue Fassung dieser App. Danach startet Android sie neu ([Restart]). */
    fun updateSelf(agent: JSONObject?) {
        if (agent == null || agent.optLong("version_code") <= BuildInfo.code(context)) return
        val file = File(context.cacheDir, "agent.apk")
        try {
            Api(store).download("/api/mdm/android/agent.apk", file, agent.getString("sha256"))
            store.log("Neue Fassung ${agent.optString("version")} wird installiert")
            free(UserManager.DISALLOW_INSTALL_APPS) { install(context.packageName, file) }
        } catch (error: Exception) {
            store.log("Update der Verwaltung: ${error.message}")
        } finally {
            file.delete()
        }
    }

    fun inventory(managedOnly: Boolean): JSONArray {
        val managed = store.appStates.keyList().toSet()
        val manager = context.packageManager
        val out = JSONArray()
        val more = store.policy.optJSONObject("report")?.optBoolean("details") == true
        for (entry in manager.getInstalledPackages(if (more) PackageManager.GET_PERMISSIONS else 0)) {
            val app = entry.applicationInfo ?: continue
            if (managedOnly && entry.packageName !in managed) continue
            val row = JSONObject().put("package", entry.packageName).put("name", app.loadLabel(manager).toString().take(200))
                .put("version", entry.versionName.orEmpty()).put("version_code", entry.longVersionCode.toString())
                .put("system", system(entry)).put("managed", entry.packageName in managed)
                .put("size_mb", File(app.sourceDir.orEmpty()).length() / 1_000_000)
            if (more) row.put("details", details(manager, entry, app))
            out.put(row)
        }
        return out
    }

    private val dangerous = HashMap<String, Boolean>()

    /** Woher eine App kommt, seit wann sie da ist und was sie darf. */
    @Suppress("DEPRECATION")
    private fun details(manager: PackageManager, entry: PackageInfo, app: ApplicationInfo): JSONObject {
        val installer = runCatching {
            if (Build.VERSION.SDK_INT >= 30) manager.getInstallSourceInfo(entry.packageName).installingPackageName else manager.getInstallerPackageName(entry.packageName)
        }.getOrNull()
        val granted = entry.requestedPermissions.orEmpty().filterIndexed { index, name ->
            (entry.requestedPermissionsFlags?.getOrNull(index) ?: 0) and PackageInfo.REQUESTED_PERMISSION_GRANTED != 0 && dangerous.getOrPut(name) {
                runCatching { manager.getPermissionInfo(name, 0).protection == android.content.pm.PermissionInfo.PROTECTION_DANGEROUS }.getOrDefault(false)
            }
        }
        return JSONObject().put("installer", installer.orEmpty()).put("installed_at", moment(entry.firstInstallTime))
            .put("updated_at", moment(entry.lastUpdateTime)).put("target_sdk", app.targetSdkVersion).put("enabled", app.enabled)
            .put("permissions", JSONArray(granted.map { it.substringAfterLast('.') }))
    }

    /** Vorinstallierte Apps tragen oft ein Datum von 1970 oder 2009 – das sagt nichts. */
    private fun moment(millis: Long) = if (millis < 1_300_000_000_000) "" else java.time.Instant.ofEpochMilli(millis).toString()

    companion object {
        val waiting = ConcurrentHashMap<String, CountDownLatch>()
        val results = ConcurrentHashMap<String, String>()

        fun info(context: Context, name: String): PackageInfo? =
            try { context.packageManager.getPackageInfo(name, 0) } catch (_: PackageManager.NameNotFoundException) { null }

        fun installed(context: Context, name: String) = info(context, name) != null

        fun system(info: PackageInfo): Boolean = (info.applicationInfo?.flags ?: 0) and ApplicationInfo.FLAG_SYSTEM != 0

        /** Alles, was ein Symbol auf dem Startbildschirm hat. */
        fun launchable(context: Context): Set<String> = context.packageManager
            .queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.packageName }.toSet()

        fun store(name: String): Intent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$name")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        fun explain(status: Int, message: String?): String = when (status) {
            PackageInstaller.STATUS_FAILURE_STORAGE -> "Zu wenig Speicherplatz"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "Eine andere Fassung mit fremder Signatur ist installiert"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "Die App passt nicht zu diesem Gerät"
            PackageInstaller.STATUS_FAILURE_INVALID -> "Die App-Datei ist ungültig"
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "Android hat die Installation blockiert"
            PackageInstaller.STATUS_PENDING_USER_ACTION -> "Android verlangt eine Bestätigung am Gerät"
            else -> "Installation fehlgeschlagen"
        } + if (message.isNullOrBlank()) "" else " ($message)"

        /** Vorgaben für Apps: JSON in die Form bringen, die Android dafür kennt. */
        fun bundle(values: JSONObject): Bundle {
            val out = Bundle()
            for (key in values.keyList()) when (val value = values.get(key)) {
                is Boolean -> out.putBoolean(key, value)
                is Int -> out.putInt(key, value)
                is Number -> out.putString(key, value.toString())
                is JSONObject -> out.putBundle(key, bundle(value))
                is JSONArray -> if (value.length() > 0 && value.opt(0) is JSONObject)
                    out.putParcelableArray(key, value.objects().map { bundle(it) }.toTypedArray())
                else out.putStringArray(key, (0 until value.length()).map { value.get(it).toString() }.toTypedArray())
                JSONObject.NULL -> Unit
                else -> out.putString(key, value.toString())
            }
            return out
        }
    }
}
