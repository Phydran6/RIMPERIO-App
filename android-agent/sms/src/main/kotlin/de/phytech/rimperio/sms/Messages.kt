/*
 * Datei:        android-agent/sms/src/main/kotlin/de/phytech/rimperio/sms/Messages.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: SMS lesen und zurückschreiben. Nur Eingang und Gesendet: keine Entwürfe und nichts, was Android noch verschicken könnte.
 */
package de.phytech.rimperio.sms

import android.content.ContentValues
import android.content.Context
import android.provider.Telephony.Sms
import de.phytech.rimperio.mdm.Problem
import de.phytech.rimperio.mdm.each
import de.phytech.rimperio.mdm.field
import de.phytech.rimperio.mdm.pack
import de.phytech.rimperio.mdm.said
import de.phytech.rimperio.mdm.unpack
import org.json.JSONObject
import java.io.File
import java.io.OutputStream

object Messages {
    private const val WHERE = "${Sms.TYPE} IN (${Sms.MESSAGE_TYPE_INBOX}, ${Sms.MESSAGE_TYPE_SENT})"
    private val COLUMNS = arrayOf(Sms.DATE, Sms.ADDRESS, Sms.TYPE, Sms.BODY, Sms.DATE_SENT, Sms.READ)

    /** Zweimal derselbe Stand ergibt dieselbe Datei. Rückgabe: wie viele SMS darin stehen. */
    fun save(context: Context, target: OutputStream): Int {
        var count = 0
        pack(target, "rimperio-sms") { out ->
            out.name("messages").beginArray()
            context.contentResolver.each(Sms.CONTENT_URI, COLUMNS, WHERE, "${Sms.DATE}, ${Sms._ID}") {
                out.beginObject().name("at").value(it.getLong(0)).name("number").value(it.getString(1).orEmpty()).name("type").value(it.getInt(2))
                    .name("text").value(it.getString(3).orEmpty())
                out.field("sent", it.getLong(4).takeIf { sent -> sent > 0 })
                out.field("unread", it.getInt(2) == Sms.MESSAGE_TYPE_INBOX && it.getInt(5) == 0)
                out.endObject()
                count++
            }
            out.endArray()
        }
        return count
    }

    fun count(source: File): Int {
        var count = 0
        unpack(source, "messages") { count++ }
        return count
    }

    /** Legt dazu, was fehlt. Geht nur, solange diese App die SMS-App des Handys ist ([Role]). [step] bekommt, wie weit es ist. */
    fun restore(context: Context, source: File, step: (Int) -> Unit): String {
        val resolver = context.contentResolver
        val there = HashSet<String>()
        resolver.each(Sms.CONTENT_URI, COLUMNS, WHERE) { there += key(it.getLong(0), it.getString(1).orEmpty(), it.getInt(2), it.getString(3).orEmpty()) }
        var fresh = 0
        var known = 0
        var failed = 0
        val open = ArrayList<ContentValues>()
        var size = 0
        fun flush() {
            if (open.isEmpty()) return
            // Wer nicht die SMS-App ist, bekommt hier 0 und keinen Fehler.
            val done = resolver.bulkInsert(Sms.CONTENT_URI, open.toTypedArray())
            if (done == 0 && !Role.held(context)) throw Problem("Android lässt gerade keine SMS eintragen, weil eine andere App die SMS-App ist")
            fresh += done
            failed += open.size - done
            open.clear()
            size = 0
            step(fresh + known + failed)
        }
        unpack(source, "messages") { row ->
            val type = row.getInt("type")
            val text = row.optString("text")
            val number = row.optString("number")
            if (type != Sms.MESSAGE_TYPE_INBOX && type != Sms.MESSAGE_TYPE_SENT) return@unpack
            if (!there.add(key(row.getLong("at"), number, type, text))) { known++; return@unpack }
            // Mehr als ein Megabyte nimmt Android auf einmal nicht an.
            if (open.size == 100 || size + text.length > 100_000) flush()
            open += values(row, type, number, text)
            size += text.length
        }
        flush()
        return said(fresh, 0, known, failed, "Android hat sie nicht angenommen")
    }

    private fun values(row: JSONObject, type: Int, number: String, text: String) = ContentValues().apply {
        put(Sms.DATE, row.getLong("at"))
        put(Sms.ADDRESS, number)
        put(Sms.TYPE, type)
        put(Sms.BODY, text)
        if (row.has("sent")) put(Sms.DATE_SENT, row.getLong("sent"))
        put(Sms.READ, if (row.optBoolean("unread")) 0 else 1)
        put(Sms.SEEN, 1)                    // sonst meldete die SMS-App alte Nachrichten als neu
    }

    private fun key(at: Long, number: String, type: Int, text: String) = "$at $type $number ${text.hashCode()}"
}
