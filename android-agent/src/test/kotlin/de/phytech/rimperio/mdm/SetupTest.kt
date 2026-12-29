/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/SetupTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.23.55.00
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
    @Implementation fun clearDeviceOwnerApp(name: String) = setDeviceOwner(null)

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
    @get:org.junit.Rule val pages = ClosePages()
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
        until("Hindernis") { page.has("Android lässt kein neues Arbeitsprofil zu") }
        assertTrue(page.has("Das hilft"))
        until("Name der Firma") { page.has("Muster") }
        page.draw("2-hindernis")
        until("gemeldet") { steps(fake).size == 2 }
        val told = fake.calls.last { it.path.endsWith("/progress") }.body
        assertEquals("blocked", told.getString("step"))
        assertTrue(told.getString("text").isNotEmpty())
        assertEquals("CODE", store.code)
        assertEquals("Derselbe Stand geht nur einmal hinaus", listOf("app", "blocked"), steps(fake))
    }

    @Test fun expiredInvitationShowsBeforeAProfileExists() {
        WorkPolicy.allowed = true
        shadowOf(context.packageManager).setSystemFeature("android.software.managed_users", true)
        val fake = fake()
        invite(fake)
        val page = page()
        until("Einladung geprüft") { page.has("Arbeitsprofil einrichten") }
        assertTrue(page.has("Muster"))
        page.draw("3-einladung")
        assertEquals(listOf("app"), steps(fake))
        fake.inviteStatus = 403
        invite(fake)
        val again = page()
        until("abgelaufen") { again.has("abgelaufen") }
        assertFalse(again.has("Arbeitsprofil einrichten"))
        assertEquals("", store.code)
    }

    @Test fun invitationGoesOnInTheProfile() {
        invite(fake())
        otherProfile()
        val page = page()
        until("Einladung geprüft") { page.has("Weiter im Arbeitsprofil") }
        assertFalse(page.has("Das hilft"))
        page.draw("6-weiter")
        val apps = context.getSystemService(android.content.pm.CrossProfileApps::class.java)
        // Android übergibt hier nichts: Wortlos wechseln hieße, dass dort die Einladung vom letzten Mal steht.
        assertFalse(Setup.enter(context))
        Setup.copy(context)
        store.code = "ALT"
        assertTrue(Setup.remember(store, Uri.parse(Setup.copied(context))))
        assertEquals("CODE", store.code)
        Setup.jump(context)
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

    /** Der Fehler aus 1.4.0: Das Arbeitsprofil versuchte es ewig mit einer gelöschten Einladung und bot keinen Ausweg. */
    @Test fun refusedInvitationIsForgottenAndANewOneFits() {
        workProfile()
        val fake = fake().apply { inviteStatus = 403 }
        invite(fake)
        val page = page(Intent().putExtra("setup", true))
        until("Ablehnung") { page.has("Diese Einladung ist abgelaufen.") }
        assertEquals("", store.code)
        assertTrue(page.has("Link einfügen"))
        assertTrue(page.has("Arbeitsprofil entfernen"))
        page.draw("7-abgelehnt")
        fake.inviteStatus = 200
        invite(fake)
        Setup.resume(context)
        assertTrue(store.enrolled)
    }

    @Test fun aLateFailureDoesNotHideTheNewInvitation() {
        store.code = "NEU"
        Setup.failed(context, Refused(403, "Diese Einladung gibt es nicht."), "ALT")
        assertEquals("NEU", store.code)
        assertEquals("", store.error)
    }

    // --- Nie von selbst ein Arbeitsprofil ------------------------------------------------------------
    /** Der Fehler bis 1.7.0: Sagte der Server nichts oder kannte er Family noch nicht, entstand trotzdem ein Arbeitsprofil. */
    @Test fun noWorkProfileUnlessTheServerSaysEnterprise() {
        WorkPolicy.allowed = true
        shadowOf(context.packageManager).setSystemFeature("android.software.managed_users", true)
        val fake = fake()
        for ((channel, mode) in listOf("" to "", "work" to "", "work" to "home", "neu" to "company")) {
            fake.channel = channel
            fake.mode = mode
            invite(fake)
            val page = page()
            until("$channel/$mode: Hinweis") { page.has("Der Server braucht erst ein Update") }
            assertFalse(page.has("Arbeitsprofil einrichten"))
            assertEquals("CODE", store.code)
        }
        page().draw("10-server-zu-alt")
        until("Grund gemeldet") { fake.calls.any { it.path.endsWith("/progress") && it.body.getString("step") == "blocked" } }
        fake.special = { if (it.path.endsWith("/progress")) 404 to "{}".toByteArray() else null }     // kennt nicht einmal die Frage
        invite(fake)
        val ancient = page()
        until("404: Hinweis") { ancient.has("Der Server braucht erst ein Update") }
        assertFalse(ancient.has("Arbeitsprofil einrichten"))
        // Server aktualisiert: Dieselbe Einladung geht weiter, auch wenn eine alte Absage erst jetzt ankommt
        val late = java.util.concurrent.CountDownLatch(1)
        fake.special = {
            if (!it.path.endsWith("/progress") || it.body.getString("step") != "blocked") null
            else { late.await(10, java.util.concurrent.TimeUnit.SECONDS); 404 to "{}".toByteArray() }
        }
        Setup.outdated(store)
        val waiting = page()
        assertTrue(waiting.has("Der Server braucht erst ein Update"))
        fake.channel = "app"
        fake.mode = "home"
        Setup.again(store)
        val fine = page()
        until("weiter") { fine.has("Es entsteht kein Arbeitsprofil") }
        val before = store.logText()
        late.countDown()
        until("Absage da") { store.logText() != before }
        Thread.sleep(50)
        assertEquals(Setup.Way.PLAIN, Setup.way(store))
    }

    /** Beim Einrichten per QR-Code: Bietet Android nur ein Arbeitsprofil an, bricht die App ab statt eines anzulegen. */
    @Test fun setupNeverFallsBackToAWorkProfile() {
        fun ask(wanted: String?, vararg allowed: Int): Pair<Int, Int> {
            val extras = android.os.PersistableBundle().apply { wanted?.let { putString("mode", it) } }
            val intent = Intent().putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, extras)
                .putIntegerArrayListExtra("android.app.extra.PROVISIONING_ALLOWED_PROVISIONING_MODES", ArrayList(allowed.toList()))
            val done = shadowOf(Robolectric.buildActivity(ProvisioningModeActivity::class.java, intent).create().get())
            return done.resultCode to (done.resultIntent?.getIntExtra(DevicePolicyManager.EXTRA_PROVISIONING_MODE, 0) ?: 0)
        }
        val whole = DevicePolicyManager.PROVISIONING_MODE_FULLY_MANAGED_DEVICE
        val profile = DevicePolicyManager.PROVISIONING_MODE_MANAGED_PROFILE
        assertEquals(Activity.RESULT_OK to whole, ask(null, whole, profile))
        assertEquals(Activity.RESULT_OK to whole, ask(null))
        assertEquals(Activity.RESULT_CANCELED to 0, ask(null, profile))
        assertEquals(Activity.RESULT_OK to profile, ask("work", whole, profile))
    }

    @Test fun oldWorkProfileOffersToMoveOut() {
        workProfile()
        val fake = fake().apply { channel = "app"; mode = "home" }
        store.server = fake.url; store.pin = fake.pin; store.token = "geheim"; store.ca = Api(store).fetchCa("CODE", fake.pin)
        fake.answers += """{"commands":[],"policy":{"token":"t1","obsolete":true,"org":{"name":"Muster"}}}"""
        fake.special = { if (it.path.endsWith("/move")) 200 to """{"link":"rimperio-mdm://enroll?s=https%3A%2F%2Fa.example&c=NEU","url":"https://a.example/api/mdm/enroll/NEU"}""".toByteArray() else null }
        assertTrue(Engine.sync(context))
        val page = page()
        assertTrue(page.has("Dieses Arbeitsprofil braucht es nicht mehr"))
        until("Apps") { !page.has("Wird geladen") }
        page.draw("11-umzug")
        assertTrue(Setup.move(context).contains("Browser"))             // im privaten Bereich fehlt die App
        assertEquals("https://a.example/api/mdm/enroll/NEU", Setup.copied(context))
        otherProfile()
        assertTrue(Setup.move(context).contains("ohne Koffer"))
    }

    /** Die Bitte aus dem privaten Bereich öffnet nur die Rückfrage. Gelöscht wird erst, wenn die Person zustimmt. */
    @Test fun removalFromOutsideOnlyAsks() {
        val nothing = page(Intent().setData(Setup.REMOVE))
        assertEquals(null, org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog())
        assertTrue(nothing.has("So geht es los"))
        workProfile()
        page(Intent().setData(Setup.REMOVE))
        assertTrue(org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog().isShowing)
        assertTrue(dpm.isProfileOwnerApp(context.packageName))
    }

    // --- Ohne Arbeitsprofil -------------------------------------------------------------------------
    private fun otherProfile() = shadowOf(context.getSystemService(android.content.pm.CrossProfileApps::class.java))
        .addTargetUserProfile(android.os.UserHandle.getUserHandleForUid(1_000_000))

    @Test fun withoutAWorkProfile() {
        otherProfile()                                  // ein altes Arbeitsprofil steht nicht im Weg
        val fake = fake().apply { channel = "app"; mode = "home" }
        invite(fake)
        val page = page()
        until("Einladung geprüft") { page.has("Es entsteht kein Arbeitsprofil") }
        assertFalse(page.has("Arbeitsprofil einrichten"))
        assertTrue(page.has("Altes Arbeitsprofil"))
        assertEquals("app", fake.calls.last { it.path.endsWith("/progress") }.body.getJSONArray("can").getString(0))
        page.draw("8-ohne-arbeitsprofil")

        Engine.enroll(context, store.server, store.code, store.pin)
        store.code = ""
        assertEquals("app", fake.calls.last { it.path.endsWith("/enroll") }.body.getString("mode"))
        assertTrue(store.enrolled)
        assertEquals("Ohne Rechte setzt die App nichts", emptyList<String>(), WorkPolicy.done)

        fake.answers += """{"commands":[{"uuid":"l","kind":"lock","values":{}},{"uuid":"w","kind":"wipe","values":{}},{"uuid":"o","kind":"locate","values":{}}],
            "policy":{"token":"t1","restrictions":["no_config_wifi"],"org":{"name":"Muster"},"report":{"apps":"all","locate":true},
            "agent":{"version":"9.0.0","version_code":9000000,"sha256":"00","size":1},
            "apps":[{"id":1,"package":"com.firma.lager","name":"Lager","kind":"enterprise","intent":"required","version_code":3,"sha256":"00","url":"/datei"},
            {"id":2,"package":"org.weg","name":"Weg","kind":"store","intent":"remove"}]}}"""
        assertTrue(Engine.sync(context))
        val results = fake.checkins().flatMap { it.optJSONArray("results").objects() }.associate { it.getString("uuid") to it.getString("error") }
        assertTrue(results.toString(), results.getValue("l").contains("Bildschirm sperren"))
        assertTrue(results.toString(), results.getValue("w").contains("vollständig verwaltet"))
        assertTrue(results.toString(), results.getValue("o").contains("Standort"))
        assertEquals("prompting", store.appStates.getJSONObject("com.firma.lager").getString("state"))
        assertEquals("missing", store.appStates.getJSONObject("org.weg").getString("state"))
        assertEquals(0, store.report.length())

        val status = page()
        for (text in listOf("Wartet auf Sie", "Lager", "Freigaben", "Bildschirm sperren", "Standort", "Verwaltung beenden", "Verwaltet, ohne Arbeitsprofil"))
            assertTrue("$text fehlt:\n${texts(status.window.decorView)}", status.has(text))
        until("Apps") { !status.has("Wird geladen") }
        status.draw("9-ohne-arbeitsprofil-angemeldet")

        shadowOf(dpm).setActiveAdmin(Locker.component(context))
        assertEquals("", Commands(context, store).run("lock", JSONObject()).error)
        Leaving.leave(context)
        assertFalse(store.enrolled)
        assertFalse(dpm.isAdminActive(Locker.component(context)))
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
