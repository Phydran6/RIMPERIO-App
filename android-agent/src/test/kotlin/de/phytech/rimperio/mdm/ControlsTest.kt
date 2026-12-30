/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/ControlsTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.22.30.00
 * Beschreibung: Prüfungen zum Steuern der Einstellungen: einmal umstellen, festhalten, fehlende Freigaben, verbotene Werte, Meldung.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.app.AppOpsManager
import android.app.Application
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.media.AudioManager
import android.os.Process
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.ConscryptMode
import kotlin.math.abs

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 33])
@ConscryptMode(ConscryptMode.Mode.OFF)
class ControlsTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val resolver = context.contentResolver
    private val store = Store(context)

    @Before fun enrolled() {
        store.token = "geheim"
        store.kind = "app"
        system(false)
    }

    /** „Systemeinstellungen ändern“ */
    private fun system(on: Boolean) = shadowOf(context.getSystemService(AppOpsManager::class.java))
        .setMode(AppOpsManager.OPSTR_WRITE_SETTINGS, Process.myUid(), context.packageName, if (on) AppOpsManager.MODE_ALLOWED else AppOpsManager.MODE_ERRORED)

    private fun unlock() = shadowOf(context as Application).grantPermissions(Manifest.permission.WRITE_SECURE_SETTINGS)

    private fun raw(key: String, name: String, value: String, stamp: String = "s1", hold: Boolean = false) =
        entry(key, stamp, hold).put("write", JSONArray().put(JSONArray(listOf(name.substringBefore('/'), name.substringAfter('/'), value))))

    private fun own(key: String, value: String, stamp: String = "s1", hold: Boolean = false) = entry(key, stamp, hold).put("value", value)
    private fun entry(key: String, stamp: String, hold: Boolean) = JSONObject().put("key", key).put("title", key).put("text", "x").put("hold", hold).put("stamp", stamp)

    private fun want(vararg steps: JSONObject, read: List<String> = emptyList()) {
        store.policy = JSONObject().put("controls", JSONObject().put("set", JSONArray(steps.toList())).put("read", JSONArray(read)))
    }

    private fun step(guard: Boolean = false) = Controls(context, store).step(guard)
    private fun error(key: String) = store.json("controls_done").optJSONObject(key)?.optString("error")
    private fun night() = Settings.Secure.getString(resolver, "night_display_activated")

    @Test fun setsAValueOncePerStamp() {
        unlock()
        want(raw("night", "secure/night_display_activated", "1"))
        assertTrue(step())
        assertEquals("1", night())
        Settings.Secure.putString(resolver, "night_display_activated", "0")         // die Person will es anders
        assertFalse(step())
        assertEquals("0", night())
        want(raw("night", "secure/night_display_activated", "1", stamp = "s2"))
        assertTrue(step())
        assertEquals("1", night())
        want()
        step()
        assertEquals("Ohne Vorgabe bleibt es, wie es ist", "1", night())
        assertNull(error("night"))
    }

    @Test fun holdsAValue() {
        unlock()
        want(raw("night", "secure/night_display_activated", "1", hold = true))
        assertTrue(Controls.holding(store))
        assertFalse("Neues macht erst der nächste Abgleich", step(guard = true))
        step()
        Settings.Secure.putString(resolver, "night_display_activated", "0")
        assertTrue(step(guard = true))
        assertEquals("1", night())
        assertFalse(step(guard = true))
    }

    /** Hält eine andere App dagegen, darf das Handy nicht im Sekundentakt umstellen. */
    @Test fun doesNotFightForever() {
        unlock()
        want(raw("night", "secure/night_display_activated", "1", hold = true))
        step()
        val loop = Loop(Robolectric.buildService(Stay::class.java).get(), thrifty = true)
        var restored = 0
        val now = 1_000_000_000L
        for (second in 0 until 60) {
            Settings.Secure.putString(resolver, "night_display_activated", "0")
            loop.hold(Controls(context, store), now + second * 3_000L)
            if (night() == "1") restored++
        }
        assertEquals(10, restored)
        loop.hold(Controls(context, store), now + 20 * 60_000L)
        assertEquals("1", night())
    }

    @Test fun saysWhatIsMissingAndMakesUpForIt() {
        want(raw("night", "secure/night_display_activated", "1"), raw("font", "system/font_scale", "1.3"), own("dnd", "priority"), own("time_zone", "Europe/Berlin"))
        step()
        assertEquals(listOf("need:secure", "need:write", "need:dnd", "need:owner"), listOf("night", "font", "dnd", "time_zone").map { error(it) })
        val note = shadowOf(context.getSystemService(NotificationManager::class.java)).allNotifications.single().extras.getCharSequence("android.text").toString()
        assertTrue(note, "Systemeinstellungen ändern" in note && "Bitte nicht stören" in note && "Alle Einstellungen" in note)
        system(true)
        shadowOf(context.getSystemService(NotificationManager::class.java)).setNotificationPolicyAccessGranted(true)
        step()
        assertEquals(listOf("need:secure", "", ""), listOf("night", "font", "dnd").map { error(it) })
        assertEquals("1.3", Settings.System.getString(resolver, "font_scale"))
        unlock()
        step()
        assertEquals("", error("night"))
    }

    /** Was nicht klappt, wird nicht pausenlos wiederholt – sonst löst der Versuch selbst den nächsten aus. */
    @Test fun failuresWait() {
        unlock()
        want(raw("x", "secure/enabled_accessibility_services", "de.spion/.Mitleser", hold = true))
        step()
        assertTrue(error("x")!!.contains("nur die Person selbst"))
        assertNull(Settings.Secure.getString(resolver, "enabled_accessibility_services"))
        val first = store.json("controls_done").toString()
        Thread.sleep(5)
        step(guard = true)
        step()
        assertEquals(first, store.json("controls_done").toString())
        store.putJson("controls_done", JSONObject(first).apply { getJSONObject("x").put("at", System.currentTimeMillis() - 11 * 60_000) })
        step()
        assertTrue(store.json("controls_done").getJSONObject("x").getLong("at") > System.currentTimeMillis() - 60_000)
    }

    @Test fun someNamesAreTaboo() {
        for (name in listOf("enabled_accessibility_services", "enabled_notification_listeners", "default_input_method", "assistant", "voice_interaction_service",
            "install_non_market_apps", "package_verifier_enable", "autofill_service", "lock_pattern_autolock", "wifi_password", "always_on_vpn_app"))
            assertTrue(name, Controls.FORBIDDEN.containsMatchIn(name))
        for (name in listOf("show_password", "screen_brightness", "private_dns_specifier", "accessibility_display_inversion_enabled", "accessibility_captioning_enabled", "location_mode"))
            assertFalse(name, Controls.FORBIDDEN.containsMatchIn(name))
    }

    @Test fun volumeFollowsThePercentage() {
        val audio = context.getSystemService(AudioManager::class.java)
        want(own("volume_media", "50"), own("volume_alarm", "100"))
        step()
        val low = audio.getStreamMinVolume(AudioManager.STREAM_MUSIC)
        val high = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        assertTrue(abs(audio.getStreamVolume(AudioManager.STREAM_MUSIC) - (low + high) / 2f) <= 0.5f)
        assertEquals(audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), audio.getStreamVolume(AudioManager.STREAM_ALARM))
        // Gemeldet wird der Wunsch, wenn der Regler dort steht – nicht die krumme Zahl der Stufe.
        assertEquals("50", Controls(context, store).report()!!.getJSONObject("own").getString("volume_media"))
    }

    @Test fun wifiOffNeverCutsThePhoneOff() {
        want(own("wifi", "off"))
        step()
        assertTrue(error("wifi")!!.contains("nicht zu erreichen"))
    }

    @Test fun reportsOnlyWhatWasAsked() {
        assertNull("Älterer Server", Controls(context, store).report())
        Settings.Secure.putString(resolver, "night_display_activated", "1")
        want(read = listOf("secure/night_display_activated", "system/font_scale"))
        val out = Controls(context, store).report()!!
        assertEquals("1", out.getJSONObject("raw").getString("secure/night_display_activated"))
        assertTrue(out.getJSONObject("raw").isNull("system/font_scale"))
        assertEquals(2, out.getJSONObject("raw").length())
        assertTrue(out.getJSONObject("own").keyList().containsAll(listOf("brightness", "dark_mode", "ringer", "location", "time_zone")))
        assertFalse(out.getJSONObject("access").getBoolean("secure"))
        unlock()
        assertTrue(Controls(context, store).report()!!.getJSONObject("access").getBoolean("secure"))
    }

    @Test fun sliderIsLikeAndroids() {
        assertEquals(1, Slider.value(0, 1, 255))
        assertEquals(255, Slider.value(100, 1, 255))
        assertTrue("In der Mitte noch dunkel", Slider.value(50, 1, 255) in 15..30)
        for (percent in 20..100) assertTrue("$percent", abs(Slider.percent(Slider.value(percent, 1, 255), 1, 255) - percent) <= 2)
    }

    /** Ein Dienst mit sichtbarer Benachrichtigung läuft nur, wo Android die Verbindung sonst kappt. */
    @Test fun serviceRunsOnlyWhereItIsNeeded() {
        assertFalse(Stay.wanted(context))
        want()
        assertTrue(Stay.wanted(context))
        store.policy = JSONObject(store.policy.toString()).put("report", JSONObject().put("instant", false))
        assertFalse(Stay.wanted(context))
        want()
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        store.kind = "owner"
        assertFalse("Verwaltete Geräte hält Android selbst wach", Stay.wanted(context))
        store.kind = "app"
        store.token = ""
        assertFalse(Stay.wanted(context))
    }

    /** Auf verwalteten Geräten hält Android die App nur im Speicher, solange es etwas zu bewachen gibt. */
    @Test fun managedDevicesRestToo() {
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        store.kind = "owner"
        val live = android.content.ComponentName(context, Live::class.java)
        fun off(): Boolean {
            Schedule.services(context)
            return context.packageManager.getComponentEnabledSetting(live) == android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        }
        fun policy(instant: Boolean = false) = JSONObject().put("report", JSONObject().put("instant", instant))
        store.policy = policy(instant = true)
        assertFalse(off())
        store.policy = policy()
        assertTrue(off())
        store.policy = policy().put("family", JSONObject())
        assertFalse("Kindersicherung", off())
        store.policy = policy().put("app_rules", JSONObject())
        assertFalse("Neue Apps sperren", off())
        store.policy = policy()
        store.lost = JSONObject().put("on", true)
        assertFalse("Verloren: Befehle sollen sofort ankommen", off())
        assertTrue(Loop.instant(store))
        store.lost = JSONObject()
        store.putJson(Loop.LOCK_TEXT, JSONObject().put("on", true))
        assertFalse("Text auf dem Sperrbildschirm wieder wegnehmen", off())
        store.putJson(Loop.LOCK_TEXT, JSONObject())
        assertTrue(off())
    }

    /** Kindergerät: Bei ausgeschaltetem Bildschirm keine offene Verbindung. */
    @Test fun childDeviceConnectsOnlyWhileInUse() {
        val loop = Loop(Robolectric.buildService(Stay::class.java).get(), thrifty = false)
        val power = shadowOf(context.getSystemService(android.os.PowerManager::class.java))
        store.policy = JSONObject().put("report", JSONObject().put("instant", true).put("awake", true))
        power.turnScreenOn(true)
        assertTrue(loop.affordable())
        power.turnScreenOn(false)
        assertFalse(loop.affordable())
        store.lost = JSONObject().put("on", true)
        assertTrue(loop.affordable())
        store.lost = JSONObject()
        store.policy = JSONObject().put("report", JSONObject().put("instant", true))
        assertTrue("Ausdrücklich gewünscht", loop.affordable())
    }
}
