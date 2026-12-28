/*
 * Datei:        android-agent/sms/src/test/kotlin/de/phytech/rimperio/sms/SmsTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Prüfungen der Zusatz-App: Wer darf hinein, was kommt heraus, nichts doppelt, und die SMS-App von vorher ist danach wieder dran.
 */
package de.phytech.rimperio.sms

import android.Manifest
import android.app.Activity
import android.app.Application
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.provider.Telephony
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import de.phytech.rimperio.mdm.pack
import de.phytech.rimperio.mdm.unpack
import org.json.JSONObject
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
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.ConscryptMode
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowRoleManager
import org.robolectric.shadows.ShadowTelephony
import java.io.File
import java.time.Duration

/** Der Speicher von Android für SMS, nur klein. Eintragen darf allein die SMS-App; die anderen bekommen 0 und keinen Fehler. */
class SmsShelf : ContentProvider() {
    val db: SQLiteDatabase by lazy { SQLiteDatabase.create(null).apply { execSQL("CREATE TABLE sms (_id INTEGER PRIMARY KEY, date INTEGER, date_sent INTEGER DEFAULT 0, type INTEGER, address, body, read INTEGER DEFAULT 1, seen INTEGER DEFAULT 1, sub_id)") } }
    private val open get() = Telephony.Sms.getDefaultSmsPackage(context) == context!!.packageName

    override fun onCreate() = true
    override fun getType(uri: Uri): String? = null
    override fun query(uri: Uri, columns: Array<out String>?, where: String?, args: Array<out String>?, sort: String?) = db.query("sms", columns, where, args, null, null, sort)
    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        if (!open) return Uri.withAppendedPath(uri, "0")
        if (values!!.getAsString("body") == "boese") return null
        return ContentUris.withAppendedId(uri, db.insertOrThrow("sms", null, ContentValues(values).apply { if (uri.lastPathSegment == "inbox") put("type", 1) }))
    }
    override fun bulkInsert(uri: Uri, values: Array<out ContentValues>) = if (open) values.count { insert(uri, it) != null } else 0
    override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<out String>?) = 0
    override fun delete(uri: Uri, where: String?, args: Array<out String>?) = db.delete("sms", where, args)

    fun rows(columns: String) = db.rawQuery("SELECT $columns FROM sms ORDER BY date, _id", null).use { buildList { while (it.moveToNext()) add((0 until it.columnCount).joinToString("|") { index -> it.getString(index).orEmpty() }) } }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "de-w411dp-h891dp-xhdpi")
@ConscryptMode(ConscryptMode.Mode.OFF)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SmsTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val packages = shadowOf(context.packageManager)
    private val phone = Robolectric.setupContentProvider(SmsShelf::class.java, "sms")
    private val door = Robolectric.setupContentProvider(Door::class.java, "de.phytech.rimperio.sms")
    private val file = File(context.cacheDir, "stand")

    @Before fun phone() {
        packages.getInternalMutablePackageInfo(context.packageName).signatures = arrayOf(Signature("abcd"))
        agent("abcd")
        install(MESSAGES, "Nachrichten")
        role(MESSAGES)
        shadowOf(door).setCallingPackage(Door.AGENT)
        Role.parts(context, false)
        Restore.page = null
        Restore.drop(context)
        Restore.seen = true
    }

    /** Android macht [name] zur SMS-App. */
    private fun role(name: String) {
        ShadowTelephony.ShadowSms.setDefaultSmsPackage(name)
        if (Build.VERSION.SDK_INT < 29) return
        ShadowRoleManager.reset()
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_SMS, name, Process.myUserHandle())
    }

    private fun later(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    private fun agent(key: String) {
        install(Door.AGENT, "RIMPERIO Verwaltung", key)
        val main = ComponentName(Door.AGENT, "${Door.AGENT}.MainActivity")
        packages.addActivityIfNotPresent(main)
        packages.addIntentFilterForActivity(main, android.content.IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
    }

    private fun install(name: String, label: String, key: String = "1234") = packages.installPackage(PackageInfo().apply {
        packageName = name
        signatures = arrayOf(Signature(key))
        applicationInfo = ApplicationInfo().apply { packageName = name; this.name = label; nonLocalizedLabel = label; flags = ApplicationInfo.FLAG_INSTALLED }
    })

    private fun sms(at: Long, number: String, type: Int, text: String, read: Int = 1, sent: Long = 0) =
        phone.db.execSQL("INSERT INTO sms (date, address, type, body, read, date_sent) VALUES (?, ?, ?, ?, ?, ?)", arrayOf<Any>(at, number, type, text, read, sent))

    private fun call(method: String, mode: Int = 0): Bundle {
        if (mode == 0) return context.contentResolver.call(Uri.parse("content://de.phytech.rimperio.sms"), method, null, null)!!
        return ParcelFileDescriptor.open(file, mode).use { context.contentResolver.call(Uri.parse("content://de.phytech.rimperio.sms"), method, null, Bundle().apply { putParcelable("file", it) })!! }
    }
    private fun save(): Bundle { file.delete(); return call("save", ParcelFileDescriptor.MODE_WRITE_ONLY or ParcelFileDescriptor.MODE_CREATE) }
    private fun take() = call("take", ParcelFileDescriptor.MODE_READ_ONLY)

    private fun stand(vararg rows: JSONObject) = pack(file, "rimperio-sms") { out ->
        out.name("messages").beginArray()
        for (row in rows) {
            out.beginObject()
            for (key in row.keys()) out.name(key).let { when (val value = row.get(key)) { is Number -> it.value(value); is Boolean -> it.value(value); else -> it.value(value.toString()) } }
            out.endObject()
        }
        out.endArray()
    }
    private fun row(at: Long, number: String, type: Int, text: String) = JSONObject().put("at", at).put("number", number).put("type", type).put("text", text)

    private fun ActivityController<SmsActivity>.texts(): String {
        val out = mutableListOf<String>()
        fun walk(view: View) { if (view is TextView) out += view.text.toString(); if (view is ViewGroup) for (index in 0 until view.childCount) walk(view.getChildAt(index)) }
        walk(get().findViewById(android.R.id.content))
        return out.joinToString("\n")
    }
    private fun ActivityController<SmsActivity>.tap(title: String) {
        fun find(view: View): Button? = (view as? Button)?.takeIf { it.text == title } ?: (view as? ViewGroup)?.let { group -> (0 until group.childCount).firstNotNullOfOrNull { find(group.getChildAt(it)) } }
        (find(get().findViewById(android.R.id.content)) ?: throw AssertionError("Kein Knopf „$title“ in:\n${texts()}")).performClick()
    }
    /** Die Frage von Android beantworten: [name] wird die SMS-App, null = abgelehnt. Rückgabe: womit gefragt wurde. */
    private fun ActivityController<SmsActivity>.agree(name: String?): Intent {
        val asked = shadowOf(get()).nextStartedActivityForResult.intent
        pause()
        if (name != null) role(name)
        shadowOf(get()).receiveResult(asked, if (name == null) Activity.RESULT_CANCELED else Activity.RESULT_OK, null)
        resume()
        return asked
    }
    private fun open(allow: Boolean = false) = Robolectric.buildActivity(SmsActivity::class.java, Intent().putExtra("allow", allow)).setup()
    private fun settle() {
        val until = System.currentTimeMillis() + 10_000
        while (Restore.running && System.currentTimeMillis() < until) Thread.sleep(10)
        assertFalse("Das Zurückholen hängt", Restore.running)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun ready(name: String) = context.packageManager.getComponentEnabledSetting(ComponentName(context.packageName, "de.phytech.rimperio.sms.$name")) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    // --- Zugang ------------------------------------------------------------------------------
    @Test fun onlyTheAgentGetsIn() {
        fun refused() = runCatching { call("state") }.exceptionOrNull() is SecurityException
        assertFalse(refused())
        shadowOf(door).setCallingPackage("com.example.neugierig")
        assertTrue(refused())
        shadowOf(door).setCallingPackage(null)
        assertTrue(refused())
        // Gleicher Name, aber von jemand anderem unterschrieben.
        shadowOf(door).setCallingPackage(Door.AGENT)
        agent("ffff")
        assertTrue(refused())
        try { save(); fail() } catch (_: SecurityException) {}
        assertEquals(0L, file.length())
    }

    @Test fun nothingElseIsOffered() {
        sms(1, "+491", 1, "Geheim")
        assertNull(context.contentResolver.query(Uri.parse("content://de.phytech.rimperio.sms/messages"), null, null, null, null))
        assertEquals("Das kennt diese Fassung von RIMPERIO SMS noch nicht", call("alles").getString("problem"))
        assertEquals("Die Datei fehlt", call("save").getString("problem"))
    }

    /** Kein Internet und kein Versand – das steht so auf der Seite. */
    @Test fun permissionsAreFew() {
        val asked = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS).requestedPermissions.orEmpty().toSet()
        assertEquals(setOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS), asked)
    }

    // --- Sichern -----------------------------------------------------------------------------
    @Test fun savesInboxAndSentOnly() {
        sms(2000, "+49 171 1", 1, "Hallo 👋\nzweite Zeile", read = 0, sent = 1900)
        sms(1000, "+49 171 1", 2, "Bin gleich da")
        for (type in listOf(3, 4, 5, 6)) sms(3000L + type, "+49 171 2", type, "Entwurf oder noch nicht verschickt")
        assertEquals(2, save().getInt("count"))
        val rows = mutableListOf<JSONObject>()
        unpack(file, "messages") { rows += it }
        assertEquals(listOf("Bin gleich da", "Hallo 👋\nzweite Zeile"), rows.map { it.getString("text") })
        assertEquals(setOf("at", "number", "type", "text"), rows[0].keys().asSequence().toSet())
        assertEquals(1900, rows[1].getLong("sent"))
        assertTrue(rows[1].getBoolean("unread"))
        val first = file.readBytes()
        save()
        assertArrayEquals(first, file.readBytes())
    }

    @Test fun anEmptyPhoneSavesNothing() = assertEquals(0, save().getInt("count"))

    // --- Zurückholen -------------------------------------------------------------------------
    @Test fun restoresWhatIsMissingAndGivesTheRoleBack() {
        sms(1000, "+491", 1, "schon da")
        stand(row(1000, "+491", 1, "schon da"), row(2000, "+492", 1, "neu").put("sent", 1950).put("unread", true), row(3000, "+492", 2, "Antwort"), row(4000, "+493", 3, "Entwurf"))
        assertEquals(4, take().getInt("count"))
        assertTrue(call("state").getBoolean("pending"))
        val page = open()
        assertTrue(page.texts(), "4 SMS stehen bereit" in page.texts())
        assertTrue(page.texts(), "Danach ist „Nachrichten“ wieder dran" in page.texts())
        assertFalse(ready("Incoming"))

        page.tap("Zurückholen")
        assertTrue(PARTS.all { ready(it) })
        page.agree(context.packageName)
        settle()
        assertEquals(listOf("1000|+491|1|schon da|1|1", "2000|+492|1|neu|0|1", "3000|+492|2|Antwort|1|1"), phone.rows("date, address, type, body, read, seen"))
        assertEquals("1950", phone.rows("date_sent")[1])
        assertEquals("2 neu, 1 schon da", call("state").getString("result"))
        assertFalse(call("state").getBoolean("pending"))

        // Android wechselt von selbst zurück. Eine SMS, die bis dahin kommt, landet noch im Eingang.
        assertNull(shadowOf(page.get()).nextStartedActivityForResult)
        assertEquals(listOf("Incoming"), PARTS.filter { ready(it) })
        assertTrue(page.texts(), "SMS: 2 neu, 1 schon da" in page.texts() && "Android setzt jetzt Ihre SMS-App wieder ein" in page.texts())
        later(3)
        assertEquals(listOf("Incoming"), PARTS.filter { ready(it) })
        role(MESSAGES)
        later(2)
        assertTrue(PARTS.none { ready(it) })
        assertTrue(page.texts(), "SMS: 2 neu, 1 schon da" in page.texts())
        assertFalse(page.texts(), "gerade eine andere" in page.texts() || "Android setzt" in page.texts())
        page.tap("Fertig")
        assertTrue(page.get().isFinishing)

        // Noch einmal derselbe Stand: nichts doppelt.
        role(context.packageName)
        take()
        Restore.start(context)
        settle()
        assertEquals("3 schon da", Restore.result)
        assertEquals(3, phone.rows("_id").size)
    }

    /** Bis Android 9 wechselt die App selbst zurück, und Android fragt dafür noch einmal. */
    @Test @Config(sdk = [28]) fun olderPhonesAskOnTheWayBack() {
        stand(row(1, "+491", 1, "a"))
        take()
        val page = open()
        page.tap("Zurückholen")
        page.agree(context.packageName)
        settle()
        val back = page.agree(MESSAGES)
        assertEquals(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT, back.action)
        assertEquals(MESSAGES, back.getStringExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME))
        assertTrue(PARTS.none { ready(it) })
        assertTrue(page.texts(), "SMS: 1 neu" in page.texts())
        assertFalse(page.texts(), "gerade eine andere" in page.texts() || "Android setzt" in page.texts())
    }

    /** Beim Zurückwechseln beendet Android die App. Die Verwaltung erfährt trotzdem, wie es ausging. */
    @Test fun resultSurvivesTheEndOfTheApp() {
        role(context.packageName)
        stand(row(1, "+491", 1, "a"))
        take()
        Restore.start(context)
        settle()
        Restore.arrived(context)
        for ((name, start) in mapOf("result" to "", "arrived" to 0)) Restore::class.java.getDeclaredField(name).apply { isAccessible = true }.set(null, start)
        assertEquals("" to "", Restore.result to Restore.note())
        shadowOf(Robolectric.setupContentProvider(Door::class.java, "de.phytech.rimperio.sms")).setCallingPackage(Door.AGENT)
        assertEquals("1 neu", call("state").getString("result"))
        assertEquals("Inzwischen ist eine SMS angekommen. Sie steht ungelesen im Eingang.", call("state").getString("note"))
        assertTrue("Wer sie später öffnet, sieht nicht noch einmal das Ergebnis", "SMS mitsichern?" in open().texts())
        take()
        assertEquals("" to "", call("state").run { getString("result") to getString("note") })
    }

    @Test fun saysWhenTheOldAppIsNotBack() {
        stand(row(1, "+491", 1, "a"))
        take()
        val page = open()
        page.tap("Zurückholen")
        page.agree(context.packageName)
        settle()
        role("com.android.werk")
        later(2)
        assertTrue(page.texts(), "Vor dem Zurückholen war es „Nachrichten“" in page.texts())
        page.tap("Einstellungen öffnen")
        assertEquals(android.provider.Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS, shadowOf(page.get()).nextStartedActivity.action)
    }

    @Test fun nothingHappensWithoutConsent() {
        stand(row(1, "+491", 1, "a"))
        take()
        val page = open()
        page.tap("Zurückholen")
        page.agree(null)
        assertTrue(page.texts(), "Android hat nicht gewechselt" in page.texts())
        assertFalse(ready("Incoming"))
        assertEquals(0, phone.rows("_id").size)
        assertTrue(Restore.pending(context))                            // ein zweiter Versuch geht noch
        page.tap("Nicht zurückholen")
        assertFalse(Restore.pending(context))
        assertEquals("Am Handy abgebrochen", call("state").getString("trouble"))
    }

    @Test fun tellsTheTruthWhenAndroidRefuses() {
        stand(row(1, "+491", 1, "a"))
        take()
        Restore.start(context)                                          // ohne die SMS-App zu sein
        settle()
        assertTrue(Restore.trouble, "eine andere App die SMS-App ist" in Restore.trouble)
        assertTrue(Restore.pending(context))
        role(context.packageName)
        stand(row(1, "+491", 1, "a"), row(2, "+491", 1, "boese"))
        take()
        Restore.start(context)
        settle()
        assertEquals("1 neu, 1 nicht möglich (Android hat sie nicht angenommen)", Restore.result)
    }

    @Test fun manyMessagesGoInPieces() {
        role(context.packageName)
        stand(*Array(450) { row(it.toLong(), "+49${it % 7}", 1 + it % 2, "Text $it") }, row(999, "+49", 1, "x".repeat(150_000)))
        assertEquals(451, take().getInt("count"))
        Restore.start(context)
        settle()
        assertEquals("451 neu", Restore.result)
        assertEquals(451, Restore.done)
    }

    @Test fun leavingThePageGivesUpTheRole() {
        stand(row(1, "+491", 1, "a"))
        take()
        val page = open()
        page.tap("Zurückholen")
        page.pause().stop()                                             // Die Frage von Android deckt die Seite zu.
        assertTrue(ready("Incoming"))
        page.start().resume()
        shadowOf(page.get()).receiveResult(shadowOf(page.get()).nextStartedActivityForResult.intent, Activity.RESULT_CANCELED, null)
        Role.parts(context, true)
        page.pause().stop()
        assertFalse(ready("Incoming"))
        // Wurde die App mittendrin beendet, räumt der nächste Start auf.
        Role.parts(context, true)
        Robolectric.setupContentProvider(Door::class.java, "de.phytech.rimperio.sms")
        assertFalse(ready("Incoming"))
        assertTrue(Restore.pending(context))
        File(context.filesDir, "zurueck.gz").setLastModified(System.currentTimeMillis() - 25 * 3_600_000)
        Restore.tidy(context)
        assertFalse(Restore.pending(context))
    }

    @Test fun messagesArrivingMeanwhileAreKept() {
        role(context.packageName)
        stand(row(1, "+491", 1, "a"))
        take()
        val pdu = "07911326040000F0040B911346610089F60000208062917314080CC8F71D14969741F977FD07".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        Incoming().onReceive(context, Intent(Telephony.Sms.Intents.SMS_DELIVER_ACTION).putExtra("pdus", arrayOf(pdu)).putExtra("format", "3gpp").putExtra("subscription", 1))
        assertEquals(listOf("+31641600986|1|How are you?|0|0|1"), phone.rows("address, type, body, read, seen, sub_id"))
        assertEquals(1, Restore.arrived)
        Pushed().onReceive(context, Intent(Telephony.Sms.Intents.WAP_PUSH_DELIVER_ACTION))
        assertEquals(1, Restore.missed)
        Restore.start(context)
        settle()
        val page = open()
        assertTrue(page.texts(), "Inzwischen ist eine SMS angekommen" in page.texts())
        assertTrue(page.texts(), "eine MMS ankommen" in page.texts())
    }

    // --- Seite -------------------------------------------------------------------------------
    @Test fun explainsAndAsks() {
        val page = open(allow = true)
        val texts = page.texts()
        assertTrue(texts, "keinen Zugang zum Internet" in texts && "nur ihre Anzahl" in texts)
        page.tap("Weiter")
        assertArrayEquals(arrayOf(Manifest.permission.READ_SMS), shadowOf(page.get()).lastRequestedPermission.requestedPermissions)
        page.pause()
        page.get().onRequestPermissionsResult(1, arrayOf(Manifest.permission.READ_SMS), intArrayOf(PackageManager.PERMISSION_DENIED))
        page.resume()
        assertTrue(page.texts(), "Eingeschränkte Einstellungen zulassen" in page.texts())
        page.tap("Seite öffnen")
        assertEquals(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, shadowOf(page.get()).nextStartedActivity.action)
        page.pause()
        shadowOf(context as Application).grantPermissions(Manifest.permission.READ_SMS)
        page.resume()
        assertTrue(page.get().isFinishing)                              // zurück zur Verwaltung, die gefragt hat
        assertTrue("SMS sind für die Sicherung freigegeben" in open().texts())
    }

    @Test fun uselessWithoutTheAgent() {
        packages.removePackage(Door.AGENT)
        assertTrue("tut allein nichts" in open().texts())
    }

    private companion object {
        const val MESSAGES = "com.example.nachrichten"
        val PARTS = listOf("Compose", "Incoming", "Pushed", "Quick")
    }
}
