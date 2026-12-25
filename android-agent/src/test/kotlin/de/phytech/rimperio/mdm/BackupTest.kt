/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/BackupTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.22.30.00
 * Beschreibung: Prüfungen der App-Sicherungen: was hochgeht, was zurückkommt und was dabei nicht passieren darf.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.admin.DevicePolicyManager
import android.app.job.JobScheduler
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.net.ConnectivityManager
import android.net.NetworkInfo
import android.os.Environment
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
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
import org.robolectric.shadows.ShadowEnvironment
import org.robolectric.shadows.ShadowNetworkInfo
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

private const val WA = "com.whatsapp"

/** Den „Dateizugriff“ bildet Robolectric nicht nach. */
@Implements(Environment::class)
class Files : ShadowEnvironment() {
    companion object {
        @JvmStatic @Implementation fun isExternalStorageManager() = open
        @Volatile var open = true
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "de-w411dp-h891dp-xhdpi", shadows = [Files::class])
@ConscryptMode(ConscryptMode.Mode.OFF)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class BackupTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val store = Store(context)
    private var server: FakeServer? = null
    private val blobs = ConcurrentHashMap<String, ByteArray>()
    private val saved = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    private val shared = Environment.getExternalStorageDirectory()
    private val temp = File(context.cacheDir, "test").apply { mkdirs() }

    @Before fun owner() {
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        fileAccess(true)
        network(ConnectivityManager.TYPE_WIFI)
    }

    private fun fileAccess(on: Boolean) { Files.open = on }

    @Suppress("DEPRECATION")
    private fun network(type: Int) = shadowOf(context.getSystemService(ConnectivityManager::class.java))
        .setActiveNetworkInfo(ShadowNetworkInfo.newInstance(NetworkInfo.DetailedState.CONNECTED, type, 0, true, NetworkInfo.State.CONNECTED))

    @After fun stop() { server?.close() }

    /** Server mit Ablage: nimmt Sicherungen an und gibt sie wieder heraus. */
    private fun enrolled(rules: String = """{"files":true,"self":true,"folders":{}}"""): FakeServer {
        val fake = FakeServer().also { server = it; Engine.enroll(context, it.url, "CODE", it.pin) }
        store.policy = JSONObject().put("token", "t").put("app_backup", JSONObject(rules))
        fake.calls.clear()
        fun text(value: Any) = 200 to value.toString().toByteArray()
        fake.special = { call ->
            val path = call.path.substringAfter(Backup.PATH, "-")
            when {
                path == "/marks" -> text(JSONObject().apply { saved.forEach { put(it.getString("package"), it.getString("mark")) } })
                path == "" -> {
                    saved += call.body.put("id", saved.size + 1)
                    val parts = call.body.getJSONArray("apks").objects() + listOfNotNull(call.body.optJSONObject("data"))
                    text(JSONObject().put("id", saved.size).put("missing", JSONArray(parts.map { it.getString("sha256") }.filter { !blobs.containsKey(it) })))
                }
                call.method == "PUT" -> { blobs[path.substringAfterLast('/')] = call.raw; text("{}") }
                path == "/list" -> text(JSONArray(saved.map { JSONObject(it.toString()).put("created_at", "2026-12-24T02:00:00Z").put("files", 2).put("size", 1000) }))
                Regex("/\\d+").matches(path) -> text(saved[path.drop(1).toInt() - 1])
                Regex("/\\d+/files/.*").matches(path) -> 200 to blobs.getValue(path.substringAfterLast('/'))
                else -> null
            }
        }
        return fake
    }

    private fun app(name: String, code: Long = 1, system: Boolean = false, splits: Boolean = false) {
        val base = File(temp, "$name.apk").apply { writeText("app $name $code") }
        shadowOf(context.packageManager).installPackage(PackageInfo().apply {
            packageName = name
            versionName = "$code.0"
            longVersionCode = code
            lastUpdateTime = code
            applicationInfo = ApplicationInfo().apply {
                packageName = name
                sourceDir = base.path
                nonLocalizedLabel = name.substringAfterLast('.')
                flags = ApplicationInfo.FLAG_INSTALLED or if (system) ApplicationInfo.FLAG_SYSTEM else 0
                if (splits) splitSourceDirs = arrayOf(File(temp, "split_config.de.apk").apply { writeText("deutsch") }.path)
            }
        })
    }

    private fun file(path: String, text: String = path) = File(shared, path).apply { parentFile!!.mkdirs(); writeText(text) }

    @Test fun savesAppsAndFilesOnce() {
        val fake = enrolled()
        app(WA, splits = true)
        app("com.android.dialer", system = true)
        file("Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15", "chats")
        file("Android/media/$WA/WhatsApp/Databases/msgstore-2026-12-20.1.db.crypt15")
        file("Android/media/$WA/WhatsApp/Media/bild.jpg")
        assertEquals(1, Backup(context).run())
        assertEquals(listOf(WA), saved.map { it.getString("package") })
        assertEquals(listOf("base.apk", "split_config.de.apk"), saved[0].getJSONArray("apks").objects().map { it.getString("name") })
        assertEquals(1, saved[0].getJSONObject("data").getInt("count"))
        assertEquals("Drei Dateien: App, Sprachteil, Archiv", 3, blobs.size)
        assertTrue(fake.calls.filter { it.method == "PUT" }.all { it.auth == "Bearer geheim" })
        assertTrue(fake.calls.last { it.path.endsWith("/report") }.body.getBoolean("access"))

        assertEquals("Unverändert heißt: nichts schicken", 0, Backup(context).run())
        file("Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15", "neue chats")
        assertEquals(1, Backup(context).run())
        assertEquals("Die App selbst liegt schon dort", 4, blobs.size)
    }

    @Test fun staysOffMobileData() {
        val fake = enrolled()
        app(WA)
        network(ConnectivityManager.TYPE_MOBILE)
        try { Backup(context).run(); fail() } catch (error: Problem) { assertTrue(error.message!!.contains("WLAN")) }
        assertTrue(fake.calls.isEmpty())
    }

    @Test fun savesWithoutFileAccess() {
        val fake = enrolled()
        app(WA)
        file("Android/media/$WA/x")
        fileAccess(false)
        assertEquals(1, Backup(context).run())
        assertFalse(saved[0].has("data"))
        assertFalse(fake.calls.last { it.path.endsWith("/report") }.body.getBoolean("access"))
    }

    @Test fun oneRefusalDoesNotStopTheRest() {
        val fake = enrolled()
        app("a.eins"); app("b.zwei")
        val normal = fake.special
        fake.special = { if (it.body.optString("package") == "a.eins") 409 to """{"error":"Der Platz ist voll"}""".toByteArray() else normal(it) }
        assertEquals(1, Backup(context).run())
        assertEquals("Der Platz ist voll", store.json("backup_last").getJSONArray("failed").getJSONObject(0).getString("text"))
    }

    @Test fun filesComeBack() {
        enrolled("""{"files":true,"folders":{"$WA":["Eigenes"]}}""")
        app(WA)
        val chats = file("Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15", "chats")
        val own = file("Eigenes/a.txt", "eigen")
        Backup(context).run()
        chats.writeText("kaputt"); own.delete()
        val more = file("Eigenes/neu.txt")
        assertEquals("2 Dateien zurückgelegt", Backup(context).restore(1, app = false, permissions = false, files = true, replace = false))
        assertEquals("chats", chats.readText())
        assertEquals("eigen", own.readText())
        assertTrue("Anderes bleibt liegen", more.exists())
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        assertFalse(dpm.isPackageSuspended(Admin.component(context), WA))
    }

    @Test fun newerVersionIsNotRemovedUnasked() {
        val fake = enrolled()
        app(WA, code = 1)
        Backup(context).run()
        app(WA, code = 2)
        try { Backup(context).restore(1, app = true, permissions = true, files = false, replace = false); fail() }
        catch (error: Problem) { assertTrue(error.message!!.contains("neuere Fassung (2.0)")) }
        assertTrue("Vorher nichts geladen", fake.calls.none { "/files/" in it.path && it.method == "GET" })
        assertNotNull(Apps.info(context, WA))
    }

    /** Lässt sich die Sicherung nicht verwenden, bleibt die installierte App unangetastet – auch mit „vorher entfernen“. */
    @Test fun brokenBackupRemovesNothing() {
        enrolled()
        app(WA, code = 1)
        Backup(context).run()
        app(WA, code = 2)
        try { Backup(context).restore(1, app = true, permissions = true, files = false, replace = true); fail() }
        catch (error: Problem) { assertTrue(error.message!!, error.message!!.contains("unbrauchbar")) }
        blobs.keys.forEach { blobs[it] = "verdreht".toByteArray() }
        try { Backup(context).restore(1, app = true, permissions = true, files = false, replace = true); fail() }
        catch (error: java.io.IOException) { assertTrue(error.message!!.contains("beschädigt")) }
        assertEquals(2L, Apps.info(context, WA)!!.longVersionCode)
    }

    @Test fun noFileLeavesItsFolder() {
        for (bad in listOf("../x", "Android/media/$WA/../../../x", "Eigenes2/x", "/etc/x", "Eigenes")) {
            val zip = File(temp, "boese.zip")
            ZipOutputStream(zip.outputStream()).use { for (name in listOf("Eigenes/gut", bad)) { it.putNextEntry(ZipEntry(name)); it.write(1); it.closeEntry() } }
            try { Backup.unpack(zip, shared, listOf("Android/media/$WA", "Eigenes", "..", "")); fail(bad) } catch (_: Problem) { }
            assertFalse("$bad: erst prüfen, dann schreiben", File(shared, "Eigenes/gut").exists())
        }
    }

    @Test fun commandRunsBesideTheSync() {
        val fake = enrolled()
        app(WA)
        fake.answers += """{"commands":[{"uuid":"s1","kind":"app_backup","values":{}}]}"""
        assertTrue(Engine.sync(context))
        until { fake.checkins().any { body -> body.optJSONArray("results").objects().any { it.getString("uuid") == "s1" } } }
        val result = fake.checkins().flatMap { it.optJSONArray("results").objects() }.first { it.getString("uuid") == "s1" }
        assertEquals("", result.getString("error"))
        assertEquals("1 Apps neu gesichert", result.getJSONObject("result").getString("text"))
        assertTrue("s1" in store.done.strings())
    }

    @Test fun dailyJobComesAndGoes() {
        enrolled()
        val jobs = context.getSystemService(JobScheduler::class.java)
        Engine.apply(context, store)
        val job = jobs.getPendingJob(2)
        assertTrue(job!!.isRequireCharging)
        store.policy = JSONObject().put("token", "t2")
        Engine.apply(context, store)
        assertNull(jobs.getPendingJob(2))
    }

    private fun until(done: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!done()) {
            if (System.currentTimeMillis() > end) fail("Das dauert zu lange")
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idle()
        }
    }

    @Test fun pages() {
        enrolled()
        app(WA); app("org.mozilla.firefox")
        Backup(context).run()
        shadowOf(context.packageManager).removePackage("org.mozilla.firefox")
        fileAccess(false)
        val main: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(main.has("Dateizugriff einschalten") && main.has("Apps wiederherstellen"))
        until { !main.has("Wird geladen") }
        main.draw("7-sicherung")
        val list: Activity = Robolectric.buildActivity(BackupActivity::class.java).setup().get()
        until { list.has("Zurückholen") }
        assertTrue(list.has("Fehlt auf dem Gerät"))
        list.draw("8-zurueckholen")
        store.policy = JSONObject().put("token", "t").put("app_backup", JSONObject("""{"files":true,"self":false}"""))
        assertFalse(Robolectric.buildActivity(MainActivity::class.java).setup().get().has("Apps wiederherstellen"))
    }
}
