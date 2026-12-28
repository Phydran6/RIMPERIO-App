/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Contacts.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.06.48.00
 * Beschreibung: Kontakte sichern und zurückholen, mit Bild, Gruppen und Konto. Zurück kommt nur, was fehlt.
 */
package de.phytech.rimperio.mdm

import android.Manifest
import android.accounts.Account
import android.accounts.AccountManager
import android.annotation.SuppressLint
import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.ContactsContract
import android.provider.ContactsContract.Data
import android.provider.ContactsContract.Groups
import android.provider.ContactsContract.RawContacts
import android.util.JsonWriter
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64

/**
 * Android führt je Konto einen eigenen Eintrag („Raw Contact“) und zeigt zusammen, was zur selben Person gehört. Gesichert wird jeder
 * dieser Einträge, außer denen, die eine App aus ihren eigenen Daten anlegt (WhatsApp, Telegram …) – die kommen mit der App zurück.
 */
object Contacts : Record("contacts", "Kontakte", "Namen, Nummern, Adressen, Geburtstage, Notizen und Bilder.",
                         listOf(Manifest.permission.READ_CONTACTS, Manifest.permission.WRITE_CONTACTS)) {
    private const val ITEM = "vnd.android.cursor.item/"
    private const val NAME = "${ITEM}name"
    private const val PHONE = "${ITEM}phone_v2"
    private const val MAIL = "${ITEM}email_v2"
    private const val PHOTO = "${ITEM}photo"
    private const val GROUP = "${ITEM}group_membership"
    /** Davon hat ein Eintrag nur eins. */
    private val SINGLE = setOf(NAME, "${ITEM}organization", "${ITEM}note")
    private val KINDS = SINGLE + setOf(PHONE, MAIL) +
        listOf("postal-address_v2", "website", "im", "nickname", "contact_event", "relation", "sip_address").map { ITEM + it }
    private val FIELDS = (1..10).map { "data$it" }
    private const val LARGE = 400_000                   // Bytes; größer nimmt Android ein Bild nicht auf einmal an

    // --- Sichern ---------------------------------------------------------------------------
    private class Card(val person: Long, val account: String?, val type: String?, val starred: Boolean, val voicemail: Boolean) {
        val rows = mutableListOf<List<String?>>()
        val groups = mutableListOf<String>()
        var photo: ByteArray? = null
    }

    override fun write(context: Context, target: File): Written {
        val resolver = context.contentResolver
        val foreign = foreign()
        val cards = HashMap<Long, Card>()
        resolver.each(RawContacts.CONTENT_URI, arrayOf(RawContacts._ID, RawContacts.CONTACT_ID, RawContacts.ACCOUNT_NAME, RawContacts.ACCOUNT_TYPE,
            RawContacts.STARRED, RawContacts.SEND_TO_VOICEMAIL), "${RawContacts.DELETED}=0") {
            // Frisch angelegt gehört ein Eintrag noch zu keiner Person. Dann zählt er für sich.
            if (it.getString(3) !in foreign) cards[it.getLong(0)] =
                Card(it.getLong(1).takeIf { id -> id != 0L } ?: -it.getLong(0), it.getString(2), it.getString(3), it.getInt(4) != 0, it.getInt(5) != 0)
        }
        // „Meine Kontakte“ und „Favoriten“ füllt Android selbst.
        val titles = HashMap<Long, String>()
        resolver.each(Groups.CONTENT_URI, arrayOf(Groups._ID, Groups.TITLE), "${Groups.DELETED}=0 AND ${Groups.AUTO_ADD}=0 AND ${Groups.FAVORITES}=0") {
            it.getString(1)?.takeIf { title -> title.isNotBlank() }?.let { title -> titles[it.getLong(0)] = title }
        }
        val people = HashSet<Long>()
        pack(target, "rimperio-kontakte") { out ->
            out.name("contacts").beginArray()
            var current: Card? = null
            fun close() {
                // Nur ein Bild oder eine Gruppe ist noch kein Kontakt.
                val card = current?.takeIf { it.rows.isNotEmpty() } ?: return
                people += card.person
                put(out, card)
            }
            // Nach Eintrag sortiert, damit immer nur ein Bild im Speicher liegt.
            resolver.each(Data.CONTENT_URI, (listOf(Data.RAW_CONTACT_ID, Data.MIMETYPE, Data.IS_SUPER_PRIMARY) + FIELDS + listOf("data14", "data15")).toTypedArray(),
                sort = "${Data.RAW_CONTACT_ID}, ${Data._ID}") { row ->
                val card = cards[row.getLong(0)] ?: return@each
                if (card !== current) {
                    close()
                    current?.photo = null
                    current = card
                }
                when (val kind = row.getString(1)) {
                    PHOTO -> card.photo = picture(resolver, row.getLong(FIELDS.size + 3)) ?: row.getBlob(FIELDS.size + 4)
                    GROUP -> titles[row.getLong(3)]?.let { card.groups += it }
                    in KINDS -> card.rows += listOf(kind, if (row.getInt(2) != 0) "" else null) + FIELDS.indices.map { row.getString(it + 3) }
                }
            }
            close()
            out.endArray()
        }
        return Written(people.size)
    }

    private fun put(out: JsonWriter, card: Card) {
        out.beginObject()
        out.field("account", card.account)
        out.field("type", card.type)
        out.field("starred", card.starred)
        out.field("voicemail", card.voicemail)
        out.name("rows").beginArray()
        for (row in card.rows) {
            out.beginObject().name("kind").value(row[0])
            out.field("main", row[1] != null)
            FIELDS.forEachIndexed { index, field -> out.field(field, row[index + 2]) }
            out.endObject()
        }
        out.endArray()
        out.field("groups", card.groups)
        out.field("photo", card.photo?.let { Base64.getEncoder().encodeToString(it) })
        out.endObject()
    }

    /** Das große Bild. In der Zeile selbst steht nur ein Vorschaubild. */
    private fun picture(resolver: ContentResolver, id: Long): ByteArray? = if (id == 0L) null else runCatching {
        resolver.openAssetFileDescriptor(ContentUris.withAppendedId(ContactsContract.DisplayPhoto.CONTENT_URI, id), "r")?.use { file ->
            file.createInputStream().use { it.readBytes() }
        }?.takeIf { it.isNotEmpty() }
    }.getOrNull()

    private fun foreign(): Set<String?> = ContentResolver.getSyncAdapterTypes()
        .filter { it.authority == ContactsContract.AUTHORITY && !it.supportsUploading() }.map { it.accountType }.toSet()

    // --- Zurückholen -----------------------------------------------------------------------
    /** Ein Eintrag, den es hier schon gibt. [id] fehlt, solange er noch im Stapel liegt. */
    private class Known(var id: Long, val account: Account?, var starred: Boolean) {
        val kinds = HashSet<String>()
        val marks = HashSet<String>()

        fun note(kind: String, value: String?) { kinds += kind; marks += mark(kind, value) }
        fun reach() = marks.filter { it.startsWith(PHONE) || it.startsWith(MAIL) }
    }

    /** Nummern vergleichen sich an den letzten neun Ziffern: „0170 …“ und „+49 170 …“ sind dieselbe. */
    private fun mark(kind: String, value: String?): String {
        val plain = value.orEmpty().trim().lowercase()
        val digits = if (kind == PHONE) plain.filter { it.isDigit() } else ""
        return "$kind ${if (digits.length > 4) digits.takeLast(9) else plain}"
    }

    /** Unter diesem Namen steht der Eintrag in der Liste. */
    private fun title(rows: List<Pair<String, String?>>): String {
        for (kind in listOf(NAME, "${ITEM}organization", "${ITEM}nickname", PHONE, MAIL))
            rows.firstOrNull { it.first == kind && !it.second.isNullOrBlank() }?.let { return if (kind == PHONE) mark(kind, it.second) else it.second!!.trim().lowercase() }
        return ""
    }

    override fun restore(context: Context, source: File): String {
        val resolver = context.contentResolver
        val foreign = foreign()
        val names = HashMap<String, MutableList<Known>>()
        existing(resolver, foreign, names)
        val accounts = accounts(context, foreign)
        val fallback = fallback(resolver)
        val groups = HashMap<Pair<Account?, String>, Long>()
        val batch = Batch(resolver, ContactsContract.AUTHORITY)
        var fresh = 0
        var more = 0
        var there = 0
        unpack(source, "contacts") { contact ->
            val rows = contact.optJSONArray("rows").objects().filter { it.optString("kind") in KINDS }
            val pairs = rows.map { it.getString("kind") to it.text("data1") }
            val title = title(pairs)
            if (title.isEmpty()) return@unpack
            val reach = pairs.filter { it.first == PHONE || it.first == MAIL }.map { mark(it.first, it.second) }
            var same = names[title]?.firstOrNull { known -> known.reach().let { has -> reach.isEmpty() || has.isEmpty() || reach.any { it in has } } }
            if (same?.id == 0L) {                               // liegt noch im Stapel
                batch.flush()
                if (same.id == 0L) { names[title]?.remove(same); same = null }
            }
            val photo = contact.text("photo")?.let { runCatching { fit(Base64.getDecoder().decode(it)) }.getOrNull() }
            val wanted = contact.optJSONArray("groups").strings()
            if (same == null) {
                val saved = contact.text("account")?.let { name -> contact.text("type")?.let { Account(name, it) } }
                val account = saved?.takeIf { it in accounts } ?: fallback
                val known = Known(0, account, contact.optBoolean("starred"))
                pairs.forEach { known.note(it.first, it.second) }
                if (photo != null) known.kinds += PHOTO
                names.getOrPut(title) { mutableListOf() } += known
                val member = wanted.map { group(resolver, groups, account, it) }
                batch.add(size(rows, photo), { base -> create(contact, rows, photo, member, account, base) }) { uri ->
                    fresh++
                    known.id = uri?.let { ContentUris.parseId(it) } ?: 0
                }
                return@unpack
            }
            val missing = rows.filter { row ->
                val kind = row.getString("kind")
                (if (kind in SINGLE) kind !in same.kinds else mark(kind, row.text("data1")) !in same.marks).also { if (it) same.note(kind, row.text("data1")) }
            }
            val picture = photo.takeIf { PHOTO !in same.kinds }?.also { same.kinds += PHOTO }
            val star = contact.optBoolean("starred") && !same.starred
            same.starred = same.starred || star
            if (missing.isEmpty() && picture == null && !star) { there++; return@unpack }
            val id = same.id
            batch.add(size(missing, picture), { complete(id, missing, picture, star) }) { more++ }
        }
        batch.flush()
        return said(fresh, more, there, batch.failed, batch.why)
    }

    private fun existing(resolver: ContentResolver, foreign: Set<String?>, names: HashMap<String, MutableList<Known>>) {
        val found = HashMap<Long, Known>()
        resolver.each(RawContacts.CONTENT_URI, arrayOf(RawContacts._ID, RawContacts.ACCOUNT_NAME, RawContacts.ACCOUNT_TYPE, RawContacts.STARRED), "${RawContacts.DELETED}=0") {
            if (it.getString(2) !in foreign) found[it.getLong(0)] = Known(it.getLong(0), account(it.getString(1), it.getString(2)), it.getInt(3) != 0)
        }
        val rows = HashMap<Long, MutableList<Pair<String, String?>>>()
        resolver.each(Data.CONTENT_URI, arrayOf(Data.RAW_CONTACT_ID, Data.MIMETYPE, "data1")) {
            val known = found[it.getLong(0)] ?: return@each
            val kind = it.getString(1).orEmpty()
            known.note(kind, it.getString(2))
            if (kind in KINDS) rows.getOrPut(known.id) { mutableListOf() } += kind to it.getString(2)
        }
        for ((id, pairs) in rows) title(pairs).takeIf { it.isNotEmpty() }?.let { names.getOrPut(it) { mutableListOf() } += found.getValue(id) }
    }

    private fun account(name: String?, type: String?) = if (name.isNullOrEmpty() || type.isNullOrEmpty()) null else Account(name, type)

    /** Konten, in denen hier Kontakte liegen können. SIM-Karten fassen nur Name und Nummer und zählen darum nicht. */
    @SuppressLint("MissingPermission")          // Konten mit Kontakten zeigt Android, sobald Kontakte erlaubt sind
    private fun accounts(context: Context, foreign: Set<String?>): Set<Account> {
        val out = HashSet<Account>()
        runCatching { out += AccountManager.get(context).accounts }
        context.contentResolver.each(RawContacts.CONTENT_URI, arrayOf(RawContacts.ACCOUNT_NAME, RawContacts.ACCOUNT_TYPE), "${RawContacts.DELETED}=0") {
            account(it.getString(0), it.getString(1))?.let { found -> out += found }
        }
        return out.filter { it.type !in foreign && !Regex("(^|\\W)sim\\d?(\\W|$)", RegexOption.IGNORE_CASE).containsMatchIn(it.type) }.toSet()
    }

    /** Gibt es das alte Konto hier nicht: dorthin, wo neue Kontakte auf diesem Handy landen. null = auf dem Gerät selbst. */
    private fun fallback(resolver: ContentResolver): Account? =
        if (Build.VERSION.SDK_INT < 36) null else runCatching { RawContacts.DefaultAccount.getDefaultAccountForNewContacts(resolver).account }.getOrNull()

    private fun group(resolver: ContentResolver, cache: HashMap<Pair<Account?, String>, Long>, account: Account?, title: String): Long =
        cache.getOrPut(account to title) {
            var id = 0L
            resolver.each(Groups.CONTENT_URI, arrayOf(Groups._ID, Groups.TITLE, Groups.ACCOUNT_NAME, Groups.ACCOUNT_TYPE), "${Groups.DELETED}=0") {
                if (id == 0L && it.getString(1).equals(title, ignoreCase = true) && account(it.getString(2), it.getString(3)) == account) id = it.getLong(0)
            }
            if (id != 0L) id else resolver.insert(Groups.CONTENT_URI, ContentValues().apply {
                put(Groups.TITLE, title)
                put(Groups.GROUP_VISIBLE, 1)
                if (account != null) { put(Groups.ACCOUNT_NAME, account.name); put(Groups.ACCOUNT_TYPE, account.type) }
            })?.let { ContentUris.parseId(it) } ?: 0
        }

    private fun create(contact: JSONObject, rows: List<JSONObject>, photo: ByteArray?, groups: List<Long>, account: Account?, base: Int): List<ContentProviderOperation> {
        val head = ContentProviderOperation.newInsert(RawContacts.CONTENT_URI)
            .withValue(RawContacts.STARRED, if (contact.optBoolean("starred")) 1 else 0)
            .withValue(RawContacts.SEND_TO_VOICEMAIL, if (contact.optBoolean("voicemail")) 1 else 0)
        if (account != null) head.withValue(RawContacts.ACCOUNT_NAME, account.name).withValue(RawContacts.ACCOUNT_TYPE, account.type)
        fun to(values: ContentValues) = ContentProviderOperation.newInsert(Data.CONTENT_URI).withValues(values).withValueBackReference(Data.RAW_CONTACT_ID, base).build()
        return listOf(head.build()) + rows.map { to(values(it).apply { if (it.optBoolean("main")) put(Data.IS_SUPER_PRIMARY, 1) }) } +
            listOfNotNull(photo?.let { to(image(it)) }) + groups.filter { it != 0L }.map { to(ContentValues().apply { put(Data.MIMETYPE, GROUP); put("data1", it) }) }
    }

    private fun complete(id: Long, rows: List<JSONObject>, photo: ByteArray?, star: Boolean): List<ContentProviderOperation> {
        fun to(values: ContentValues) = ContentProviderOperation.newInsert(Data.CONTENT_URI).withValues(values).withValue(Data.RAW_CONTACT_ID, id).build()
        return rows.map { to(values(it)) } + listOfNotNull(photo?.let { to(image(it)) },
            if (star) ContentProviderOperation.newUpdate(ContentUris.withAppendedId(RawContacts.CONTENT_URI, id)).withValue(RawContacts.STARRED, 1).build() else null)
    }

    private fun values(row: JSONObject) = ContentValues().apply {
        val kind = row.getString("kind")
        put(Data.MIMETYPE, kind)
        for (field in FIELDS) if (kind != PHONE || field != "data4") row.text(field)?.let { put(field, it) }      // data4: die Nummer in Reinform berechnet Android
    }

    private fun image(raw: ByteArray) = ContentValues().apply { put(Data.MIMETYPE, PHOTO); put(Data.IS_SUPER_PRIMARY, 1); put("data15", raw) }

    private fun size(rows: List<JSONObject>, photo: ByteArray?) = rows.sumOf { it.toString().length } + (photo?.size ?: 0)

    private fun fit(raw: ByteArray): ByteArray? {
        if (raw.size <= LARGE) return raw
        val image = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: return null
        val scale = 720f / maxOf(image.width, image.height, 720)
        val small = Bitmap.createScaledBitmap(image, (image.width * scale).toInt().coerceAtLeast(1), (image.height * scale).toInt().coerceAtLeast(1), true)
        return ByteArrayOutputStream().also { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray().takeIf { it.size <= LARGE }
    }
}
