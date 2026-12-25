/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/LogsTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.21.00.00
 * Beschreibung: Prüfungen zu Gerätedaten und Logs: was gesammelt, geschickt und zurückgehalten wird.
 */
package de.phytech.rimperio.mdm

import android.app.Application
import android.app.admin.DevicePolicyManager
import android.app.admin.SecurityLog
import android.content.Context
import android.provider.Settings
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.ConscryptMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 33])
@ConscryptMode(ConscryptMode.Mode.OFF)
class LogsTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val store = Store(context)
    private var server: FakeServer? = null

    @Before fun owner() {
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        shadowOf(context as Application).grantPermissions(*Policy.OWN.toTypedArray())
        Logs.clear(context)
    }

    @After fun stop() { server?.close() }

    private fun enrolled() = FakeServer().also { server = it; Engine.enroll(context, it.url, "CODE", it.pin); it.calls.clear() }

    private fun want(vararg sources: String) {
        store.policy = JSONObject().put("token", "t").put("report", JSONObject().put("details", true).put("logs", org.json.JSONArray(sources.toList())))
    }

    private fun FakeServer.logs() = calls.filter { it.path.endsWith("/logs") }.flatMap { it.body.getJSONArray("lines").objects() }

    @Test fun nothingLeavesWithoutPermission() {
        val fake = enrolled()
        store.log("geheim")
        assertTrue(Engine.sync(context))
        assertTrue(fake.logs().isEmpty())
        want("agent")
        Logs.add(context, listOf(Logs.Line(1, "info", "network", "beispiel.de")))
        assertTrue(Engine.sync(context))
        assertTrue(fake.logs().none { it.getString("source") == "network" })
    }

    @Test fun logsGoOutOnce() {
        val fake = enrolled()
        want("agent", "security")
        store.log("Hallo")
        assertTrue(Engine.sync(context))
        assertEquals(1, fake.logs().count { it.getString("message") == "Hallo" })
        assertTrue(Engine.sync(context))
        assertEquals(1, fake.logs().count { it.getString("message") == "Hallo" })
    }

    @Test fun logsSurviveAnOutage() {
        val fake = enrolled()
        want("agent")
        store.log("Hallo")
        fake.status = 503
        Logs.send(context, store)
        fake.status = 200
        val before = fake.logs().size
        Logs.send(context, store)
        val again = fake.logs().drop(before)
        assertEquals(1, again.count { it.getString("message") == "Hallo" })
        assertEquals("Zweimal geschickt heißt: gleicher Schlüssel", 1, fake.logs().filter { it.getString("message") == "Hallo" }.map { it.getString("key") }.toSet().size)
    }

    @Test fun eventsInPlainWords() {
        assertEquals("Entsperren fehlgeschlagen", Logs.text(SecurityLog.TAG_KEYGUARD_DISMISS_AUTH_ATTEMPT, listOf("0", "1")))
        assertEquals("warning", Logs.level(SecurityLog.TAG_KEYGUARD_DISMISS_AUTH_ATTEMPT, listOf("0", "1")))
        assertEquals("App gestartet: org.beispiel", Logs.text(SecurityLog.TAG_APP_PROCESS_START, listOf("org.beispiel", "1", "2")))
        assertEquals("App installiert: org.beispiel, 3", Logs.text(210041, listOf("org.beispiel", "3")))
        assertEquals("Ereignis 999: x", Logs.text(999, listOf("x")))
    }

    @Test fun detailsWithoutSecrets() {
        Settings.Global.putString(context.contentResolver, "wifi_password", "geheim")
        val all = Details(context).collect()
        val titles = all.objects().map { it.getString("title") }
        assertTrue(titles.toString(), titles.containsAll(listOf("System", "Prozessor, Speicher, Bildschirm", "Verwaltung und Zugriffe")))
        assertFalse(all.toString().contains("geheim"))
        assertTrue(Details.secret("ro.api_TOKEN"))
        assertFalse(Details.secret("adb_enabled"))
    }

    @Test fun detailsOnlyWhenAsked() {
        val fake = enrolled()
        fake.answers += """{"commands":[],"want":["details"]}"""
        assertTrue(Engine.sync(context))
        val sent = fake.checkins()
        assertFalse(sent[0].has("details"))
        assertEquals("details", sent[0].getJSONArray("can").getString(0))
        assertTrue(sent[1].getJSONArray("details").length() > 0)
        assertEquals(2, sent.size)
    }

    @Test fun appsTellTheirOrigin() {
        want()
        val own = Apps(context, store).inventory(false).objects().first { it.getString("package") == context.packageName }
        assertTrue(own.getJSONObject("details").has("permissions"))
        store.policy = JSONObject()
        assertFalse(Apps(context, store).inventory(false).objects().first().has("details"))
    }
}
