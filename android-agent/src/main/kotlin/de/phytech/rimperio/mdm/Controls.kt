/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Controls.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.00.00
 * Beschreibung: Einstellungen des Handys aus der Ferne: umstellen, was der Server vorgibt, und melden, was gerade gilt.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.NotificationManager
import android.app.UiModeManager
import android.app.admin.DevicePolicyManager
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Resources
import android.location.LocationManager
import android.media.AudioManager
import android.media.RingtoneManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import android.telephony.TelephonyManager
import android.view.inputmethod.InputMethodManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.UnknownHostException
import java.util.TimeZone
import javax.net.ssl.SSLException
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** Am Handy fehlt eine Freigabe. [name] heißt wie auf dem Server (mdm/controls.py, GRANTS). */
class Need(val name: String) : Exception("need:$name")

/**
 * Der Server nennt unter „controls“ zweierlei: „read“ – Werte aus Androids Tabellen, die er wissen will – und „set“ – was umzustellen
 * ist. Ein Punkt bringt entweder fertige Werte mit („write“: Bereich, Name, Wert) oder einen „value“, den diese App selbst umsetzt.
 *
 * Umgestellt wird einmal je „stamp“; danach darf die Person es wieder ändern. Nur mit „hold“ holt die App den Wert zurück.
 */
@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
class Controls(private val context: Context, private val store: Store = Store(context)) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)
    private val owner = Setup.owner(context)
    private val secure = Access.secure(context)
    private val resolver = context.contentResolver
    private val audio by lazy { context.getSystemService(AudioManager::class.java) }
    private val quiet by lazy { context.getSystemService(NotificationManager::class.java) }
    private val look by lazy { context.getSystemService(UiModeManager::class.java) }
    private val bluetooth by lazy { context.getSystemService(BluetoothManager::class.java)?.adapter }
    private val wifi by lazy { context.applicationContext.getSystemService(WifiManager::class.java) }

    // --- Umstellen ------------------------------------------------------------------------------------
    private var moved = false

    /**
     * [guard]: nur nachsehen, ob Festgehaltenes noch gilt. Was nicht geklappt hat, bleibt dann liegen: Jeder Versuch ändert womöglich
     * etwas und riefe sonst gleich den nächsten hervor. Rückgabe: true = es war etwas umzustellen.
     */
    fun step(guard: Boolean = false): Boolean {
        val before = store.json(DONE)
        val now = JSONObject()
        moved = false
        for (step in steps(store)) {
            val key = step.getString("key")
            val old = before.optJSONObject(key)?.takeIf { it.optString("stamp") == step.optString("stamp") }
            val last = old?.optString("error")
            val due = when {
                last == "" -> step.optBoolean("hold")
                guard -> false
                last == null || last.startsWith("need:") -> true
                else -> abs(System.currentTimeMillis() - old.optLong("at")) > PAUSE
            }
            if (!due) {
                if (old != null) now.put(key, old)
                continue
            }
            val error = attempt(step, settled = last == "")
            if (last != error) store.log("${step.optString("title")}: ${error.ifEmpty { step.optString("text") }}")
            now.put(key, JSONObject().put("stamp", step.optString("stamp")).put("error", error).apply { if (error.isNotEmpty()) put("at", System.currentTimeMillis()) })
        }
        if (now.toString() != before.toString()) store.putJson(DONE, now)
        Notify.grants(context, now.keyList().map { now.getJSONObject(it).optString("error") }.filter { it.startsWith("need:") }.map { it.substring(5) }.distinct())
        return moved
    }

    /** [settled]: Es galt schon. Was sich nicht nachlesen lässt, bleibt dann, wie es ist. */
    private fun attempt(step: JSONObject, settled: Boolean): String = try {
        val rows = step.optJSONArray("write")
        if (rows != null) {
            val all = (0 until rows.length()).map { rows.getJSONArray(it).strings() }
            val open = all.filter { (where, name, value) -> runCatching { !equal(read(where, name), value) }.getOrDefault(!settled) }
            if (open.isNotEmpty()) {
                moved = true
                all.firstOrNull { it[1] == "private_dns_specifier" && it[2].isNotEmpty() }?.let { answers(it[2]) }
            }
            for ((where, name, value) in open) put(where, name, value)
        } else step.getString("key").let { key ->
            if (!same(key, step.getString("value"))) {
                moved = true
                change(key, step.getString("value"))
            }
        }
        ""
    } catch (error: Need) {
        error.message.orEmpty()
    } catch (error: Problem) {
        error.message.orEmpty()
    } catch (error: SecurityException) {
        "Android erlaubt das hier nicht: ${error.message.orEmpty().take(160)}"
    } catch (error: Exception) {
        "${error.javaClass.simpleName}: ${error.message.orEmpty().take(160)}"
    }

    // --- Androids Tabellen ------------------------------------------------------------------------------
    /** null = nichts gespeichert. Manche Werte zeigt Android keiner App – dann [SecurityException]. */
    private fun read(where: String, name: String): String? = when (where) {
        "system" -> Settings.System.getString(resolver, name)
        "secure" -> Settings.Secure.getString(resolver, name)
        else -> Settings.Global.getString(resolver, name)
    }

    private fun put(where: String, name: String, value: String) {
        if (FORBIDDEN.containsMatchIn(name)) throw Problem("Das ändert nur die Person selbst, am Handy.")
        try {
            write(where, name, value)
        } catch (error: IllegalArgumentException) {
            throw Problem("Diesen Wert gibt Android nicht für Apps frei.")
        }
        val now = runCatching { read(where, name) }.getOrElse { return }            // nicht lesbar: Dann muss es so genügen
        if (!equal(now, value)) throw Problem("Das Handy hat den Wert nicht angenommen.")
    }

    /** Auf dem ersten Weg, der hier offensteht. */
    private fun write(where: String, name: String, value: String) {
        when {
            where == "system" && (secure || Settings.System.canWrite(context)) -> Settings.System.putString(resolver, name, value)
            where == "secure" && secure -> Settings.Secure.putString(resolver, name, value)
            where == "global" && secure -> Settings.Global.putString(resolver, name, value)
            owner && "$where/$name" in OWNER -> when (where) {
                "system" -> dpm.setSystemSetting(admin, name, value)
                "secure" -> dpm.setSecureSetting(admin, name, value)
                else -> dpm.setGlobalSetting(admin, name, value)
            }
            else -> throw Need(if (where == "system") "write" else "secure")
        }
    }

    private fun equal(have: String?, want: String): Boolean {
        if (have == want) return true
        val (a, b) = (have?.toFloatOrNull() ?: return false) to (want.toFloatOrNull() ?: return false)
        return abs(a - b) < 0.001f
    }

    /** Antwortet dort ein DNS-Server mit gültigem Zertifikat? Sonst fände das Handy danach keine Adresse mehr – auch nicht die von RIMPERIO. */
    private fun answers(host: String) {
        try {
            val line = Socket()
            line.connect(InetSocketAddress(host, 853), 10_000)
            line.soTimeout = 10_000
            ((SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(line, host, 853, true) as SSLSocket).use { safe ->
                safe.sslParameters = safe.sslParameters.apply { endpointIdentificationAlgorithm = "HTTPS" }
                safe.startHandshake()
            }
        } catch (_: UnknownHostException) {
            throw Problem("Den Server $host gibt es nicht.")
        } catch (_: SSLException) {
            throw Problem("$host hat kein gültiges Zertifikat für DNS über TLS.")
        } catch (_: IOException) {
            throw Problem("$host antwortet nicht. Der Filter braucht einen Server für DNS über TLS (Port 853).")
        }
    }

    // --- Was diese App selbst umsetzt ----------------------------------------------------------------------
    /** Heutiger Wert; null = gibt es auf diesem Handy nicht. */
    private fun own(key: String): Any? = when (key) {
        "brightness" -> Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS, -1).takeIf { it >= 0 }?.let { Slider.percent(it, dimmest, brightest) }
        "dark_mode" -> when (look.nightMode) { UiModeManager.MODE_NIGHT_NO -> "off"; UiModeManager.MODE_NIGHT_YES -> "on"; else -> "auto" }
        // „Bitte nicht stören“ meldet Android hier als stumm. Der eigene Eintrag in der Tabelle sagt, was wirklich eingestellt ist.
        "ringer" -> when (Settings.Global.getInt(resolver, Settings.Global.MODE_RINGER, audio.ringerMode)) { AudioManager.RINGER_MODE_SILENT -> "silent"; AudioManager.RINGER_MODE_VIBRATE -> "vibrate"; else -> "normal" }
        "dnd" -> QUIET.entries.firstOrNull { it.value == quiet.currentInterruptionFilter }?.key ?: "off"
        in STREAMS -> STREAMS.getValue(key).let { stream -> audio.getStreamVolume(stream).let { ((it - low(stream)) * 100f / (high(stream) - low(stream)).coerceAtLeast(1)).roundToInt() } }
        in TONES -> RingtoneManager.getActualDefaultRingtoneUri(context, TONES.getValue(key))?.let { plain(it) } ?: SILENT
        "wifi" -> wifi?.let { word(it.isWifiEnabled) }
        "bluetooth" -> bluetooth?.let { word(it.state == BluetoothAdapter.STATE_ON || it.state == BluetoothAdapter.STATE_TURNING_ON) }
        "location" -> word(context.getSystemService(LocationManager::class.java).isLocationEnabled)
        "time_zone" -> TimeZone.getDefault().id
        "keyboard" -> Settings.Secure.getString(resolver, Settings.Secure.DEFAULT_INPUT_METHOD).orEmpty()
        else -> null
    }

    private fun same(key: String, value: String): Boolean = when (key) {
        in STREAMS -> STREAMS.getValue(key).let { audio.getStreamVolume(it) == index(it, value.toInt()) }
        "brightness" -> Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS_MODE, 0) == 0 &&
            Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS, -1) == Slider.value(value.toInt(), dimmest, brightest)
        else -> own(key)?.toString() == value
    }

    private fun change(key: String, value: String) {
        val on = value == "on"
        when (key) {
            "brightness" -> {
                write("system", Settings.System.SCREEN_BRIGHTNESS_MODE, "0")
                write("system", Settings.System.SCREEN_BRIGHTNESS, Slider.value(value.toInt(), dimmest, brightest).toString())
            }
            "dark_mode" -> night(when (value) { "on" -> UiModeManager.MODE_NIGHT_YES; "auto" -> UiModeManager.MODE_NIGHT_AUTO; else -> UiModeManager.MODE_NIGHT_NO })
            "ringer" -> undisturbed {
                if (value == "silent") audio.ringerMode = AudioManager.RINGER_MODE_NORMAL       // von „vibrieren“ aus bliebe es sonst dabei
                audio.ringerMode = when (value) { "silent" -> AudioManager.RINGER_MODE_SILENT; "vibrate" -> AudioManager.RINGER_MODE_VIBRATE; else -> AudioManager.RINGER_MODE_NORMAL }
            }
            "dnd" -> {
                if (!quiet.isNotificationPolicyAccessGranted) throw Need("dnd")
                quiet.setInterruptionFilter(QUIET.getValue(value))
            }
            in STREAMS -> undisturbed { volume(key, value.toInt()) }
            in TONES -> {
                if (!secure && !Settings.System.canWrite(context)) throw Need("write")
                RingtoneManager.setActualDefaultRingtoneUri(context, TONES.getValue(key), if (value == SILENT) null else Uri.parse(value))
            }
            "wifi" -> {
                if (!on && !mobile()) throw Problem("Ohne WLAN hätte das Handy kein Internet mehr und wäre nicht zu erreichen.")
                if (!owner && Build.VERSION.SDK_INT >= 29 || !wifi.setWifiEnabled(on)) throw Problem("Android lässt das nur bei voller Verwaltung zu.")
            }
            "bluetooth" -> radio(on)
            "location" -> when {
                owner && Build.VERSION.SDK_INT >= 30 -> dpm.setLocationEnabled(admin, on)
                else -> write("secure", Settings.Secure.LOCATION_MODE, if (on) "3" else "0")
            }
            "time_zone" -> zone(value)
            "keyboard" -> {
                if (keyboards().none { it.first == value }) throw Problem("Diese Tastatur ist am Handy nicht eingeschaltet.")
                write("secure", Settings.Secure.DEFAULT_INPUT_METHOD, value)
            }
            else -> throw Problem("Diese Fassung der App kennt die Einstellung noch nicht.")
        }
        // Manches stellt Android erst einen Augenblick später um.
        if (!within(if (key == "bluetooth" || key == "wifi") 6000 else 2500) { same(key, value) }) throw Problem(when (key) {
            in STREAMS -> "Das Handy hat die Lautstärke nicht übernommen. Vielleicht ist es stumm gestellt."
            "dnd" -> "„Bitte nicht stören“ lässt sich gerade nicht umstellen. Vielleicht hat es die Person am Handy selbst eingeschaltet."
            else -> "Das Handy hat den Wert nicht angenommen."
        })
    }

    private fun word(on: Boolean) = if (on) "on" else "off"

    /** Stumm und wieder laut gehört für Android zu „Bitte nicht stören“. */
    private fun undisturbed(work: () -> Unit) = try { work() } catch (error: SecurityException) { if (quiet.isNotificationPolicyAccessGranted) throw error else throw Need("dnd") }

    /** Viele Handys haben für Klingeln und Benachrichtigungen nur einen Regler. Ist beides vorgegeben, gilt der Wert fürs Klingeln. */
    private fun volume(key: String, percent: Int) {
        if (audio.isVolumeFixed) throw Problem("Dieses Gerät hat keine einstellbare Lautstärke.")
        val stream = STREAMS.getValue(key)
        val ring = audio.getStreamVolume(AudioManager.STREAM_RING)
        audio.setStreamVolume(stream, index(stream, percent), 0)
        if (key != "volume_notification" || audio.getStreamVolume(AudioManager.STREAM_RING) == ring || steps(store).none { it.getString("key") == "volume_ring" }) return
        audio.setStreamVolume(AudioManager.STREAM_RING, ring, 0)
        throw Problem("Dieses Handy hat für Klingeln und Benachrichtigungen nur einen Regler.")
    }

    @SuppressLint("WrongConstant")          // 0 = ohne Zusatzwunsch
    private fun night(mode: Int) {
        runCatching { look.nightMode = mode }                       // übergeht Android wortlos, wenn der Hersteller es sperrt
        if (within(500) { look.nightMode == mode }) return
        if (!secure) throw Need("secure")
        Settings.Secure.putInt(resolver, "ui_night_mode", mode)
        // Den gespeicherten Wert liest Android erst, wenn der Auto-Modus endet – also kurz an und wieder aus.
        look.enableCarMode(0)
        look.disableCarMode(0)
    }

    private fun radio(on: Boolean) {
        val adapter = bluetooth ?: throw Problem("Dieses Gerät hat kein Bluetooth.")
        if (Build.VERSION.SDK_INT >= 31 && context.checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            if (!owner) throw Need("bluetooth")
            dpm.setPermissionGrantState(admin, context.packageName, android.Manifest.permission.BLUETOOTH_CONNECT, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
        }
        if (!(if (on) adapter.enable() else adapter.disable())) throw Problem("Android lässt das nur bei voller Verwaltung zu.")
    }

    private fun mobile(): Boolean = context.getSystemService(TelephonyManager::class.java)
        ?.let { it.simState == TelephonyManager.SIM_STATE_READY && runCatching { it.isDataEnabled }.getOrDefault(false) } == true

    private fun zone(value: String) {
        if (!owner) throw Need("owner")
        if (value !in TimeZone.getAvailableIDs()) throw Problem("Die Zeitzone „$value“ gibt es nicht.")
        if (Build.VERSION.SDK_INT >= 30) dpm.setAutoTimeZoneEnabled(admin, false) else dpm.setGlobalSetting(admin, Settings.Global.AUTO_TIME_ZONE, "0")
        dpm.setTimeZone(admin, value)
    }

    private fun low(stream: Int) = audio.getStreamMinVolume(stream)
    private fun high(stream: Int) = audio.getStreamMaxVolume(stream)
    private fun index(stream: Int, percent: Int) = low(stream) + ((high(stream) - low(stream)) * percent / 100f).roundToInt()

    private val dimmest get() = system("config_screenBrightnessSettingMinimum", 1)
    private val brightest get() = system("config_screenBrightnessSettingMaximum", 255)

    @SuppressLint("DiscouragedApi")
    private fun system(name: String, other: Int): Int = Resources.getSystem().run { getIdentifier(name, "integer", "android").let { if (it == 0) other else getInteger(it) } }

    private fun within(millis: Long, check: () -> Boolean): Boolean {
        val end = System.currentTimeMillis() + millis
        while (!check()) if (System.currentTimeMillis() > end) return false else Thread.sleep(50)
        return true
    }

    // --- Auswahl, die nur das Handy kennt --------------------------------------------------------------------
    /** Ohne die Zusätze, die Android je nach Weg anhängt – sonst fände sich derselbe Ton nicht wieder. */
    private fun plain(tone: Uri): String = "${tone.scheme}://${tone.authority.orEmpty().substringAfter('@')}${tone.path.orEmpty()}"

    private fun tones(key: String): JSONArray {
        val manager = RingtoneManager(context).apply { setType(TONES.getValue(key)) }
        val found = linkedMapOf(SILENT to "Kein Ton")
        manager.cursor.use { while (it.moveToNext() && found.size < 250) found[plain(manager.getRingtoneUri(it.position))] = it.getString(RingtoneManager.TITLE_COLUMN_INDEX) }
        val now = RingtoneManager.getActualDefaultRingtoneUri(context, TONES.getValue(key))
        if (now != null && plain(now) !in found) found[plain(now)] = RingtoneManager.getRingtone(context, now)?.getTitle(context) ?: "Eigener Ton"
        return JSONArray(found.map { (value, title) -> JSONArray().put(value).put(title) })
    }

    private fun keyboards(): List<Pair<String, String>> = context.getSystemService(InputMethodManager::class.java).enabledInputMethodList
        .map { it.id to it.loadLabel(context.packageManager).toString() }

    private fun choices(): JSONObject {
        val kept = lists?.takeIf { System.currentTimeMillis() - it.first < 3_600_000 }?.second ?: JSONObject().also { out ->
            for (key in TONES.keys) runCatching { out.put(key, tones(key)) }.onFailure { store.log("Töne: $it") }
            lists = System.currentTimeMillis() to out
        }
        return JSONObject(kept.toString()).put("keyboard", JSONArray(keyboards().map { JSONArray().put(it.first).put(it.second) }))
    }

    // --- Melden ----------------------------------------------------------------------------------------------
    /** null = Der Server fragt nicht danach: Er ist älter, oder das Handy gehört der Person selbst. */
    fun report(): JSONObject? {
        val rules = store.policy.optJSONObject("controls") ?: return null
        val raw = JSONObject()
        for (entry in rules.optJSONArray("read").strings()) runCatching { raw.put(entry, read(entry.substringBefore('/'), entry.substringAfter('/')) ?: JSONObject.NULL) }
        val wanted = steps(store).filter { it.has("value") }.associate { it.getString("key") to it.getString("value") }
        val own = JSONObject()
        for (key in KEYS) runCatching {
            // 55 % heißt am Handy Stufe 4 von 7. Steht der Regler dort, gilt der Wunsch als erfüllt.
            val value = wanted[key]?.takeIf { same(key, it) } ?: own(key)
            own.put(key, value ?: JSONObject.NULL)
        }
        return JSONObject().put("raw", raw).put("own", own).put("access", Access.state(context)).put("choices", choices()).put("done", store.json(DONE))
    }

    companion object {
        private const val DONE = "controls_done"
        /** So lange (ms) wartet die App nach einem Fehler, bevor sie es von selbst wieder versucht. */
        private const val PAUSE = 10 * 60_000L
        const val SILENT = "silent"
        private val STREAMS = mapOf("volume_ring" to AudioManager.STREAM_RING, "volume_notification" to AudioManager.STREAM_NOTIFICATION,
            "volume_media" to AudioManager.STREAM_MUSIC, "volume_alarm" to AudioManager.STREAM_ALARM, "volume_call" to AudioManager.STREAM_VOICE_CALL)
        private val TONES = mapOf("ringtone" to RingtoneManager.TYPE_RINGTONE, "notification_sound" to RingtoneManager.TYPE_NOTIFICATION, "alarm_sound" to RingtoneManager.TYPE_ALARM)
        private val QUIET = mapOf("off" to NotificationManager.INTERRUPTION_FILTER_ALL, "priority" to NotificationManager.INTERRUPTION_FILTER_PRIORITY,
            "alarms" to NotificationManager.INTERRUPTION_FILTER_ALARMS, "none" to NotificationManager.INTERRUPTION_FILTER_NONE)
        val KEYS = listOf("brightness", "dark_mode", "ringer", "dnd") + STREAMS.keys + TONES.keys + listOf("wifi", "bluetooth", "location", "time_zone", "keyboard")
        /** Diese Werte setzt eine volle Verwaltung auch ohne erweiterte Freigabe (Liste von Android; Server: OWNER_RAW). */
        private val OWNER = setOf("system/screen_brightness_mode", "system/screen_brightness", "system/screen_off_timeout", "global/adb_enabled", "global/auto_time",
            "global/auto_time_zone", "global/stay_on_while_plugged_in", "global/private_dns_mode", "global/private_dns_specifier", "secure/default_input_method")
        /** Damit ließe sich heimlich mitlesen oder der Schutz des Handys abschalten. Dieselbe Liste hat der Server (mdm/controls.py). */
        val FORBIDDEN = Regex("accessibility_(enabled|button|shortcut|qs)|enabled_accessibility|enabled_notification|notification_(listener|assistant)|" +
            "assistant|voice_(interaction|recognition)|autofill_service|credential|_default_application|input_method|" +
            "install_non_market|package_verif|verifier|unknown_sources|android_id|bluetooth_address|device_provisioned|" +
            "user_setup_complete|hidden_api|trust_agent|lock_pattern|lockscreen\\.|always_on_vpn|mock_location|" +
            "(?<!show_)passw|passphrase|token|secret|private_key|_psk", RegexOption.IGNORE_CASE)
        @Volatile private var lists: Pair<Long, JSONObject>? = null

        fun steps(store: Store): List<JSONObject> = store.policy.optJSONObject("controls")?.optJSONArray("set").objects()

        /** Fehlertext eines Punkts; "" = gilt oder wartet noch. */
        fun trouble(store: Store, key: String): String = store.json(DONE).optJSONObject(key)?.optString("error").orEmpty()

        fun holding(store: Store) = steps(store).any { it.optBoolean("hold") }
    }
}

/** Der Helligkeitsregler rechnet wie Androids Einstellungen: unten fein, oben grob (Hybrid Log-Gamma). */
object Slider {
    private const val R = 0.5f
    private const val A = 0.17883277f
    private const val B = 0.28466892f
    private const val C = 0.55991073f

    fun value(percent: Int, low: Int, high: Int): Int {
        val at = percent.coerceIn(0, 100) / 100f
        val light = if (at <= R) (at / R) * (at / R) else exp((at - C) / A) + B
        return (low + (high - low) * light / 12).roundToInt()
    }

    fun percent(value: Int, low: Int, high: Int): Int {
        val light = ((value - low).toFloat() / (high - low).coerceAtLeast(1)).coerceIn(0f, 1f) * 12
        return ((if (light <= 1f) sqrt(light) * R else A * ln(light - B) + C) * 100).roundToInt()
    }
}
