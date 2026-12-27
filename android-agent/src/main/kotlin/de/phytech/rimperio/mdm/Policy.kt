/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Policy.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.27.20.00.00
 * Beschreibung: Wendet den Soll-Zustand des Servers an und meldet je Teil, ob es geklappt hat.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.WallpaperManager
import android.app.admin.DevicePolicyManager
import android.app.admin.FactoryResetProtectionPolicy
import android.app.admin.FreezePeriod
import android.app.admin.SystemUpdatePolicy
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.ProxyInfo
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.UserManager
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.time.MonthDay
import java.util.Base64

/** Fehler mit einem Text, den die Verwaltung so lesen soll. */
class Problem(message: String) : Exception(message)

class Policy(private val context: Context, private val store: Store = Store(context)) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)
    private val owner = dpm.isDeviceOwnerApp(context.packageName)
    private val report = JSONObject()
    private val applied = store.applied

    /** Soll-Zustand anwenden. Jeder Teil für sich: Ein Fehler hält die anderen nicht auf. */
    fun apply(policy: JSONObject): JSONObject {
        if (!Setup.manages(context)) {              // ohne Arbeitsprofil setzt die App keine Vorgaben
            store.org = policy.optJSONObject("org")?.optString("name").orEmpty()
            return report
        }
        basics(policy)
        restrictions(policy.optJSONArray("restrictions").strings())
        switches(policy.optJSONArray("off").strings())
        if (policy.has("backup")) part("backup") { dpm.setBackupServiceEnabled(admin, true) }
        passcode(policy.optJSONObject("passcode"))
        updates(policy.optJSONObject("updates"))
        frp(policy.optJSONArray("frp"))
        Certs(context, store, applied, ::part).apply(policy)
        Wifi(context, store, applied, ::part).apply(policy)
        network(policy)
        appRules(policy)
        chrome(policy.optJSONObject("chrome"))
        device(policy.optJSONObject("device"))
        settings(policy.optJSONArray("settings").objects())
        kiosk(policy.optJSONObject("kiosk"))
        Logs.switch(context, store, applied)
        store.applied = applied
        return report
    }

    private fun part(key: String, work: () -> Unit) {
        val text = try {
            work()
            ""
        } catch (error: Problem) {
            error.message.orEmpty()
        } catch (error: SecurityException) {
            "Android erlaubt das hier nicht: ${error.message.orEmpty().take(160)}"
        } catch (error: Throwable) {
            "${error.javaClass.simpleName}: ${error.message.orEmpty().take(160)}"
        }
        if (text.isNotEmpty()) store.log("$key: $text")
        report.put(key, text)
    }

    /** Wie [part], aber ohne Rückmeldung – fürs Zurücknehmen. */
    private fun quiet(work: () -> Unit) {
        runCatching(work).onFailure { store.log("Zurücknehmen: ${it.message}") }
    }

    private fun need(version: Int, name: String) {
        if (Build.VERSION.SDK_INT < version) throw Problem("braucht Android $name")
    }

    // --- Grundlagen ----------------------------------------------------------------------
    private fun basics(policy: JSONObject) {
        val name = policy.optJSONObject("org")?.optString("name").orEmpty()
        store.org = name
        quiet { dpm.setOrganizationName(admin, name.ifEmpty { null }) }
        // Eigene Rechte: Benachrichtigungen, Seriennummer, und – nur für „Standort abfragen“ – der Standort.
        if (owner) for (permission in OWN) quiet {
            dpm.setPermissionGrantState(admin, context.packageName, permission, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
        } else if (Build.VERSION.SDK_INT >= 33) quiet {
            dpm.setPermissionGrantState(admin, context.packageName, android.Manifest.permission.POST_NOTIFICATIONS,
                DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
        }
        // Zum Zurücksetzen des Codes: einmal hinterlegen, gilt nach dem nächsten Entsperren.
        if (store.resetToken == null || !dpm.isResetPasswordTokenActive(admin)) quiet {
            val token = store.resetToken ?: ByteArray(32).also { java.security.SecureRandom().nextBytes(it) }
            if (dpm.setResetPasswordToken(admin, token)) store.resetToken = token
        }
    }

    // --- Einschränkungen -------------------------------------------------------------------
    private fun restrictions(wanted: List<String>) {
        val before = applied.optJSONArray("restrictions").strings()
        val lost = !store.lost.isNull("on")
        for (name in before - wanted.toSet()) if (!(lost && name in LOST)) quiet { dpm.clearUserRestriction(admin, name) }
        for (name in wanted) part("restriction:$name") {
            dpm.addUserRestriction(admin, name)
            // Unbekannte Namen übergeht Android wortlos – darum nachsehen.
            val active = dpm.getUserRestrictions(admin).getBoolean(name) ||
                context.getSystemService(android.os.UserManager::class.java).hasUserRestriction(name)
            if (!active) throw Problem("kennt dieses Gerät nicht")
        }
        applied.put("restrictions", JSONArray(wanted))
    }

    private fun switches(wanted: List<String>) {
        val before = applied.optJSONArray("off").strings()
        for (name in before - wanted.toSet()) quiet { switch(name, false) }
        for (name in wanted) part("off:$name") { switch(name, true) }
        applied.put("off", JSONArray(wanted))
    }

    @Suppress("DEPRECATION")
    private fun switch(name: String, off: Boolean) {
        when (name) {
            "camera" -> dpm.setCameraDisabled(admin, off)
            "screen_capture" -> dpm.setScreenCaptureDisabled(admin, off)
            "status_bar" -> if (!dpm.setStatusBarDisabled(admin, off) && off) throw Problem("lehnt dieses Gerät ab")
            "backup_service" -> dpm.setBackupServiceEnabled(admin, false)
            "work_caller_id" -> dpm.setCrossProfileCallerIdDisabled(admin, off)
            "work_contacts_search" -> dpm.setCrossProfileContactsSearchDisabled(admin, off)
            "usb_data" -> {
                need(31, "12")
                if (Build.VERSION.SDK_INT >= 31) {
                    if (!dpm.canUsbDataSignalingBeDisabled()) throw Problem("kann dieses Gerät nicht")
                    dpm.isUsbDataSignalingEnabled = !off
                }
            }
            else -> throw Problem("kennt diese App noch nicht")
        }
    }

    // --- Gerätecode --------------------------------------------------------------------------
    private fun passcode(values: JSONObject?) {
        if (values == null && !applied.optBoolean("passcode")) return
        val code = values ?: JSONObject()
        val work: () -> Unit = {
            val whole = if (owner) dpm else dpm.getParentProfileInstance(admin)
            complexity(whole, code.optString("complexity"))
            if (!owner) complexity(dpm, code.optString("work_complexity"))
            whole.setMaximumTimeToLock(admin, code.optLong("lock_after") * 1000)
            whole.setRequiredStrongAuthTimeout(admin, code.optLong("strong_auth_hours") * 3_600_000)
            dpm.setMaximumFailedPasswordsForWipe(admin, code.optInt("max_failed"))
            whole.setPasswordExpirationTimeout(admin, code.optLong("expire_days") * 86_400_000)
            var flags = 0
            for (name in code.optJSONArray("keyguard_off").strings()) flags = flags or (KEYGUARD[name] ?: 0)
            dpm.setKeyguardDisabledFeatures(admin, flags)
        }
        if (values == null) quiet(work) else part("passcode", work)
        applied.put("passcode", values != null)
    }

    @Suppress("DEPRECATION")
    private fun complexity(target: DevicePolicyManager, level: String) {
        if (Build.VERSION.SDK_INT >= 31) {
            target.requiredPasswordComplexity = when (level) {
                "low" -> DevicePolicyManager.PASSWORD_COMPLEXITY_LOW
                "medium" -> DevicePolicyManager.PASSWORD_COMPLEXITY_MEDIUM
                "high" -> DevicePolicyManager.PASSWORD_COMPLEXITY_HIGH
                else -> DevicePolicyManager.PASSWORD_COMPLEXITY_NONE
            }
            return
        }
        target.setPasswordQuality(admin, when (level) {
            "low" -> DevicePolicyManager.PASSWORD_QUALITY_SOMETHING
            "medium", "high" -> DevicePolicyManager.PASSWORD_QUALITY_NUMERIC_COMPLEX
            else -> DevicePolicyManager.PASSWORD_QUALITY_UNSPECIFIED
        })
        if (level == "medium" || level == "high") target.setPasswordMinimumLength(admin, if (level == "high") 8 else 4)
    }

    // --- Updates und Schutz nach dem Zurücksetzen ----------------------------------------------
    private fun updates(values: JSONObject?) {
        if (!owner || values == null && !applied.optBoolean("updates")) return
        if (values == null) quiet { dpm.setSystemUpdatePolicy(admin, null) } else part("updates") {
            val plan = when (values.optString("type")) {
                "windowed" -> SystemUpdatePolicy.createWindowedInstallPolicy(values.getInt("start"), values.getInt("end"))
                "postpone" -> SystemUpdatePolicy.createPostponeInstallPolicy()
                else -> SystemUpdatePolicy.createAutomaticInstallPolicy()
            }
            plan.freezePeriods = values.optJSONArray("freeze").objects().map {
                FreezePeriod(MonthDay.parse("--" + it.getString("start")), MonthDay.parse("--" + it.getString("end")))
            }
            dpm.setSystemUpdatePolicy(admin, plan)
        }
        applied.put("updates", values != null)
    }

    private fun frp(accounts: JSONArray?) {
        if (accounts == null && !applied.optBoolean("frp")) return
        val work: () -> Unit = {
            need(30, "11")
            if (Build.VERSION.SDK_INT >= 30) {
                dpm.setFactoryResetProtectionPolicy(admin, accounts?.let {
                    FactoryResetProtectionPolicy.Builder().setFactoryResetProtectionAccounts(it.strings())
                        .setFactoryResetProtectionEnabled(true).build()
                })
                context.sendBroadcast(Intent("com.google.android.gms.auth.FRP_CONFIG_CHANGED").setPackage("com.google.android.gms"))
            }
        }
        if (accounts == null) quiet(work) else part("frp", work)
        applied.put("frp", accounts != null)
    }

    // --- Netzwerk --------------------------------------------------------------------------------
    private fun network(policy: JSONObject) {
        val dns = policy.optJSONObject("dns")
        if (dns != null) part("dns") {
            need(29, "10")
            if (Build.VERSION.SDK_INT >= 29 && applied.optString("dns") != dns.toString()) {
                val host = dns.optString("host")
                val result = if (host.isEmpty()) dpm.setGlobalPrivateDnsModeOpportunistic(admin)
                    else dpm.setGlobalPrivateDnsModeSpecifiedHost(admin, host)
                if (result == DevicePolicyManager.PRIVATE_DNS_SET_ERROR_HOST_NOT_SERVING)
                    throw Problem("$host beantwortet keine Anfragen (DNS over TLS, Port 853)")
                if (result != DevicePolicyManager.PRIVATE_DNS_SET_NO_ERROR) throw Problem("lehnt dieses Gerät ab")
                applied.put("dns", dns.toString())
            }
        } else if (applied.has("dns")) {
            if (Build.VERSION.SDK_INT >= 29) quiet { dpm.setGlobalPrivateDnsModeOpportunistic(admin) }
            applied.remove("dns")
        }

        val vpn = policy.optJSONObject("vpn")
        if (vpn != null) part("vpn") {
            val name = vpn.getString("package")
            try {
                // Die Verwaltung selbst bleibt auch ohne VPN erreichbar – sonst ließe sich ein Fehler nie beheben.
                if (Build.VERSION.SDK_INT >= 29)
                    dpm.setAlwaysOnVpnPackage(admin, name, vpn.optBoolean("lockdown"), setOf(context.packageName))
                else dpm.setAlwaysOnVpnPackage(admin, name, vpn.optBoolean("lockdown"))
            } catch (_: PackageManager.NameNotFoundException) {
                throw Problem("Die VPN-App $name ist noch nicht installiert")
            } catch (_: UnsupportedOperationException) {
                throw Problem("$name unterstützt kein dauerhaftes VPN")
            }
            applied.put("vpn", name)
        } else if (applied.has("vpn")) {
            quiet { dpm.setAlwaysOnVpnPackage(admin, null, false) }
            applied.remove("vpn")
        }

        val proxy = policy.optJSONObject("proxy")
        if (proxy != null) part("proxy") {
            val pac = proxy.optString("pac")
            dpm.setRecommendedGlobalProxy(admin, if (pac.isNotEmpty()) ProxyInfo.buildPacProxy(Uri.parse(pac))
                else ProxyInfo.buildDirectProxy(proxy.getString("host"), proxy.getInt("port"), proxy.optJSONArray("exclude").strings()))
            applied.put("proxy", true)
        } else if (applied.has("proxy")) {
            quiet { dpm.setRecommendedGlobalProxy(admin, null) }
            applied.remove("proxy")
        }
    }

    // --- Apps ------------------------------------------------------------------------------------
    private fun appRules(policy: JSONObject) {
        val rules = policy.optJSONObject("app_rules")
        if (rules == null && !applied.has("app_rules")) return
        val before = applied.optJSONObject("app_rules") ?: JSONObject()
        val now = JSONObject()
        val work: () -> Unit = {
            val values = rules ?: JSONObject()
            val errors = mutableListOf<String>()
            lockApps(values, policy, before, now, errors)

            val keep = values.optJSONArray("keep").strings()
            for (name in before.optJSONArray("keep").strings() - keep.toSet()) quiet { dpm.setUninstallBlocked(admin, name, false) }
            for (name in keep) dpm.setUninstallBlocked(admin, name, true)
            now.put("keep", JSONArray(keep))

            val awake = values.optJSONArray("stay_awake").strings()
            if (Build.VERSION.SDK_INT >= 30 && owner && (awake.isNotEmpty() || before.optJSONArray("stay_awake").strings().isNotEmpty()))
                dpm.setUserControlDisabledPackages(admin, awake)
            now.put("stay_awake", JSONArray(awake))

            for (name in values.optJSONArray("system").strings()) try {
                dpm.enableSystemApp(admin, name)
            } catch (_: IllegalArgumentException) {
                errors += "$name gibt es auf diesem Gerät nicht"
            }

            dpm.setPermissionPolicy(admin, when (values.optString("permission_policy")) {
                "grant" -> DevicePolicyManager.PERMISSION_POLICY_AUTO_GRANT
                "deny" -> DevicePolicyManager.PERMISSION_POLICY_AUTO_DENY
                else -> DevicePolicyManager.PERMISSION_POLICY_PROMPT
            })
            permissions(values.optJSONArray("permissions").objects(), before, now, errors)

            val accounts = values.optJSONArray("accounts").strings()
            for (type in before.optJSONArray("accounts").strings() - accounts.toSet()) dpm.setAccountManagementDisabled(admin, type, false)
            for (type in accounts) dpm.setAccountManagementDisabled(admin, type, true)
            now.put("accounts", JSONArray(accounts))
            if (errors.isNotEmpty()) throw Problem(errors.joinToString("; ").take(280))
        }
        if (rules == null) quiet(work) else part("app_rules", work)
        if (rules == null) applied.remove("app_rules") else applied.put("app_rules", now)
    }

    /** Gesperrte Apps: ausgrauen (starten nicht, melden nichts) oder ganz ausblenden. */
    private fun lockApps(values: JSONObject, policy: JSONObject, before: JSONObject, now: JSONObject, errors: MutableList<String>) {
        val never = protectedApps(policy)
        val wanted = values.optJSONArray("blocked").strings().toMutableSet()
        if (values.has("allowed")) {
            val allowed = values.optJSONArray("allowed").strings().toSet()
            wanted += Apps.launchable(context) - allowed
        }
        wanted -= never
        val hide = values.optBoolean("hide")
        val hidden = before.optJSONArray("hidden").strings().toSet()
        val target = if (hide) wanted + hidden.filter { it in wanted || values.has("allowed") && it !in never &&
            it !in values.optJSONArray("allowed").strings() } else emptySet()
        for (name in hidden - target) quiet { dpm.setApplicationHidden(admin, name, false) }
        val gone = target.filter { runCatching { dpm.isApplicationHidden(admin, it) || dpm.setApplicationHidden(admin, it, true) }.getOrDefault(false) }
        now.put("hidden", JSONArray(gone))

        val suspend = if (hide) emptySet() else wanted.filter { Apps.installed(context, it) }.toSet()
        val old = before.optJSONArray("suspended").strings().toSet()
        val free = (old - suspend).filter { Apps.installed(context, it) }
        if (free.isNotEmpty()) dpm.setPackagesSuspended(admin, free.toTypedArray(), false)
        if (suspend.isNotEmpty()) {
            val failed = dpm.setPackagesSuspended(admin, suspend.toTypedArray(), true)
            if (failed.isNotEmpty()) errors += "lässt sich nicht sperren: ${failed.joinToString(", ")}"
        }
        now.put("suspended", JSONArray(suspend.toList()))
    }

    /** Ohne diese Apps wäre das Gerät unbenutzbar oder nicht mehr zu verwalten. */
    private fun protectedApps(policy: JSONObject): Set<String> {
        val out = mutableSetOf(context.packageName, "com.android.settings", "com.google.android.gms", "com.android.vending",
            "com.google.android.packageinstaller", "com.android.systemui")
        out += policy.optJSONArray("apps").objects().filter { it.optString("intent") != "remove" }.map { it.getString("package") }
        val manager = context.packageManager
        manager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)
            ?.let { out += it.activityInfo.packageName }
        context.getSystemService(android.telecom.TelecomManager::class.java)?.defaultDialerPackage?.let { out += it }
        Settings.Secure.getString(context.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)?.let { out += it.substringBefore('/') }
        return out
    }

    private fun permissions(rules: List<JSONObject>, before: JSONObject, now: JSONObject, errors: MutableList<String>) {
        val set = JSONArray()
        val keys = rules.map { it.getString("package") + " " + it.getString("permission") }.toSet()
        for (key in before.optJSONArray("permissions").strings() - keys) quiet {
            dpm.setPermissionGrantState(admin, key.substringBefore(' '), key.substringAfter(' '),
                DevicePolicyManager.PERMISSION_GRANT_STATE_DEFAULT)
        }
        for (rule in rules) {
            val name = rule.getString("package")
            if (!Apps.installed(context, name)) continue        // gilt, sobald die App da ist
            val done = dpm.setPermissionGrantState(admin, name, rule.getString("permission"), when (rule.optString("state")) {
                "grant" -> DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED
                "deny" -> DevicePolicyManager.PERMISSION_GRANT_STATE_DENIED
                else -> DevicePolicyManager.PERMISSION_GRANT_STATE_DEFAULT
            })
            if (done) set.put("$name ${rule.getString("permission")}")
            else errors += "$name: ${rule.getString("permission").substringAfterLast('.')} lässt sich nicht vorgeben"
        }
        now.put("permissions", set)
    }

    private fun chrome(values: JSONObject?) {
        if (values == null && !applied.optBoolean("chrome")) return
        // Listen erwartet Chrome als JSON-Text.
        val bundle = Bundle()
        for (key in values?.keyList().orEmpty()) when (val value = values!!.get(key)) {
            is JSONArray -> bundle.putString(key, value.toString())
            is Boolean -> bundle.putBoolean(key, value)
            is Int -> bundle.putInt(key, value)
            else -> bundle.putString(key, value.toString())
        }
        if (values == null) quiet { dpm.setApplicationRestrictions(admin, CHROME, null) }
        else part("chrome") { dpm.setApplicationRestrictions(admin, CHROME, bundle) }
        applied.put("chrome", values != null)
    }

    // --- Gerät und Anzeige --------------------------------------------------------------------------
    private fun device(values: JSONObject?) {
        val wanted = values ?: JSONObject()
        val before = applied.optJSONObject("device") ?: JSONObject()
        val now = JSONObject()
        for (key in before.keyList()) if (!wanted.has(key)) quiet { resetDevice(key) }
        for (key in wanted.keyList()) part("device:$key") {
            val value = wanted.get(key)
            val mark = value.toString().hashCode().toString()
            if (key != "wallpaper" || before.optString(key) != mark) setDevice(key, value)
            now.put(key, mark)
        }
        applied.put("device", now)
    }

    @SuppressLint("MissingPermission")
    private fun setDevice(key: String, value: Any) {
        when (key) {
            "lock_text" -> dpm.setDeviceOwnerLockScreenInfo(admin, value.toString())
            "support_short" -> dpm.setShortSupportMessage(admin, value.toString())
            "support_long" -> dpm.setLongSupportMessage(admin, value.toString())
            "auto_time" -> if (Build.VERSION.SDK_INT >= 30) dpm.setAutoTimeEnabled(admin, value as Boolean)
                else dpm.setGlobalSetting(admin, Settings.Global.AUTO_TIME, if (value as Boolean) "1" else "0")
            "time_zone" -> {
                if (Build.VERSION.SDK_INT >= 30) dpm.setAutoTimeZoneEnabled(admin, value.toString().isEmpty())
                if (value.toString().isNotEmpty() && !dpm.setTimeZone(admin, value.toString())) throw Problem("Zeitzone $value nicht gesetzt")
            }
            "screen_timeout" -> dpm.setSystemSetting(admin, Settings.System.SCREEN_OFF_TIMEOUT, ((value as Number).toLong() * 1000).toString())
            "brightness" -> {
                dpm.setSystemSetting(admin, Settings.System.SCREEN_BRIGHTNESS_MODE, "0")
                dpm.setSystemSetting(admin, Settings.System.SCREEN_BRIGHTNESS, value.toString())
            }
            "location" -> {
                need(30, "11")
                if (Build.VERSION.SDK_INT >= 30) dpm.setLocationEnabled(admin, value as Boolean)
            }
            "wallpaper" -> {
                val entry = value as JSONObject
                val raw = Base64.getMimeDecoder().decode(entry.getString("image").substringAfter("base64,"))
                val image = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: throw Problem("Das Bild ist nicht lesbar")
                WallpaperManager.getInstance(context).setBitmap(image, null, true, entry.optInt("where", 3))
            }
            else -> throw Problem("kennt diese App noch nicht")
        }
    }

    private fun resetDevice(key: String) {
        when (key) {
            "lock_text" -> dpm.setDeviceOwnerLockScreenInfo(admin, null)
            "support_short" -> dpm.setShortSupportMessage(admin, null)
            "support_long" -> dpm.setLongSupportMessage(admin, null)
            "time_zone" -> if (Build.VERSION.SDK_INT >= 30) dpm.setAutoTimeZoneEnabled(admin, true)
            "brightness" -> dpm.setSystemSetting(admin, Settings.System.SCREEN_BRIGHTNESS_MODE, "1")
            "wallpaper" -> WallpaperManager.getInstance(context).clear()
        }
    }

    private fun settings(wanted: List<JSONObject>) {
        for (entry in wanted) part("setting:${entry.getString("where")}/${entry.getString("name")}") {
            val name = entry.getString("name")
            val value = entry.getString("value")
            when (entry.getString("where")) {
                "system" -> dpm.setSystemSetting(admin, name, value)
                "secure" -> dpm.setSecureSetting(admin, name, value)
                else -> dpm.setGlobalSetting(admin, name, value)
            }
        }
    }

    // --- Kiosk ------------------------------------------------------------------------------------------
    private fun kiosk(values: JSONObject?) {
        if (values == null && !applied.optBoolean("kiosk")) return
        if (values == null) {
            quiet { Kiosk.leave(context) }
            applied.put("kiosk", false)
            return
        }
        part("kiosk") {
            if (!owner) throw Problem("nur auf vollständig verwalteten Geräten")
            val missing = values.optJSONArray("apps").strings().filterNot { Apps.installed(context, it) }
            Kiosk.enter(context, values)
            if (values.optBoolean("screen_on")) dpm.setGlobalSetting(admin, Settings.Global.STAY_ON_WHILE_PLUGGED_IN,
                (BatteryManager.BATTERY_PLUGGED_AC or BatteryManager.BATTERY_PLUGGED_USB or BatteryManager.BATTERY_PLUGGED_WIRELESS).toString())
            applied.put("kiosk", true)
            if (missing.isNotEmpty()) throw Problem("noch nicht installiert: ${missing.joinToString(", ")}")
        }
    }

    companion object {
        const val CHROME = "com.android.chrome"
        val OWN = listOf(android.Manifest.permission.READ_PHONE_STATE, android.Manifest.permission.READ_PHONE_NUMBERS,
            android.Manifest.permission.ACCESS_COARSE_LOCATION, android.Manifest.permission.ACCESS_FINE_LOCATION,
            "android.permission.ACCESS_BACKGROUND_LOCATION", "android.permission.POST_NOTIFICATIONS")
        val LOST = setOf(UserManager.DISALLOW_FACTORY_RESET, UserManager.DISALLOW_SAFE_BOOT)
        val KEYGUARD = mapOf(
            "fingerprint" to DevicePolicyManager.KEYGUARD_DISABLE_FINGERPRINT,
            "face" to DevicePolicyManager.KEYGUARD_DISABLE_FACE,
            "trust_agents" to DevicePolicyManager.KEYGUARD_DISABLE_TRUST_AGENTS,
            "camera" to DevicePolicyManager.KEYGUARD_DISABLE_SECURE_CAMERA,
            "notifications" to DevicePolicyManager.KEYGUARD_DISABLE_SECURE_NOTIFICATIONS,
            "unredacted" to DevicePolicyManager.KEYGUARD_DISABLE_UNREDACTED_NOTIFICATIONS)
    }
}
