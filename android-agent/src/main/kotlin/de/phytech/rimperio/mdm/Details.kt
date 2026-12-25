/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Details.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.21.00.00
 * Beschreibung: Alles, was Android über das Gerät verrät – für „Alle Daten“ im Web. Keine Inhalte, keine Kennwörter.
 */
package de.phytech.rimperio.mdm

import android.accounts.AccountManager
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.admin.DevicePolicyManager
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.net.ConnectivityManager
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.os.SystemClock
import android.os.UserManager
import android.os.storage.StorageManager
import android.provider.Settings
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.NetworkInterface
import java.time.Instant
import java.util.concurrent.TimeUnit

@SuppressLint("MissingPermission", "NewApi", "HardwareIds")
@Suppress("DEPRECATION")
class Details(private val context: Context) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val sections = JSONArray()

    /** Sammelt die Zeilen eines Abschnitts. Was ein Gerät nicht kennt oder nicht hergibt, fehlt einfach. */
    private class Rows {
        val list = JSONArray()
        fun add(name: String, value: Any?) {
            val text = when (value) { null -> ""; true -> "ja"; false -> "nein"; else -> value.toString() }.trim()
            if (text.isNotEmpty()) list.put(JSONArray().put(name).put(text.take(2000)))
        }
        fun ask(name: String, read: () -> Any?) = add(name, runCatching(read).getOrNull())
    }

    private fun section(title: String, fill: Rows.() -> Unit) {
        val rows = Rows()
        runCatching { rows.fill() }
        if (rows.list.length() > 0) sections.put(JSONObject().put("title", title).put("rows", rows.list))
    }

    fun collect(): JSONArray {
        system(); hardware(); battery(); storage(); network(); sims(); sensors(); cameras(); management(); software(); settings(); properties()
        return sections
    }

    private fun system() = section("System") {
        add("Hersteller", Build.MANUFACTURER); add("Marke", Build.BRAND); add("Modell", Build.MODEL); add("Produkt", Build.PRODUCT)
        add("Gerätename", Settings.Global.getString(context.contentResolver, "device_name"))
        add("Gerät", Build.DEVICE); add("Platine", Build.BOARD); add("Hardware", Build.HARDWARE)
        ask("Chip") { if (Build.VERSION.SDK_INT >= 31) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else null }
        add("Android", "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})"); add("Sicherheitsstand", Build.VERSION.SECURITY_PATCH)
        add("Build", Build.DISPLAY); add("Fingerabdruck des Systems", Build.FINGERPRINT); add("Gebaut", Instant.ofEpochMilli(Build.TIME))
        add("Bootloader", Build.BOOTLOADER); add("Funkmodul", Build.getRadioVersion()); add("Kernel", System.getProperty("os.version"))
        add("Gestartet", Instant.ofEpochMilli(System.currentTimeMillis() - SystemClock.elapsedRealtime()))
        add("Sprachen", context.resources.configuration.locales.toLanguageTags()); add("Zeitzone", java.util.TimeZone.getDefault().id)
        ask("Seriennummer") { Build.getSerial().takeIf { it != Build.UNKNOWN } }
    }

    private fun hardware() = section("Prozessor, Speicher, Bildschirm") {
        add("Kerne", Runtime.getRuntime().availableProcessors()); add("Befehlssätze", Build.SUPPORTED_ABIS.joinToString(", "))
        ask("Höchster Takt") {
            File("/sys/devices/system/cpu").listFiles { file -> file.name.matches(Regex("cpu\\d+")) }.orEmpty()
                .mapNotNull { runCatching { File(it, "cpufreq/cpuinfo_max_freq").readText().trim().toLong() / 1000 }.getOrNull() }
                .groupingBy { it }.eachCount().toSortedMap().entries.joinToString(", ") { "${it.value} × ${it.key} MHz" }
        }
        val memory = ActivityManager.MemoryInfo()
        context.getSystemService(ActivityManager::class.java)?.getMemoryInfo(memory)
        add("Arbeitsspeicher", "${size(memory.availMem)} von ${size(memory.totalMem)} frei"); add("Arbeitsspeicher knapp", memory.lowMemory)
        ask("Bildschirm") {
            val display = context.getSystemService(WindowManager::class.java).defaultDisplay
            val mode = display.mode
            "${mode.physicalWidth} × ${mode.physicalHeight}, ${context.resources.displayMetrics.densityDpi} dpi, " +
                display.supportedModes.map { Math.round(it.refreshRate) }.distinct().sorted().joinToString("/") + " Hz"
        }
        ask("Wärme") { if (Build.VERSION.SDK_INT >= 29) context.getSystemService(PowerManager::class.java).currentThermalStatus.let {
            listOf("normal", "leicht erhöht", "erhöht", "stark erhöht", "kritisch", "Notfall", "Abschaltung").getOrNull(it) } else null }
    }

    private fun battery() = section("Akku") {
        val state = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val manager = context.getSystemService(BatteryManager::class.java)
        if (state != null) {
            ask("Ladestand") { "${state.getIntExtra(BatteryManager.EXTRA_LEVEL, 0) * 100 / state.getIntExtra(BatteryManager.EXTRA_SCALE, 100)} %" }
            add("Lädt über", when (state.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)) {
                BatteryManager.BATTERY_PLUGGED_AC -> "Netzteil"; BatteryManager.BATTERY_PLUGGED_USB -> "USB"
                BatteryManager.BATTERY_PLUGGED_WIRELESS -> "kabellos"; else -> "lädt nicht" })
            state.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0).takeIf { it != 0 }?.let { add("Temperatur", "${it / 10.0} °C") }
            state.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0).takeIf { it > 0 }?.let { add("Spannung", "$it mV") }
            add("Technik", state.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY))
            state.getIntExtra("android.os.extra.CYCLE_COUNT", -1).takeIf { it > 0 }?.let { add("Ladezyklen", it) }
        }
        ask("Restladung") { manager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER).takeIf { it > 0 }?.let { "${it / 1000} mAh" } }
        ask("Strom") { manager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW).takeIf { it != 0 && it != Int.MIN_VALUE }?.let { "${it / 1000} mA" } }
        ask("Energiesparen") { context.getSystemService(PowerManager::class.java).isPowerSaveMode }
    }

    private fun storage() = section("Datenspeicher") {
        for ((name, path) in listOf("Daten" to "/data", "System" to "/system"))
            ask(name) { StatFs(path).let { "${size(it.availableBytes)} von ${size(it.totalBytes)} frei" } }
        for (volume in context.getSystemService(StorageManager::class.java).storageVolumes)
            add(volume.getDescription(context), listOfNotNull(volume.state, if (volume.isRemovable) "herausnehmbar" else null,
                if (volume.isPrimary) "Hauptspeicher" else null, volume.uuid).joinToString(", "))
    }

    private fun network() = section("Netzwerk") {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        ask("Aktive Verbindung") { manager.getNetworkCapabilities(manager.activeNetwork)?.toString() }
        ask("Getaktet") { manager.isActiveNetworkMetered }
        for (network in manager.allNetworks) {
            val link = manager.getLinkProperties(network) ?: continue
            val name = link.interfaceName ?: continue
            add("$name: Adressen", link.linkAddresses.joinToString("\n")); add("$name: DNS", link.dnsServers.joinToString("\n") { it.hostAddress.orEmpty() })
            add("$name: Gateway", link.routes.filter { it.isDefaultRoute }.mapNotNull { it.gateway?.hostAddress }.joinToString("\n"))
            add("$name: privater DNS", link.privateDnsServerName); add("$name: Proxy", link.httpProxy)
        }
        ask("Alle Schnittstellen") { NetworkInterface.getNetworkInterfaces().asSequence().filter { it.isUp }.joinToString(", ") { it.name } }
        val wifi = context.getSystemService(WifiManager::class.java)
        ask("WLAN eingeschaltet") { wifi.isWifiEnabled }
        ask("WLAN") { wifi.connectionInfo.takeIf { it.networkId != -1 }?.let { "${it.ssid}, ${it.linkSpeed} Mbit/s, ${it.frequency} MHz, ${it.rssi} dBm" } }
        ask("WLAN-MAC") { if (dpm.isDeviceOwnerApp(context.packageName)) dpm.getWifiMacAddress(Admin.component(context)) else null }
    }

    private fun sims() = section("Mobilfunk") {
        val phone = context.getSystemService(TelephonyManager::class.java)
        ask("Netz") { phone.networkOperatorName }; ask("Netzkennung") { phone.networkOperator }; ask("Roaming") { phone.isNetworkRoaming }
        ask("SIM-Plätze") { if (Build.VERSION.SDK_INT >= 30) phone.activeModemCount else phone.phoneCount }
        for (slot in 0..1) ask("IMEI ${slot + 1}") { phone.getImei(slot) }
        for (sim in runCatching { context.getSystemService(SubscriptionManager::class.java).activeSubscriptionInfoList }.getOrNull().orEmpty())
            add("SIM ${sim.simSlotIndex + 1}", listOfNotNull(sim.displayName, sim.carrierName, sim.countryIso, sim.number,
                if (sim.isEmbedded) "eSIM" else null).map { it.toString() }.filter { it.isNotEmpty() }.distinct().joinToString(", "))
    }

    private fun sensors() = section("Sensoren") {
        for (sensor in context.getSystemService(SensorManager::class.java).getSensorList(Sensor.TYPE_ALL))
            add(sensor.name, "${sensor.stringType.removePrefix("android.sensor.")}, ${sensor.vendor}")
    }

    private fun cameras() = section("Kameras") {
        val manager = context.getSystemService(CameraManager::class.java)
        for (id in manager.cameraIdList) ask("Kamera $id") {
            val about = manager.getCameraCharacteristics(id)
            val pixels = about.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
            listOfNotNull(when (about.get(CameraCharacteristics.LENS_FACING)) {
                CameraCharacteristics.LENS_FACING_FRONT -> "vorne"; CameraCharacteristics.LENS_FACING_BACK -> "hinten"; else -> "extern" },
                pixels?.let { "%.1f Megapixel".format(java.util.Locale.GERMAN, it.width * it.height / 1e6) },
                about.get(CameraCharacteristics.LENS_INFO_AVAILABLE_APERTURES)?.joinToString("/") { "f/$it" }).joinToString(", ")
        }
    }

    private fun management() = section("Verwaltung und Zugriffe") {
        val resolver = context.contentResolver
        ask("Vollständig verwaltet") { dpm.isDeviceOwnerApp(context.packageName) }
        ask("Geräteadministratoren") { dpm.activeAdmins?.joinToString("\n") { it.flattenToShortString() } }
        ask("Einschränkungen") { context.getSystemService(UserManager::class.java).userRestrictions.let { found ->
            found.keySet().filter { key -> found.getBoolean(key) }.sorted().joinToString("\n") } }
        ask("Konten") { AccountManager.get(context).accounts.joinToString("\n") { "${it.name} (${it.type})" } }
        ask("Bedienungshilfen") { Settings.Secure.getString(resolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)?.replace(':', '\n') }
        ask("Lesen Benachrichtigungen mit") { Settings.Secure.getString(resolver, "enabled_notification_listeners")?.replace(':', '\n') }
        ask("Tastaturen") { context.getSystemService(InputMethodManager::class.java).enabledInputMethodList.joinToString("\n") { it.id } }
        ask("Startbildschirm") { context.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)?.activityInfo?.packageName }
        ask("Zusätzliche Zertifizierungsstellen") { dpm.getInstalledCaCerts(Admin.component(context)).size }
        ask("Code zuletzt falsch eingegeben") { dpm.currentFailedPasswordAttempts }
    }

    private fun software() {
        section("Fähigkeiten") { for (item in context.packageManager.systemAvailableFeatures.sortedBy { it.name.orEmpty() })
            item.name?.let { add(it, if (item.version > 0) "Fassung ${item.version}" else "vorhanden") } }
        section("Gemeinsame Bibliotheken") { ask("Bibliotheken") { context.packageManager.systemSharedLibraryNames?.sorted()?.joinToString("\n") } }
    }

    private fun settings() {
        for ((title, uri) in listOf("Einstellungen: Gerät (global)" to Settings.Global.CONTENT_URI, "Einstellungen: sicher (secure)" to Settings.Secure.CONTENT_URI,
            "Einstellungen: Bedienung (system)" to Settings.System.CONTENT_URI)) section(title) {
            context.contentResolver.query(uri, arrayOf("name", "value"), null as android.os.Bundle?, null)?.use { cursor ->
                val found = sortedMapOf<String, String>()
                while (cursor.moveToNext()) cursor.getString(0)?.let { found[it] = cursor.getString(1).orEmpty() }
                for ((name, value) in found) if (!secret(name)) add(name, value)
            }
        }
    }

    private fun properties() = section("Systemwerte (getprop)") {
        val process = ProcessBuilder("getprop").redirectErrorStream(true).start()
        try {
            val lines = process.inputStream.bufferedReader().readLines()
            process.waitFor(10, TimeUnit.SECONDS)
            for (line in lines) PROPERTY.matchEntire(line)?.let { (name, value) -> if (!secret(name)) add(name, value) }
        } finally {
            process.destroy()
        }
    }

    private operator fun MatchResult.component1() = groupValues[1]
    private operator fun MatchResult.component2() = groupValues[2]

    companion object {
        private val PROPERTY = Regex("""\[(.+?)]: \[(.*)]""")
        private val SECRET = Regex("passw|passphrase|token|secret|credential|private_key|_psk", RegexOption.IGNORE_CASE)

        /** Hersteller legen in den Einstellungen mitunter Zugangsdaten ab. Die haben auf dem Server nichts verloren. */
        fun secret(name: String) = SECRET.containsMatchIn(name)

        private fun size(bytes: Long) = "%.1f GB".format(java.util.Locale.GERMAN, bytes / 1e9)
    }
}
