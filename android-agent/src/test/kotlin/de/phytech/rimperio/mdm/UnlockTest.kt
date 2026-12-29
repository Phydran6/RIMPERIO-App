/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/UnlockTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.18.10.00
 * Beschreibung: Prüfungen der Freischaltung am Handy: Koppeln, Verbinden, Rechte erteilen, volle Verwaltung, Aufräumen – gegen ein nachgebautes Handy.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.app.Application
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Looper
import android.provider.Settings
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.IOException
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.math.BigInteger
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.PublicKey
import java.security.cert.X509Certificate
import java.time.Duration
import java.util.Base64
import java.util.Collections
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager
import kotlin.concurrent.thread

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "de-w411dp-h891dp-xhdpi", shadows = [WorkPolicy::class])
@ConscryptMode(ConscryptMode.Mode.OFF)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class UnlockTest {
    @get:org.junit.Rule val pages = ClosePages()
    private val context: Context = RuntimeEnvironment.getApplication()
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val store = Store(context)
    private val name = context.packageName
    private var phone: FakePhone? = null

    @Before fun enrolled() {
        store.token = "geheim"
        store.kind = "app"
        store.channel = "app"
        store.org = "Familie Muster"
        store.server = "https://127.0.0.1:1"
        store.policy = JSONObject("""{"controls":{"set":[],"read":[]},"report":{"full":true},"org":{"name":"Familie Muster"}}""")
        Unlock.patience = 0
        Unlock.stubborn = 0
    }

    @After fun stop() {
        Unlock.stop(context)
        Finder.scan = Finder::open
        phone?.close()
    }

    private fun hex(raw: ByteArray) = raw.joinToString("") { "%02x".format(it) }
    private fun bytes(from: Int, until: Int) = ByteArray(until - from) { (from + it).toByte() }

    // --- Koppeln ------------------------------------------------------------------------------------------
    /** Werte aus einer zweiten, unabhängigen Umsetzung, die sich mit Googles „adb pair“ verstanden hat. */
    @Test fun passwordExchangeMatchesGoogles() {
        val password = "123456".toByteArray() + bytes(0, 64)
        val (client, server) = "adb pair client\u0000".toByteArray() to "adb pair server\u0000".toByteArray()
        val a = Spake2(true, client, server, password, bytes(0, 64))
        val b = Spake2(false, server, client, password, bytes(64, 128))
        assertEquals("001c2afa55b8c2de1d12a38958367cb5c27e95411595e7bbeb37ca5f6a2375df", hex(a.message))
        assertEquals("229166379209e3209eaa352ccd1736af9049c560686d7d47467905f3127e7c98", hex(b.message))
        val key = "9cb6d1ad4d53a88d85d5e764ac6ca14348e53f15ce0fb36e6f70c6cfdcc8f2c4a16f486a3c868cc56e332a237d234e614bebfdb9ce0c94d559955d8111eff68d"
        assertEquals(key, hex(a.finish(b.message)))
        assertEquals(key, hex(b.finish(a.message)))
        assertEquals("cbe6f2c97cb0918dd248903b1bbdd2f5", hex(Pairing.hkdf(Der.hex(key), "adb pairing_auth aes-128-gcm key".toByteArray())))
        try { a.finish(ByteArray(32) { 2 }); fail() } catch (_: IOException) { }           // kein Punkt auf der Kurve
    }

    /** Gegenseite beim Koppeln: rechnet mit dem Code, den das Handy anzeigt. Rückgabe: der Schlüssel, den sie bekam. */
    private fun pairing(shown: String, entered: String, key: AdbKey): Pair<Exception?, String?> {
        val material = bytes(100, 164)
        val toPhone = PipedOutputStream()
        val toApp = PipedOutputStream()
        val phoneIn = DataInputStream(PipedInputStream(toPhone, 20_000))
        val appIn = DataInputStream(PipedInputStream(toApp, 20_000))
        var got: String? = null
        val phone = thread {
            fun read(kind: Int): ByteArray {
                assertEquals(1, phoneIn.readUnsignedByte())
                assertEquals(kind, phoneIn.readUnsignedByte())
                return ByteArray(phoneIn.readInt()).also { phoneIn.readFully(it) }
            }
            fun write(kind: Int, data: ByteArray) = toApp.write(ByteBuffer.allocate(6 + data.size).put(1).put(kind.toByte()).putInt(data.size).put(data).array())
            val side = Spake2(false, "adb pair server\u0000".toByteArray(), "adb pair client\u0000".toByteArray(), shown.toByteArray() + material)
            val their = read(0)
            write(0, side.message)
            val secret = SecretKeySpec(Pairing.hkdf(side.finish(their), "adb pairing_auth aes-128-gcm key".toByteArray()), "AES")
            fun crypt(mode: Int, data: ByteArray) = Cipher.getInstance("AES/GCM/NoPadding").run { init(mode, secret, GCMParameterSpec(128, ByteArray(12))); doFinal(data) }
            runCatching {
                val info = crypt(Cipher.DECRYPT_MODE, read(1))
                assertEquals(8192, info.size)
                got = info.drop(1).takeWhile { it != 0.toByte() }.toByteArray().toString(Charsets.UTF_8)
                write(1, crypt(Cipher.ENCRYPT_MODE, ByteArray(8192)))
            }
            toApp.close()                                       // falscher Code: Android legt einfach auf
        }
        val error = runCatching { Pairing.talk(appIn, toPhone, entered, material, key) }.exceptionOrNull() as Exception?
        phone.join(5_000)
        return error to got
    }

    @Test fun pairsWithTheRightCodeOnly() {
        val key = AdbKey.create()
        val (error, got) = pairing("482913", "482913", key)
        assertNull(error)
        assertEquals(key.peer("rimperio@handy").toString(Charsets.UTF_8).trimEnd('\u0000'), got)
        val (wrong, nothing) = pairing("482913", "482914", key)
        assertTrue("$wrong", wrong is Problem && "Code stimmt nicht" in wrong.message!!)
        assertNull(nothing)
    }

    @Test fun keyIsWrittenTheWayAdbWantsIt() {
        val key = AdbKey.create()
        val text = key.peer("wer@wo").toString(Charsets.UTF_8)
        assertTrue(text.endsWith(" wer@wo\u0000"))
        val raw = ByteBuffer.wrap(Base64.getDecoder().decode(text.substringBefore(' '))).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(524, raw.capacity())
        assertEquals(64, raw.getInt())
        val inverse = BigInteger.valueOf(raw.getInt().toLong() and 0xffffffffL)
        val word = BigInteger.ONE.shiftLeft(32)
        val n = BigInteger(1, ByteArray(256).also { raw.get(it) }.reversedArray())
        val square = BigInteger(1, ByteArray(256).also { raw.get(it) }.reversedArray())
        assertEquals(2048, n.bitLength())
        assertEquals(word - BigInteger.ONE, (inverse * n).mod(word))
        assertEquals(BigInteger.ONE.shiftLeft(4096).mod(n), square)
        assertEquals(65537, raw.getInt())
        assertArrayEquals("Nach einem Neustart derselbe Schlüssel", key.peer("x"), AdbKey.load(key.text).peer("x"))
    }

    @Test fun readsTheCodeHoweverItIsTyped() {
        assertEquals(0 to "123456", Unlock.read("123456"))
        assertEquals(0 to "123456", Unlock.read(" 123 456 "))
        assertEquals(41235 to "123456", Unlock.read("192.168.1.5:41235 123456"))
        assertEquals(41235 to "012345", Unlock.read("41235 012345"))
        for (wrong in listOf("", "abc", "12345", "1234567", "12 34 5")) assertNull(wrong, Unlock.read(wrong))
    }

    // --- Verbindung zur Shell --------------------------------------------------------------------------------
    @Test fun packetsSurviveTheTrip() {
        val out = ByteArrayOutputStream()
        Adb.send(out, Adb.OPEN, 5, 6, "shell:id\u0000".toByteArray())
        val raw = out.toByteArray()
        assertEquals("OPEN", raw.copyOf(4).toString(Charsets.US_ASCII))
        val back = Adb.receive(DataInputStream(ByteArrayInputStream(raw)))
        assertEquals(listOf(Adb.OPEN, 5, 6), listOf(back.command, back.first, back.second))
        assertEquals("shell:id\u0000", back.data.toString(Charsets.UTF_8))
        raw[20] = (raw[20] + 1).toByte()
        try { Adb.receive(DataInputStream(ByteArrayInputStream(raw))); fail() } catch (_: IOException) { }
        try { Adb.receive(DataInputStream(ByteArrayInputStream("HTTP/1.1 400 Bad Request\r\n\r\n".toByteArray()))); fail() } catch (_: IOException) { }
    }

    @Test fun runsCommandsOnThePhone() {
        val fake = FakePhone { command -> if (command == "id") 0 to "uid=2000(shell)\nzweite Zeile" else 1 to "nicht gefunden" }.also { phone = it }
        val key = AdbKey.create()
        Adb.connect(fake.port, key).use { adb ->
            assertEquals("uid=2000(shell)\nzweite Zeile", adb.run("id"))
            assertEquals(1 to "nicht gefunden", adb.attempt("gibtsnicht"))
            try { adb.run("gibtsnicht"); fail() } catch (error: Problem) { assertEquals("nicht gefunden", error.message) }
        }
        val known = fake.keys.single()
        assertArrayEquals("Der Schlüssel aus der Kopplung weist aus", key.peer("x"), AdbKey(AdbKey.create().let { it.javaClass.getDeclaredField("private").apply { isAccessible = true }.get(it) as java.security.PrivateKey },
            known as java.security.interfaces.RSAPublicKey).peer("x"))
        ServerSocket(0, 1, InetAddress.getByName(AdbKey.HOST)).use { other ->
            thread { runCatching { other.accept().use { it.getOutputStream().write("SSH-2.0-irgendwas\r\n und noch viel mehr Text\r\n".toByteArray()); Thread.sleep(300) } } }
            try { Adb.connect(other.localPort, key, 2_000); fail() } catch (_: IOException) { }
        }
    }

    // --- Der ganze Ablauf ---------------------------------------------------------------------------------------
    private var accounts = ""
    private var users = ""
    /** Dieses Handy lässt einen Bereich nicht per Befehl entfernen (etwa ein Hersteller-geschützter Sicherer Ordner). */
    private var keepsArea = false
    /** Apps, die gerade ruhen. [stubborn]: Dieses Handy lässt sich davon nicht beeindrucken. */
    private val asleep: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())
    private var stubborn = false
    private var dies = ""

    private fun dump(vararg of: Triple<String, String, String>) = "User UserInfo{0:Max:4c13}:\n  Accounts: ${of.size}\n" +
        of.joinToString("") { "    Account {name=${it.second}, type=${it.first}}\n" } + "  RegisteredServicesCache: ${of.size} services\n" +
        of.distinctBy { it.first }.joinToString("") { "    ServiceInfo: AuthenticatorDescription {type=${it.first}}, ComponentInfo{${it.third}/${it.third}.Auth}, uid 10100\n" }
    private val google = Triple("com.google", "mutter@example.org", "com.google.android.gms")
    private val whatsapp = Triple("com.whatsapp", "WhatsApp", "com.whatsapp")

    private fun phone() = FakePhone { command ->
        when {
            command.startsWith("pm grant") -> { shadowOf(context as Application).grantPermissions(Manifest.permission.WRITE_SECURE_SETTINGS); 0 to "" }
            command == "dumpsys account" -> 0 to accounts
            command == "pm list users" -> 0 to "Users:\n\tUserInfo{0:Eigentümer:c13} running$users"
            command.startsWith("pm remove-user") -> if (keepsArea) 255 to "Error: couldn't remove user" else { users = ""; 0 to "Success: removed user" }
            command.startsWith("pm disable-user") -> { asleep += command.substringAfterLast(' '); 0 to "" }
            command.startsWith("pm enable") -> { asleep -= command.substringAfterLast(' '); 0 to "" }
            command.startsWith("pm list packages -d") -> 0 to asleep.joinToString("\n") { "package:$it" }
            command.startsWith("dpm") && users.isNotEmpty() -> 255 to "Not allowed to set the device owner because there are already several users on the device"
            command.startsWith("dpm") && dies.isNotEmpty() && asleep.isNotEmpty() -> { dies = ""; throw IOException("abgerissen") }
            command.startsWith("dpm") && (stubborn || Hurdles.holders(accounts).any { it.app !in asleep }) ->
                255 to "java.lang.IllegalStateException: Not allowed to set the device owner because there are already some accounts on the device"
            command.startsWith("dpm set-device-owner") -> { shadowOf(dpm).setDeviceOwner(Admin.component(context)); 0 to "Success" }
            else -> 0 to ""
        }
    }.also { phone = it; Finder.scan = { listOf(it.port) } }

    // Robolectric legt Zahl und Text getrennt ab, ein Handy speichert beides als Text.
    private fun global(name: String) = Settings.Global.getString(context.contentResolver, name)?.toInt() ?: Settings.Global.getInt(context.contentResolver, name, 0)
    private fun global(name: String, value: Int) = Settings.Global.putString(context.contentResolver, name, "$value")

    /** So steht es, nachdem die Person „Debugging über WLAN“ eingeschaltet und gekoppelt hat. */
    private fun paired(full: Boolean) {
        Unlock.begin(context, full)
        global("adb_wifi_enabled", 1)
        global(Settings.Global.ADB_ENABLED, 1)
        global(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 1)
        store.putJson("unlock", store.json("unlock").put("key", AdbKey.create().text))
        Unlock.resume(context)
    }

    private fun until(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!check()) {
            assertTrue("Wartet vergeblich: $what (${Unlock.stage}, ${Unlock.text})", System.currentTimeMillis() < end)
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(800))
        }
    }

    private fun page() = Robolectric.buildActivity(UnlockActivity::class.java).setup().get()

    @Test fun unlocksAndLeavesNothingBehind() {
        val fake = phone()
        assertFalse(Access.secure(context))
        paired(full = false)
        until("fertig") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue(Access.secure(context))
        assertEquals("pm grant $name android.permission.WRITE_SECURE_SETTINGS", fake.commands.first())
        assertFalse("Volle Verwaltung nur auf Wunsch", fake.commands.any { it.startsWith("dpm") })
        assertEquals("Debugging ist wieder aus", listOf(0, 0, 0), listOf("adb_wifi_enabled", Settings.Global.ADB_ENABLED, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED).map { global(it) })
        assertFalse("Der Schlüssel ist weg", store.json("unlock").has("key"))
        page().let { page -> assertTrue(page.has("RIMPERIO kann jetzt alle Einstellungen steuern")); page.draw("14-freigeschaltet") }
    }

    @Test fun debuggingStaysIfItWasOnBefore() {
        global(Settings.Global.ADB_ENABLED, 1)
        global(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 1)
        phone()
        paired(full = false)
        until("fertig") { Unlock.stage == Unlock.Stage.DONE }
        assertEquals(listOf(0, 1, 1), listOf("adb_wifi_enabled", Settings.Global.ADB_ENABLED, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED).map { global(it) })
    }

    @Test fun accountsStayWhileTheirAppsRest() {
        val fake = phone()
        accounts = dump(google, whatsapp)
        paired(full = true)
        until("Konten im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        assertEquals(Unlock.Way.PAUSE, Unlock.way)
        assertEquals(listOf("com.whatsapp: WhatsApp", "Google: mutter@example.org"), Unlock.hurdles)
        assertFalse("Ohne Einverständnis ruht nichts", fake.commands.any { it.startsWith("pm disable") })
        page().let { page -> assertTrue(page.has("Ihre Konten bleiben")); assertTrue(page.has("mutter@example.org")); page.draw("15-konten") }
        assertFalse("Kontonamen bleiben auf dem Handy", "mutter" in Controls(context, store).report().toString() + store.logText())
        Unlock.resume(context, pause = true)
        until("volle Verwaltung") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue(Setup.owner(context))
        assertEquals("owner", store.kind)
        assertFalse(Setup.pending(context))
        assertEquals("Alle Apps sind wieder wach", emptySet<String>(), asleep)
        assertEquals(emptyList<String>(), Pause.names(store))
        val alarm = fake.commands.indexOfFirst { "sleep ${Pause.LIMIT}; pm enable --user 0 com.google.android.gms; pm enable --user 0 com.whatsapp" in it }
        assertTrue("Erst der Wecker, dann ruhen", alarm in 0 until fake.commands.indexOfFirst { it.startsWith("pm disable-user") })
        assertEquals(0, global("adb_wifi_enabled"))
    }

    @Test fun appsWakeUpEvenIfAndroidRefuses() {
        phone()
        stubborn = true
        accounts = dump(google)
        paired(full = true)
        until("Konten im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        Unlock.resume(context, pause = true)
        until("abgelehnt") { Unlock.stage == Unlock.Stage.BLOCKED && Unlock.way == Unlock.Way.REMOVE }
        assertEquals(emptySet<String>(), asleep)
        page().let { page -> assertTrue(page.has("Konten kurz entfernen")); page.draw("15b-konten-entfernen") }
        stubborn = false
        accounts = dump()
        Unlock.resume(context, pause = true)
        until("volle Verwaltung") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue(Setup.owner(context))
    }

    @Test fun appsWakeUpEvenIfTheLineDrops() {
        phone()
        accounts = dump(google)
        paired(full = true)
        until("Konten im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        dies = "dpm"
        Unlock.resume(context, pause = true)
        until("gescheitert") { Unlock.stage == Unlock.Stage.FAILED }
        assertEquals("Über eine neue Verbindung geweckt", emptySet<String>(), asleep)
        assertEquals(emptyList<String>(), Pause.names(store))
    }

    /** Gelöschte Konten stehen noch im Verlauf und bei anderen Benutzern. Android stört das nicht, also darf es auch die Person nicht aufhalten. */
    @Test fun deletedAccountsDoNotMatter() {
        val fake = phone()
        accounts = dump() + "\n  Active Sessions: 1\n    Account {name=geloescht, type=com.google}\n    ServiceInfo: AuthenticatorDescription {type=com.google}, ComponentInfo{com.google.android.gms/x.Y}, uid 10100\n"
        assertEquals(0, Hurdles.holders(accounts).size)
        paired(full = true)
        until("volle Verwaltung") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue(Setup.owner(context))
        assertFalse(fake.commands.any { it.startsWith("pm disable") || it == "dumpsys account" })
    }

    @Test fun anotherAreaHasToGoFirst() {
        val fake = phone()
        accounts = dump(google)
        users = "\n\tUserInfo{10:Philipp:1030} running"
        paired(full = true)
        until("Bereich im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        assertEquals(Unlock.Way.AREAS, Unlock.way)
        assertTrue(Unlock.hurdles.single().startsWith("Arbeitsprofil „Philipp“"))
        assertFalse(fake.commands.any { it.startsWith("pm disable") })
        page().let { page -> assertTrue(page.has("Ein weiterer Bereich ist im Weg")); page.draw("15a-bereich") }
    }

    @Test fun removesTheAreaItselfOnRequest() {
        val fake = phone()
        users = "\n\tUserInfo{150:Sicherer Ordner:10061030} running"
        paired(full = true)
        until("Bereich im Weg") { Unlock.stage == Unlock.Stage.BLOCKED && Unlock.way == Unlock.Way.AREAS }
        assertFalse("Erst auf Wunsch wird etwas entfernt", fake.commands.any { it.startsWith("pm remove-user") })
        Unlock.resume(context, clear = true)
        until("volle Verwaltung") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue("Den Bereich selbst entfernt", fake.commands.contains("pm remove-user 150"))
        assertTrue(Setup.owner(context))
        assertEquals("owner", store.kind)
    }

    @Test fun whenTheAreaWillNotGoByCommand() {
        phone()
        keepsArea = true
        users = "\n\tUserInfo{150:Sicherer Ordner:10061030} running"
        paired(full = true)
        until("Bereich im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        Unlock.resume(context, clear = true)
        until("von Hand") { Unlock.stage == Unlock.Stage.BLOCKED && "nicht selbst entfernen" in Unlock.text }
        assertEquals(Unlock.Way.AREAS, Unlock.way)
        page().let { page -> assertTrue(page.has("Sicherer Ordner")); page.draw("15c-bereich-bleibt") }
        keepsArea = false                                   // Die Person hat ihn nun von Hand entfernt
        Unlock.resume(context, clear = true)
        until("volle Verwaltung") { Unlock.stage == Unlock.Stage.DONE }
        assertTrue(Setup.owner(context))
    }

    @Test fun neverPausesWhatThePhoneNeeds() {
        for (name in listOf("android", "com.android.systemui", "com.android.settings", context.packageName, "com.x; reboot", "")) assertFalse(name, Pause.allowed(context, name))
        assertTrue(Pause.allowed(context, "com.whatsapp"))
        Settings.Secure.putString(context.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD, "com.touchtype.swiftkey/.Keyboard")
        assertFalse(Pause.allowed(context, "com.touchtype.swiftkey"))
    }

    @Test fun orWithoutFullManagementAfterAll() {
        phone()
        accounts = dump(google)
        paired(full = true)
        until("Konten im Weg") { Unlock.stage == Unlock.Stage.BLOCKED }
        Unlock.settle(context)
        until("fertig") { Unlock.stage == Unlock.Stage.DONE }
        assertFalse(Setup.manages(context))
        assertTrue(Access.secure(context))
        assertEquals(0, global("adb_wifi_enabled"))
    }

    @Test fun refusalNamesTheSwitchOfTheMaker() {
        FakePhone { 255 to "Exception occurred while executing" }.also { phone = it; Finder.scan = { listOf(it.port) } }
        paired(full = false)
        until("gescheitert") { Unlock.stage == Unlock.Stage.FAILED }
        assertTrue(Unlock.text, "abgelehnt" in Unlock.text)
        assertTrue("USB-Debugging (Sicherheitseinstellungen)" in Unlock.refused("Xiaomi"))
        assertTrue("Berechtigungsüberwachung" in Unlock.refused("OPPO"))
        page().let { page -> assertTrue(page.has("Noch einmal beginnen")) }
    }

    @Test fun guideShowsOneStepAtATime() {
        global(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0)
        val page = page()
        assertTrue(page.has("Das erlauben Sie") && page.has("Volle Verwaltung gleich mit einrichten") && page.has("Nicht: Nachrichten, Passwörter"))
        assertEquals("Vor der Zustimmung läuft nichts", Unlock.Stage.OFF, Unlock.stage)
        page.draw("12-freischalten")
        val wanted = android.content.Intent(context, UnlockActivity::class.java).putExtra(UnlockActivity.FULL, true)
        assertTrue(Robolectric.buildActivity(UnlockActivity::class.java, wanted).setup().get().has("Beidem zustimmen und beginnen"))
        Unlock.begin(context, false)
        until("Anleitung") { page.has("Entwickleroptionen einschalten") }
        assertTrue(Stay.wanted(context))
        page.draw("13-anleitung")
        global("adb_wifi_enabled", 1)
        shadowOf(context.getSystemService(android.net.ConnectivityManager::class.java)).setNetworkCapabilities(
            context.getSystemService(android.net.ConnectivityManager::class.java).allNetworks.first(),
            org.robolectric.shadows.ShadowNetworkCapabilities.newInstance().also { shadowOf(it).addTransportType(android.net.NetworkCapabilities.TRANSPORT_WIFI) })
        until("letzter Schritt") { page.has("Keine Benachrichtigung?") }
        Unlock.stop(context)
        assertEquals(Unlock.Stage.OFF, Unlock.stage)
    }

    // --- Stilllegen, volle Verwaltung vom PC ----------------------------------------------------------------------
    @Test fun canBePutOutOfUse() {
        shadowOf(context as Application).grantPermissions(Manifest.permission.WRITE_SECURE_SETTINGS)
        assertTrue(Access.secure(context))
        Unlock.use(context, false)
        assertFalse(Access.secure(context))
        assertTrue(Access.unlocked(context))
        assertFalse(Access.state(context).getBoolean("secure"))
        Unlock.begin(context, true)
        Unlock.stop(context)
        assertFalse("Abgebrochen heißt: bleibt stillgelegt", Access.secure(context))
        Unlock.use(context, true)
        assertTrue(Access.secure(context))
        Leaving.leave(context)
        assertFalse("Nach dem Ende gilt sie für niemanden mehr", Access.secure(context))
    }

    @Test fun fullManagementFromThePcNeedsConsent() {
        shadowOf(dpm).setDeviceOwner(Admin.component(context))
        assertTrue(Setup.pending(context))
        assertFalse("Ohne Zustimmung ändert sich nichts", Setup.owner(context) || Setup.manages(context))
        Notify.consent(context)
        val notes = shadowOf(context.getSystemService(NotificationManager::class.java))
        assertTrue(notes.allNotifications.any { it.extras.getCharSequence("android.title") == "Volle Verwaltung bestätigen" })
        val page = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(page.has("Zustimmen") && page.has("Ablehnen") && page.has("vollständig löschen"))
        page.draw("16-volle-verwaltung")
        Setup.promote(context)
        assertTrue(Setup.owner(context))
        assertEquals("owner", store.kind)
        assertFalse(notes.allNotifications.any { it.extras.getCharSequence("android.title") == "Volle Verwaltung bestätigen" })
    }

    @Test fun fullManagementCanBeDeclined() {
        shadowOf(dpm).setDeviceOwner(Admin.component(context))
        Setup.decline(context)
        assertFalse(dpm.isDeviceOwnerApp(name))
        assertTrue("Die Verwaltung ohne sie bleibt", store.enrolled)
        assertEquals("app", store.kind)
    }

    @Test fun namesWhatIsInTheWay() {
        val areas = Hurdles.users("Users:\n\tUserInfo{0:Max:4c13} running\n\tUserInfo{150:Secure Folder:10061030} running\n\tUserInfo{10:Arbeitsprofil:1030}\n\tUserInfo{95:DUAL_APP:20001030}\n\tUserInfo{11:Gast:404}")
        assertEquals(listOf("Sicherer Ordner „Secure Folder“", "Arbeitsprofil", "Dual Messenger „DUAL_APP“", "Weiterer Benutzer oder Bereich „Gast“"), areas.map { it.substringBefore(". Entfernen: ") })
        val twice = dump(Triple("com.airbnb.android", "a@x.de", "com.airbnb.android"), Triple("com.airbnb.android", "b@x.de", "com.airbnb.android"))
            .replace("Accounts: 2\n", "Accounts: 3\n    Account {name=karteileiche, type=de.fremd.app}\n")
        val gone = "    Account {name=verlauf, type=com.airbnb.android}\n"
        val work = "User UserInfo{10:Arbeit:1030}:\n  Accounts: 1\n    Account {name=firma, type=com.google}\n    ServiceInfo: AuthenticatorDescription {type=com.google}, ComponentInfo{com.google.android.gms/x.Y}, uid 1010100\n"
        assertEquals("Nur, was auf dem Handy selbst zählt", listOf("Airbnb: a@x.de, b@x.de"), Hurdles.accounts(Hurdles.holders(twice + gone + work)) { "Airbnb" })
        assertEquals(0, Hurdles.holders("Accounts: 0").size)
        assertTrue("Konten" in Hurdles.explain("java.lang.IllegalStateException: Not allowed to set the device owner because there are already some accounts on the device"))
        assertTrue("Benutzer" in Hurdles.explain("Not allowed to set the device owner because there are already several users on the device"))
    }
}

/** „Debugging über WLAN“ im Kleinen: verschlüsselt wie das Original, Befehle beantwortet [run]. */
class FakePhone(private val run: (String) -> Pair<Int, String>) : Closeable {
    private val server = ServerSocket(0, 5, InetAddress.getByName(AdbKey.HOST))
    val port get() = server.localPort
    val commands: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val keys: MutableList<PublicKey> = Collections.synchronizedList(mutableListOf())
    private val tls: SSLContext

    init {
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(homelab(), "geheim1".toCharArray()) }
        val anyone = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>, type: String?) { keys += chain[0].publicKey }
            override fun checkServerTrusted(chain: Array<out X509Certificate>?, type: String?) = Unit
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        tls = SSLContext.getInstance("TLSv1.3").apply { init(managers.keyManagers, arrayOf(anyone), null) }
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val line = try { server.accept() } catch (_: IOException) { break }
                thread(isDaemon = true) { runCatching { line.use { serve(it) } } }
            }
        }
    }

    private fun serve(line: Socket) {
        val plain = DataInputStream(line.getInputStream())
        check(Adb.receive(plain).command == Adb.CONNECT)
        Adb.send(line.getOutputStream(), Adb.TLS, 0x01000000, 0)
        check(Adb.receive(plain).command == Adb.TLS)
        val safe = (tls.socketFactory.createSocket(line, AdbKey.HOST, line.port, true) as SSLSocket).apply { useClientMode = false; needClientAuth = true }
        safe.startHandshake()
        val input = DataInputStream(safe.inputStream)
        Adb.send(safe.outputStream, Adb.CONNECT, 0x01000001, 4096, "device::ro.product.name=test\u0000".toByteArray())
        while (true) {
            val packet = Adb.receive(input)
            if (packet.command != Adb.OPEN) continue                     // Quittungen
            val command = packet.data.toString(Charsets.UTF_8).removePrefix("shell:").substringBefore(" 2>&1")
            commands += command
            val (code, said) = run(command)
            Adb.send(safe.outputStream, Adb.OKAY, 7, packet.first)
            for (piece in "$said\n\n@rimperio:$code\n".toByteArray().toList().chunked(11)) Adb.send(safe.outputStream, Adb.WRITE, 7, packet.first, piece.toByteArray())
            Adb.send(safe.outputStream, Adb.CLOSE, 7, packet.first)
        }
    }

    override fun close() = server.close()
}
