/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/sms/SmsTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.23.55.00
 * Beschreibung: Prüfungen zu SMS: was kommt heraus, nichts doppelt, und die SMS-App von vorher ist danach wieder dran.
 */
package de.phytech.rimperio.mdm.sms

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
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Build
import android.os.Looper
import android.os.Process
import android.provider.Telephony
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import de.phytech.rimperio.mdm.App
import de.phytech.rimperio.mdm.BuildConfig
import de.phytech.rimperio.mdm.SavesActivity
import de.phytech.rimperio.mdm.Sms
import de.phytech.rimperio.mdm.pack
import de.phytech.rimperio.mdm.unpack
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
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
import kotlin.concurrent.thread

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
    @get:org.junit.Rule val pages = de.phytech.rimperio.mdm.ClosePages()
    private val context: Context = RuntimeEnvironment.getApplication()
    private val packages = shadowOf(context.packageManager)
    private val phone = Robolectric.setupContentProvider(SmsShelf::class.java, "sms")
    private val file = File(context.cacheDir, "stand")

    @Before fun phone() {
        assumeTrue("nur mit -Psms", BuildConfig.SMS)
        install(MESSAGES, "Nachrichten")
        role(MESSAGES)
        Restore.page = null
        Restore.tidy(context)
        Sms.pause = 5
        Sms.patience = 300
    }

    /** Android macht [name] zur SMS-App. */
    private fun role(name: String) {
        ShadowTelephony.ShadowSms.setDefaultSmsPackage(name)
        if (Build.VERSION.SDK_INT < 29) return
        ShadowRoleManager.reset()
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_SMS, name, Process.myUserHandle())
    }

    private fun later(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    private fun install(name: String, label: String) = packages.installPackage(PackageInfo().apply {
        packageName = name
        applicationInfo = ApplicationInfo().apply { packageName = name; this.name = label; nonLocalizedLabel = label; flags = ApplicationInfo.FLAG_INSTALLED }
    })

    private fun sms(at: Long, number: String, type: Int, text: String, read: Int = 1, sent: Long = 0) =
        phone.db.execSQL("INSERT INTO sms (date, address, type, body, read, date_sent) VALUES (?, ?, ?, ?, ?, ?)", arrayOf<Any>(at, number, type, text, read, sent))

    private fun save(): Int = Sms.write(context, file).count
    private fun take() = Restore.take(context, file)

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
    private fun open() = Robolectric.buildActivity(SmsActivity::class.java).setup()
    private fun settle() {
        val until = System.currentTimeMillis() + 10_000
        while (Restore.running && System.currentTimeMillis() < until) Thread.sleep(10)
        assertFalse("Das Zurückholen hängt", Restore.running)
        shadowOf(Looper.getMainLooper()).idle()
    }
    private fun ready(name: String) = context.packageManager.getComponentEnabledSetting(ComponentName(context.packageName, "de.phytech.rimperio.mdm.sms.$name")) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    // --- Sichern -----------------------------------------------------------------------------
    @Test fun savesInboxAndSentOnly() {
        sms(2000, "+49 171 1", 1, "Hallo 👋\nzweite Zeile", read = 0, sent = 1900)
        sms(1000, "+49 171 1", 2, "Bin gleich da")
        for (type in listOf(3, 4, 5, 6)) sms(3000L + type, "+49 171 2", type, "Entwurf oder noch nicht verschickt")
        assertEquals(2, save())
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

    @Test fun anEmptyPhoneSavesNothing() = assertEquals(0, save())

    // --- Zurückholen -------------------------------------------------------------------------
    @Test fun restoresWhatIsMissingAndGivesTheRoleBack() {
        sms(1000, "+491", 1, "schon da")
        stand(row(1000, "+491", 1, "schon da"), row(2000, "+492", 1, "neu").put("sent", 1950).put("unread", true), row(3000, "+492", 2, "Antwort"), row(4000, "+493", 3, "Entwurf"))
        assertEquals(4, take())
        assertTrue(Restore.pending)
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
        assertEquals("2 neu, 1 schon da", Restore.result)
        assertFalse(Restore.pending)
        // Erst wenn das Ergebnis gespeichert ist: Beim Wechseln beendet Android die App.
        assertTrue(PARTS.all { ready(it) })
        Restore.release(context, "")
        shadowOf(Looper.getMainLooper()).idle()

        // Android wechselt von selbst zurück. Eine SMS, die bis dahin kommt, landet noch im Eingang.
        assertNull(shadowOf(page.get()).nextStartedActivityForResult)
        assertEquals(listOf("Incoming"), PARTS.filter { ready(it) })
        assertTrue(page.texts(), "SMS: 2 neu, 1 schon da" in page.texts() && "Android setzt jetzt Ihre SMS-App wieder ein" in page.texts())
        later(3)
        assertEquals(listOf("Incoming"), PARTS.filter { ready(it) })
        role(MESSAGES)
        later(2)
        assertTrue(PARTS.none { ready(it) })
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
        Restore.release(context, "")
        shadowOf(Looper.getMainLooper()).idle()
        val back = page.agree(MESSAGES)
        assertEquals(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT, back.action)
        assertEquals(MESSAGES, back.getStringExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME))
        assertTrue(PARTS.none { ready(it) })
        later(2)
        assertTrue(page.get().isFinishing)
    }

    private fun Activity.texts(): String {
        val out = mutableListOf<String>()
        fun walk(view: View) { if (view is TextView) out += view.text.toString(); if (view is ViewGroup) for (index in 0 until view.childCount) walk(view.getChildAt(index)) }
        walk(findViewById(android.R.id.content))
        return out.joinToString("\n")
    }
    private fun saves() = Robolectric.buildActivity(SavesActivity::class.java).setup().get()

    /** Beim Zurückwechseln beendet Android die App. Beim nächsten Öffnen steht da, wie es ausging und was noch zu tun ist. */
    @Test fun resultSurvivesTheEndOfTheApp() {
        Restore.remember(context, MESSAGES)
        role(context.packageName)
        stand(row(1, "+491", 1, "a"))
        take()
        Restore.start(context)
        settle()
        Restore.arrived(context)
        Restore.release(context, "1 neu")
        for ((name, start) in mapOf("result" to "", "arrived" to 0)) Restore::class.java.getDeclaredField(name).apply { isAccessible = true }.set(null, start)
        Restore.tidy(context)
        assertFalse("Android wechselt noch", "SMS zurückgeholt" in saves().texts())
        role("com.android.werk")
        val texts = saves().texts()
        assertTrue(texts, "1 neu" in texts && "Vor dem Zurückholen war es „Nachrichten“" in texts && "Inzwischen ist eine SMS angekommen" in texts)
        role(MESSAGES)
        assertFalse("gerade eine andere" in saves().texts())
        role("com.android.werk")
        val page = saves()
        assertFalse("Wer später selbst wechselt, wird nicht mehr erinnert", "gerade eine andere" in page.texts())
        fun find(view: View): Button? = (view as? Button)?.takeIf { it.text == "Verstanden" } ?: (view as? ViewGroup)?.let { group -> (0 until group.childCount).firstNotNullOfOrNull { find(group.getChildAt(it)) } }
        find(page.findViewById(android.R.id.content))!!.performClick()
        assertFalse("SMS zurückgeholt" in page.texts() || "SMS zurückgeholt" in saves().texts())
    }

    /** Der ganze Weg, wie ihn „Zurückholen“ und der Umzug gehen. */
    @Test fun wholeWay() {
        stand(row(1, "+491", 1, "a"))
        fun ask(): () -> String {
            var said = ""
            thread { said = runCatching { Sms.restore(context, file) }.getOrElse { it.message!! } }
            until { Restore.pending }
            return { said }
        }
        val first = ask()
        until { first().isNotEmpty() }
        assertEquals("Niemand hat die Seite geöffnet", "Am Handy nicht bestätigt", first())
        assertFalse(Restore.pending)

        val second = ask()
        assertEquals(SmsActivity::class.java.name, shadowOf(context as Application).nextStartedActivity.component!!.className)
        val page = open()
        Thread.sleep(400)
        assertEquals("Solange die Seite offen ist, wartet es", "", second())
        page.tap("Zurückholen")
        page.agree(context.packageName)
        until { second().isNotEmpty() }
        assertEquals("1 neu", second())
        assertTrue(Role.held(context))
        thread { Sms.release(context) }
        until { PARTS.count { ready(it) } == 1 }
        role(MESSAGES)
        later(3)
        assertTrue(page.get().isFinishing)

        val third = ask()
        open().tap("Nicht zurückholen")
        until { third().isNotEmpty() }
        assertEquals("Am Handy abgebrochen", third())
    }

    private fun until(done: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!done()) {
            if (System.currentTimeMillis() > end) throw AssertionError("Das dauert zu lange")
            Thread.sleep(10)
            shadowOf(Looper.getMainLooper()).idle()
        }
    }

    /** Wurde die App beendet, während Android fragte, wartet niemand mehr: Dann behält sie die Aufgabe nicht. */
    @Test fun aLateYesChangesNothing() {
        stand(row(1, "+491", 1, "a"))
        take()
        val page = open()
        page.tap("Zurückholen")
        Restore.tidy(context)
        page.agree(context.packageName)
        assertFalse(Restore.running)
        assertTrue(PARTS.none { it != "Incoming" && ready(it) })
        assertEquals(0, phone.rows("_id").size)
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
        assertTrue(Restore.pending)                            // ein zweiter Versuch geht noch
        page.tap("Nicht zurückholen")
        assertFalse(Restore.pending)
        assertEquals("Am Handy abgebrochen", Restore.trouble)
    }

    @Test fun tellsTheTruthWhenAndroidRefuses() {
        stand(row(1, "+491", 1, "a"))
        take()
        Restore.start(context)                                          // ohne die SMS-App zu sein
        settle()
        assertTrue(Restore.trouble, "eine andere App die SMS-App ist" in Restore.trouble)
        assertFalse(Restore.pending)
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
        assertEquals(451, take())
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
        App().apply { org.robolectric.util.ReflectionHelpers.callInstanceMethod<Any>(this, "attach", org.robolectric.util.ReflectionHelpers.ClassParameter.from(Context::class.java, context)) }.onCreate()
        assertFalse(ready("Incoming"))
        assertFalse(Restore.pending || File(context.filesDir, "zurueck.gz").exists())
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
        assertTrue(Restore.note(), "Inzwischen ist eine SMS angekommen" in Restore.note() && "eine MMS ankommen" in Restore.note())
    }


    private companion object {
        const val MESSAGES = "com.example.nachrichten"
        val PARTS = listOf("Compose", "Incoming", "Pushed", "Quick")
    }
}
