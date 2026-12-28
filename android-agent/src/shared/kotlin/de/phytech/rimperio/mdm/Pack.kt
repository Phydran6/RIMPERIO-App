/*
 * Datei:        android-agent/src/shared/kotlin/de/phytech/rimperio/mdm/Pack.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Gesicherte Stände lesen und schreiben (gepacktes JSON). Benutzen die Verwaltungs-App und die Zusatz-App für SMS.
 */
package de.phytech.rimperio.mdm

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.OutputStream
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/** Fehler mit einem Text, den die Verwaltung so lesen soll. */
class Problem(message: String) : Exception(message)

internal fun ContentResolver.each(uri: Uri, columns: Array<String>, where: String? = null, sort: String? = null, work: (Cursor) -> Unit) {
    (query(uri, columns, where, null, sort) ?: throw Problem("Android gibt diese Daten gerade nicht heraus")).use { while (it.moveToNext()) work(it) }
}

/** Gepacktes JSON. Geschrieben wird Stück für Stück: Tausende Kontakte mit Bild passen nicht in den Speicher der App. */
internal fun pack(target: File, format: String, fill: (JsonWriter) -> Unit) = pack(target.outputStream(), format, fill)
internal fun pack(target: OutputStream, format: String, fill: (JsonWriter) -> Unit) =
    JsonWriter(GZIPOutputStream(target).bufferedWriter()).use { out ->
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

/** „3 neu, 2 ergänzt, 40 schon da“ */
fun said(fresh: Int, more: Int, there: Int, failed: Int, why: String): String {
    if (fresh + more + there == 0 && failed > 0) throw Problem(why.ifEmpty { "Android hat nichts davon angenommen" })
    return listOfNotNull(
        if (fresh > 0 || more + there == 0) "$fresh neu" else null,
        if (more > 0) "$more ergänzt" else null,
        if (there > 0) "$there schon da" else null,
        if (failed > 0) "$failed nicht möglich${if (why.isEmpty()) "" else " ($why)"}" else null).joinToString(", ")
}
