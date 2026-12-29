/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/RecordsTest.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.19.40.00
 * Beschreibung: Prüfungen der Sicherung von Kontakten, Kalender, Anrufliste, SMS und Hintergrundbild: nichts doppelt, nichts ohne Zustimmung, und der Umzug.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.accounts.Account
import android.accounts.AccountManager
import android.app.Activity
import android.app.AlertDialog
import android.app.role.RoleManager
import android.app.Application
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.ContentProvider
import android.content.ContentProviderOperation
import android.content.ContentProviderResult
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.SyncAdapterType
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.net.ConnectivityManager
import android.net.NetworkInfo
import android.net.Uri
import android.os.Environment
import android.os.Looper
import android.provider.CalendarContract
import android.provider.CallLog
import android.provider.ContactsContract
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.Switch
import android.widget.TextView
import org.json.JSONArray
import de.phytech.rimperio.mdm.sms.Restore
import de.phytech.rimperio.mdm.sms.SmsShelf
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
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
import org.robolectric.shadows.ShadowAlertDialog
import org.robolectric.shadows.ShadowContentResolver
import org.robolectric.shadows.ShadowEnvironment
import org.robolectric.shadows.ShadowNetworkInfo
import org.robolectric.shadows.ShadowPackageInstaller
import org.robolectric.shadows.ShadowRoleManager
import org.robolectric.shadows.ShadowTelephony
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.GZIPInputStream
import kotlin.concurrent.thread

/** Ein Speicher wie der von Android, nur klein: eine Tabelle je Adresse. „boese“ lehnt er ab. */
class Shelf : ContentProvider() {
    val db: SQLiteDatabase by lazy { SQLiteDatabase.create(null).apply { TABLES.forEach { (name, columns) -> execSQL("CREATE TABLE $name (_id INTEGER PRIMARY KEY, $columns)") } } }

    override fun onCreate() = true
    override fun getType(uri: Uri): String? = null
    override fun query(uri: Uri, columns: Array<out String>?, where: String?, args: Array<out String>?, sort: String?) =
        db.query(uri.pathSegments[0], columns, listOfNotNull(where, uri.pathSegments.getOrNull(1)?.let { "_id=$it" }).joinToString(" AND ").ifEmpty { null }, args, null, null, sort)

    override fun insert(uri: Uri, values: ContentValues?): Uri {
        val row = ContentValues(values)
        if (row.valueSet().any { it.value == "boese" }) throw IllegalArgumentException("Das nehme ich nicht")
        var table = uri.pathSegments[0]
        if (table == "exception") {                 // Android legt sie als eigenen Termin neben die Serie
            table = "events"
            row.put("original_id", uri.pathSegments[1].toLong())
            row.put("calendar_id", number("SELECT calendar_id FROM events WHERE _id=${uri.pathSegments[1]}"))
        }
        val id = db.insertOrThrow(table, "_id", row)
        if (table == "raw_contacts") db.execSQL("UPDATE raw_contacts SET contact_id=$id WHERE _id=$id")
        return ContentUris.withAppendedId(uri, id)
    }

    override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<out String>?) = db.update(uri.pathSegments[0], values, "_id=${uri.pathSegments[1]}", null)

    override fun delete(uri: Uri, where: String?, args: Array<out String>?): Int {
        val count = db.delete(uri.pathSegments[0], where, args)
        if (uri.pathSegments[0] == "calendars") db.execSQL("DELETE FROM events WHERE calendar_id NOT IN (SELECT _id FROM calendars)")
        return count
    }

    /** Ganz oder gar nicht, wie bei Kontakten und Kalender. */
    override fun applyBatch(operations: ArrayList<ContentProviderOperation>): Array<ContentProviderResult> {
        db.beginTransaction()
        try { return super.applyBatch(operations).also { db.setTransactionSuccessful() } } finally { db.endTransaction() }
    }

    fun number(sql: String) = db.rawQuery(sql, null).use { it.moveToFirst(); it.getLong(0) }
    fun column(sql: String): List<String?> = db.rawQuery(sql, null).use { buildList { while (it.moveToNext()) add(it.getString(0)) } }
    fun empty() = TABLES.keys.forEach { db.execSQL("DELETE FROM $it") }

    companion object {
        private val TABLES = mapOf(
            "raw_contacts" to "contact_id, account_name, account_type, starred DEFAULT 0, send_to_voicemail DEFAULT 0, deleted DEFAULT 0",
            "data" to "raw_contact_id INTEGER, mimetype, is_super_primary DEFAULT 0, " + (1..15).joinToString(", ") { "data$it" },
            "groups" to "title, deleted DEFAULT 0, auto_add DEFAULT 0, favorites DEFAULT 0, group_visible, account_name, account_type",
            "calendars" to "name, calendar_displayName, account_name, account_type, ownerAccount, calendar_color, calendar_timezone, calendar_access_level, visible, sync_events",
            "events" to "calendar_id INTEGER, title, description, eventLocation, dtstart, dtend, duration, eventTimezone, eventEndTimezone, allDay DEFAULT 0, rrule, rdate, exrule, exdate, " +
                "eventStatus, original_id, original_sync_id, originalInstanceTime, availability, accessLevel, eventColor, organizer, _sync_id, deleted DEFAULT 0, hasAttendeeData",
            "reminders" to "event_id INTEGER, minutes, method",
            "attendees" to "event_id INTEGER, attendeeName, attendeeEmail, attendeeRelationship, attendeeType, attendeeStatus",
            "calls" to "date, number, type, duration, name, presentation DEFAULT 1, countryiso, features DEFAULT 0, new, is_read")
    }
}

private fun IntentSender.fine() = sendIntent(RuntimeEnvironment.getApplication(), 0, Intent().putExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_SUCCESS), null, null)

/** Installieren und Entfernen klappt hier immer. */
@Implements(PackageInstaller.Session::class)
class Installs : ShadowPackageInstaller.ShadowSession() {
    @Implementation override fun commit(receiver: IntentSender) = receiver.fine()
}

@Implements(PackageInstaller::class)
class Removes : ShadowPackageInstaller() {
    @Implementation override fun uninstall(name: String, receiver: IntentSender) {
        shadowOf(RuntimeEnvironment.getApplication().packageManager).removePackage(name)
        receiver.fine()
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "de-w411dp-h891dp-xhdpi", shadows = [Files::class, Installs::class, Removes::class])
@ConscryptMode(ConscryptMode.Mode.OFF)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class RecordsTest {
    @get:org.junit.Rule val pages = ClosePages()
    private val context: Context = RuntimeEnvironment.getApplication()
    private val store = Store(context)
    private val shelves = listOf(ContactsContract.AUTHORITY, CalendarContract.AUTHORITY, CallLog.AUTHORITY).associateWith { Robolectric.setupContentProvider(Shelf::class.java, it) }
    private val people = shelves.getValue(ContactsContract.AUTHORITY)
    private val dates = shelves.getValue(CalendarContract.AUTHORITY)
    private val calls = shelves.getValue(CallLog.AUTHORITY)
    private val packages = shadowOf(context.packageManager)
    private val source = File(context.cacheDir, "stand")
    private val google = Account("anna@example.org", "com.google")
    private var server: FakeServer? = null

    @Before fun phone() {
        Files.open = true
        ShadowEnvironment.setExternalStorageState(Environment.MEDIA_MOUNTED)
        @Suppress("DEPRECATION")
        shadowOf(context.getSystemService(ConnectivityManager::class.java))
            .setActiveNetworkInfo(ShadowNetworkInfo.newInstance(NetworkInfo.DetailedState.CONNECTED, ConnectivityManager.TYPE_WIFI, 0, true, NetworkInfo.State.CONNECTED))
        store.channel = "app"                       // im privaten Bereich, ohne volle Verwaltung – der Normalfall in der Familie
        // WhatsApp trägt sich bei den Kontakten nur selbst ein, Google gleicht ab.
        ShadowContentResolver.setSyncAdapterTypes(arrayOf(
            SyncAdapterType(ContactsContract.AUTHORITY, "com.google", true, true), SyncAdapterType(ContactsContract.AUTHORITY, "com.whatsapp", true, false)))
        Transfer.pause = 1
        Sms.pause = 5
        Sms.patience = 100
        packages.setSystemFeature(PackageManager.FEATURE_TELEPHONY, true)
        context.registerReceiver(InstallReceiver(), IntentFilter(), Context.RECEIVER_NOT_EXPORTED)      // Empfänger ohne Filter meldet Robolectric nicht selbst an
    }

    @After fun stop() { server?.close() }

    private fun grant(vararg records: Record) = shadowOf(context as Application).grantPermissions(*records.flatMap { it.permissions }.toTypedArray())
    private fun json(): JSONObject = JSONObject(GZIPInputStream(source.inputStream()).bufferedReader().readText())
    private fun insert(uri: Uri, vararg values: Pair<String, Any?>): Long = ContentUris.parseId(context.contentResolver.insert(uri, ContentValues().apply {
        for ((name, value) in values) when (value) { is String -> put(name, value); is Int -> put(name, value); is Long -> put(name, value); is ByteArray -> put(name, value) }
    })!!)

    // --- Kontakte ------------------------------------------------------------------------------
    private fun person(name: String, vararg phones: String, account: Account? = null, more: (Long) -> Unit = {}): Long {
        val id = insert(ContactsContract.RawContacts.CONTENT_URI, "account_name" to account?.name, "account_type" to account?.type)
        row(id, "name", "data1" to name)
        phones.forEach { row(id, "phone_v2", "data1" to it, "data2" to 2) }
        more(id)
        return id
    }

    private fun row(person: Long, kind: String, vararg values: Pair<String, Any?>) =
        insert(ContactsContract.Data.CONTENT_URI, "raw_contact_id" to person, "mimetype" to "vnd.android.cursor.item/$kind", *values)

    @Test fun contactsComeBackOnce() {
        val family = insert(ContactsContract.Groups.CONTENT_URI, "title" to "Familie")
        val mine = insert(ContactsContract.Groups.CONTENT_URI, "title" to "My Contacts", "auto_add" to 1)
        person("Oma Erna", "0170 1234567") { id ->
            row(id, "contact_event", "data1" to "1941-05-03", "data2" to 3)
            row(id, "photo", "data15" to byteArrayOf(1, 2, 3))
            row(id, "group_membership", "data1" to family); row(id, "group_membership", "data1" to mine)
            people.db.execSQL("UPDATE raw_contacts SET starred=1 WHERE _id=$id")
        }
        person("Ben", "030 99887766", account = google)
        person("Ben", account = Account("491701234567", "com.whatsapp"))            // legt WhatsApp selbst wieder an
        person("Gelöscht", "1").let { people.db.execSQL("UPDATE raw_contacts SET deleted=1 WHERE _id=$it") }
        insert(ContactsContract.RawContacts.CONTENT_URI)                                  // leerer Eintrag
        val written = Contacts.write(context, source)
        assertEquals(2, written.count)
        val first = source.readBytes()
        Contacts.write(context, source)
        assertArrayEquals("Unverändert heißt: dieselbe Datei", first, source.readBytes())
        val saved = json()
        assertEquals("rimperio-kontakte", saved.getString("format"))
        assertEquals(listOf("[\"Familie\"]", null), saved.getJSONArray("contacts").objects().map { it.optJSONArray("groups")?.toString() })

        assertEquals("2 schon da", Contacts.restore(context, source))
        people.empty()
        shadowOf(AccountManager.get(context)).addAccount(google)
        assertEquals("2 neu", Contacts.restore(context, source))
        assertEquals(listOf("Oma Erna", "Ben"), people.column("SELECT data1 FROM data WHERE mimetype LIKE '%/name' ORDER BY raw_contact_id"))
        assertEquals(listOf(null, google.name), people.column("SELECT account_name FROM raw_contacts ORDER BY _id"))
        assertEquals(1, people.number("SELECT starred FROM raw_contacts WHERE _id=1"))
        assertEquals("Familie", people.column("SELECT title FROM groups JOIN data ON groups._id=data.data1 AND mimetype LIKE '%group_membership'").single())
        assertEquals(1, people.number("SELECT count(*) FROM data WHERE mimetype LIKE '%/photo' AND data15=x'010203'"))
        assertEquals("2 schon da", Contacts.restore(context, source))
        assertEquals(2, people.number("SELECT count(*) FROM raw_contacts"))
    }

    /** Dieselbe Person mit anders geschriebener Nummer: ergänzen statt doppeln. Gleicher Name mit ganz anderer Nummer: jemand anderes. */
    @Test fun contactsAreCompletedNotDoubled() {
        person("Oma Erna", "+49 170 1234567") { row(it, "email_v2", "data1" to "erna@example.org"); row(it, "note", "data1" to "Schlüssel beim Nachbarn") }
        person("Jan Müller", "0151 1111111")
        Contacts.write(context, source)
        people.empty()
        val oma = person("oma erna", "0170/1234567")
        person("Jan Müller", "0151 2222222")
        assertEquals("1 neu, 1 ergänzt", Contacts.restore(context, source))
        assertEquals(1, people.number("SELECT count(*) FROM data WHERE mimetype LIKE '%/phone_v2' AND raw_contact_id=$oma"))
        assertEquals(listOf("erna@example.org", "Schlüssel beim Nachbarn"), people.column("SELECT data1 FROM data WHERE raw_contact_id=$oma AND (mimetype LIKE '%email%' OR mimetype LIKE '%note') ORDER BY _id"))
        assertEquals(3, people.number("SELECT count(*) FROM raw_contacts"))
    }

    /** Einen Eintrag nimmt Android nicht an: Die anderen aus demselben Stapel kommen trotzdem. */
    @Test fun oneBadContactDoesNotStopTheRest() {
        person("Anna", "1111111"); person("Bert", "2222222"); person("Cleo", "3333333")
        people.db.execSQL("UPDATE data SET data3='boese' WHERE data1='2222222'")
        Contacts.write(context, source)
        people.empty()
        assertEquals("2 neu, 1 nicht möglich (Das nehme ich nicht)", Contacts.restore(context, source))
        assertEquals(listOf("Anna", "Cleo"), people.column("SELECT data1 FROM data JOIN raw_contacts r ON r._id=raw_contact_id WHERE mimetype LIKE '%/name' AND r._id IN (SELECT raw_contact_id FROM data WHERE mimetype LIKE '%/phone_v2') ORDER BY 1"))
    }

    // --- Kalender ------------------------------------------------------------------------------
    private fun calendar(name: String, account: Account, access: Int = 700) = insert(CalendarContract.Calendars.CONTENT_URI, "calendar_displayName" to name,
        "account_name" to account.name, "account_type" to account.type, "ownerAccount" to account.name, "calendar_color" to 255, "calendar_timezone" to "Europe/Berlin", "calendar_access_level" to access)

    private fun event(calendar: Long, title: String, start: Long, vararg more: Pair<String, Any?>) =
        insert(CalendarContract.Events.CONTENT_URI, "calendar_id" to calendar, "title" to title, "dtstart" to start, "eventTimezone" to "Europe/Berlin", *more)

    private val later = System.currentTimeMillis() / 1000 * 1000 + 7 * 86_400_000L

    /** Zahnarzt, Geburtstag als Serie mit einem verschobenen und einem abgesagten Termin, dazu ein Feiertagskalender zum Nur-Ansehen. */
    private fun agenda() {
        val home = calendar("Anna", google)
        calendar("Feiertage", google, access = 200).let { event(it, "Neujahr", 1) }
        val dentist = event(home, "Zahnarzt", later, "dtend" to later + 1_800_000, "eventLocation" to "Berlin", "description" to "Karte mitnehmen")
        insert(CalendarContract.Reminders.CONTENT_URI, "event_id" to dentist, "minutes" to 60, "method" to 1)
        for ((name, mail) in listOf("Anna" to google.name, "Praxis" to "praxis@example.org")) insert(CalendarContract.Attendees.CONTENT_URI, "event_id" to dentist, "attendeeName" to name,
            "attendeeEmail" to mail, "attendeeRelationship" to 1, "attendeeType" to 1, "attendeeStatus" to 1)
        val old = event(home, "Alter Termin", 1_000_000_000_000, "dtend" to 1_000_003_600_000)
        insert(CalendarContract.Reminders.CONTENT_URI, "event_id" to old, "minutes" to 10, "method" to 1)
        val series = event(home, "Training", later, "duration" to "P3600S", "rrule" to "FREQ=WEEKLY", "_sync_id" to "s1")
        event(home, "Training (Halle 2)", later + 90_000_000, "dtend" to later + 93_600_000, "original_id" to series, "originalInstanceTime" to later + 604_800_000)
        event(home, "", later, "eventStatus" to 2, "original_sync_id" to "s1", "originalInstanceTime" to later + 1_209_600_000)
        event(home, "Weg", later, "deleted" to 1)
    }

    @Test fun calendarComesBackOnce() {
        agenda()
        assertEquals("Eine Serie zählt einmal, Feiertage gehören dem Anbieter", 3, Agenda.write(context, source).count)
        assertEquals(listOf("Anna"), json().getJSONArray("calendars").objects().map { it.getString("name") })
        assertEquals("3 schon da", Agenda.restore(context, source))

        // Neues Handy mit demselben Konto. Der Kalenderdienst dort darf niemanden neu einladen.
        dates.empty()
        val home = calendar("Anna", google)
        assertEquals("3 neu", Agenda.restore(context, source))
        assertEquals(5, dates.number("SELECT count(*) FROM events WHERE calendar_id=$home"))
        assertEquals(0, dates.number("SELECT count(*) FROM attendees"))
        assertEquals("Karte mitnehmen\n\nTeilnehmer: Praxis <praxis@example.org>", dates.column("SELECT description FROM events WHERE title='Zahnarzt'").single())
        assertEquals("Für Vergangenes klingelt nichts", listOf("60"), dates.column("SELECT minutes FROM reminders"))
        assertEquals(listOf("P3600S"), dates.column("SELECT duration FROM events WHERE title='Training' AND dtend IS NULL"))
        val series = dates.number("SELECT _id FROM events WHERE title='Training'")
        assertEquals(listOf("${later + 604_800_000}", "${later + 1_209_600_000}"), dates.column("SELECT originalInstanceTime FROM events WHERE original_id=$series ORDER BY 1"))
        assertEquals(1, dates.number("SELECT count(*) FROM events WHERE original_id=$series AND eventStatus=2 AND title IS NULL"))
        assertEquals("3 schon da", Agenda.restore(context, source))
        assertEquals(5, dates.number("SELECT count(*) FROM events"))
    }

    /** Ohne das Konto: ein eigener Kalender auf dem Gerät. Kommt der richtige später dazu, lässt sich der eigene entfernen. */
    @Test fun calendarWithoutItsAccount() {
        agenda()
        Agenda.write(context, source)
        dates.empty()
        grant(Agenda)
        assertEquals("3 neu. Neu angelegt, weil es das Konto dazu hier nicht gibt: „Anna (gesichert)“", Agenda.restore(context, source))
        assertEquals("Hier verschickt niemand Einladungen", listOf("anna@example.org", "praxis@example.org"), dates.column("SELECT attendeeEmail FROM attendees ORDER BY 1"))
        assertEquals(listOf("LOCAL"), dates.column("SELECT account_type FROM calendars"))
        assertEquals(listOf("Anna (gesichert)"), Agenda.copies(context))
        assertEquals("3 schon da", Agenda.restore(context, source))
        assertEquals(1, dates.number("SELECT count(*) FROM calendars"))
        // Mitgesichert und noch einmal zurückgeholt, wächst der Name nicht weiter.
        Agenda.write(context, source)
        dates.empty()
        Agenda.restore(context, source)
        assertEquals(listOf("Anna (gesichert)"), Agenda.copies(context))
        Agenda.drop(context)
        assertEquals(0, dates.number("SELECT count(*) FROM events"))
        assertTrue(Agenda.copies(context).isEmpty())
    }

    @Test fun durations() {
        for ((text, wanted) in listOf("P3600S" to 3_600_000L, "PT1H30M" to 5_400_000L, "P1D" to 86_400_000L, "P2W" to 1_209_600_000L, "+P1DT2H" to 93_600_000L))
            assertEquals(text, wanted, Agenda.millis(text))
        for (text in listOf(null, "", "P", "1H", "P-1D")) assertNull(text, Agenda.millis(text))
    }

    // --- Anrufliste ----------------------------------------------------------------------------
    @Test fun callsComeBackOnce() {
        fun call(at: Long, number: String, type: Int, vararg more: Pair<String, Any?>) = insert(CallLog.Calls.CONTENT_URI, "date" to at, "number" to number, "type" to type, "duration" to 60, *more)
        call(2000, "0170 1", 1, "name" to "Oma", "features" to 1); call(1000, "0170 2", 3, "new" to 1); call(3000, "", 1, "presentation" to 2); call(4000, "0170 3", 4)
        assertEquals("Die Mailbox gehört dem Anbieter", 3, Calls.write(context, source).count)
        calls.db.execSQL("DELETE FROM calls WHERE date<3000")
        assertEquals("2 neu, 1 schon da", Calls.restore(context, source))
        assertEquals(listOf("0170 2", "0170 1", "", "0170 3"), calls.column("SELECT number FROM calls ORDER BY date"))
        assertEquals("Alte verpasste Anrufe melden sich nicht noch einmal", 0, calls.number("SELECT new FROM calls WHERE date=1000"))
        assertEquals("Oma", calls.column("SELECT name FROM calls WHERE features=1").single())
    }

    // --- Zustimmung ----------------------------------------------------------------------------
    /** Server mit Ablage für Stände. */
    private val saved = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    private val blobs = ConcurrentHashMap<String, ByteArray>()
    private fun text(value: Any) = 200 to value.toString().toByteArray()

    private fun enrolled(rules: String = """{"files":false,"self":true,"folders":{},"data":["contacts","calendar","calls","wallpaper","zukunft"]}""", more: String = "{}"): FakeServer {
        val fake = FakeServer().also { server = it; Engine.enroll(context, it.url, "CODE", it.pin) }
        store.policy = JSONObject(more).put("token", "t").put("app_backup", JSONObject(rules))
        fake.calls.clear()
        fake.special = { call ->
            val path = call.path.substringAfter(Records.PATH, "-").substringBefore('?')
            when {
                call.path == "${Backup.PATH}/marks" -> text("{}")
                path == "" && call.method == "POST" -> {
                    val old = saved.firstOrNull { it.getString("kind") == call.body.getString("kind") && it.getString("sha256") == call.body.getString("sha256") }
                    if (old == null) saved += call.body.put("id", saved.size + 1).put("text", "${call.body.getInt("count")} Einträge").put("created_at", "2026-12-24T02:00:00Z").put("seen_at", "2026-12-28T02:00:00Z")
                    text(JSONObject().put("id", old?.getInt("id") ?: saved.size).put("missing", old == null || !blobs.containsKey(old.getString("sha256"))))
                }
                path == "" -> text(JSONArray(saved.reversed()))
                path == "/forget" -> { saved.removeAll { it.getString("kind") == call.body.getString("kind") }; text("{}") }
                Regex("/\\d+").matches(path) -> text(saved.first { it.getInt("id") == path.drop(1).toInt() })
                path.endsWith("/content") -> saved.first { it.getInt("id") == path.split('/')[1].toInt() }.getString("sha256").let { sum ->
                    if (call.method == "PUT") { blobs[sum] = call.raw; text("{}") } else 200 to blobs.getValue(sum)
                }
                else -> null
            }
        }
        return fake
    }

    private fun report(fake: FakeServer) = fake.calls.last { it.path.endsWith("/report") }.body
    private val saves get() = Saves(context)

    @Test fun nothingLeavesWithoutConsent() {
        val fake = enrolled()
        person("Oma", "0170 1234567")
        assertEquals("Was diese Fassung nicht kennt, fragt sie nicht", listOf("contacts", "calendar", "calls", "wallpaper"), saves.missing())
        grant(Contacts, Agenda, Calls)              // Android hat zugestimmt, die Person hier noch nicht
        Backup(context).run()
        assertTrue(fake.calls.none { it.path.startsWith(Records.PATH) })
        assertEquals("{}", report(fake).getJSONObject("data").toString())

        saves.agree("contacts", true); saves.agree("calls", false)
        assertEquals("""{"contacts":"ok","calendar":"grant","calls":"off","wallpaper":"grant"}""", saves.report().toString())
        assertEquals("Kontakte neu gesichert", Backup(context).run().toString())
        assertEquals(listOf("contacts"), saved.map { it.getString("kind") })
        assertEquals("""{"contacts":{"count":1,"error":""}}""", report(fake).getJSONObject("data").toString())
        assertEquals("Unverändert heißt: nichts schicken", "Alles war schon gesichert", Backup(context).run().toString())
        assertEquals(1, fake.calls.count { it.method == "PUT" })
        assertTrue("Nichts bleibt liegen", context.cacheDir.listFiles()!!.none { it.name.startsWith("stand-") })
    }

    /** Ein leeres Handy – etwa nach dem Zurücksetzen – darf den letzten Stand nicht verdrängen. */
    @Test fun emptyPhoneSendsNothing() {
        val fake = enrolled()
        grant(Contacts, Agenda)
        saves.agree("contacts", true); saves.agree("calendar", true)
        val done = Backup(context).run(all = false)
        assertEquals("Alles war schon gesichert", done.toString())
        assertTrue(saved.isEmpty())
        assertTrue(report(fake).getBoolean("partial"))
        assertEquals("""{"contacts":{"count":0,"error":""},"calendar":{"count":0,"error":""}}""", report(fake).getJSONObject("data").toString())
    }

    @Test fun oneKindDoesNotStopTheOthers() {
        val fake = enrolled()
        grant(Contacts, Calls)
        saves.agree("contacts", true); saves.agree("calls", true)
        person("Oma", "0170 1234567")
        calls.db.execSQL("DROP TABLE calls")
        assertEquals("Kontakte neu gesichert", Backup(context).run(all = false).toString())
        val data = report(fake).getJSONObject("data")
        assertEquals("", data.getJSONObject("contacts").getString("error"))
        assertTrue(data.getJSONObject("calls").getString("error").isNotEmpty())
        assertTrue(Robolectric.buildActivity(MainActivity::class.java).setup().get().has("Anrufliste: "))
    }

    /** Der Server darf einen Stand schicken, aber nicht an der Person vorbei. */
    @Test fun serverRestoresOnlyWithConsent() {
        val fake = enrolled()
        grant(Contacts)
        saves.agree("contacts", true)
        person("Oma", "0170 1234567")
        Backup(context).run(all = false)
        people.empty()
        fun order(uuid: String): JSONObject {
            fake.answers += """{"commands":[{"uuid":"$uuid","kind":"data_restore","values":{"backup_id":1,"kind":"contacts","name":"Kontakte"}}]}"""
            assertTrue(Engine.sync(context))
            until { fake.checkins().any { body -> body.optJSONArray("results").objects().any { it.getString("uuid") == uuid } } }
            return fake.checkins().flatMap { it.optJSONArray("results").objects() }.first { it.getString("uuid") == uuid }
        }
        saves.agree("contacts", false)
        assertTrue(order("a").getString("error").contains("fehlt die Erlaubnis"))
        assertEquals(0, people.number("SELECT count(*) FROM raw_contacts"))
        saves.agree("contacts", true)
        assertEquals("1 neu", order("b").getJSONObject("result").getString("text"))
        assertEquals("""{"contacts":"ok","calendar":"grant","calls":"grant","wallpaper":"grant"}""", fake.checkins().last().getJSONObject("saves").toString())
    }

    @Test fun olderAndroidHasNoWallpaper() {
        store.policy = JSONObject("""{"app_backup":{"data":["wallpaper"],"media":[""]}}""")
        assertEquals(listOf("wallpaper", "files"), saves.wanted())
        org.robolectric.util.ReflectionHelpers.setStaticField(android.os.Build.VERSION::class.java, "SDK_INT", 28)
        try { assertTrue(saves.wanted().isEmpty()) } finally { org.robolectric.util.ReflectionHelpers.setStaticField(android.os.Build.VERSION::class.java, "SDK_INT", 33) }
    }

    @Test fun tellsOncePerKind() {
        val manager = shadowOf(context.getSystemService(NotificationManager::class.java))
        fun shown() = manager.getNotification(9)?.let { shadowOf(it).contentText.toString() }
        Notify.saves(context, listOf("contacts"))
        assertTrue(shown()!!.contains("Kontakte"))
        context.getSystemService(NotificationManager::class.java).cancel(9)
        Notify.saves(context, listOf("contacts"))
        assertNull(shown())
        Notify.saves(context, listOf("contacts", "calls"))
        assertTrue(shown()!!.contains("Kontakte, Anrufliste"))
        Notify.saves(context, emptyList())
        assertNull(shown())
    }

    // --- Seiten --------------------------------------------------------------------------------
    private fun until(done: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!done()) {
            if (System.currentTimeMillis() > end) fail("Das dauert zu lange")
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idle()
        }
    }

    private fun views(view: View): List<View> = listOf(view) + if (view is ViewGroup) (0 until view.childCount).flatMap { views(view.getChildAt(it)) } else emptyList()
    private fun Activity.switch(name: String) = views(window.decorView).filterIsInstance<Switch>().first { it.contentDescription == name }
    private fun Activity.tap(text: String) { views(window.decorView).first { it is Button && it.text.toString() == text }.performClick(); shadowOf(Looper.getMainLooper()).idle() }
    private fun dialog(): AlertDialog = ShadowAlertDialog.getLatestAlertDialog()

    /** Auf einem Kinderhandy schalten die Eltern ein. Aus geht es nur in RIMPERIO, und zurückholen lässt sich hier nichts. */
    @Test fun parentsDecideOnTheChildsPhone() {
        enrolled("""{"files":false,"self":false,"folders":{},"data":["contacts"]}""", """{"family":{"name":"Mia"}}""")
        person("Oma", "0170 1234567")
        grant(Contacts)
        val page: Activity = Robolectric.buildActivity(SavesActivity::class.java).setup().get()
        assertTrue(page.has("legen die Eltern in RIMPERIO fest") && page.has("Wartet auf Ihre Erlaubnis."))
        page.switch("Kontakte").performClick()
        until { page.has("Wird gesichert") }
        assertEquals("contacts", saved.single().getString("kind"))
        assertTrue(page.switch("Kontakte").isChecked && !page.switch("Kontakte").isEnabled)
        assertFalse(page.has("Kontakte zurückholen"))
    }

    @Test fun decidingOnThePhone() {
        val fake = enrolled("""{"files":true,"self":true,"folders":{},"data":["contacts","calendar","calls"],"media":[""]}""")
        Files.open = false
        person("Oma", "0170 1234567")
        val main: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(main.has("Wartet auf Ihre Erlaubnis: Kontakte, Kalender, Anrufliste, Alle Dateien.") && main.has("Nicht: Fotos, Nachrichten, Anrufe, "))
        main.draw("16-sicherung-offen")
        val control = Robolectric.buildActivity(SavesActivity::class.java).setup()
        val page: Activity = control.get()
        page.draw("17-was-gesichert-wird")
        page.tap("Alles erlauben")
        // Erst fragt Android nach den Rechten, danach kommt die Seite für den Dateizugriff.
        val asked = shadowOf(page).lastRequestedPermission
        assertTrue(asked.requestedPermissions.toList().containsAll(listOf(Manifest.permission.READ_CONTACTS, Manifest.permission.WRITE_CALL_LOG)))
        control.pause()
        grant(Contacts, Agenda, Calls)
        page.onRequestPermissionsResult(asked.requestCode, asked.requestedPermissions, IntArray(asked.requestedPermissions.size) { PackageManager.PERMISSION_GRANTED })
        control.resume()
        assertEquals("Dateizugriff einschalten", shadowOf(dialog()).title)
        Files.open = true
        dialog().dismiss()
        control.pause().resume()
        until { saved.isNotEmpty() && !page.has("Kommt mit der nächsten Sicherung") && page.has("1 Einträge, gesichert") }
        assertTrue(page.has("Auf dem Handy gibt es davon nichts."))
        page.draw("18-gesichert")
        until { fake.checkins().any { it.optJSONObject("saves")?.optString("media") == "ok" } }

        // Ausschalten heißt fragen: behalten oder auch auf dem Server löschen.
        page.switch("Kontakte").performClick()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals("Kontakte: Was soll gelten?", shadowOf(dialog()).title)
        dialog().cancel()
        shadowOf(Looper.getMainLooper()).idle()
        assertTrue("Abgebrochen heißt: bleibt an", page.switch("Kontakte").isChecked)
        page.switch("Kontakte").performClick()
        shadowOf(dialog()).clickOnItem(1)
        dialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
        until { saved.none { it.getString("kind") == "contacts" } && !page.has("Wird gelöscht") }
        assertFalse(page.switch("Kontakte").isChecked)
        assertEquals("off", saves.report().getString("contacts"))
        page.switch("Alle Dateien").performClick()
        shadowOf(dialog()).clickOnItem(0)
        until { page.has("Nur Bilder und Videos werden gesichert") }
        assertEquals(listOf("DCIM", "Pictures", "Movies"), saves.media())
        assertEquals("part", saves.report().getString("media"))
    }

    /** Auf dem Handy eines Kindes entscheiden die Eltern: einschalten geht, ausschalten nicht. */
    @Test fun childrenCannotSwitchOff() {
        enrolled(more = """{"family":{}}""")
        grant(Contacts)
        saves.agree("contacts", true)
        val page: Activity = Robolectric.buildActivity(SavesActivity::class.java).setup().get()
        assertTrue(page.has("legen die Eltern in RIMPERIO fest"))
        assertFalse(page.switch("Kontakte").isEnabled)
        assertTrue(page.switch("Kalender").isEnabled)
    }

    @Test fun bringsBackByHand() {
        enrolled()
        grant(Contacts)
        saves.agree("contacts", true)
        person("Oma", "0170 1234567")
        Backup(context).run(all = false)
        people.empty()
        val page: Activity = Robolectric.buildActivity(SavesActivity::class.java).setup().get()
        until { page.has("Kontakte zurückholen") }
        page.tap("Kontakte zurückholen")
        dialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
        until { ShadowAlertDialog.getLatestAlertDialog()?.let { shadowOf(it).title } == "Kontakte: wird zurückgeholt" || people.number("SELECT count(*) FROM raw_contacts") == 1L }
        until { shadowOf(dialog()).title == "Kontakte: fertig" }
        assertEquals("1 neu.", shadowOf(dialog()).message)
    }

    // --- SMS (das Eintragen: sms/SmsTest.kt) ---------------------------------------------------
    private val smsRules = """{"files":false,"self":true,"folders":{},"data":["sms"]}"""
    private val texts by lazy { Robolectric.setupContentProvider(SmsShelf::class.java, "sms") }
    private fun sms(at: Int) = texts.db.execSQL("INSERT INTO sms (date, address, type, body) VALUES ($at, '+491', 1, 'Hallo $at')")

    private fun addon() = packages.installPackage(PackageInfo().apply {
        packageName = Addon.NAME
        applicationInfo = ApplicationInfo().apply { packageName = Addon.NAME; flags = ApplicationInfo.FLAG_INSTALLED }
    })

    /** SMS sind eine Art wie jede andere: einschalten, Android fragt, fertig. Eine zweite App gibt es dafür nicht. */
    @Test fun smsNeedNoSecondApp() {
        assumeTrue("nur mit -Psms", BuildConfig.SMS)
        val fake = enrolled(smsRules)
        packages.setSystemFeature(PackageManager.FEATURE_TELEPHONY, false)
        assertTrue("Ein Tablet ohne SIM hat keine SMS", saves.wanted().isEmpty())
        packages.setSystemFeature(PackageManager.FEATURE_TELEPHONY, true)
        assertEquals(listOf("sms"), saves.missing())
        sms(1); sms(2)
        val control = Robolectric.buildActivity(SavesActivity::class.java).setup()
        val page: Activity = control.get()
        page.switch("SMS").performClick()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf(Manifest.permission.READ_SMS), shadowOf(page).lastRequestedPermission.requestedPermissions.toList())
        assertEquals("grant", saves.report().getString("sms"))
        control.pause()
        grant(Sms)
        control.resume()
        until { saved.isNotEmpty() && page.has("2 Einträge, gesichert") }
        assertEquals("""{"sms":{"count":2,"error":""}}""", report(fake).getJSONObject("data").toString())
        page.draw("21-sms")
        val main = main()
        assertTrue(main.has("SMS: verschlüsselt gesichert, zu sehen ist nur die Anzahl") && main.has("Nicht: Fotos, Chats, Anrufe, "))
        assertFalse(main.has("kann weg"))
    }

    private fun main(): Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()

    /** Die zweite App von Version 1.11.0 wird man auf jeder Seite los, bei voller Verwaltung geht sie von selbst. */
    @Test fun theOldAddonGoesAway() {
        enrolled(smsRules)
        addon()
        val page = main()
        page.draw("22-zusatz-app-weg")
        page.tap("„RIMPERIO SMS“ entfernen")
        until { !Addon.here(context) }
        assertFalse(main().has("kann weg"))
        addon()
        Addon.drop(context, store)
        assertTrue("Ohne volle Verwaltung fragt Android: nur über den Knopf", Addon.here(context))
        shadowOf(context.getSystemService(DevicePolicyManager::class.java)).setDeviceOwner(Admin.component(context))
        store.kind = "owner"
        thread { Addon.drop(context, store) }
        until { !Addon.here(context) }
    }

    /** Die normale Fassung: keine Rechte für SMS, keine Nachfrage, und der Server erfährt den Grund. */
    @Test fun theNormalEditionLeavesSmsAlone() {
        assumeFalse("nur ohne -Psms", BuildConfig.SMS)
        val asked = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS).requestedPermissions!!.toList()
        assertTrue(asked.none { it.endsWith("_SMS") })
        val fake = enrolled(smsRules)
        assertTrue(saves.wanted().isEmpty() && saves.missing().isEmpty())
        Backup(context).run(all = false)
        assertEquals("""{"sms":{"count":0,"error":"Diese Fassung von MDM RIMPERIO sichert keine SMS"}}""", report(fake).getJSONObject("data").toString())
        assertFalse(main().has("SMS"))
    }

    /** Ein Tablet: Der Server erfährt, dass es hier keine SMS gibt. Am Gerät ist das keine Warnung wert. */
    @Test fun tabletsHaveNoSms() {
        val fake = enrolled(smsRules)
        packages.setSystemFeature(PackageManager.FEATURE_TELEPHONY, false)
        Backup(context).run(all = false)
        assertEquals("""{"sms":{"count":0,"error":"Dieses Gerät hat keine SMS"}}""", report(fake).getJSONObject("data").toString())
        val main: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(main.has("Einmal am Tag") && !main.has("Dieses Gerät hat keine SMS") && !main.has("Ansehen und entscheiden"))
    }

    /** Sichert das Handy, während die Seite im Hintergrund liegt, stehen die neuen Stände danach da. */
    @Test fun pageShowsWhatWasSavedMeanwhile() {
        assumeTrue("nur mit -Psms", BuildConfig.SMS)
        enrolled(smsRules)
        sms(1); sms(2)
        grant(Sms)
        saves.agree("sms", true)
        val control = Robolectric.buildActivity(SavesActivity::class.java).setup()
        val page: Activity = control.get()
        until { page.has("2 Einträge, gesichert") }
        control.pause().stop()
        texts.db.execSQL("DELETE FROM sms"); sms(3); sms(4)
        saved.clear()
        control.start().resume()
        until { !page.has("2 Einträge, gesichert") }
        control.pause().stop()
        Backup(context).run(all = false)
        control.start().resume()
        until { page.has("2 Einträge, gesichert") }
    }

    /** Was Android beim Installieren meldet, in Worten für die Familie. */
    @Test fun installingFailsInPlainWords() {
        fun said(status: Int, message: String?) = Apps.explain(status, message)
        assertEquals("Am Gerät abgebrochen", said(PackageInstaller.STATUS_FAILURE_ABORTED, "INSTALL_FAILED_ABORTED: User rejected permissions"))
        assertEquals(Apps.PROTECT, said(PackageInstaller.STATUS_FAILURE_ABORTED, "INSTALL_FAILED_VERIFICATION_FAILURE: Install not allowed"))
        assertEquals("Zu wenig Speicherplatz (INSTALL_FAILED_INSUFFICIENT_STORAGE)", said(PackageInstaller.STATUS_FAILURE_STORAGE, "INSTALL_FAILED_INSUFFICIENT_STORAGE"))
        assertEquals("Die App-Datei ist ungültig", said(PackageInstaller.STATUS_FAILURE_INVALID, null))
    }

    // --- Umzug ---------------------------------------------------------------------------------
    private val media = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    private val broken = """[{"id":1,"package":"${context.packageName}x","name":"Kaputt","version_code":"1","size":1000,"files":false,"permissions":false}]"""

    /** Der Stand eines anderen Handys: Kontakte und Anrufe, eine App, die sich nicht laden lässt, und Dateien. */
    private fun moving(files: Int = 70, apps: String = broken): FakeServer {
        val fake = enrolled()
        person("Oma", "0170 1234567")
        insert(CallLog.Calls.CONTENT_URI, "date" to 1000, "number" to "0170 1", "type" to 1, "duration" to 1)
        grant(Contacts, Calls)
        saves.agree("contacts", true); saves.agree("calls", true)
        Backup(context).run(all = false)
        people.empty(); calls.empty()
        store.putJson("saves", JSONObject())            // auf dem neuen Handy hat noch niemand zugestimmt
        store.policy = store.policy.put("transfer", JSONObject("""{"uuid":"u1","name":"Annas altes"}"""))
        repeat(files) { index ->
            val raw = "Bild $index".toByteArray()
            val sum = Api.hex(java.security.MessageDigest.getInstance("SHA-256").digest(raw))
            blobs[sum] = raw
            media += JSONObject().put("id", index + 5).put("path", "DCIM/$index.jpg").put("size", raw.size).put("modified", 1_700_000_000_000).put("sha256", sum)
        }
        val normal = fake.special
        fake.special = { call ->
            val path = call.path.substringBefore('?')
            when {
                path == Transfer.PATH && call.method == "GET" -> text(JSONObject().put("uuid", "u1").put("name", "Annas altes").put("data", JSONArray(saved.map { JSONObject(it.toString()).put("label", Record.of(it.getString("kind"))!!.label) }))
                    .put("apps", JSONArray(apps))
                    .put("files", JSONObject().put("count", files).put("size", 5_000_000)))
                path == "${Transfer.PATH}/files" -> text(JSONArray(media.filter { it.getInt("id") > call.path.substringAfter("after=").toInt() }.take(50)))
                path == "${Backup.PATH}/1" -> 409 to """{"error":"Die Dateien dieser Sicherung fehlen."}""".toByteArray()
                Regex("${Media.PATH}/\\d+/file").matches(path) -> 200 to blobs.getValue(media.first { it.getInt("id") == path.split('/')[5].toInt() }.getString("sha256"))
                path == Transfer.PATH || path == Media.PATH -> text("{}")
                else -> normal(call)
            }
        }
        fake.calls.clear()
        return fake
    }

    private fun states(fake: FakeServer) = fake.calls.filter { it.path == Transfer.PATH && it.method == "POST" }.map { it.body.getString("state") }

    @Test fun everythingMovesToTheNewPhone() {
        val fake = moving()
        val main: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        assertTrue(main.has("Der Stand von „Annas altes“ steht bereit"))
        val page: Activity = Robolectric.buildActivity(TransferActivity::class.java).setup().get()
        until { page.has("Jetzt zurückholen") }
        for (text in listOf("70 Bilder und Dateien", "Eine App", "Kontakte: 1 Einträge", "Apps installieren")) assertTrue(text, page.has(text))
        page.draw("19-umzug")
        page.tap("Jetzt zurückholen")
        assertTrue(shadowOf(dialog()).message.contains("Ohne diese Freigaben fehlt etwas: Apps installieren"))
        dialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
        until { page.has("Fast fertig") }
        assertEquals("", Transfer.trouble)
        for (text in listOf("Kontakte: 1 neu", "Anrufliste: 1 neu", "Apps: 0 von 1", "Dateien: 70 zurückgeholt")) assertTrue(text, page.has(text))
        assertTrue(page.has("Die Dateien dieser Sicherung fehlen."))
        page.draw("20-umzug-fertig")
        assertEquals("Bild 7", File(Environment.getExternalStorageDirectory(), "DCIM/7.jpg").readText())
        assertTrue("Solange eine App fehlt, bleibt der Auftrag offen", states(fake).all { it == "running" })
        page.tap("Fertig")
        until { page.isFinishing }
        assertEquals("done", states(fake).last())
    }

    /** Mittendrin reißt die Verbindung ab. Danach geht es bei der nächsten Datei weiter, und nichts kommt doppelt. */
    @Test fun goesOnWhereItStopped() {
        val fake = moving()
        val normal = fake.special
        fake.special = { if (it.path.startsWith("${Media.PATH}/60") || it.path == Transfer.PATH && it.method == "GET" && media.isEmpty()) throw java.io.IOException("weg") else normal(it) }
        val plan = Transfer.plan(store)
        media.map { it.toString() }.let { all ->
            Transfer.start(context, plan)
            until { "Datei" in Transfer.step }
            until { Transfer.Progress(store, "u1").after >= 34 }
            media.clear()                       // ab hier antwortet auch der Auftrag nicht mehr
            all.forEach { media += JSONObject(it) }
        }
        until { !Transfer.running }
        val before = Transfer.Progress(store, "u1")
        assertTrue(before.begun)
        fake.special = normal
        fake.calls.clear()
        if (!before.complete) {
            Transfer.start(context, plan)
            until { !Transfer.running }
        }
        val after = Transfer.Progress(store, "u1")
        assertTrue(after.complete)
        assertEquals(70, after.got + after.there + after.failed)
        assertTrue("Kontakte nicht noch einmal", fake.calls.none { it.path.startsWith(Records.PATH) })
    }

    /** Android macht [name] zur SMS-App. */
    private fun texting(name: String) {
        ShadowTelephony.ShadowSms.setDefaultSmsPackage(name)
        ShadowRoleManager.reset()
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_SMS, name, android.os.Process.myUserHandle())
    }

    private fun movingSms(): FakeServer {
        val fake = moving(files = 0, apps = "[]")
        texts
        pack(source, "rimperio-sms") { out -> out.name("messages").beginArray().beginObject().name("at").value(5).name("number").value("+491").name("type").value(1).name("text").value("Hallo").endObject().endArray() }
        val sum = Backup.sum(source)
        blobs[sum] = source.readBytes()
        saved.add(0, JSONObject().put("id", 3).put("kind", "sms").put("sha256", sum).put("text", "eine SMS"))
        texting("com.example.a")
        return fake
    }

    /** Die Person bestätigt: Android macht die App zur SMS-App. */
    private fun confirm() { until { Restore.pending }; texting(context.packageName); Restore.start(context) }

    /** Die Person lehnt die SMS erst ab, beim zweiten Mal klappt es. Nur das Fehlende kommt noch einmal. */
    @Test fun whatIsMissingCanBeTriedAgain() {
        assumeTrue("nur mit -Psms", BuildConfig.SMS)
        val fake = movingSms()
        val page: Activity = Robolectric.buildActivity(TransferActivity::class.java).setup().get()
        until { page.has("Jetzt zurückholen") }
        assertTrue(page.has("SMS: eine SMS") && page.has("SMS lässt Android nur mit Ihrer Zustimmung eintragen") && !page.has("Dafür braucht es noch"))
        page.tap("Jetzt zurückholen")
        until { page.has("Fast fertig") }
        assertTrue(page.has("SMS: nicht möglich (Am Handy nicht bestätigt)") && page.has("Kontakte: 1 neu"))
        assertEquals("SMS zuletzt", "${Records.PATH}/3/content", fake.calls.map { it.path }.last { it.startsWith(Records.PATH) })
        assertTrue(states(fake).all { it == "running" })
        fake.calls.clear()
        page.tap("Noch einmal versuchen")
        confirm()
        until { page.has("SMS: 1 neu") && !Transfer.running }
        assertFalse(page.has("Fast fertig"))
        assertEquals("Nur die SMS noch einmal", listOf("${Records.PATH}/3", "${Records.PATH}/3/content"), fake.calls.map { it.path }.filter { it.startsWith(Records.PATH) })
        assertEquals("done", states(fake).last())
    }

    /** Nach den SMS beendet Android die App. Öffnet es die Seite danach wieder, läuft der Umzug ohne Zutun zu Ende. */
    @Test fun goesOnByItselfAfterTheSms() {
        assumeTrue("nur mit -Psms", BuildConfig.SMS)
        val fake = movingSms()
        Sms.pause = 50
        Transfer.start(context, Transfer.plan(store))
        until { Transfer.step.startsWith("SMS") }
        confirm()
        until { Transfer.Progress(store, "u1").resume }
        val kept = store.json("transfer").toString()            // Stand in dem Augenblick, in dem Android die App beendet
        texting("com.example.a")
        until { !Transfer.running }
        store.putJson("transfer", JSONObject(kept))
        fake.calls.clear()
        val page: Activity = Robolectric.buildActivity(TransferActivity::class.java).setup().get()
        until { page.has("SMS: 1 neu") && page.has("Fertig") && !Transfer.running }
        assertTrue(fake.calls.none { it.path.startsWith(Records.PATH) })
        assertEquals("done", states(fake).last())
        assertFalse(Transfer.Progress(store, "u1").resume)
    }

    /** Wer kurz nach dem Auftrag in die App sieht, findet ihn dort, und die Seite bleibt beim Neuzeichnen, wo sie war. */
    @Test fun openingShowsTheNewOrder() {
        val fake = moving(files = 0, apps = "[]")
        val policy = store.policy
        store.policy = JSONObject(policy.toString()).apply { remove("transfer") }
        store.lastContact = System.currentTimeMillis() - 15_000
        val gate = java.util.concurrent.CountDownLatch(1)
        val normal = fake.special
        fake.special = {
            if (it.path.endsWith("/checkin") && it.body.optString("policy") != "t2") { gate.await(); text(JSONObject().put("policy", JSONObject(policy.toString()).put("token", "t2"))) }
            else normal(it)
        }
        val page: Activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        val scroll = { page.findViewById<ViewGroup>(android.R.id.content).getChildAt(0) }
        assertFalse(page.has("steht bereit"))
        val first = scroll()
        first.scrollTo(0, 300)
        assertEquals(300, first.scrollY)
        gate.countDown()
        until { page.has("Der Stand von „Annas altes“ steht bereit") }
        assertNotSame(first, scroll())
        until { scroll().scrollY == 300 }
    }

    /** Die Seite kennt den Auftrag schon, das Handy noch nicht: Dann gleicht es erst ab. */
    @Test fun newOrderIsLearnedFirst() {
        val fake = moving(files = 0, apps = "[]")
        val plan = Transfer.plan(store)
        val policy = store.policy
        store.policy = JSONObject(policy.toString()).apply { remove("transfer") }
        fake.answers += JSONObject().put("policy", JSONObject(policy.toString()).put("token", "t2")).toString()
        Transfer.start(context, plan)
        until { !Transfer.running }
        assertEquals("", Transfer.trouble)
        assertEquals(1, people.number("SELECT count(*) FROM raw_contacts"))
        assertTrue(fake.checkins().isNotEmpty())
    }

    @Test fun canceledFromAfar() {
        moving()
        val plan = Transfer.plan(store)
        store.policy = JSONObject().put("token", "t2")
        Transfer.start(context, plan)
        until { !Transfer.running }
        assertEquals("Die Verwaltung hat den Auftrag abgebrochen", Transfer.trouble)
        assertEquals(0, people.number("SELECT count(*) FROM raw_contacts"))
    }
}
