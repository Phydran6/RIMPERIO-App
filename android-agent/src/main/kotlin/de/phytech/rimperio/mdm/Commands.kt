/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Commands.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.22.30.00
 * Beschreibung: Befehle des Servers: sperren, Code, Verloren-Modus, Standort, Nachricht, Zurücksetzen.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import org.json.JSONObject
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Ergebnis eines Befehls. [after] läuft erst, wenn der Server das Ergebnis hat – danach ist das Gerät vielleicht weg. */
class Outcome(val result: JSONObject? = null, val error: String = "", val after: (() -> Unit)? = null)

class Commands(private val context: Context, private val store: Store) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)
    private val owner = Setup.owner(context)
    private val managed = Setup.manages(context)

    fun run(kind: String, values: JSONObject): Outcome = try {
        store.log("Befehl: $kind")
        execute(kind, values)
    } catch (error: Problem) {
        Outcome(error = error.message.orEmpty())
    } catch (error: Exception) {
        Outcome(error = "${error.javaClass.simpleName}: ${error.message.orEmpty().take(200)}")
    }

    private fun execute(kind: String, values: JSONObject): Outcome {
        when (kind) {
            "lock" -> {
                val text = listOf(values.optString("message"), values.optString("phone")).filter { it.isNotEmpty() }.joinToString(" · ")
                if (owner && text.isNotEmpty()) {
                    dpm.setDeviceOwnerLockScreenInfo(admin, text)
                    store.putJson(Loop.LOCK_TEXT, JSONObject().put("on", true))
                }
                if (!managed && !dpm.isAdminActive(Locker.component(context)))
                    throw Problem("Am Gerät fehlt die Freigabe „Bildschirm sperren“ – bitte in MDM RIMPERIO einschalten")
                (if (owner || !managed) dpm else dpm.getParentProfileInstance(admin)).lockNow()
            }
            "clear_passcode" -> passcode(values.optString("passcode"))
            "lost_on" -> {
                requireOwner()
                Lost.enter(context, values.optString("message"), values.optString("phone"))
            }
            "lost_off" -> Lost.leave(context)
            "lost_sound" -> sound()
            "locate" -> {
                if (managed) requireOwner() else if (!Access.location(context))
                    throw Problem("Am Gerät fehlt die Freigabe „Standort“ – bitte in MDM RIMPERIO einschalten")
                return Outcome(locate())
            }
            "message" -> Notify.message(context, store.org.ifEmpty { "Verwaltung" }, values.optString("message"))
            "restart" -> {
                requireOwner()
                if (inCall()) throw Problem("Es läuft gerade ein Gespräch")
                return Outcome(after = { dpm.reboot(admin) })
            }
            "wipe" -> {
                requireOwner()
                val more = values.optBoolean("external_storage")
                val frp = values.optBoolean("keep_frp", true)
                return Outcome(after = { wipe(context, more, frp) })
            }
            "unenroll" -> return Outcome(after = { Leaving.leave(context) })
            "logs" -> return Outcome(JSONObject().put("text", store.logText()))
            "sync", "refresh" -> Unit
            else -> throw Problem("Diese Fassung der App kennt den Befehl nicht")
        }
        return Outcome()
    }

    private fun inCall(): Boolean {
        if (context.checkSelfPermission(android.Manifest.permission.READ_PHONE_STATE) != android.content.pm.PackageManager.PERMISSION_GRANTED) return false
        return context.getSystemService(android.telecom.TelecomManager::class.java)?.isInCall == true
    }

    private fun requireOwner() {
        if (!owner) throw Problem("Geht nur auf vollständig verwalteten Geräten")
    }

    private fun passcode(code: String) {
        val token = store.resetToken
        if (token == null || !dpm.isResetPasswordTokenActive(admin))
            throw Problem("Noch nicht bereit: Das Gerät muss nach der Einrichtung einmal mit dem alten Code entsperrt worden sein")
        if (!dpm.resetPasswordWithToken(admin, code, token, 0))
            throw Problem("Android lehnt den Code ab – er erfüllt die Vorgabe nicht oder er ist gesperrt")
        dpm.lockNow()
    }

    /** Zwei Minuten so laut wie möglich – auch wenn das Gerät stumm ist. */
    private fun sound() {
        val audio = context.getSystemService(AudioManager::class.java)
        audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        val player = MediaPlayer()
        player.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
        player.setDataSource(context, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE) ?: throw Problem("Das Gerät hat keinen Alarmton"))
        player.isLooping = true
        player.prepare()
        player.start()
        val stop = { runCatching { player.stop() }; player.release() }
        // Ohne Verwaltungsrechte friert Android die App ein, sobald der Auftrag endet – dann hörte der Ton nie auf.
        if (managed) Handler(Looper.getMainLooper()).postDelayed(stop, 120_000)
        else try { Thread.sleep(120_000) } finally { stop() }
    }

    @SuppressLint("MissingPermission")
    private fun locate(): JSONObject {
        val manager = context.getSystemService(LocationManager::class.java)
        if (owner && Build.VERSION.SDK_INT >= 30 && !manager.isLocationEnabled) dpm.setLocationEnabled(admin, true)
        val sources = manager.getProviders(true).filter { it != LocationManager.PASSIVE_PROVIDER }
        if (sources.isEmpty()) throw Problem("Der Standort ist ausgeschaltet")
        var best: Location? = null
        val latch = CountDownLatch(1)
        val thread = HandlerThread("standort").apply { start() }
        val listener = object : android.location.LocationListener {
            override fun onLocationChanged(location: Location) {
                if (best == null || location.accuracy < best!!.accuracy) best = location
                if (location.accuracy <= 30) latch.countDown()
            }
            @Deprecated("Vor Android 10 nötig") override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) = Unit
            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) = Unit
        }
        try {
            for (source in sources) manager.requestLocationUpdates(source, 1000, 0f, listener, thread.looper)
            latch.await(45, TimeUnit.SECONDS)
        } finally {
            manager.removeUpdates(listener)
            thread.quitSafely()
        }
        val found = best ?: sources.mapNotNull { manager.getLastKnownLocation(it) }.maxByOrNull { it.time }
            ?: throw Problem("Das Gerät kennt seinen Standort gerade nicht")
        return JSONObject().put("lat", found.latitude).put("lon", found.longitude).put("accuracy", found.accuracy.toDouble())
            .put("at", Instant.ofEpochMilli(found.time).toString().take(19) + "Z")
    }

    companion object {
        fun wipe(context: Context, external: Boolean, liftProtection: Boolean) {
            val dpm = context.getSystemService(DevicePolicyManager::class.java)
            Store(context).putJson("wipe", JSONObject().put("external", external).put("lift", liftProtection))
            var flags = 0
            if (external) flags = flags or DevicePolicyManager.WIPE_EXTERNAL_STORAGE
            if (liftProtection) flags = flags or DevicePolicyManager.WIPE_RESET_PROTECTION_DATA
            // „Zurücksetzen verbieten“ gilt auch für die Verwaltung.
            runCatching { dpm.clearUserRestriction(Admin.component(context), android.os.UserManager.DISALLOW_FACTORY_RESET) }
            if (Build.VERSION.SDK_INT >= 34) dpm.wipeDevice(flags) else dpm.wipeData(flags)
        }
    }
}
