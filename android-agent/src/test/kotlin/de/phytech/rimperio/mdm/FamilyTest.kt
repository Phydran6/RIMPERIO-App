/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/FamilyTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Kindersicherung: Rechnung gegen die gemeinsamen Fälle, Sperren und Freigeben.
 */
package de.phytech.rimperio.mdm

import android.app.Application
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 33])
class FamilyTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val store = Store(context)
    private val now = Instant.now().epochSecond

    @Before fun owner() {
        shadowOf(dpm).setDeviceOwner(Admin.component(context))
        shadowOf(context as Application).grantPermissions(*Policy.OWN.toTypedArray())
        for (name in listOf("com.game", "de.anton.app", "com.chat")) app(name)
    }

    private fun app(name: String) {
        val packages = shadowOf(context.packageManager)
        val screen = ComponentName(name, "$name.Main")
        packages.addActivityIfNotPresent(screen)
        packages.addIntentFilterForActivity(screen, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
    }

    private fun family(limit: Int? = null, open: Boolean = true, more: String = "{}") {
        val window = if (open) "[[${now - 3600}, ${now + 7200}]]" else "[]"
        val plan = """{"days": [{"day": "heute", "start": ${now - 40000}, "end": ${now + 40000}, "open": $window, "limit": $limit}], "pause": 0, "free": 0, "learning": 0}"""
        val family = JSONObject(more).put("name", "Mia").put("plan", JSONObject(plan))
        store.policy = JSONObject().put("token", "t").put("family", family)
        Family.step(context)
    }

    private fun locked(name: String) = dpm.isPackageSuspended(Admin.component(context), name)

    @Test fun sameAnswersAsTheServer() {
        val file = JSONObject(javaClass.classLoader!!.getResource("family_cases.json")!!.readText())
        for (case in file.getJSONArray("cases").objects()) {
            val plan = JSONObject(file.getJSONObject("plan").toString())
            for (key in listOf("pause", "free", "learning")) if (case.has(key)) plan.put(key, case.getLong(key))
            val got = Verdict.of(plan, case.getLong("now"), case.getInt("used"))
            val want = Verdict(case.getString("mode"), case.getString("reason"), case.getLong("until"), if (case.has("left")) case.getInt("left") else null)
            assertEquals(case.getString("name"), want, got)
        }
    }

    @Test fun bedtimeLocksAndMorningOpens() {
        family(open = false, more = """{"always": ["com.chat"]}""")
        assertTrue(locked("com.game"))
        assertFalse(locked("com.chat"))
        assertFalse(locked(context.packageName))
        family()
        assertFalse(locked("com.game"))
    }

    @Test fun learningAndPause() {
        val rules = """"always": [], "learning": ["de.anton.app"]"""
        family(more = "{$rules}")
        val policy = store.policy
        policy.getJSONObject("family").getJSONObject("plan").put("learning", now + 600)
        store.policy = policy
        Family.step(context)
        assertEquals(listOf(true, false), listOf(locked("com.game"), locked("de.anton.app")))
        policy.getJSONObject("family").getJSONObject("plan").put("pause", now + 600)
        store.policy = policy
        Family.step(context)
        assertTrue(locked("de.anton.app"))
        assertEquals("Gerade ist Pause.", Family.title(Family.verdict(store)!!))
    }

    @Test fun limitCountsAllDevices() {
        family(limit = 60, more = """{"other": 45}""")
        assertEquals(15, Family.verdict(store)!!.left)
        store.putJson("family_use", JSONObject("""{"heute": {"ms": 900000, "apps": {"com.game": 600000}}}"""))
        Family.step(context)
        assertTrue(locked("com.game"))
        val row = Family.report(context, store)!!.getJSONArray("usage").getJSONObject(0)
        assertEquals("heute 15 10", "${row.getString("day")} ${row.getInt("minutes")} ${row.getJSONObject("apps").getInt("com.game")}")
    }

    @Test fun appLimitAndNewApps() {
        store.putJson("family_use", JSONObject("""{"heute": {"ms": 900000, "apps": {"com.game": 600000}}}"""))
        family(more = """{"known": ["com.game", "de.anton.app"], "limits": {"com.game": 10, "de.anton.app": 10}}""")
        assertEquals(listOf(true, false, true), listOf(locked("com.game"), locked("de.anton.app"), locked("com.chat")))
        family(more = """{"known": ["com.game", "de.anton.app", "com.chat"], "limits": {}}""")
        assertEquals(listOf(false, false, false), listOf(locked("com.game"), locked("de.anton.app"), locked("com.chat")))
    }

    @Test fun removedChildFreesEverything() {
        family(open = false)
        assertTrue(locked("com.game"))
        store.policy = JSONObject().put("token", "t2")
        Family.step(context)
        assertFalse(locked("com.game"))
        assertNull(Family.report(context, store))
        assertFalse(store.json("family_state").has("mode"))
    }

    /** Ohne volle Verwaltung lässt sich nichts sperren. Das steht einmal im Protokoll, nicht alle paar Sekunden. */
    @Test fun sameProblemIsLoggedOnce() {
        shadowOf(dpm).setDeviceOwner(ComponentName("andere.verwaltung", "Admin"))
        fun said() = store.logText().lines().count { "nur auf vollständig verwalteten Geräten" in it }
        family(open = false)
        repeat(3) { Family.step(context) }
        assertEquals(1, said())
        store.policy = JSONObject().put("token", "t2")
        Family.step(context)
        family(open = false)
        assertEquals("Neu zugeordnet: wieder einmal", 2, said())
    }

    @Test fun policyBlockStaysWhenFamilyOpens() {
        store.applied = JSONObject("""{"app_rules": {"suspended": ["com.game"]}}""")
        family(open = false)
        family()
        assertTrue(locked("com.game"))
        assertFalse(locked("com.chat"))
    }
}
