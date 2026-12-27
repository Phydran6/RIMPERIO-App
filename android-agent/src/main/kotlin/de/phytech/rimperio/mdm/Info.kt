/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Info.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.27.20.00.00
 * Beschreibung: Gerätedaten für die Meldung an den Server.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.SystemClock
import android.provider.Settings
import android.telephony.TelephonyManager
import org.json.JSONObject
import java.io.File
import java.net.Inet4Address
import java.util.Locale
import java.util.TimeZone

@SuppressLint("MissingPermission", "NewApi")
@Suppress("DEPRECATION")
class Info(private val context: Context) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val owner = dpm.isDeviceOwnerApp(context.packageName)

    fun collect(): JSONObject {
        val out = JSONObject()
            .put("manufacturer", Build.MANUFACTURER).put("model", Build.MODEL).put("product", Build.PRODUCT)
            .put("brand", Build.BRAND).put("device", Build.DEVICE).put("hardware", Build.HARDWARE)
            .put("os_version", Build.VERSION.RELEASE).put("sdk", Build.VERSION.SDK_INT).put("build", Build.DISPLAY)
            .put("security_patch", Build.VERSION.SECURITY_PATCH).put("bootloader", Build.BOOTLOADER)
            .put("kernel", System.getProperty("os.version").orEmpty())
            .put("agent_version", BuildInfo.version(context))
            .put("language", Locale.getDefault().toLanguageTag()).put("time_zone", TimeZone.getDefault().id)
            .put("uptime_hours", SystemClock.elapsedRealtime() / 3_600_000)
            .put("gms", Apps.installed(context, "com.google.android.gms"))
            .put("lost_mode", Store(context).lost.optBoolean("on"))
            .put("kiosk", context.getSystemService(android.app.ActivityManager::class.java)?.lockTaskModeState != 0)
        battery(out)
        val disk = StatFs(Environment.getDataDirectory().path)
        out.put("storage_total", gigabytes(disk.totalBytes)).put("storage_free", gigabytes(disk.availableBytes))
        val memory = android.app.ActivityManager.MemoryInfo()
        context.getSystemService(android.app.ActivityManager::class.java)?.getMemoryInfo(memory)
        out.put("ram_mb", memory.totalMem / 1_000_000)
        network(out)
        if (owner) identity(out)
        return out.put("security", security())
    }

    private fun gigabytes(bytes: Long) = Math.round(bytes / 100_000_000.0) / 10.0

    private fun battery(out: JSONObject) {
        val state = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return
        val level = state.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = state.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        if (level >= 0 && scale > 0) out.put("battery", level * 100 / scale)
        out.put("battery_charging", state.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0)
        out.put("battery_health", when (state.getIntExtra(BatteryManager.EXTRA_HEALTH, 0)) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "gut"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "zu heiß"
            BatteryManager.BATTERY_HEALTH_DEAD -> "defekt"
            BatteryManager.BATTERY_HEALTH_COLD -> "zu kalt"
            else -> ""
        })
    }

    private fun network(out: JSONObject) {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return
        val network = manager.activeNetwork ?: return
        val has = manager.getNetworkCapabilities(network)
        out.put("network", when {
            has == null -> ""
            has.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "VPN"
            has.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "WLAN"
            has.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "Mobilfunk"
            has.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "Kabel"
            else -> ""
        })
        manager.getLinkProperties(network)?.linkAddresses?.firstOrNull { it.address is Inet4Address }
            ?.let { out.put("ip", it.address.hostAddress) }
    }

    /** Kennungen gibt Android nur auf vollständig verwalteten Geräten heraus. */
    private fun identity(out: JSONObject) {
        runCatching { Build.getSerial() }.getOrNull()?.takeIf { it != Build.UNKNOWN }?.let { out.put("serial", it) }
        val phone = context.getSystemService(TelephonyManager::class.java) ?: return
        runCatching { phone.imei }.getOrNull()?.let { out.put("imei", it) }
        runCatching { phone.line1Number }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { out.put("phone", it) }
        out.put("carrier", phone.networkOperatorName.orEmpty()).put("sim_country", phone.simCountryIso.orEmpty())
    }

    private fun security(): JSONObject {
        val admin = Admin.component(context)
        val signs = rootSigns()
        val present = context.getSystemService(KeyguardManager::class.java)?.isDeviceSecure == true
        val sufficient = if (!Setup.manages(context)) present else runCatching {
            dpm.isActivePasswordSufficient && (owner || dpm.getParentProfileInstance(admin).isActivePasswordSufficient)
        }.getOrDefault(false)
        val consent = global("package_verifier_user_consent")
        return JSONObject()
            .put("PasscodePresent", present)
            .put("PasscodeCompliant", sufficient)
            .put("encrypted", dpm.storageEncryptionStatus in setOf(DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE,
                DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_DEFAULT_KEY, DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_PER_USER))
            .put("rooted", signs.isNotEmpty()).put("root_signs", signs.joinToString(", "))
            .put("play_protect", if (consent.isEmpty()) JSONObject.NULL else consent != "-1")
            .put("adb", global(Settings.Global.ADB_ENABLED) == "1")
            .put("developer", global(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED) == "1")
    }

    private fun global(name: String): String = runCatching { Settings.Global.getString(context.contentResolver, name) }.getOrNull().orEmpty()

    /** Einfache Anzeichen. Wer sein Gerät geschickt verändert, kann sie verbergen – das ist kein Beweis. */
    private fun rootSigns(): List<String> = buildList {
        for (path in listOf("/system/bin/su", "/system/xbin/su", "/sbin/su", "/su/bin/su", "/data/local/su", "/data/adb/magisk"))
            if (runCatching { File(path).exists() }.getOrDefault(false)) add(path)
        if (Build.TAGS?.contains("test-keys") == true) add("test-keys")
        for (name in listOf("com.topjohnwu.magisk", "me.weishu.kernelsu")) if (Apps.installed(context, name)) add(name)
    }
}
