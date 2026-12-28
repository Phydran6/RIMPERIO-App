/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Records.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.06.48.00
 * Beschreibung: Kontakte, Kalender, Anrufliste und Hintergrundbild sichern und zurückholen (nur Family): Zustimmung der Person, Weg zum Server, Anrufliste, Hintergrundbild.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.app.WallpaperManager
import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.CallLog
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.GregorianCalendar
import java.util.concurrent.locks.ReentrantLock
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import kotlin.concurrent.withLock

/** [count]: so viele Einträge stehen in der Datei. [note]: was darin fehlt. */
class Written(val count: Int, val note: String = "")

/** Eine Art von Daten. [key] und [label] wie auf dem Server (mdm/databackup.py), [about] erklärt sie der Person. */
abstract class Record(val key: String, val label: String, val about: String, val permissions: List<String> = emptyList()) {
    /** Zweimal derselbe Stand ergibt dieselbe Datei – sonst ginge sie jeden Tag neu hinauf. */
    abstract fun write(context: Context, target: File): Written

    /** Legt dazu, was fehlt. Rückgabe: Klartext, z. B. „12 neu, 199 schon da“. */
    abstract fun restore(context: Context, source: File): String

    /** Warum kann dieses Handy das nicht? "" = es kann. */
    open fun obstacle(): String = ""

    /** Hat Android zugestimmt? */
    open fun permitted(context: Context) = permissions.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    companion object {
        val ALL: List<Record> by lazy { listOf(Contacts, Agenda, Calls, Wallpaper) }
        fun of(key: String) = ALL.firstOrNull { it.key == key }

        /** „3 neu, 2 ergänzt, 40 schon da“ */
        fun said(fresh: Int, more: Int, there: Int, failed: Int, why: String): String {
            if (fresh + more + there == 0 && failed > 0) throw Problem(why.ifEmpty { "Android hat nichts davon angenommen" })
            return listOfNotNull(
                if (fresh > 0 || more + there == 0) "$fresh neu" else null,
                if (more > 0) "$more ergänzt" else null,
                if (there > 0) "$there schon da" else null,
                if (failed > 0) "$failed nicht möglich${if (why.isEmpty()) "" else " ($why)"}" else null).joinToString(", ")
        }
    }
}

/**
 * Was die Person hier sichern lässt. Einschalten kann es nur die Verwaltung, erlauben nur die Person: einmal hier und einmal in der
 * Frage von Android. Auch bei voller Verwaltung erteilt sich die App diese Rechte nicht selbst.
 */
class Saves(private val context: Context, private val store: Store = Store(context)) {
    private val rules get() = store.policy.optJSONObject("app_backup")
    private val folders get() = rules?.optJSONArray("media").strings()
    private val everything get() = folders == listOf("")

    /** Auf dem Handy eines Kindes entscheiden die Eltern: Ausschalten geht dort nur in der Verwaltung. */
    val locked get() = store.policy.has("family")

    /** Das möchte die Verwaltung sichern, und das Handy kann es. */
    fun wanted(): List<String> = rules?.optJSONArray("data").strings().filter { Record.of(it)?.obstacle()?.isEmpty() == true } +
        listOfNotNull(if (folders.isEmpty() || Build.VERSION.SDK_INT < 30) null else if (everything) FILES else MEDIA)

    /** null = noch nicht gefragt. */
    private fun agreed(key: String): Boolean? {
        val said = store.json(STORE)
        if (said.has(key)) return said.optBoolean(key)
        // Bis 1.9 galt der Dateizugriff als Ja zu den Bildern; so stand es dort auch. Dabei bleibt es.
        val last = store.json("backup_last")
        return if (key == MEDIA && (said.optBoolean(FILES) || last.has("media") && last.optBoolean("access"))) true else null
    }

    fun agree(key: String, on: Boolean) = store.putJson(STORE, store.json(STORE).put(key, on))

    fun permitted(key: String) = Record.of(key)?.permitted(context) ?: Backup.access()

    /** Wie es der Server kennt: [OK], [ASK] oder [OFF]. */
    fun state(key: String): String = when (agreed(key)) {
        false -> OFF
        true -> if (permitted(key)) OK else ASK
        null -> ASK
    }

    fun missing(): List<String> = wanted().filter { state(it) == ASK }

    /** Diese Ordner dürfen jetzt gesichert werden. Wer nicht alle Dateien, aber Bilder erlaubt hat, sichert die Bilder. */
    fun media(): List<String> = when {
        !Media.readable() || folders.isEmpty() -> emptyList()
        everything -> if (state(FILES) == OK) folders else if (state(MEDIA) == OK) PICTURES else emptyList()
        else -> if (state(MEDIA) == OK) folders else emptyList()
    }

    /** Für die Meldung an den Server. */
    fun report(): JSONObject = JSONObject().apply {
        for (key in wanted()) when (key) {
            FILES -> put(MEDIA, if (state(FILES) == OFF && state(MEDIA) == OK) PART else state(FILES))
            else -> put(key, state(key))
        }
    }

    companion object {
        const val OK = "ok"
        const val ASK = "grant"
        const val OFF = "off"
        /** Nicht alle Dateien, nur Bilder und Videos. */
        const val PART = "part"
        const val MEDIA = "media"
        const val FILES = "files"
        /** Zuletzt an den Server gemeldet. */
        const val TOLD = "saves_told"
        private const val STORE = "saves"
        private val PICTURES = listOf("DCIM", "Pictures", "Movies")

        fun label(key: String) = Record.of(key)?.label ?: if (key == FILES) "Alle Dateien" else "Bilder und Videos"
    }
}

/** Stände zum Server bringen und von dort holen. */
class Records(private val context: Context, private val store: Store = Store(context)) {

    class Result(val count: Int, val fresh: Boolean, val note: String)

    fun save(record: Record): Result = ONE.withLock {
        record.obstacle().takeIf { it.isNotEmpty() }?.let { throw Problem(it) }
        val file = File(context.cacheDir, "stand-${record.key}")
        try {
            val found = record.write(context, file)
            // Ein leeres Handy ist kein neuer Stand: Nach dem Zurücksetzen stünde sonst „nichts“ vorn.
            if (found.count == 0) return Result(0, false, found.note)
            val answer = Api(store).json(PATH, JSONObject().put("kind", record.key).put("size", file.length()).put("sha256", Backup.sum(file))
                .put("count", found.count).put("note", found.note))
            val fresh = answer.getBoolean("missing")
            if (fresh) Api(store).upload("$PATH/${answer.getInt("id")}/content", file)
            Result(found.count, fresh, found.note)
        } finally {
            file.delete()
        }
    }

    /** Einen Stand holen. [asked]: Die Person hat ihn selbst angetippt, dann braucht es keine Zustimmung zum Sichern. */
    fun restore(id: Int, asked: Boolean = false): String = ONE.withLock {
        val item = JSONObject(Api(store).get("$PATH/$id"))
        val record = Record.of(item.getString("kind")) ?: throw Problem("Diese Fassung der Verwaltungs-App kennt das noch nicht")
        record.obstacle().takeIf { it.isNotEmpty() }?.let { throw Problem(it) }
        if (!record.permitted(context) || !asked && Saves(context, store).state(record.key) == Saves.OFF)
            throw Problem("${record.label}: Am Handy fehlt die Erlaubnis. Dort in RIMPERIO Verwaltung unter „Sicherung“ einschalten")
        val file = File(context.cacheDir, "stand-$id")
        try {
            Api(store).download("$PATH/$id/content", file, item.getString("sha256"))
            return record.restore(context, file).also { store.log("${record.label} zurückgeholt: $it") }
        } finally {
            file.delete()
        }
    }

    /** Eigene Stände, neueste zuerst. */
    fun list(): List<JSONObject> = Api(store).list(PATH).objects()

    /** Alle Stände einer Art auf dem Server löschen. */
    fun forget(key: String) { Api(store).post("$PATH/forget", JSONObject().put("kind", key)) }

    companion object {
        const val PATH = "/api/mdm/android/data"
        private val ONE = ReentrantLock(true)
    }
}

// --- Lesen und Schreiben ----------------------------------------------------------------------
internal fun ContentResolver.each(uri: Uri, columns: Array<String>, where: String? = null, sort: String? = null, work: (Cursor) -> Unit) {
    (query(uri, columns, where, null, sort) ?: throw Problem("Android gibt diese Daten gerade nicht heraus")).use { while (it.moveToNext()) work(it) }
}

/** Gepacktes JSON. Geschrieben wird Stück für Stück: Tausende Kontakte mit Bild passen nicht in den Speicher der App. */
internal fun pack(target: File, format: String, fill: (JsonWriter) -> Unit) =
    JsonWriter(GZIPOutputStream(target.outputStream()).bufferedWriter()).use { out ->
        out.beginObject().name("format").value(format).name("version").value(1)
        fill(out)
        out.endObject()
        Unit
    }

/** Nur was etwas sagt: Leeres und „nein“ bleiben weg. */
internal fun JsonWriter.field(name: String, value: Any?) {
    when (value) {
        null, "", false -> Unit
        is String -> name(name).value(value)
        is Number -> name(name).value(value)
        is Boolean -> name(name).value(value)
        is List<*> -> if (value.isNotEmpty()) { name(name); element(value) }
        else -> throw IllegalArgumentException(name)
    }
}

private fun JsonWriter.element(value: Any?) {
    when (value) {
        null -> nullValue()
        is String -> value(value)
        is Number -> value(value)
        is List<*> -> { beginArray(); value.forEach { element(it) }; endArray() }
        else -> throw IllegalArgumentException(value.toString())
    }
}

/** Jedes Element der Liste [name] aus einem gesicherten Stand. */
internal fun unpack(source: File, name: String, work: (JSONObject) -> Unit) = JsonReader(GZIPInputStream(source.inputStream()).bufferedReader()).use { input ->
    input.beginObject()
    while (input.hasNext()) {
        if (input.nextName() != name) { input.skipValue(); continue }
        input.beginArray()
        while (input.hasNext()) (input.element() as? JSONObject)?.let(work)
        input.endArray()
    }
}

private fun JsonReader.element(): Any = when (peek()) {
    JsonToken.BEGIN_OBJECT -> JSONObject().also { out -> beginObject(); while (hasNext()) out.put(nextName(), element()); endObject() }
    JsonToken.BEGIN_ARRAY -> JSONArray().also { out -> beginArray(); while (hasNext()) out.put(element()); endArray() }
    JsonToken.BOOLEAN -> nextBoolean()
    JsonToken.NUMBER -> nextString().let { it.toLongOrNull() ?: it.toDouble() }
    JsonToken.NULL -> { nextNull(); JSONObject.NULL }
    else -> nextString()
}

/** Fehlt das Feld oder ist es leer: null. */
internal fun JSONObject.text(name: String): String? = if (isNull(name)) null else optString(name).ifEmpty { null }
internal fun JSONObject.number(name: String): Long? = if (isNull(name)) null else optString(name).toLongOrNull()

/**
 * Viele Einträge am Stück schreiben – einzeln dauerte es bei Tausenden viele Minuten. Kontakte und Kalender nehmen einen Stapel ganz oder
 * gar nicht an (darum keine Schritte mit „yield“). Lehnen sie ihn ab, geht er Eintrag für Eintrag noch einmal hinein: So hält einer die
 * anderen nicht auf.
 */
internal class Batch(private val resolver: ContentResolver, private val authority: String) {
    /** [make] baut die Schritte; die Zahl ist die Stelle des ersten im Stapel, für Verweise darauf. [done] bekommt, was der erste angelegt hat. */
    private class Entry(val make: (Int) -> List<ContentProviderOperation>, val done: (Uri?) -> Unit)

    private val open = mutableListOf<Entry>()
    private var steps = 0
    private var bytes = 0
    var failed = 0
        private set
    /** Der erste Grund. */
    var why = ""
        private set

    /** [size]: ungefähre Bytes. Mehr als ein Megabyte nimmt Android auf einmal nicht an. */
    fun add(size: Int, make: (Int) -> List<ContentProviderOperation>, done: (Uri?) -> Unit) {
        val count = make(0).size
        if (steps + count > 200 || bytes + size > 300_000) flush()
        open += Entry(make, done)
        steps += count
        bytes += size + count * 200
    }

    fun flush() {
        val entries = open.toList()
        open.clear()
        steps = 0
        bytes = 0
        if (entries.isEmpty()) return
        val all = ArrayList<ContentProviderOperation>()
        val first = entries.map { entry -> all.size.also { all += entry.make(it) } }
        val results = runCatching { resolver.applyBatch(authority, all) }.getOrNull()
        if (results != null) return entries.forEachIndexed { index, entry -> entry.done(results[first[index]].uri) }
        for (entry in entries) runCatching { resolver.applyBatch(authority, ArrayList(entry.make(0)))[0].uri }
            .onSuccess(entry.done).onFailure { failed++; if (why.isEmpty()) why = it.message ?: it.javaClass.simpleName }
    }
}

// --- Anrufliste -------------------------------------------------------------------------------
object Calls : Record("calls", "Anrufliste", "Wer wann angerufen hat und wie lange. Keine Gespräche und keine Mailbox.",
                      listOf(Manifest.permission.READ_CALL_LOG, Manifest.permission.WRITE_CALL_LOG)) {
    private val COLUMNS = arrayOf(CallLog.Calls.DATE, CallLog.Calls.NUMBER, CallLog.Calls.TYPE, CallLog.Calls.DURATION, CallLog.Calls.CACHED_NAME,
        CallLog.Calls.NUMBER_PRESENTATION, CallLog.Calls.COUNTRY_ISO, CallLog.Calls.FEATURES)

    override fun write(context: Context, target: File): Written {
        var count = 0
        pack(target, "rimperio-anrufe") { out ->
            out.name("calls").beginArray()
            context.contentResolver.each(CallLog.Calls.CONTENT_URI, COLUMNS, "${CallLog.Calls.TYPE}<>${CallLog.Calls.VOICEMAIL_TYPE}", CallLog.Calls.DATE) {
                out.beginObject().name("at").value(it.getLong(0)).name("number").value(it.getString(1).orEmpty()).name("type").value(it.getInt(2))
                    .name("seconds").value(it.getLong(3))
                out.field("name", it.getString(4))
                out.field("shown", it.getInt(5))
                out.field("country", it.getString(6))
                out.field("video", it.getInt(7) and CallLog.Calls.FEATURES_VIDEO != 0)
                out.endObject()
                count++
            }
            out.endArray()
        }
        return Written(count)
    }

    override fun restore(context: Context, source: File): String {
        val resolver = context.contentResolver
        val there = HashSet<String>()
        resolver.each(CallLog.Calls.CONTENT_URI, arrayOf(CallLog.Calls.DATE, CallLog.Calls.NUMBER, CallLog.Calls.TYPE)) {
            there += "${it.getLong(0)} ${it.getString(1).orEmpty()} ${it.getInt(2)}"
        }
        var fresh = 0
        var known = 0
        var failed = 0
        var why = ""
        unpack(source, "calls") { row ->
            if (!there.add("${row.getLong("at")} ${row.optString("number")} ${row.getInt("type")}")) { known++; return@unpack }
            val values = ContentValues().apply {
                put(CallLog.Calls.DATE, row.getLong("at"))
                put(CallLog.Calls.NUMBER, row.optString("number"))
                put(CallLog.Calls.TYPE, row.getInt("type"))
                put(CallLog.Calls.DURATION, row.optLong("seconds"))
                put(CallLog.Calls.NUMBER_PRESENTATION, row.optInt("shown", CallLog.Calls.PRESENTATION_ALLOWED))
                row.text("name")?.let { put(CallLog.Calls.CACHED_NAME, it) }
                row.text("country")?.let { put(CallLog.Calls.COUNTRY_ISO, it) }
                if (row.optBoolean("video")) put(CallLog.Calls.FEATURES, CallLog.Calls.FEATURES_VIDEO)
                put(CallLog.Calls.NEW, 0)               // sonst stünden alte Anrufe als „verpasst“ in den Benachrichtigungen
                put(CallLog.Calls.IS_READ, 1)
            }
            // Einzeln: Die Anrufliste nimmt einen Stapel auch halb an, und es sind selten mehr als ein paar Hundert.
            runCatching { resolver.insert(CallLog.Calls.CONTENT_URI, values) ?: throw Problem("Android trägt keine Anrufe ein") }
                .onSuccess { fresh++ }.onFailure { failed++; if (why.isEmpty()) why = it.message ?: it.javaClass.simpleName }
        }
        return said(fresh, 0, known, failed, why)
    }
}

// --- Hintergrundbild --------------------------------------------------------------------------
object Wallpaper : Record("wallpaper", "Hintergrundbild", "Die Bilder von Start- und Sperrbildschirm. Android verlangt dafür den Dateizugriff.") {
    private const val HOME = "home"
    private const val LOCK = "lock"

    override fun obstacle() = if (Build.VERSION.SDK_INT < 30) "Das Hintergrundbild gibt Android erst ab Fassung 11 heraus" else ""
    override fun permitted(context: Context) = Backup.access()

    /** Bewegte Hintergründe sind Apps, kein Bild. */
    private fun live(manager: WallpaperManager, which: Int) =
        if (Build.VERSION.SDK_INT >= 34) manager.getWallpaperInfo(which) != null else which == WallpaperManager.FLAG_SYSTEM && manager.wallpaperInfo != null

    @android.annotation.SuppressLint("MissingPermission")           // READ_EXTERNAL_STORAGE steckt im Dateizugriff
    override fun write(context: Context, target: File): Written {
        val manager = WallpaperManager.getInstance(context)
        val places = listOf(HOME to WallpaperManager.FLAG_SYSTEM, LOCK to WallpaperManager.FLAG_LOCK)
        val moving = places.filter { live(manager, it.second) }
        var count = 0
        ZipOutputStream(target.outputStream().buffered()).use { zip ->
            for ((name, which) in places - moving.toSet()) {
                // null = das Bild, mit dem das Handy ausgeliefert wurde, oder: gesperrt ist es dasselbe wie sonst.
                val file = manager.getWallpaperFile(which) ?: continue
                android.os.ParcelFileDescriptor.AutoCloseInputStream(file).use {
                    zip.putNextEntry(ZipEntry(name).apply { time = GregorianCalendar(1980, 0, 1).timeInMillis })
                    it.copyTo(zip)
                    zip.closeEntry()
                }
                count++
            }
            if (count == 0) zip.putNextEntry(ZipEntry("leer"))
        }
        return Written(count, if (moving.isEmpty()) "" else "Ein bewegter Hintergrund lässt sich nicht sichern.")
    }

    override fun restore(context: Context, source: File): String {
        val manager = WallpaperManager.getInstance(context)
        if (!manager.isWallpaperSupported || !manager.isSetWallpaperAllowed) throw Problem("Auf diesem Handy lässt sich das Hintergrundbild nicht ändern")
        ZipFile(source).use { zip ->
            val home = zip.getEntry(HOME)
            val lock = zip.getEntry(LOCK)
            fun put(entry: ZipEntry, which: Int) = zip.getInputStream(entry).use { manager.setStream(it, null, true, which) }
            if (home != null) put(home, if (lock == null) WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK else WallpaperManager.FLAG_SYSTEM)
            if (lock != null) put(lock, WallpaperManager.FLAG_LOCK)
            if (home == null && lock == null) throw Problem("Die Sicherung enthält kein Bild")
        }
        return "wieder eingestellt"
    }
}
