/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/CalmTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.21.00.00
 * Beschreibung: Prüfungen zum Verbrauch: keine Schleife ohne Pause, nichts unnötig neu anwenden, bei Wärme warten.
 */
package de.phytech.rimperio.mdm

import android.app.Application
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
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
class CalmTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val store = Store(context)
    private var server: FakeServer? = null

    @After fun stop() { server?.close() }

    @Suppress("DEPRECATION")
    private fun battery(tenths: Int) = context.sendStickyBroadcast(Intent(Intent.ACTION_BATTERY_CHANGED).putExtra(BatteryManager.EXTRA_TEMPERATURE, tenths))

    @Test fun aRestlessServerDoesNotKeepThePhoneBusy() {
        assertEquals(listOf(0L, 0L, 5L, 10L, 20L), listOf(0, 5, 6, 7, 8).map { Loop.rest(it) })
        assertEquals(300L, Loop.rest(1000))
    }

    @Test fun waitsUntilThePhoneHasCooledDown() {
        var pauses = 0
        battery(390)
        Calm.cool(context) { pauses++ }
        assertEquals(0, pauses)
        battery(420)
        Calm.cool(context) { pauses++; if (pauses == 2) battery(390); if (pauses == 3) battery(370) }
        assertEquals(3, pauses)
        battery(450)
        assertThrows(Problem::class.java) { Calm.cool(context) { } }
    }

    @Test fun onlyRealChangesTouchThePolicy() {
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        shadowOf(context as Application).grantPermissions(*Policy.OWN.toTypedArray())
        val fake = FakeServer().also { server = it }
        Engine.enroll(context, fake.url, "CODE", fake.pin)
        fun policy(token: String, minutes: Int, vararg off: String) = JSONObject().put("token", token).put("agent", JSONObject().put("version_code", minutes))
            .put("off", JSONArray(off.toList()))
        fun answer(policy: JSONObject) = JSONObject().put("commands", JSONArray()).put("policy", policy).toString()
        fun applied() = store.json("applied_core").optLong("at")
        fun forget() = store.putJson("applied_core", store.json("applied_core").put("at", 1))

        fake.answers += answer(policy("a", 1))
        assertTrue(Engine.sync(context))
        assertNotEquals(0L, applied())
        forget()
        fake.answers += answer(policy("b", 2))              // nur drum herum
        assertTrue(Engine.sync(context))
        assertEquals(1L, applied())
        assertEquals("b", fake.checkins().last().getString("policy"))
        fake.answers += answer(policy("c", 2, "camera"))
        assertTrue(Engine.sync(context))
        assertNotEquals(1L, applied())
        assertTrue(context.getSystemService(DevicePolicyManager::class.java).getCameraDisabled(Admin.component(context)))
        forget()
        fake.answers += answer(policy("d", 2, "camera").put("again", "x"))      // „Jetzt abgleichen“
        assertTrue(Engine.sync(context))
        assertNotEquals(1L, applied())
    }

    @Test fun thePolicyIsReadOnce() {
        store.policy = JSONObject().put("token", "a")
        assertSame(store.policy, Store(context).policy)
        store.policy = JSONObject().put("token", "b")
        assertEquals("b", Store(context).policy.getString("token"))
        store.clear()
        assertFalse(store.policy.has("token"))
    }

    @Test fun manyLogLinesGoOutInPartsAndOnlyOnce() {
        val fake = FakeServer().also { server = it }
        store.channel = "app"
        Engine.enroll(context, fake.url, "CODE", fake.pin)
        store.policy = JSONObject().put("report", JSONObject().put("logs", JSONArray().put("agent")))
        Logs.clear(context)
        Logs.add(context, (1..2500).map { Logs.Line(it.toLong(), "info", "agent", "Zeile $it") })
        var parts = 0
        fake.special = { call -> if (call.path.endsWith("/logs") && ++parts == 2) 503 to "{}".toByteArray() else null }
        Logs.send(context, store)                           // bricht nach dem ersten Paket ab
        Logs.add(context, listOf(Logs.Line(9999, "info", "agent", "Nachzügler")))
        Logs.send(context, store)
        Logs.send(context, store)
        val sent = fake.calls.filter { it.path.endsWith("/logs") }.map { it.body.getJSONArray("lines").objects() }
        assertEquals(listOf(1000, 1000, 1000, 500, 1), sent.map { it.size })
        assertEquals(2501, sent.filterIndexed { index, _ -> index != 1 }.flatten().map { it.getString("message") }.toSet().size)
    }
}
