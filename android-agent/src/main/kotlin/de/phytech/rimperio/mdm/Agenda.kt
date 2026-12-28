/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Agenda.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.06.48.00
 * Beschreibung: Kalender sichern und zurückholen, mit Serien, Ausnahmen, Erinnerungen und Teilnehmern. Zurück kommt nur, was fehlt.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.provider.CalendarContract
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Reminders
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.TimeZone

/**
 * Gibt es das Konto eines Kalenders auf diesem Handy nicht, landen seine Termine in einem eigenen Kalender „… (gesichert)“, der nur
 * auf dem Gerät liegt. Meldet sich die Person später mit dem Konto an, kommt der richtige von selbst, und [drop] entfernt den eigenen.
 */
object Agenda : Record("calendar", "Kalender", "Termine und Erinnerungen aus allen Kalendern, in die sich hier etwas eintragen lässt.",
                       listOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)) {
    private const val OURS = "RIMPERIO"
    private const val SUFFIX = " (gesichert)"
    private const val WRITABLE = "${Calendars.CALENDAR_ACCESS_LEVEL}>=${Calendars.CAL_ACCESS_CONTRIBUTOR}"
    private val COLUMNS = arrayOf(Events._ID, Events.CALENDAR_ID, Events.TITLE, Events.DESCRIPTION, Events.EVENT_LOCATION, Events.DTSTART, Events.DTEND,
        Events.DURATION, Events.EVENT_TIMEZONE, Events.EVENT_END_TIMEZONE, Events.ALL_DAY, Events.RRULE, Events.RDATE, Events.EXRULE, Events.EXDATE,
        Events.STATUS, Events.ORIGINAL_ID, Events.ORIGINAL_SYNC_ID, Events.ORIGINAL_INSTANCE_TIME, Events.AVAILABILITY, Events.ACCESS_LEVEL,
        Events.EVENT_COLOR, Events.ORGANIZER)

    // --- Sichern ---------------------------------------------------------------------------
    private fun Cursor.number(index: Int): Long? = if (isNull(index)) null else getLong(index)

    override fun write(context: Context, target: File): Written {
        val resolver = context.contentResolver
        var count = 0
        pack(target, "rimperio-kalender") { out ->
            val calendars = HashSet<Long>()
            out.name("calendars").beginArray()
            resolver.each(Calendars.CONTENT_URI, arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME, Calendars.ACCOUNT_TYPE,
                Calendars.OWNER_ACCOUNT, Calendars.CALENDAR_COLOR, Calendars.CALENDAR_TIME_ZONE), WRITABLE, Calendars._ID) {
                calendars += it.getLong(0)
                out.beginObject().name("id").value(it.getLong(0))
                for ((index, name) in listOf("name", "account", "type", "owner").withIndex()) out.field(name, it.getString(index + 1))
                out.field("color", it.number(5))
                out.field("zone", it.getString(6))
                out.endObject()
            }
            out.endArray()
            val alarms = grouped(resolver, Reminders.CONTENT_URI, Reminders.EVENT_ID, Reminders.MINUTES, Reminders.METHOD) { listOf(it.getLong(1), it.getLong(2)) }
            val guests = grouped(resolver, Attendees.CONTENT_URI, Attendees.EVENT_ID, Attendees.ATTENDEE_NAME, Attendees.ATTENDEE_EMAIL, Attendees.ATTENDEE_RELATIONSHIP,
                Attendees.ATTENDEE_TYPE, Attendees.ATTENDEE_STATUS) { listOf(it.getString(1).orEmpty(), it.getString(2).orEmpty(), it.getLong(3), it.getLong(4), it.getLong(5)) }
            // Eine Ausnahme nennt ihre Serie mal bei der Nummer, mal beim Namen im Konto.
            val series = HashSet<Long>()
            val names = HashMap<String, Long>()
            resolver.each(Events.CONTENT_URI, arrayOf(Events._ID, Events._SYNC_ID), "${Events.DELETED}=0 AND (${Events.RRULE} IS NOT NULL OR ${Events.RDATE} IS NOT NULL)") {
                series += it.getLong(0)
                it.getString(1)?.let { name -> names[name] = it.getLong(0) }
            }
            out.name("events").beginArray()
            resolver.each(Events.CONTENT_URI, COLUMNS, "${Events.DELETED}=0", Events._ID) {
                if (it.getLong(1) !in calendars || it.isNull(5)) return@each
                val id = it.getLong(0)
                val original = it.number(16)?.takeIf { found -> found in series } ?: it.getString(17)?.let { name -> names[name] }
                val gone = it.number(15) == Events.STATUS_CANCELED.toLong()
                if (gone && original == null) return@each
                out.beginObject().name("id").value(id).name("calendar").value(it.getLong(1)).name("start").value(it.getLong(5))
                out.field("title", it.getString(2))
                out.field("description", it.getString(3))
                out.field("place", it.getString(4))
                out.field("end", it.number(6))
                out.field("duration", it.getString(7))
                out.field("zone", it.getString(8))
                out.field("end_zone", it.getString(9))
                out.field("all_day", it.getInt(10) != 0)
                for ((index, name) in listOf("rrule", "rdate", "exrule", "exdate").withIndex()) out.field(name, it.getString(index + 11))
                out.field("status", it.number(15))
                if (original != null) { out.field("original", original); out.field("original_time", it.number(18)) }
                out.field("busy", it.number(19))
                out.field("access", it.number(20))
                out.field("color", it.number(21))
                out.field("organizer", it.getString(22))
                out.field("alarms", alarms[id])
                out.field("guests", guests[id])
                out.endObject()
                if (original == null) count++               // eine Serie zählt einmal, samt ihren Ausnahmen
            }
            out.endArray()
        }
        return Written(count)
    }

    private fun grouped(resolver: ContentResolver, uri: Uri, vararg columns: String, row: (Cursor) -> List<Any>): Map<Long, List<List<Any>>> {
        val out = HashMap<Long, MutableList<List<Any>>>()
        resolver.each(uri, arrayOf(*columns)) { out.getOrPut(it.getLong(0)) { mutableListOf() } += row(it) }
        return out.mapValues { (_, rows) -> rows.sortedBy { it.joinToString(" ") } }
    }

    // --- Zurückholen -----------------------------------------------------------------------
    /** Ein Kalender auf diesem Handy. [marks]: die Termine darin. */
    private class Place(val id: Long, val name: String, val account: String, val type: String, val owner: String) {
        val marks = HashSet<String>()
        val local get() = type == CalendarContract.ACCOUNT_TYPE_LOCAL
    }

    private fun mark(title: String?, start: Long, whole: Boolean, rule: String?) = "$start $whole ${rule.orEmpty()} ${title.orEmpty().trim()}"

    override fun restore(context: Context, source: File): String {
        val resolver = context.contentResolver
        val here = here(resolver)
        val everywhere = here.values.flatMap { it.marks }.toHashSet()
        val saved = HashMap<Long, JSONObject>()
        unpack(source, "calendars") { saved[it.getLong("id")] = it }
        val places = HashMap<Long, Place>()
        for ((id, calendar) in saved) find(here.values, calendar)?.let { places[id] = it }

        val batch = Batch(resolver, CalendarContract.AUTHORITY)
        val series = HashMap<Long, Long>()
        val changes = mutableListOf<JSONObject>()
        val made = mutableListOf<String>()
        val now = System.currentTimeMillis()
        var fresh = 0
        var there = 0
        unpack(source, "events") { event ->
            if (event.has("original")) { changes += event; return@unpack }
            val calendar = event.getLong("calendar")
            val mark = mark(event.text("title"), event.getLong("start"), event.optBoolean("all_day"), event.text("rrule"))
            val place = places[calendar]
            // Fehlt der Kalender, zählt der Termin auch dann als da, wenn er in einem anderen steht.
            if (mark in (place?.marks ?: everywhere)) { there++; return@unpack }
            val into = place ?: create(resolver, saved[calendar] ?: JSONObject()).also { places[calendar] = it; made += it.name }
            into.marks += mark
            val id = event.getLong("id")
            batch.add(event.toString().length, { base -> steps(event, into, base, now) }) { uri ->
                fresh++
                if (uri != null && repeats(event)) series[id] = ContentUris.parseId(uri)
            }
        }
        batch.flush()
        // Eine Serie, die schon da war, bleibt, wie sie ist. Nur die eben angelegten bekommen ihre Ausnahmen.
        for (event in changes) series[event.getLong("original")]?.let { id ->
            runCatching { change(resolver, id, event) }.onFailure { Store(context).log("Ausnahme eines Termins: $it") }
        }
        val text = said(fresh, 0, there, batch.failed, batch.why)
        return if (made.isEmpty()) text else "$text. Neu angelegt, weil es das Konto dazu hier nicht gibt: ${made.joinToString(", ") { "„$it“" }}"
    }

    private fun here(resolver: ContentResolver): Map<Long, Place> {
        val out = LinkedHashMap<Long, Place>()
        resolver.each(Calendars.CONTENT_URI, arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME, Calendars.ACCOUNT_TYPE, Calendars.OWNER_ACCOUNT),
            WRITABLE, Calendars._ID) {
            out[it.getLong(0)] = Place(it.getLong(0), it.getString(1).orEmpty(), it.getString(2).orEmpty(), it.getString(3).orEmpty(), it.getString(4).orEmpty())
        }
        resolver.each(Events.CONTENT_URI, arrayOf(Events.CALENDAR_ID, Events.TITLE, Events.DTSTART, Events.ALL_DAY, Events.RRULE), "${Events.DELETED}=0") {
            out[it.getLong(0)]?.marks?.add(mark(it.getString(1), it.getLong(2), it.getInt(3) != 0, it.getString(4)))
        }
        return out
    }

    private fun find(here: Collection<Place>, calendar: JSONObject): Place? {
        val name = calendar.optString("name")
        return here.firstOrNull { it.account == calendar.optString("account") && it.type == calendar.optString("type") &&
            (it.name == name || it.owner.isNotEmpty() && it.owner == calendar.optString("owner")) } ?: here.firstOrNull { it.account == OURS && it.local && it.name == ours(name) }
    }

    private fun ours(name: String) = name.ifEmpty { "Kalender" }.removeSuffix(SUFFIX) + SUFFIX

    /** Kalender anlegen und löschen lässt Android nur, wer sich als sein Abgleich ausgibt – für Kalender auf dem Gerät ist das so gedacht. */
    private val door: Uri = Calendars.CONTENT_URI.buildUpon().appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
        .appendQueryParameter(Calendars.ACCOUNT_NAME, OURS).appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL).build()

    private fun create(resolver: ContentResolver, calendar: JSONObject): Place {
        val name = ours(calendar.optString("name"))
        val uri = resolver.insert(door, ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, OURS)
            put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(Calendars.NAME, name)
            put(Calendars.CALENDAR_DISPLAY_NAME, name)
            put(Calendars.CALENDAR_COLOR, calendar.number("color")?.toInt() ?: 0xFF1E88E5.toInt())
            put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER)
            put(Calendars.OWNER_ACCOUNT, OURS)
            put(Calendars.CALENDAR_TIME_ZONE, calendar.text("zone") ?: TimeZone.getDefault().id)
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 1)
        }) ?: throw Problem("Android legt den Kalender „$name“ nicht an")
        return Place(ContentUris.parseId(uri), name, OURS, CalendarContract.ACCOUNT_TYPE_LOCAL, OURS)
    }

    private fun repeats(event: JSONObject) = event.has("rrule") || event.has("rdate")
    private fun gone(event: JSONObject) = event.optInt("status", -1) == Events.STATUS_CANCELED

    private fun common(event: JSONObject) = ContentValues().apply {
        for ((name, field) in listOf("title" to Events.TITLE, "description" to Events.DESCRIPTION, "place" to Events.EVENT_LOCATION, "end_zone" to Events.EVENT_END_TIMEZONE))
            event.text(name)?.let { put(field, it) }
        put(Events.EVENT_TIMEZONE, if (event.optBoolean("all_day")) "UTC" else event.text("zone") ?: TimeZone.getDefault().id)
        put(Events.ALL_DAY, if (event.optBoolean("all_day")) 1 else 0)
        for ((name, field) in listOf("status" to Events.STATUS, "busy" to Events.AVAILABILITY, "access" to Events.ACCESS_LEVEL, "color" to Events.EVENT_COLOR))
            event.number(name)?.let { put(field, it) }
    }

    private fun length(event: JSONObject): Long {
        val start = event.getLong("start")
        return event.number("end")?.let { it - start }?.takeIf { it >= 0 } ?: millis(event.text("duration")) ?: if (event.optBoolean("all_day")) DAY else 0
    }

    /** Dauer nach RFC 2445: „P3600S“, „PT1H30M“, „P1D“. */
    fun millis(value: String?): Long? {
        val parts = Regex("\\+?P(?:(\\d+)W)?(?:(\\d+)D)?T?(?:(\\d+)H)?(?:(\\d+)M)?(?:(\\d+)S)?").matchEntire(value.orEmpty())?.groupValues?.drop(1) ?: return null
        return if (parts.all { it.isEmpty() }) null else parts.zip(listOf(7 * DAY, DAY, 3_600_000L, 60_000L, 1000L)).sumOf { (count, unit) -> (count.toLongOrNull() ?: 0) * unit }
    }

    private fun steps(event: JSONObject, place: Place, base: Int, now: Long): List<ContentProviderOperation> {
        val start = event.getLong("start")
        val guests = event.optJSONArray("guests").arrays()
        val values = common(event).apply {
            put(Events.CALENDAR_ID, place.id)
            put(Events.DTSTART, start)
            if (repeats(event)) {                   // Serien haben eine Dauer, einzelne Termine ein Ende – anders nimmt Android sie nicht
                put(Events.DURATION, event.text("duration") ?: "P${length(event) / 1000}S")
                for ((name, field) in listOf("rrule" to Events.RRULE, "rdate" to Events.RDATE, "exrule" to Events.EXRULE, "exdate" to Events.EXDATE)) event.text(name)?.let { put(field, it) }
            } else put(Events.DTEND, start + length(event))
            // In einem Konto verschickte der Kalenderdienst neue Einladungen an alle. Dort stehen die Teilnehmer darum nur im Text.
            if (place.local && guests.isNotEmpty()) { put(Events.HAS_ATTENDEE_DATA, 1); event.text("organizer")?.let { put(Events.ORGANIZER, it) } }
            else others(guests, place).takeIf { it.isNotEmpty() }?.let {
                put(Events.DESCRIPTION, listOfNotNull(event.text("description"), "Teilnehmer: ${it.joinToString(", ")}").joinToString("\n\n"))
            }
        }
        val out = mutableListOf(ContentProviderOperation.newInsert(Events.CONTENT_URI).withValues(values).build())
        fun add(uri: Uri, field: String, more: ContentValues) { out += ContentProviderOperation.newInsert(uri).withValues(more).withValueBackReference(field, base).build() }
        // Für Vergangenes keine Erinnerung – sonst klingelte das Handy gleich für alles auf einmal.
        if (repeats(event) || start + length(event) > now) for (alarm in event.optJSONArray("alarms").arrays()) add(Reminders.CONTENT_URI, Reminders.EVENT_ID, ContentValues().apply {
            put(Reminders.MINUTES, alarm.getLong(0))
            put(Reminders.METHOD, alarm.getLong(1))
        })
        if (place.local) for (guest in guests) add(Attendees.CONTENT_URI, Attendees.EVENT_ID, ContentValues().apply {
            put(Attendees.ATTENDEE_NAME, guest.getString(0))
            put(Attendees.ATTENDEE_EMAIL, guest.getString(1))
            put(Attendees.ATTENDEE_RELATIONSHIP, guest.getLong(2))
            put(Attendees.ATTENDEE_TYPE, guest.getLong(3))
            put(Attendees.ATTENDEE_STATUS, guest.getLong(4))
        })
        return out
    }

    private fun JSONArray?.arrays(): List<JSONArray> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONArray(it) }

    /** Wer außer der Person selbst eingeladen ist. */
    private fun others(guests: List<JSONArray>, place: Place) = guests.filter { !it.getString(1).equals(place.owner, true) && !it.getString(1).equals(place.account, true) }
        .map { guest -> listOf(guest.getString(0), guest.getString(1)).filter { it.isNotEmpty() }.distinct().let { if (it.size == 2) "${it[0]} <${it[1]}>" else it.joinToString() } }.filter { it.isNotEmpty() }

    /** Ein einzelner Termin einer Serie, der verschoben, geändert oder abgesagt ist. */
    private fun change(resolver: ContentResolver, series: Long, event: JSONObject) {
        val at = event.number("original_time") ?: return
        val values = if (gone(event)) ContentValues().apply { put(Events.STATUS, Events.STATUS_CANCELED) } else common(event).apply {
            put(Events.DTSTART, event.getLong("start"))
            put(Events.DURATION, "P${length(event) / 1000}S")
            if (!containsKey(Events.STATUS)) put(Events.STATUS, Events.STATUS_CONFIRMED)
        }
        values.put(Events.ORIGINAL_INSTANCE_TIME, at)
        resolver.insert(ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, series), values) ?: throw Problem("nicht angenommen")
    }

    // --- Eigene Kalender -------------------------------------------------------------------
    private const val MINE = "${Calendars.ACCOUNT_NAME}='$OURS' AND ${Calendars.ACCOUNT_TYPE}='${CalendarContract.ACCOUNT_TYPE_LOCAL}'"

    /** Namen der Kalender, die beim Zurückholen hier angelegt worden sind. */
    fun copies(context: Context): List<String> = if (!permitted(context)) emptyList() else runCatching {
        buildList { context.contentResolver.each(Calendars.CONTENT_URI, arrayOf(Calendars.CALENDAR_DISPLAY_NAME), MINE, Calendars._ID) { add(it.getString(0).orEmpty()) } }
    }.getOrDefault(emptyList())

    fun drop(context: Context) { context.contentResolver.delete(door, MINE, null) }

    private const val DAY = 86_400_000L
}
