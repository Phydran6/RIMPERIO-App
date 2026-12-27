/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/SetupTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.00.38.00
 * Beschreibung: Prüfungen der Einrichtung: Link lesen, Fehler beim Anmelden, weitermachen, Hindernisse – und jede Seite einmal zeichnen (build/seiten).
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import org.robolectric.annotation.GraphicsMode
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowDevicePolicyManager
import java.io.File

/** Was Robolectric an der Geräteverwaltung nicht nachbildet: Profil sichtbar machen, benennen, neue Profile zulassen. */
@Implements(DevicePolicyManager::class)
class WorkPolicy : ShadowDevicePolicyManager() {
    @Implementation fun setProfileEnabled(admin: ComponentName) { done += "an" }
    @Implementation fun setProfileName(admin: ComponentName, name: String) { done += name }
    @Implementation fun isProvisioningAllowed(action: String) = allowed

    companion object {
        val done: MutableList<String> = java.util.Collections.synchronizedList(mutableListOf())
        var allowed = false
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "de-w411dp-h891dp-xhdpi", shadows = [WorkPolicy::class])
@ConscryptMode(ConscryptMode.Mode.OFF)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SetupTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val store = Store(context)
    private var server: FakeServer? = null

    @Before fun start() { WorkPolicy.done.clear(); WorkPolicy.allowed = false }
    @After fun stop() { server?.close() }

    private fun fake() = FakeServer().also { server = it }
    private fun workProfile() = shadowOf(dpm).setProfileOwner(Admin.component(context))
    private fun invite(fake: FakeServer) = assertTrue(Setup.remember(store, fake.url, "CODE", fake.pin))
    private fun steps(fake: FakeServer) = fake.calls.filter { it.path.endsWith("/progress") }.map { it.body.getString("step") }

    @Test fun readsBothLinks() {
        assertTrue(Setup.remember(store, Uri.parse("rimperio-mdm://enroll?s=https%3A%2F%2Fa.example&c=AB-CD&p=ff")))
        assertEquals(listOf("https://a.example", "AB-CD", "ff"), listOf(store.server, store.code, store.pin))
        assertTrue(Setup.remember(store, Uri.parse("https://b.example/api/mdm/enroll/EF-GH")))
        assertEquals(listOf("https://b.example", "EF-GH", ""), listOf(store.server, store.code, store.pin))
        for (wrong in listOf("http://b.example/api/mdm/enroll/EF", "https://b.example/", "rimperio-mdm://enroll?s=http%3A%2F%2Fa&c=x", ""))
            assertFalse(wrong, Setup.remember(store, Uri.parse(wrong)))
        assertEquals("EF-GH", store.code)
    }

    /** Der Fehler aus 1.1.0: Nach einer gescheiterten Anmeldung blieb das Profil unsichtbar, und nichts ging mehr. */
    @Test fun failedEnrollmentLeavesAUsableProfile() {
        workProfile()
        val fake = fake().apply { inviteStatus = 500 }
        invite(fake)
        Setup.resume(context)
        assertFalse(store.enrolled)
        assertEquals("Das Profil muss sichtbar sein", listOf("an", "Arbeit"), WorkPolicy.done)
        assertEquals("CODE", store.code)
        assertTrue(store.error.isNotEmpty())
        assertEquals(listOf("failed"), steps(fake))
        fake.inviteStatus = 200
        Setup.resume(context)
        assertTrue(store.enrolled)
        assertEquals("", store.code + store.error)
        assertEquals("Muster", WorkPolicy.done.last())
    }

    @Test fun updateOfTheAppContinuesTheEnrollment() {
        workProfile()
        invite(fake())
        Restart().let { receiver ->
            context.registerReceiver(receiver, android.content.IntentFilter(Intent.ACTION_MY_PACKAGE_REPLACED), Context.RECEIVER_EXPORTED)
            context.sendBroadcast(Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
            shadowOf(Looper.getMainLooper()).idle()
        }
        until("angemeldet") { store.enrolled }
    }

    // --- Seiten -----------------------------------------------------------------------------------
    private fun until(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!check()) {
            assertTrue("Wartet vergeblich: $what", System.currentTimeMillis() < end)
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idle()
        }
    }

    private fun page(intent: Intent = Intent()) = Robolectric.buildActivity(MainActivity::class.java, intent).setup().get()

    @Test fun pageWithoutInvitation() {
        val page = page()
        assertTrue(page.has("Link einfügen"))
        assertTrue(Regex("""\d+\.\d+\.\d+""").matches(BuildInfo.version(context)))
        assertTrue("Version steht schon vor der Anmeldung da", page.has("Version ${BuildInfo.version(context)}"))
        page.draw("1-start")
    }

    @Test @Config(qualifiers = "+night") fun blockedDeviceSaysWhyAndTellsTheServer() {
        shadowOf(context.packageManager).setSystemFeature("android.software.managed_users", true)
        val fake = fake()
        invite(fake)
        val page = page()
        assertTrue(page.has("Android lässt kein neues Arbeitsprofil zu"))
        assertTrue(page.has("Das hilft"))
        until("Name der Firma") { page.has("Muster") }
        page.draw("2-hindernis")
        val told = fake.calls.last { it.path.endsWith("/progress") }.body
        assertEquals("blocked", told.getString("step"))
        assertTrue(told.getString("text").isNotEmpty())
        assertEquals("CODE", store.code)
        assertEquals("Derselbe Stand geht nur einmal hinaus", 1, steps(fake).size)
    }

    @Test fun expiredInvitationShowsBeforeAProfileExists() {
        WorkPolicy.allowed = true
        shadowOf(context.packageManager).setSystemFeature("android.software.managed_users", true)
        val fake = fake()
        invite(fake)
        val page = page()
        assertTrue(page.has("Arbeitsprofil einrichten"))
        until("Name der Firma") { page.has("Muster") }
        page.draw("3-einladung")
        assertEquals(listOf("app"), steps(fake))
        fake.inviteStatus = 403
        val again = page()
        until("abgelaufen") { again.has("abgelaufen") }
        assertFalse(again.has("Arbeitsprofil einrichten"))
        assertEquals("", store.code)
    }

    @Test fun invitationGoesOnInTheProfile() {
        invite(fake())
        shadowOf(context.getSystemService(android.content.pm.CrossProfileApps::class.java)).addTargetUserProfile(android.os.UserHandle.getUserHandleForUid(1_000_000))
        val page = page()
        assertTrue(page.has("Weiter im Arbeitsprofil"))
        assertFalse(page.has("Das hilft"))
        page.draw("6-weiter")
        val apps = context.getSystemService(android.content.pm.CrossProfileApps::class.java)
        Setup.enter(context)
        assertEquals(MainActivity::class.java.name, shadowOf(apps).peekNextStartedMainActivity()!!.componentName.className)
    }

    @Test @Config(qualifiers = "+night") fun enrollingFromThePageAndRetry() {
        workProfile()
        val fake = fake().apply { inviteStatus = 500 }
        invite(fake)
        val page = page(Intent().putExtra("setup", true))
        until("Fehler") { page.has("Noch einmal versuchen") }
        page.draw("4-fehler")
        fake.inviteStatus = 200
        fake.answers += """{"commands":[],"policy":{"token":"t1","again":"a1","restrictions":["no_config_wifi"],"org":{"name":"Muster","phone":"030 123456","note":"Mo–Fr 8 bis 17 Uhr"}}}"""
        page(Intent().putExtra("setup", true)).let { next ->
            until("angemeldet") { next.has("Verbunden") }
            assertTrue(next.has("Verwaltung beenden"))
            assertEquals("Version genau einmal", 2, texts(next.window.decorView).split("Version ${BuildInfo.version(context)}").size)
            assertTrue(texts(next.window.decorView), next.has("Muster"))
            until("Apps") { !next.has("Wird geladen") }
            next.draw("5-angemeldet")
        }
    }

    @Test fun complianceStepFinishesOnlyWhenDone() {
        workProfile()
        val fake = fake().apply { inviteStatus = 500 }
        val extras = android.os.PersistableBundle().apply { putString("server", fake.url); putString("code", "CODE"); putString("pin", fake.pin) }
        val start = Intent().putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras)
        val stuck = Robolectric.buildActivity(PolicyComplianceActivity::class.java, start).setup().get()
        until("Fehler") { stuck.has("Später anmelden") }
        assertFalse(stuck.isFinishing)
        fake.inviteStatus = 200
        val fine = Robolectric.buildActivity(PolicyComplianceActivity::class.java, start).setup().get()
        until("fertig") { fine.isFinishing }
        assertEquals(Activity.RESULT_OK, shadowOf(fine).resultCode)
        assertTrue(store.enrolled)
    }
}

// --- Seiten lesen und zeichnen (auch für BackupTest) -------------------------------------
internal fun texts(view: View): String = when (view) {
    is TextView -> view.text.toString() + "\n"
    is ViewGroup -> (0 until view.childCount).joinToString("") { texts(view.getChildAt(it)) }
    else -> ""
}

internal fun Activity.has(text: String) = text in texts(window.decorView)

internal fun Activity.draw(name: String) {
    shadowOf(Looper.getMainLooper()).idle()
    val view = window.decorView
    val content = (findViewById<ViewGroup>(android.R.id.content).getChildAt(0) as ViewGroup)
    val high = content.getChildAt(0).height + content.paddingTop + content.paddingBottom + 80
    view.measure(View.MeasureSpec.makeMeasureSpec(view.width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(maxOf(high, view.height), View.MeasureSpec.EXACTLY))
    view.layout(0, 0, view.measuredWidth, view.measuredHeight)
    val picture = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
    view.draw(Canvas(picture))
    File("build/seiten").apply { mkdirs() }.resolve("$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
}
