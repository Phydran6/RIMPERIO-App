/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/BackupTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.31.12.00.00
 * Beschreibung: Prüfungen der Sicherung von Apps, Bildern und Dateien: was hochgeht, was zurückkommt und was dabei nicht passieren darf.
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
    @get:org.junit.Rule val pages = ClosePages()
    private val context: Context = RuntimeEnvironment.getApplication()
    private val store = Store(context)
    private var server: FakeServer? = null
    private val blobs = ConcurrentHashMap<String, ByteArray>()
    private val saved = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    private val shots = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    private val shared = Environment.getExternalStorageDirectory()
    private val temp = File(context.cacheDir, "test").apply { mkdirs() }

    @Before fun owner() {
        Watch.reset()
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        fileAccess(true)
        network(ConnectivityManager.TYPE_WIFI)
        ShadowEnvironment.setExternalStorageState(Environment.MEDIA_MOUNTED)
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
        assertEquals("1 App neu gesichert", Backup(context).run().toString())
        assertEquals(listOf(WA), saved.map { it.getString("package") })
        assertEquals(listOf("base.apk", "split_config.de.apk"), saved[0].getJSONArray("apks").objects().map { it.getString("name") })
        assertEquals(1, saved[0].getJSONObject("data").getInt("count"))
        assertEquals("Drei Dateien: App, Sprachteil, Archiv", 3, blobs.size)
        assertTrue(fake.calls.filter { it.method == "PUT" }.all { it.auth == "Bearer geheim" })
        assertTrue(fake.calls.last { it.path.endsWith("/report") }.body.getBoolean("access"))

        assertEquals("Unverändert heißt: nichts schicken", "Alles war schon gesichert", Backup(context).run().toString())
        file("Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15", "neue chats")
        assertEquals(1, Backup(context).run().apps)
        assertEquals("Die App selbst liegt schon dort", 4, blobs.size)
    }

    /** Was der Server zum Zusehen bekam, bis zur Abschlussmeldung. */
    private fun watched(fake: FakeServer) = fake.calls.filter { it.path == Watch.PATH }.map { it.body }

    @Test fun tellsTheServerWhatItIsDoing() {
        val fake = pictures("""{"files":true,"self":true,"folders":{},"media":["DCIM"]}""")
        app(WA)
        file("Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15", "chats")
        file("DCIM/Camera/a.jpg")
        Watch.every = 5
        try { Backup(context).run() } finally { Watch.every = 2000 }
        val told = watched(fake)
        assertTrue(told.isNotEmpty() && told.all { it.getString("what") == "backup" })
        val lines = told.flatMap { it.optJSONArray("lines").objects() }.map { it.getString("text") }
        assertTrue("$lines", lines.any { it.endsWith("1 Dateien werden gepackt (0 MB)") })
        assertTrue("$lines", "Dateien: 1 gefunden, davon 1 neu oder geändert." in lines)
        val end = fake.calls.indexOfLast { it.path.endsWith("/report") }
        assertTrue("Danach kommt nichts mehr", fake.calls.indexOfLast { it.path == Watch.PATH } < end)

        fake.calls.clear()
        Backup(context).run()
        assertTrue(watched(fake).flatMap { it.optJSONArray("lines").objects() }.any { it.getString("text") == "Apps: 1 von 1 sind unverändert." })
    }

    @Test fun oldServerIsAskedOnce() {
        val fake = enrolled()
        val before = fake.special
        fake.special = { if (it.path == Watch.PATH) 404 to "{}".toByteArray() else before(it) }
        app(WA)
        assertEquals(1, Backup(context).run().apps)
        Backup(context).run()
        assertEquals(1, watched(fake).size)
    }

    /** Der Sender läuft nach einem Auftrag noch kurz weiter. Was dann kommt, geht an den Server, für den es gedacht ist. */
    @Test fun liveGoesToTheRightServer() {
        val other = Store(object : android.content.ContextWrapper(context) {
            override fun getSharedPreferences(name: String, mode: Int) = super.getSharedPreferences("other_$name", mode)
        }).apply { server = "https://127.0.0.1:1"; token = "alt" }
        val fake = enrolled()
        Watch.every = 200
        try {
            Watch.line(other, Watch.BACKUP, "alt")
            Thread.sleep(100)
            Watch.reset()
            Watch.line(store, Watch.BACKUP, "neu")
            val until = System.currentTimeMillis() + 5_000
            while (watched(fake).isEmpty() && System.currentTimeMillis() < until) Thread.sleep(20)
        } finally { Watch.every = 2000 }
        assertEquals(listOf("neu"), watched(fake).flatMap { it.optJSONArray("lines").objects() }.map { it.getString("text") })
        assertEquals("Bearer geheim", fake.calls.last { it.path == Watch.PATH }.auth)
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
        assertEquals(1, Backup(context).run().apps)
        assertFalse(saved[0].has("data"))
        assertFalse(fake.calls.last { it.path.endsWith("/report") }.body.getBoolean("access"))
    }

    @Test fun oneRefusalDoesNotStopTheRest() {
        val fake = enrolled()
        app("a.eins"); app("b.zwei")
        val normal = fake.special
        fake.special = { if (it.body.optString("package") == "a.eins") 409 to """{"error":"Der Platz ist voll"}""".toByteArray() else normal(it) }
        assertEquals(1, Backup(context).run().apps)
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
        assertEquals("1 App neu gesichert", result.getJSONObject("result").getString("text"))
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

    /** „Beenden erzwingen“ verwirft beide Aufträge. Wer die App danach öffnet, hat sie wieder, auch ohne neue Vorgabe. */
    @Test fun openingBringsTheJobsBack() {
        val fake = enrolled()
        val jobs = context.getSystemService(JobScheduler::class.java)
        jobs.cancelAll()
        store.lastContact = System.currentTimeMillis()
        Robolectric.buildActivity(MainActivity::class.java).setup()
        assertTrue(jobs.getPendingJob(1)!!.isPeriodic && jobs.getPendingJob(2)!!.isRequireCharging)
        assertTrue("Gerade erst gemeldet", fake.checkins().isEmpty())
    }

    /** Server für Bilder: merkt sich Pfade wie der echte, gelöscht wird nur markiert. Die Person hat hier schon zugestimmt. */
    private fun pictures(rules: String = """{"files":false,"self":true,"media":["DCIM"]}"""): FakeServer {
        val fake = enrolled(rules)
        Saves(context).agree(Saves.MEDIA, true)
        val normal = fake.special
        fun text(value: Any) = 200 to value.toString().toByteArray()
        fake.special = { call ->
            val path = call.path.substringAfter(Media.PATH, "-").substringBefore('?')
            when {
                path == "/state" -> text(JSONArray(shots.filter { !it.has("deleted_at") }.map { JSONArray(listOf(it.getString("path"), it.getLong("size"), it.getLong("modified"))) }))
                path == "" -> {
                    val old = shots.firstOrNull { it.getString("path") == call.body.getString("path") && it.getString("sha256") == call.body.getString("sha256") }
                    if (old != null) old.remove("deleted_at") else shots += call.body.put("id", shots.size + 1)
                    text(JSONObject().put("id", old?.getInt("id") ?: shots.size).put("missing", !blobs.containsKey(call.body.getString("sha256"))))
                }
                path == "/gone" -> { shots.filter { it.getString("path") in call.body.getJSONArray("paths").strings() }.forEach { it.put("deleted_at", "2026-12-24T02:00:00Z") }; text("{}") }
                path == "/list" -> shots.filter { it.has("deleted_at") }.let { gone -> text(JSONObject().put("total", gone.size).put("rows", JSONArray(gone.map {
                    JSONObject(it.toString()).put("name", it.getString("path").substringAfterLast('/')).put("folder", "DCIM/Camera").put("kind", "image").put("preview", true) }))) }
                path.endsWith("/thumb") -> 200 to ByteArray(0)
                path.startsWith("/files/") -> { blobs[path.substringAfterLast('/')] = call.raw; text("{}") }
                Regex("/\\d+").matches(path) -> text(shots[path.drop(1).toInt() - 1])
                Regex("/\\d+/file").matches(path) -> 200 to blobs.getValue(shots[path.split('/')[1].toInt() - 1].getString("sha256"))
                else -> normal(call)
            }
        }
        return fake
    }

    @Test fun deletedPictureComesBack() {
        val fake = pictures()
        val shot = file("DCIM/Camera/a.jpg", "urlaub").apply { setLastModified(1_700_000_000_000) }
        file("DCIM/Camera/b.jpg", "hund")
        file("DCIM/.thumbnails/x.jpg"); file("DCIM/Camera/.trashed-1-c.jpg"); file("Download/privat.pdf")
        Backup(context).run()
        assertEquals(setOf("DCIM/Camera/a.jpg", "DCIM/Camera/b.jpg"), shots.map { it.getString("path") }.toSet())
        assertEquals(2, fake.calls.last { it.path.endsWith("/report") }.body.getInt("media"))
        Backup(context).run()
        assertEquals("Unverändert heißt: nichts schicken", 2, fake.calls.count { it.method == "PUT" })

        shot.delete()
        Backup(context).run()
        val id = shots.single { it.has("deleted_at") }.getInt("id")
        assertEquals("1 zurückgeholt", Media(context).restore(listOf(id)))
        assertEquals("urlaub", shot.readText())
        assertEquals(1_700_000_000_000, shot.lastModified())
        assertFalse("Der Server weiß es sofort", shots.any { it.has("deleted_at") })
        assertEquals("1 schon da", Media(context).restore(listOf(id)))
        assertTrue(shot.parentFile!!.listFiles()!!.none { it.name.startsWith(".rimperio") })
    }

    @Test fun restoringOverwritesNothing() {
        pictures()
        val shot = file("DCIM/a.jpg", "alt")
        Backup(context).run()
        shot.writeText("neues Bild")
        assertEquals("1 zurückgeholt", Media(context).restore(listOf(1)))
        assertEquals("neues Bild", shot.readText())
        assertEquals("alt", content("DCIM/a (RIMPERIO).jpg"))
        blobs.keys.forEach { blobs[it] = "verdreht".toByteArray() }
        shot.delete(); File(shared, "DCIM/a (RIMPERIO).jpg").delete()
        try { Media(context).restore(listOf(1)); fail() } catch (error: Problem) { assertTrue(error.message!!.contains("beschädigt")) }
        assertFalse(shot.exists())
    }

    private fun content(path: String) = File(shared, path).readText()

    /** Ohne Dateizugriff sieht jeder Ordner leer aus – das darf auf dem Server nichts als gelöscht markieren. */
    @Test fun missingAccessIsNotDeletion() {
        val fake = pictures()
        file("DCIM/Camera/a.jpg").let { Backup(context).run(); it.delete() }
        fileAccess(false)
        Backup(context).run()
        assertTrue(shots.none { it.has("deleted_at") })
        assertFalse(fake.calls.last { it.path.endsWith("/report") }.body.getBoolean("access"))
        try { Media(context).restore(listOf(1)); fail() } catch (error: Problem) { assertTrue(error.message!!.contains("Dateizugriff")) }
    }

    @Test fun fullServerStopsAndSaysSo() {
        val fake = pictures()
        file("DCIM/Camera/a.jpg"); file("DCIM/b.jpg")
        val normal = fake.special
        fake.special = { if (it.path == Media.PATH) 507 to """{"error":"Der Platz für Bilder ist voll (1 GB)."}""".toByteArray() else normal(it) }
        try { Backup(context).run(); fail() } catch (error: Problem) { assertTrue(error.message!!.contains("voll")) }
        assertEquals("Nach dem ersten ist Schluss", 1, fake.calls.count { it.path == Media.PATH })
        assertTrue(fake.calls.last { it.path.endsWith("/report") }.body.getString("error").contains("voll"))
    }

    @Test fun pictureStaysInSharedStorage() {
        for (bad in listOf("../x", "DCIM/../../x", "/etc/x", "", "DCIM//x"))
            try { Media.place(shared, bad); fail(bad) } catch (_: Problem) { }
        assertEquals("a.jpg", Media.place(shared, "DCIM/a.jpg").name)
    }

    @Test fun serverBringsPictureBack() {
        val fake = pictures()
        val shot = file("DCIM/a.jpg", "urlaub")
        Backup(context).run()
        shot.delete()
        fake.answers += """{"commands":[{"uuid":"m1","kind":"file_restore","values":{"ids":[1]}}]}"""
        assertTrue(Engine.sync(context))
        until { fake.checkins().any { body -> body.optJSONArray("results").objects().any { it.getString("uuid") == "m1" } } }
        val result = fake.checkins().flatMap { it.optJSONArray("results").objects() }.first { it.getString("uuid") == "m1" }
        assertEquals("1 zurückgeholt", result.getJSONObject("result").getString("text"))
        assertEquals("urlaub", shot.readText())
    }

    @Test fun picturePages() {
        pictures()
        val shot = file("DCIM/Camera/a.jpg", "urlaub")
        Backup(context).run()
        shot.delete()
        Backup(context).run()
        val main: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(main.has("Gelöschte Dateien zurückholen") && main.has("Ihre Bilder und Videos aus DCIM"))
        val list: Activity = Robolectric.buildActivity(MediaActivity::class.java).setup().get()
        until { list.has("Ausgewählte zurückholen") }
        assertTrue(list.has("a.jpg"))
        list.draw("9-bilder")
        store.policy = JSONObject().put("token", "t").put("app_backup", JSONObject("""{"files":true,"self":true}"""))
        val plain = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(!plain.has("Gelöschte Dateien zurückholen") && plain.has("Nicht: Fotos"))
    }

    /** Ohne Zustimmung geht kein Bild hinaus – auch nicht, wenn der Dateizugriff schon eingeschaltet ist. */
    @Test fun picturesNeedConsent() {
        val fake = enrolled("""{"files":true,"self":true,"media":["DCIM"]}""")
        file("DCIM/Camera/a.jpg")
        Backup(context).run()
        assertTrue(fake.calls.none { it.path.startsWith(Media.PATH) })
        assertFalse(fake.calls.last { it.path.endsWith("/report") }.body.has("media"))
        assertEquals("grant", Saves(context).report().getString("media"))
        // Wer vor 1.10 schon Bilder gesichert hat, muss nicht noch einmal gefragt werden.
        store.putJson("backup_last", JSONObject("""{"media":3,"access":true}"""))
        assertEquals("ok", Saves(context).report().getString("media"))
        Saves(context).agree(Saves.MEDIA, false)
        assertEquals("off", Saves(context).report().getString("media"))
    }

    /** Der ganze Speicher: ohne Verstecktes, ohne was Android den Apps vorbehält, ohne was schon mit der App gesichert ist. */
    @Test fun allFilesButNothingTwice() {
        pictures("""{"files":true,"self":true,"media":[""]}""")
        Saves(context).agree(Saves.FILES, true)
        app(WA)
        listOf("DCIM/a.jpg", "Download/rechnung.pdf", "notiz.txt", "Android/media/$WA/WhatsApp/Media/bild.jpg", "Android/media/$WA/WhatsApp/Databases/msgstore.db.crypt15",
            "Android/media/de.fremd/x.txt", "Android/data/de.app/geheim.txt", "Android/obb/spiel.obb", ".versteckt/x", "Download/.halb.pdf").forEach { file(it) }
        val done = Backup(context).run()
        assertEquals(setOf("DCIM/a.jpg", "Download/rechnung.pdf", "notiz.txt", "Android/media/$WA/WhatsApp/Media/bild.jpg", "Android/media/de.fremd/x.txt"),
            shots.map { it.getString("path") }.toSet())
        assertEquals("1 App, 5 Dateien neu gesichert", done.toString())
        assertTrue(Robolectric.buildActivity(MainActivity::class.java).setup().get().has("Alle Dateien im gemeinsamen Speicher"))
    }

    /** Nicht alle Dateien, aber die Bilder. */
    @Test fun onlyPicturesOfAllFiles() {
        pictures("""{"files":false,"self":true,"media":[""]}""")
        Saves(context).agree(Saves.FILES, false)
        file("DCIM/a.jpg"); file("Download/privat.pdf")
        Backup(context).run()
        assertEquals(listOf("DCIM/a.jpg"), shots.map { it.getString("path") })
        assertEquals("part", Saves(context).report().getString("media"))
        Saves(context).agree(Saves.MEDIA, false)
        assertEquals("off", Saves(context).report().getString("media"))
        assertTrue(Saves(context).media().isEmpty())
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
