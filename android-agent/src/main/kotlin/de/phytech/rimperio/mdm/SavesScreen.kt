/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/SavesScreen.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Seiten zur Sicherung (nur Family): was gesichert werden darf, eigene Stände zurückholen, alles auf ein neues Handy holen.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.format.DateUtils
import android.view.WindowManager
import android.widget.TextView
import org.json.JSONObject
import kotlin.concurrent.thread

/** „Was gesichert wird“: je Punkt ein Schalter. Eingeschaltet hat die Punkte die Verwaltung, erlauben muss sie die Person. */
class SavesActivity : Activity() {
    private val store by lazy { Store(this) }
    /** Eigene Stände je Art, neueste zuerst. Leer, wenn die Person hier nichts zurückholen darf. */
    private var versions: Map<String, List<JSONObject>> = emptyMap()
    @Volatile private var working = false
    @Volatile private var telling = false
    /** Erst Android fragen, dann das hier tun. Die Antwort sagt, ob Android alles erlaubt hat. */
    private var after: ((Boolean) -> Unit)? = null
    /** Was nach „Erlauben“ noch auf eigenen Seiten zu tun ist, der Reihe nach. */
    private val steps = ArrayDeque<() -> Unit>()

    /** Inzwischen kann eine Sicherung gelaufen sein: die Stände jedes Mal neu holen. */
    override fun onStart() { super.onStart(); Front.start(); load() }
    override fun onStop() { Front.stop(); super.onStop() }

    override fun onResume() {
        super.onResume()
        if (working) return
        show()
        tell()
        step()                                  // zurück von einer Seite von Android: jetzt das Nächste
    }

    private fun step() { steps.removeFirstOrNull()?.invoke() }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION", "GestureBackNavigation")
    override fun onBackPressed() { if (!working) super.onBackPressed() }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) {
        val next = after
        after = null
        next?.invoke(results.isNotEmpty() && results.all { it == PackageManager.PERMISSION_GRANTED })
    }

    private fun load() {
        if (store.policy.optJSONObject("app_backup")?.optBoolean("self") != true) return
        thread {
            val found = runCatching { Records(applicationContext, store).list().groupBy { it.getString("kind") } }.getOrNull() ?: return@thread
            runOnUiThread { versions = found; if (!isDestroyed && !working) show() }
        }
    }

    /** Hat sich etwas geändert, erfährt es der Server gleich. Was jetzt erlaubt ist und klein, sichert das Handy sofort. */
    private fun tell() {
        val report = Saves(this, store).report().toString()
        if (telling || report == store.json(Saves.TOLD).toString()) return
        telling = true
        thread {
            runCatching { Engine.sync(applicationContext) }
            if (Backup.unmetered(applicationContext)) runCatching { Backup(applicationContext).run(all = false) }.onFailure { store.log("Erste Sicherung: $it") }
            telling = false
            load()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                if (!working) show()                // auf einem Kinderhandy holt load() nichts, neu ist der Stand trotzdem
                // Inzwischen noch etwas entschieden, etwa der Dateizugriff nach den Fragen von Android? Dann gleich noch einmal.
                if (Saves(this, store).report().toString() != report) tell()
            }
        }
    }

    // --- Seite -----------------------------------------------------------------------------
    private fun show() {
        val saves = Saves(this, store)
        val rules = store.policy.optJSONObject("app_backup")
        val org = store.org.ifEmpty { "Die Verwaltung" }
        val page = Page(this, "sicherung")
        page.head("Was gesichert wird", store.org)
        Addon.after(page, this, store, ::show)
        if (rules == null) {
            page.card { text("Für dieses Handy ist die Sicherung ausgeschaltet.", R.color.ink) }
            spare(page)
            page.button("Zurück", main = false) { finish() }
            return
        }
        val missing = saves.missing()
        Notify.saves(this, missing)
        page.card(if (missing.isEmpty()) R.color.line else R.color.warn) {
            text(if (saves.locked) "Was hier gesichert wird, legen die Eltern in RIMPERIO fest." else
                "$org möchte das Folgende sichern. Sie entscheiden bei jedem Punkt und können es jederzeit ändern.", R.color.ink)
            if (missing.size > 1) button("Alles erlauben") { allow(missing) }
        }
        page.card {
            heading("Apps")
            text("Ihre Apps und deren Rechte.")
            if (rules.optBoolean("files") && Build.VERSION.SDK_INT >= 30) {
                text("Dazu Dateien, die Apps ablegen, zum Beispiel die verschlüsselte Chat-Sicherung von WhatsApp.", top = 2)
                if (Backup.access()) point("✓", "Dateizugriff ist eingeschaltet", R.color.good) else {
                    text("Für die Dateien fehlt noch der Dateizugriff.", R.color.warn)
                    button("Dateizugriff einschalten", main = false) { Access.files(this@SavesActivity) }
                }
            }
        }
        for (key in saves.wanted()) item(page, saves, key)
        spare(page)
        page.text("Kontakte, Termine, Anrufe und SMS zeigt RIMPERIO niemandem an, nur ihre Anzahl. Auf dem Server liegen sie verschlüsselt. Nimmt die Verwaltung sie in eine Kopie an " +
            "einem anderen Ort mit, kann sie dort lesen, wer das Kennwort dazu hat.", size = 13f, top = 20)
        page.button("Zurück", main = false) { finish() }
    }

    private fun spare(page: Page) = Addon.card(page, this, store) { busy("Wird entfernt") { Apps(applicationContext, store).uninstall(Addon.NAME) } }

    private fun item(page: Page, saves: Saves, key: String) {
        val state = saves.state(key)
        val label = Saves.label(key)
        val last = store.json("backup_last").optJSONObject("data")?.optJSONObject(key)
        val found = versions[key].orEmpty()
        page.card(if (state == Saves.ASK) R.color.warn else R.color.line) {
            toggle(label, about(key), state == Saves.OK, enabled = state != Saves.OK || !saves.locked) { on -> if (on) allow(listOf(key)) else forbid(key) }
            when {
                state == Saves.OFF && saves.report().optString(Saves.MEDIA) == Saves.PART && key == Saves.FILES -> point("✓", "Nur Bilder und Videos werden gesichert", R.color.good)
                state == Saves.OFF -> text("Wird nicht gesichert.", top = 10)
                state == Saves.ASK -> text("Wartet auf Ihre Erlaubnis.", R.color.warn, top = 10)
                last?.optString("error").orEmpty().isNotEmpty() -> text(last!!.optString("error"), R.color.warn, top = 10)
                found.isNotEmpty() -> point("✓", "${found[0].optString("text")}, gesichert ${moment(found[0].optString("seen_at"))}", R.color.good)
                last?.has("count") == true && last.optInt("count") == 0 -> text("Auf dem Handy gibt es davon nichts.", top = 10)
                last?.has("count") == true || key !in KINDS -> point("✓", "Wird gesichert", R.color.good)
                else -> text("Kommt mit der nächsten Sicherung, einmal am Tag im WLAN am Ladekabel.", top = 10)
            }
            if (found.isNotEmpty()) button("$label zurückholen", main = false) { pick(key, found) }
            if (key == Agenda.key) Agenda.copies(this@SavesActivity).takeIf { it.isNotEmpty() }?.let { copies(it) }
        }
    }

    private fun Box.copies(names: List<String>) {
        text("Beim Zurückholen angelegt: ${names.joinToString(", ") { "„$it“" }}. Stehen die Termine inzwischen auch im richtigen Kalender, kann das weg.", size = 14f, top = 14)
        button("Angelegte Kalender entfernen", main = false) {
            AlertDialog.Builder(this@SavesActivity).setTitle("Angelegte Kalender entfernen?").setMessage("${names.joinToString(", ")}: Diese Kalender verschwinden von diesem Handy, samt den Terminen darin.")
                .setNegativeButton("Abbrechen", null).setPositiveButton("Entfernen") { _, _ -> runCatching { Agenda.drop(this@SavesActivity) }; show() }.show()
        }
    }

    private fun about(key: String) = Record.of(key)?.about ?: if (key == Saves.FILES)
        "Bilder, Videos, Downloads, Dokumente und alles andere im gemeinsamen Speicher. Die Verwaltung kann sie ansehen."
        else "Aus ${store.policy.optJSONObject("app_backup")?.optJSONArray("media").strings().joinToString(", ")}. Die Verwaltung kann sie ansehen."

    private fun moment(iso: String): String {
        val at = runCatching { java.time.Instant.parse(iso).toEpochMilli() }.getOrNull() ?: return ""
        return DateUtils.formatDateTime(this, at, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_ALL)
    }

    // --- Erlauben und verbieten --------------------------------------------------------------
    private fun allow(keys: List<String>) {
        val saves = Saves(this, store)
        keys.forEach { saves.agree(it, true) }
        val names = lacking(keys)
        // Dateizugriff und Zusatz-App haben eigene Seiten. Sie kommen erst, wenn die anderen Fragen beantwortet sind.
        steps.clear()
        if (keys.any { it != Sms.key && Record.of(it)?.permissions.isNullOrEmpty() && !saves.permitted(it) }) steps += ::files
        if (Sms.key in keys && !saves.permitted(Sms.key)) steps += ::addon
        show()
        tell()
        if (names.isEmpty()) step() else Access.ask(this, names)
    }

    private fun lacking(keys: List<String>) = keys.flatMap { Record.of(it)?.permissions.orEmpty() }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }

    private fun files() {
        AlertDialog.Builder(this).setTitle("Dateizugriff einschalten").setMessage("Auf der nächsten Seite „RIMPERIO Verwaltung“ den Zugriff auf alle Dateien erlauben und dann zurückgehen.")
            .setNegativeButton("Abbrechen") { _, _ -> step() }.setPositiveButton("Weiter") { _, _ -> Access.files(this) }.setOnCancelListener { step() }.show()
    }

    /** SMS: erst die Zusatz-App, dann ihre Frage. Auf ihrer Seite steht, was sie tut. */
    private fun addon() {
        if (Addon.here(this)) { runCatching { Addon.open(this, allow = true) }; return }
        AlertDialog.Builder(this).setTitle("SMS sichern").setMessage("Dafür kommt die kleine Zusatz-App „${Addon.TITLE}“ dazu. Sie hat keinen Zugang zum Internet, verschickt nichts und gibt die SMS nur an diese App. " +
            "Android fragt gleich, ob sie installiert werden darf.").setNegativeButton("Abbrechen") { _, _ -> step() }.setOnCancelListener { step() }
            .setPositiveButton("Weiter") { _, _ -> busy("${Addon.TITLE} wird installiert", then = { Addon.open(this, allow = true) }) { Addon.install(applicationContext, store) } }.show()
    }

    private fun forbid(key: String) {
        val saves = Saves(this, store)
        fun off(keep: Boolean, vararg keys: Pair<String, Boolean>) {
            keys.forEach { (name, on) -> saves.agree(name, on) }
            if (keep) { show(); tell() } else busy("Wird gelöscht") { Records(applicationContext, store).forget(if (key == Saves.FILES) Saves.MEDIA else key); Engine.sync(applicationContext) }
        }
        val mine = if (key == Saves.FILES || key == Saves.MEDIA) arrayOf(Saves.FILES to false, Saves.MEDIA to false) else arrayOf(key to false)
        val ways = listOfNotNull(
            if (key == Saves.FILES) "Nur noch Bilder und Videos sichern" to { off(true, Saves.FILES to false, Saves.MEDIA to true) } else null,
            "Nicht mehr sichern, Gesichertes behalten" to { off(true, *mine) },
            "Nicht mehr sichern und auf dem Server löschen" to { sure(key) { off(false, *mine) } })
        AlertDialog.Builder(this).setTitle("${Saves.label(key)}: Was soll gelten?").setItems(ways.map { it.first }.toTypedArray()) { _, index -> ways[index].second() }
            .setNegativeButton("Abbrechen", null).setOnDismissListener { if (!isDestroyed && !working) show() }.show()
    }

    private fun sure(key: String, work: () -> Unit) {
        AlertDialog.Builder(this).setTitle("Auf dem Server löschen?").setMessage("${Saves.label(key)}: Alle Sicherungen dieses Handys auf dem RIMPERIO-Server werden gelöscht. Auf dem Handy ändert sich " +
            "nichts. Kopien an anderen Orten bleiben, bis sie dort ablaufen.").setNegativeButton("Abbrechen", null).setPositiveButton("Löschen") { _, _ -> work() }.show()
    }

    // --- Zurückholen -----------------------------------------------------------------------
    private fun pick(key: String, found: List<JSONObject>) {
        if (found.size == 1) return ask(key, found[0])
        AlertDialog.Builder(this).setTitle("Welcher Stand?").setItems(found.map { "${moment(it.optString("created_at"))} · ${it.optString("text")}" }.toTypedArray()) { _, index -> ask(key, found[index]) }
            .setNegativeButton("Abbrechen", null).show()
    }

    private fun ask(key: String, row: JSONObject) {
        val label = Saves.label(key)
        val text = if (key == Wallpaper.key) "Das jetzige Bild wird ersetzt." else "Dazu kommt nur, was auf dem Handy fehlt. Überschrieben und gelöscht wird nichts." +
            if (key == Sms.key) " Weiter geht es in „${Addon.TITLE}“: Android lässt SMS nur mit Ihrer Zustimmung eintragen." else ""
        AlertDialog.Builder(this).setTitle("$label zurückholen?").setMessage("Stand vom ${moment(row.optString("created_at"))}: ${row.optString("text")}.\n\n$text").setNegativeButton("Abbrechen", null)
            .setPositiveButton("Zurückholen") { _, _ ->
                val names = lacking(listOf(key))
                if (names.isEmpty()) fetch(label, row.getInt("id")) else { after = { if (it) fetch(label, row.getInt("id")) }; Access.ask(this, names) }
            }.show()
    }

    private fun fetch(label: String, id: Int) = busy("$label: wird zurückgeholt", "$label: fertig") {
        var trouble = ""
        try {
            Records(applicationContext, store).restore(id, asked = true)
        } catch (error: Exception) {
            trouble = Engine.explain(error)
            throw error
        } finally {
            runCatching { Api(store).post("${Backup.PATH}/report", JSONObject().put("restored", JSONObject().put("name", label).put("error", trouble))) }
        }
    }

    /** Im Hintergrund arbeiten und danach sagen, wie es ausging – oder gleich mit [then] weitermachen. */
    private fun busy(title: String, done: String = "", then: (() -> Unit)? = null, work: () -> Any) {
        if (working) return
        working = true
        Page(this).apply { head(title); text("Das dauert einen Moment."); busy() }
        thread {
            val result = runCatching(work).onFailure { store.log("$title: $it") }
            working = false
            load()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                show()
                val trouble = result.exceptionOrNull()?.let { Engine.explain(it) }
                if (trouble == null) then?.let { runCatching(it) }
                if (trouble != null || done.isNotEmpty()) AlertDialog.Builder(this).setTitle(if (trouble == null) done else "Das hat nicht geklappt")
                    .setMessage(trouble ?: "${result.getOrNull()}.").setPositiveButton("OK", null).show()
            }
        }
    }

    private companion object { val KINDS by lazy { Record.ALL.map { it.key } } }
}

/** „Daten zurückholen“: Was steht bereit, welche Freigaben fehlen, und dann der Umzug selbst ([Transfer]). */
class TransferActivity : Activity() {
    private val store by lazy { Store(this) }
    private var plan: JSONObject? = null
    private var trouble = ""
    @Volatile private var working = false
    private var line: TextView? = null
    private val redraw: () -> Unit = {
        runOnUiThread { if (!isDestroyed) line?.takeIf { Transfer.running }?.let { it.text = Transfer.step } ?: show() }
    }

    override fun onCreate(state: Bundle?) { super.onCreate(state); load() }
    override fun onStart() { super.onStart(); Front.start(); Transfer.page = redraw }
    override fun onStop() { if (Transfer.page === redraw) Transfer.page = null; Front.stop(); super.onStop() }
    override fun onResume() { super.onResume(); if (!working) show() }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) = show()

    private fun load() {
        trouble = ""
        thread {
            val found = runCatching { Transfer.plan(store) }
            runOnUiThread {
                plan = found.getOrNull()
                trouble = found.exceptionOrNull()?.let { Engine.explain(it) }.orEmpty()
                if (!isDestroyed && !working) show()
            }
        }
    }

    private fun show() {
        line = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val page = Page(this)
        val plan = plan
        when {
            plan == null && trouble.isEmpty() -> { page.head("Daten zurückholen"); page.busy() }
            plan == null -> {
                page.head("Daten zurückholen")
                page.card(R.color.bad) { text(trouble, R.color.ink); button("Noch einmal versuchen") { this@TransferActivity.trouble = ""; show(); load() } }
                page.button("Zurück", main = false) { finish() }
            }
            Transfer.running -> moving(page)
            else -> Transfer.Progress(store, plan.getString("uuid")).let { if (it.complete) done(page, plan, it) else ready(page, plan, it) }
        }
    }

    private fun moving(page: Page) {
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        page.head("Wird zurückgeholt", plan?.optString("name").orEmpty())
        page.card {
            line = text(Transfer.step, R.color.ink, 17f)
            busy()
        }
        val apps = plan?.optJSONArray("apps").objects().isNotEmpty()
        page.card {
            text("Bitte das Handy am Ladekabel und im WLAN lassen, und diese Seite offen.", R.color.ink)
            if (apps && !Setup.manages(this@TransferActivity)) text("Bei jeder App fragt Android einmal nach. Dann bitte „Installieren“ antippen.", R.color.ink)
            if (apps) text("Die Apps erst öffnen, wenn hier „Fertig“ steht. WhatsApp findet sonst seine Chats nicht.")
        }
        page.button("Anhalten", main = false) { Transfer.halt() }
    }

    // --- Vorher ------------------------------------------------------------------------------
    private fun size(bytes: Long) = if (bytes < 1_000_000_000) "${bytes / 1_000_000 + 1} MB" else "%.1f GB".format(java.util.Locale.GERMANY, bytes / 1e9)

    private fun left(plan: JSONObject, progress: Transfer.Progress): Long = plan.optJSONArray("data").objects().filter { !progress.data.has("${it.getInt("id")}") }.sumOf { it.optLong("size") } +
        plan.optJSONArray("apps").objects().filter { !progress.apps.has(it.getString("package")) }.sumOf { it.optLong("size") } + (plan.optJSONObject("files")?.optLong("size") ?: 0)

    private fun ready(page: Page, plan: JSONObject, progress: Transfer.Progress) {
        val apps = plan.optJSONArray("apps").objects()
        val data = plan.optJSONArray("data").objects()
        val files = plan.optJSONObject("files") ?: JSONObject()
        page.head("Daten zurückholen", "Stand von „${plan.optString("name")}“")
        if (Transfer.trouble.isNotEmpty()) page.card(R.color.bad) { heading("Unterbrochen"); text(Transfer.trouble, R.color.ink); text("Was schon da ist, bleibt. Es geht dort weiter, wo es aufgehört hat.") }
        page.card {
            heading("Das kommt auf dieses Handy")
            for (row in data) point(if (progress.data.has("${row.getInt("id")}")) "✓" else "•", progress.data.optString("${row.getInt("id")}").ifEmpty { "${row.optString("label")}: ${row.optString("text")}" })
            if (apps.isNotEmpty()) point(if (apps.all { progress.apps.has(it.getString("package")) }) "✓" else "•", (if (apps.size == 1) "Eine App" else "${apps.size} Apps") + ", ${size(apps.sumOf { it.optLong("size") })}" +
                (progress.apps.length().takeIf { it > 0 }?.let { ", $it erledigt" } ?: ""))
            if (files.optInt("count") > 0) point("•", "${files.optInt("count")} Bilder und Dateien, ${size(files.optLong("size"))}")
            text("Dazu kommt nur, was hier fehlt. Gelöscht wird nichts.", size = 14f, top = 12)
        }
        val needs = needs(plan)
        if (needs.isNotEmpty()) page.card(R.color.warn) {
            heading("Dafür braucht es noch")
            for (need in needs) {
                text(need.title, R.color.ink, 16f, 14).typeface = Box.MEDIUM
                text(need.why, size = 14f, top = 2)
                button("Einschalten", main = false) { runCatching { need.open(this@TransferActivity) } }
            }
        }
        val tips = listOfNotNull(
            if (data.none { it.optString("kind") in setOf(Contacts.key, Agenda.key) }) null
            else "Tipp: Zuerst am Handy mit dem gewohnten Google-Konto anmelden. Dann landen Kontakte und Termine wieder dort, wo sie waren.",
            if (data.none { it.optString("kind") == Sms.key }) null else "SMS lässt Android nur mit Ihrer Zustimmung eintragen. Dafür öffnet sich „${Addon.TITLE}“; fehlt die App, wird sie vorher installiert.",
            if (apps.isEmpty()) null else "Anmeldungen und Inhalte in den Apps gibt Android nicht heraus. Die meisten Apps laden sie nach der Anmeldung selbst nach.")
        if (tips.isNotEmpty()) page.card { tips.forEach { text(it) } }
        page.button(if (progress.begun) "Weiter zurückholen" else "Jetzt zurückholen", main = needs.isEmpty()) { begin(plan, progress, needs) }
        page.button("Nicht zurückholen", main = false, tone = R.color.bad) {
            AlertDialog.Builder(this).setTitle("Nicht zurückholen?").setMessage("Der Auftrag wird beendet. Was schon da ist, bleibt. Die Verwaltung kann ihn neu stellen.").setNegativeButton("Abbrechen", null)
                .setPositiveButton("Beenden") { _, _ -> close(progress, false) }.show()
        }
        page.button("Später", main = false) { finish() }
    }

    private fun needs(plan: JSONObject): List<Grant> {
        val records = plan.optJSONArray("data").objects().mapNotNull { Record.of(it.getString("kind")) }
        val names = records.flatMap { it.permissions }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        val apps = plan.optJSONArray("apps").objects()
        val installs = apps.isNotEmpty() || Sms in records && !Addon.here(this)
        val files = Build.VERSION.SDK_INT >= 30 && !Backup.access() && (apps.any { it.optBoolean("files") } || (plan.optJSONObject("files")?.optInt("count") ?: 0) > 0 || Wallpaper in records)
        return listOfNotNull(
            if (names.isEmpty()) null else Grant(records.filter { !it.permitted(this) && it.permissions.isNotEmpty() }.joinToString(", ") { it.label }, "Android fragt gleich danach.", false) { Access.ask(it, names) },
            if (!files) null else Grant("Dateizugriff", "Für Bilder, Dateien und das, was Apps abgelegt haben.", false) { Access.files(it) },
            if (!installs || Setup.manages(this) || packageManager.canRequestPackageInstalls()) null
            else Grant("Apps installieren", "Android fragt trotzdem bei jeder App nach.", false) { it.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))) })
    }

    private fun begin(plan: JSONObject, progress: Transfer.Progress, needs: List<Grant>) {
        val warnings = listOfNotNull(
            if (needs.isEmpty()) null else "Ohne diese Freigaben fehlt etwas: ${needs.joinToString(", ") { it.title }}.",
            if (Backup.unmetered(this)) null else "Achtung: kein WLAN. Bis zu ${size(left(plan, progress))} gehen über das Datenvolumen.")
        fun go() { Transfer.start(this, plan); show() }
        if (warnings.isEmpty()) return go()
        AlertDialog.Builder(this).setTitle("Trotzdem anfangen?").setMessage(warnings.joinToString("\n\n")).setNegativeButton("Abbrechen", null).setPositiveButton("Anfangen") { _, _ -> go() }.show()
    }

    // --- Nachher -----------------------------------------------------------------------------
    private fun done(page: Page, plan: JSONObject, progress: Transfer.Progress) {
        val apps = plan.optJSONArray("apps").objects()
        val open = apps.filter { progress.apps.optString(it.getString("package")).isNotEmpty() }
        val again = { progress.retry(); Transfer.start(this@TransferActivity, plan); show() }
        page.head(if (progress.open) "Fast fertig" else "Fertig", "Stand von „${plan.optString("name")}“")
        Addon.after(page, this, store, ::show)
        page.card(if (progress.lines().all { it.second }) R.color.good else R.color.line) {
            for ((text, fine) in progress.lines()) point(if (fine) "✓" else "–", text, if (fine) R.color.good else R.color.warn)
        }
        if (open.isNotEmpty()) page.card(R.color.warn) {
            heading(if (open.size == 1) "Eine App fehlt noch" else "${open.size} Apps fehlen noch")
            for (app in open) {
                text(app.optString("name"), R.color.ink, 16f, 14).typeface = Box.MEDIUM
                text(progress.apps.optString(app.getString("package")), size = 14f, top = 2)
                button("Im Play Store ansehen", main = false) { runCatching { startActivity(Apps.store(app.getString("package"))) } }
            }
            button("Noch einmal versuchen") { again() }
        } else if (progress.open) page.button("Noch einmal versuchen") { again() }
        if (apps.isNotEmpty()) page.card {
            heading("Und jetzt?")
            text("Die Apps öffnen und anmelden.", R.color.ink)
            if (apps.any { it.getString("package").startsWith("com.whatsapp") && it.optBoolean("files") })
                text("WhatsApp: mit derselben Nummer anmelden. Es bietet dann an, den Chatverlauf wiederherzustellen.", R.color.ink)
        }
        page.button("Fertig", main = !progress.open) { if (store.policy.has("transfer")) close(progress, true) else finish() }
    }

    private fun close(progress: Transfer.Progress, done: Boolean) {
        if (working) return
        working = true
        Page(this).apply { head("Einen Moment"); busy() }
        thread {
            runCatching { Transfer.finish(applicationContext, progress, done) }.onFailure { store.log("Umzug beenden: $it") }
            working = false
            runOnUiThread { finish() }
        }
    }
}
