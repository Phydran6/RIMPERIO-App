/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/AgentTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Prüfungen der Verwaltungs-App ohne Gerät: Soll-Zustand, Anmeldung über HTTPS, Befehle, Abmelden.
 */
package de.phytech.rimperio.mdm

import android.app.Application
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.UserManager
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.ConscryptMode
import java.io.File
import java.net.InetAddress
import java.net.Socket
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import kotlin.concurrent.thread

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 33])
@ConscryptMode(ConscryptMode.Mode.OFF)
class AgentTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val users = context.getSystemService(UserManager::class.java)
    private val store = Store(context)
    private var server: FakeServer? = null

    @Before fun owner() {
        shadowOf(dpm).setDeviceOwner(Admin.component(context))
        shadowOf(context as Application).grantPermissions(*Policy.OWN.toTypedArray())
    }

    @After fun stop() { server?.close() }

    private fun policy(text: String) = JSONObject(text.trimIndent())

    // --- Soll-Zustand ------------------------------------------------------------------------
    @Test fun restrictionsComeAndGo() {
        val report = Policy(context, store).apply(policy("""{"restrictions":["no_config_wifi","no_safe_boot"],"off":["camera"]}"""))
        assertEquals("", report.getString("restriction:no_config_wifi"))
        assertEquals("", report.getString("off:camera"))
        assertTrue(dpm.getCameraDisabled(Admin.component(context)))
        Policy(context, store).apply(policy("""{"restrictions":["no_safe_boot"]}"""))
        assertFalse(users.hasUserRestriction("no_config_wifi"))
        assertTrue(users.hasUserRestriction("no_safe_boot"))
        assertFalse(dpm.getCameraDisabled(Admin.component(context)))
    }

    @Test fun oneErrorDoesNotStopTheRest() {
        val report = Policy(context, store).apply(policy("""{"off":["gibt_es_nicht","camera"],"restrictions":["no_config_wifi"]}"""))
        assertTrue(report.getString("off:gibt_es_nicht").contains("kennt diese App noch nicht"))
        assertEquals("", report.getString("off:camera"))
        assertEquals("", report.getString("restriction:no_config_wifi"))
    }

    @Test fun lostModeKeepsItsRestrictions() {
        Policy(context, store).apply(policy("""{"restrictions":["no_factory_reset"]}"""))
        store.lost = JSONObject().put("on", true)
        Policy(context, store).apply(policy("{}"))
        assertTrue(users.hasUserRestriction("no_factory_reset"))
    }

    @Test fun kioskFeatures() {
        assertEquals(DevicePolicyManager.LOCK_TASK_FEATURE_NONE, Kiosk.features(emptyList()))
        // Benachrichtigungen ohne Home-Taste lehnt Android ab.
        assertEquals(DevicePolicyManager.LOCK_TASK_FEATURE_NOTIFICATIONS or DevicePolicyManager.LOCK_TASK_FEATURE_HOME,
            Kiosk.features(listOf("notifications")))
    }

    @Test fun kioskPauseEndsWithNewSettings() {
        store.policy = policy("""{"kiosk":{"url":"https://a","exit_code":"1"}}""")
        store.putJson("kiosk_pause", JSONObject().put("config", Kiosk.config(store).toString()))
        assertTrue(Kiosk.paused(store))
        store.policy = policy("""{"kiosk":{"url":"https://b","exit_code":"1"}}""")
        assertFalse(Kiosk.paused(store))
    }

    // --- Kleinteile ------------------------------------------------------------------------------
    @Test fun appConfiguration() {
        val bundle = Apps.bundle(policy("""{"an":true,"port":443,"name":"x","liste":["a","b"],"mehr":{"k":"v"},"zeilen":[{"n":1}],"leer":null}"""))
        assertTrue(bundle.getBoolean("an"))
        assertEquals(443, bundle.getInt("port"))
        assertEquals(listOf("a", "b"), bundle.getStringArray("liste")!!.toList())
        assertEquals("v", bundle.getBundle("mehr")!!.getString("k"))
        assertEquals(1, bundle.getParcelableArray("zeilen")!!.size)
        assertFalse(bundle.containsKey("leer"))
    }

    @Test fun certificateRequestIsValid() {
        val pair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        val pem = Pkcs10.pem(pair.public) { Signature.getInstance("SHA256withECDSA").run { initSign(pair.private); update(it); sign() } }
        val file = File.createTempFile("anfrage", ".pem").apply { writeText(pem) }
        val check = ProcessBuilder("keytool", "-printcertreq", "-file", file.path).redirectErrorStream(true).start()
        val text = check.inputStream.bufferedReader().readText()
        assertEquals(text, 0, check.waitFor())
        assertTrue(text, text.contains("256") && text.contains("EC"))
    }

    @Test fun certificatesRenewInTime() {
        val entry = JSONObject().put("from", 0L).put("until", 1000L)
        assertFalse(Certs.due(entry, 700))
        assertTrue(Certs.due(entry, 801))
    }

    // --- Mit einem Server ---------------------------------------------------------------------------
    @Test fun enrollOnlyWithTheRightCertificate() {
        val fake = FakeServer().also { server = it }
        try {
            Engine.enroll(context, fake.url, "CODE", "00".repeat(32))
            fail("Ein fremdes Zertifikat darf nicht durchgehen")
        } catch (error: java.io.IOException) {
            assertTrue(error.message!!.contains("passt nicht zur Einladung"))
        }
        assertTrue("Vor der Prüfung darf nichts Geheimes hinaus", fake.calls.all { it.path.endsWith("/ca") && it.auth == null })
        try {
            Engine.enroll(context, fake.url, "CODE", "")
            fail("Ohne Prüfsumme gilt nur, was Android kennt")
        } catch (_: java.io.IOException) { }
        assertFalse(store.enrolled)
        Engine.enroll(context, fake.url, "CODE", fake.pin)
        assertTrue(store.enrolled)
        assertEquals("owner", fake.calls.last().body.getString("mode"))
    }

    @Test fun plainHttpIsRefused() {
        try {
            Engine.enroll(context, "http://127.0.0.1:1", "CODE", "")
            fail()
        } catch (error: java.io.IOException) {
            assertTrue(error.message!!.contains("https://"))
        }
    }

    private fun enrolled() = FakeServer().also { server = it; Engine.enroll(context, it.url, "CODE", it.pin); it.calls.clear() }

    @Test fun syncAppliesAndReports() {
        val fake = enrolled()
        fake.answers += """{"commands":[{"uuid":"u1","kind":"lock","values":{}}],"policy":{"token":"t1","again":"a1","off":["camera"],"apps":[]}}"""
        assertTrue(Engine.sync(context))
        assertTrue(dpm.getCameraDisabled(Admin.component(context)))
        val second = fake.checkins()[1]
        assertEquals("t1", second.getString("policy"))
        assertEquals("a1", second.getString("applied"))
        assertEquals("", second.getJSONObject("report").getString("off:camera"))
        assertEquals("u1", second.getJSONArray("results").getJSONObject(0).getString("uuid"))
        assertTrue(second.has("apps"))
        assertTrue("Der Schlüssel fehlt", fake.calls.all { it.auth == "Bearer geheim" })
        assertEquals(0, store.results.length())
    }

    @Test fun aCommandRunsOnlyOnce() {
        val fake = enrolled()
        val same = """{"commands":[{"uuid":"u1","kind":"logs","values":{}}]}"""
        fake.answers += listOf(same, same)
        Engine.sync(context)
        val results = fake.checkins().flatMap { it.optJSONArray("results").objects() }
        assertEquals(1, results.size)
        assertTrue(results[0].getJSONObject("result").getString("text").contains("Angemeldet"))
    }

    @Test fun resultsSurviveAnOutage() {
        val fake = enrolled()
        store.results = JSONArray("""[{"uuid":"alt","error":""}]""")
        fake.status = 503
        assertFalse(Engine.sync(context))
        assertEquals(1, store.results.length())
        fake.status = 200
        assertTrue(Engine.sync(context))
        assertEquals(0, store.results.length())
    }

    @Test fun wipeReportsFirst() {
        val fake = enrolled()
        fake.answers += """{"commands":[{"uuid":"w","kind":"wipe","values":{"external_storage":true}}]}"""
        Engine.sync(context)
        val last = fake.checkins().last()
        assertTrue(last.getBoolean("partial"))
        assertEquals("w", last.getJSONArray("results").getJSONObject(0).getString("uuid"))
        assertTrue("Scheitert das Löschen, versucht es die App wieder", store.json("wipe").getBoolean("external"))
    }

    @Test fun releasedDeviceForgetsEverything() {
        val fake = enrolled()
        fake.answers += """{"commands":[],"policy":{"token":"t1","off":["camera"]}}"""
        Engine.sync(context)
        fake.status = 410
        assertTrue(Engine.sync(context))
        assertFalse(store.enrolled)
        assertFalse(dpm.getCameraDisabled(Admin.component(context)))
        assertNull(store.resetToken)
    }

    /** Ein Proxy oder die Anmeldeseite eines WLANs antwortet mit einer Webseite. */
    @Test fun foreignAnswerCountsAsUnreachable() {
        val fake = enrolled()
        fake.answers += "<html>Bitte anmelden</html>"
        assertFalse(Engine.sync(context))
        assertEquals("Keine Verbindung zum Server", store.error)
        assertTrue(Engine.sync(context))
        assertEquals("", store.error)
    }

    @Test fun brokenConnectionRetriesSoonButNotForever() {
        val apps = Apps(context, store)
        var loads = 0
        fun load(error: Exception) = runCatching { apps.attempt("de.app", 5) { loads++; throw error } }
        repeat(10) { load(java.io.IOException("abgerissen")) }
        assertEquals("Einmal und drei Wiederholungen, dann Pause", 4, loads)
        store.putJson("tries", JSONObject())
        repeat(5) { load(Problem("Die App passt nicht zu diesem Gerät")) }
        assertEquals("Passt sie nicht, hilft Wiederholen nicht", 5, loads)
        store.putJson("tries", JSONObject())
        repeat(5) { load(Refused(404, "Gibt es nicht")) }
        assertEquals(6, loads)
    }

    /** Auch auf verwalteten Geräten: Ein Update, das sich nicht installieren lässt, wird nicht bei jeder Meldung neu geladen. */
    @Test fun failedSelfUpdateIsNotLoadedEveryTime() {
        val fake = enrolled()
        fake.special = { if (it.path.endsWith("/agent.apk")) 404 to ByteArray(0) else null }
        val agent = JSONObject().put("version", "99.0.0").put("version_code", 99_000_000).put("sha256", "00".repeat(32))
        repeat(4) { Apps(context, store).updateSelf(agent) }
        assertEquals(1, fake.calls.count { it.path.endsWith("/agent.apk") })
    }

    @Test fun manyNewAppsAreOneReport() {
        val fake = enrolled()
        val loop = Loop(org.robolectric.Robolectric.buildService(Stay::class.java).get(), thrifty = false)
        repeat(20) { loop.arrived() }
        val end = System.currentTimeMillis() + 15_000
        while (fake.checkins().isEmpty() && System.currentTimeMillis() < end) Thread.sleep(50)
        Thread.sleep(1_000)
        assertEquals(1, fake.checkins().size)
    }

    /** Beim Einschalten fehlt das Netz meist noch. Dann wartet Android darauf, statt dass die Meldung ausfällt. */
    @Test fun restartReportsOnceThereIsANetwork() {
        enrolled()
        context.registerReceiver(Restart(), android.content.IntentFilter(android.content.Intent.ACTION_MY_PACKAGE_REPLACED))
        context.sendBroadcast(android.content.Intent(android.content.Intent.ACTION_MY_PACKAGE_REPLACED))
        shadowOf(android.os.Looper.getMainLooper()).idle()
        val job = context.getSystemService(android.app.job.JobScheduler::class.java).getPendingJob(Schedule.SOON)!!
        assertFalse(job.isPeriodic)
        assertEquals(android.app.job.JobInfo.NETWORK_TYPE_ANY, job.networkType)
    }

    @Test fun betaUntilTwo() {
        assertTrue(BuildInfo.beta("1.19.0"))
        assertFalse(BuildInfo.beta("2.0.0"))
    }

    @Test fun damagedDownloadIsRefused() {
        val fake = enrolled()
        val file = File(context.cacheDir, "x.apk")
        try {
            Api(store).download("/datei", file, "00".repeat(32))
            fail()
        } catch (error: java.io.IOException) {
            assertTrue(error.message!!.contains("beschädigt"))
        }
        assertFalse(file.exists())
        Api(store).download("/datei", file, Api.hex(java.security.MessageDigest.getInstance("SHA-256").digest(fake.file)))
        assertEquals(fake.file.size.toLong(), file.length())
    }
}

/** Schlüssel und selbst ausgestelltes Zertifikat, Kennwort „geheim1“. */
internal fun homelab(): KeyStore {
    val home = File.createTempFile("schluessel", ".p12").apply { delete() }
    val make = ProcessBuilder("keytool", "-genkeypair", "-alias", "a", "-keyalg", "EC", "-dname", "CN=Homelab", "-ext", "san=ip:127.0.0.1",
        "-validity", "30", "-storetype", "PKCS12", "-storepass", "geheim1", "-keystore", home.path).redirectErrorStream(true).start()
    val text = make.inputStream.bufferedReader().readText()
    check(make.waitFor() == 0) { text }
    return KeyStore.getInstance("PKCS12").apply { home.inputStream().use { load(it, "geheim1".toCharArray()) } }
}

/** RIMPERIO-Server im Kleinen – mit HTTPS und eigenem Zertifikat, wie im Homelab. */
class FakeServer {
    class Call(val path: String, val auth: String?, val body: JSONObject, val method: String = "", val raw: ByteArray = ByteArray(0))

    val calls: MutableList<Call> = java.util.Collections.synchronizedList(mutableListOf())
    val answers = java.util.ArrayDeque<String>()
    val file = ByteArray(200_000) { it.toByte() }
    @Volatile var status = 200
    /** Antwort auf Einladung und Anmeldung; darüber hinaus zählt [status]. */
    @Volatile var inviteStatus = 200
    /** Art der Einladung. "" = älterer Server, der sie nicht nennt. */
    @Volatile var channel = "work"
    /** Familie („home“) oder Enterprise. "" = älterer Server, der es nicht sagt. */
    @Volatile var mode = "company"
    /** Eigene Antworten für einen Test: null = wie sonst. */
    @Volatile var special: (Call) -> Pair<Int, ByteArray>? = { null }
    private val pem: String
    val pin: String
    val url: String
    private val server: SSLServerSocket

    init {
        val keys = homelab()
        val raw = keys.getCertificate("a").encoded
        pin = Api.hex(java.security.MessageDigest.getInstance("SHA-256").digest(raw))
        pem = "-----BEGIN CERTIFICATE-----\n${Base64.getMimeEncoder().encodeToString(raw)}\n-----END CERTIFICATE-----\n"
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keys, "geheim1".toCharArray()) }
        val tls = SSLContext.getInstance("TLS").apply { init(managers.keyManagers, null, null) }
        server = tls.serverSocketFactory.createServerSocket(0, 20, InetAddress.getByName("127.0.0.1")) as SSLServerSocket
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val socket = try { server.accept() } catch (_: java.io.IOException) { break }
                // Bricht die App den Handschlag ab (falsches Zertifikat), endet nur diese Verbindung.
                thread(isDaemon = true) { try { socket.use { answer(it) } } catch (error: Exception) { error.printStackTrace() } }
            }
        }
        url = "https://127.0.0.1:${server.localPort}"
    }

    fun checkins() = calls.filter { it.path.endsWith("/checkin") }.map { it.body }

    private fun line(input: java.io.InputStream): String {
        val out = java.io.ByteArrayOutputStream()
        while (true) {
            val next = input.read()
            if (next < 0 || next == 10) return out.toString("UTF-8").trim()
            out.write(next)
        }
    }

    private fun answer(socket: Socket) {
        val input = socket.getInputStream().buffered()
        val first = line(input).split(" ")
        val path = first.getOrNull(1) ?: return
        val headers = generateSequence { line(input).ifEmpty { null } }.associate { it.substringBefore(":").lowercase() to it.substringAfter(":").trim() }
        val body = ByteArray(headers["content-length"]?.toInt() ?: 0).also { java.io.DataInputStream(input).readFully(it) }
        val json = if (body.isEmpty() || first[0] == "PUT") JSONObject() else JSONObject(body.toString(Charsets.UTF_8))
        val call = Call(path, headers["authorization"], json, first[0], body)
        calls += call
        var code = 200
        val own = special(call)
        val out = when {
            own != null -> { code = own.first; own.second }
            path.endsWith("/ca") -> pem.toByteArray()
            path == "/datei" -> file
            inviteStatus != 200 && (path.endsWith("/android/enroll") || path.endsWith("/android/progress")) -> {
                code = inviteStatus
                """{"error":"Diese Einladung ist abgelaufen."}""".toByteArray()
            }
            path.endsWith("/android/progress") -> JSONObject().put("org", "Muster").apply {
                if (channel.isNotEmpty()) put("channel", channel)
                if (mode.isNotEmpty()) put("mode", mode)
            }.toString().toByteArray()
            path.endsWith("/android/enroll") -> """{"device_id":1,"token":"geheim","org":"Muster","ownership":"company"}""".toByteArray()
            status != 200 -> { code = status; """{"error":"Nein"}""".toByteArray() }
            else -> (if (call.body.optBoolean("partial")) null else answers.poll())?.toByteArray() ?: """{"commands":[]}""".toByteArray()
        }
        val output = socket.getOutputStream()
        output.write("HTTP/1.1 $code Antwort\r\nContent-Length: ${out.size}\r\nConnection: close\r\n\r\n".toByteArray())
        output.write(out)
        output.flush()
    }

    fun close() = server.close()
}
