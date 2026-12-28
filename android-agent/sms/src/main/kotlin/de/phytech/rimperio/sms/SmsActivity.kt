/*
 * Datei:        android-agent/sms/src/main/kotlin/de/phytech/rimperio/sms/SmsActivity.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Die einzige Seite dieser App: SMS zum Sichern freigeben, und auf Wunsch einen gesicherten Stand eintragen.
 */
package de.phytech.rimperio.sms

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import android.widget.TextView
import de.phytech.rimperio.mdm.Page
import de.phytech.rimperio.mdm.R

class SmsActivity : Activity() {
    /** Android hat gerade abgelehnt: dann steht da, wie es trotzdem geht. */
    private var refused = false
    /** Diese Frage von Android liegt über der Seite, 0 = keine. */
    private var asking = 0
    /** So lange hat Android Zeit, die SMS-App zurückzuwechseln, bevor die Seite etwas anderes sagt. */
    private var until = 0L
    private var line: TextView? = null
    private val redraw: () -> Unit = { runOnUiThread { if (!isDestroyed) line?.takeIf { Restore.running }?.let { it.text = progress() } ?: next() } }

    private val allowed get() = checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent) }
    override fun onStart() { super.onStart(); Restore.page = redraw }
    override fun onResume() { super.onResume(); if (asking == 0) next() }

    override fun onStop() {
        if (Restore.page === redraw) Restore.page = null
        // Wer die Seite verlässt, soll nicht mit einer SMS-App dastehen, die nichts kann.
        if (!Restore.running && asking != ROLE) Role.parts(this, false)
        super.onStop()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION", "GestureBackNavigation")
    override fun onBackPressed() {
        if (!Restore.running) leave()
    }

    private fun leave() {
        Restore.drop(this)
        Restore.seen = true
        finish()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) {
        asking = 0
        refused = !allowed
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        asking = 0
        if (request == ROLE) {
            refused = !Role.held(this)
            if (refused) Role.parts(this, false) else Restore.start(applicationContext)
        } else if (request == BACK) giveBack()
    }

    /** Android nimmt der App die Aufgabe nach ein paar Sekunden ab. Meist schließt es dabei diese Seite; wenn nicht, steht danach da, wie es ist. */
    private fun giveBack() {
        until = System.currentTimeMillis() + 30_000
        Role.parts(this, false)
        watch()
    }

    private val returning get() = System.currentTimeMillis() < until && Role.holder(this).let { it.isEmpty() || it == packageName }

    private fun watch() {
        window.decorView.postDelayed({
            if (!isDestroyed && asking == 0) if (returning) watch() else { Role.parts(this, false); show() }
        }, 1000)
    }

    /** Sind die SMS eingetragen, bekommt die App von vorher ihre Aufgabe gleich zurück. */
    private fun next() {
        // RIMPERIO Verwaltung hat nach der Erlaubnis gefragt: Jetzt ist sie da, also zurück.
        if (allowed && intent.getBooleanExtra("allow", false)) return finish()
        if (!Restore.running && Role.parts(this) && Role.held(this)) {
            val before = Restore.before(this)
            if (Build.VERSION.SDK_INT < 29 && before.isNotEmpty() && runCatching { Role.back(this, before, BACK) }.isSuccess) asking = BACK else giveBack()
        }
        show()
    }

    private fun progress() = "${Restore.done} von ${Restore.total(this)}"

    // --- Seiten ----------------------------------------------------------------------------
    private fun show() {
        line = null
        if (Restore.running) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val page = Page(this)
        when {
            Restore.running -> running(page)
            Restore.result.isNotEmpty() && !Restore.seen -> done(page)
            Restore.pending(this) -> ready(page)
            runCatching { packageManager.getPackageInfo(Door.AGENT, 0) }.isFailure -> alone(page)
            allowed -> fine(page)
            else -> ask(page)
        }
        page.version()
    }

    private fun alone(page: Page) {
        page.head("RIMPERIO SMS", "Zusatz-App zum Sichern von SMS")
        page.card { text("Diese App gehört zu „RIMPERIO Verwaltung“ und tut allein nichts. Ohne sie kann sie weg.", R.color.ink) }
        page.button("Diese App entfernen", main = false) { startActivity(Intent(Intent.ACTION_DELETE, self())) }
    }

    private fun ask(page: Page) {
        page.head("SMS mitsichern?", "Zusatz-App von RIMPERIO Verwaltung")
        page.card {
            text("Damit SMS in die Sicherung kommen, braucht diese App die Erlaubnis, sie zu lesen.", R.color.ink)
            point("✓", "Gesichert werden SMS aus Eingang und Gesendet: Nummer, Text und Zeit.", R.color.good)
            point("✓", "Sie gehen nur an „RIMPERIO Verwaltung“ auf diesem Handy und von dort auf den RIMPERIO-Server Ihrer Familie. Dort liegen sie verschlüsselt, zu sehen ist nur ihre Anzahl.", R.color.good)
            point("–", "Diese App hat keinen Zugang zum Internet und kann keine SMS verschicken. Android fragt trotzdem nach „senden und ansehen“, weil beides zusammengehört.", R.color.soft)
            point("–", "Nicht dabei: Bilder in Nachrichten (MMS) und Chats wie WhatsApp.", R.color.soft)
        }
        if (refused) page.card(R.color.warn) {
            heading("Android hat abgelehnt")
            text("So geht es trotzdem:", R.color.ink)
            point("1", "Auf der nächsten Seite oben rechts auf ⋮ tippen und „Eingeschränkte Einstellungen zulassen“ wählen. Gibt es das dort nicht, weiter mit 2.")
            point("2", "Berechtigungen → SMS → Zulassen.")
            point("3", "Hierher zurückkommen.")
            button("Seite öffnen") { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self())) }
        } else page.button("Weiter") { asking = READ; requestPermissions(arrayOf(Manifest.permission.READ_SMS), READ) }
        page.button("Nicht jetzt", main = false) { finish() }
    }

    private fun fine(page: Page) {
        page.head("RIMPERIO SMS", "Zusatz-App von RIMPERIO Verwaltung")
        page.card(R.color.good) {
            point("✓", "SMS sind für die Sicherung freigegeben.", R.color.good)
            text("Ausschalten: in „RIMPERIO Verwaltung“ unter „Sicherung“.")
        }
        page.button("RIMPERIO Verwaltung öffnen", main = false) { packageManager.getLaunchIntentForPackage(Door.AGENT)?.let { startActivity(it) }; finish() }
    }

    private fun ready(page: Page) {
        val total = Restore.total(this)
        val now = Role.holder(this)
        page.head("SMS zurückholen", if (total == 1) "Eine SMS steht bereit" else "$total SMS stehen bereit")
        if (Restore.trouble.isNotEmpty()) page.card(R.color.bad) { text(Restore.trouble, R.color.ink) }
        page.card {
            text("Dazu kommt nur, was auf dem Handy fehlt. Gelöscht wird nichts.", R.color.ink)
            point("1", "Android fragt nach der SMS-App. Dort „RIMPERIO SMS“ antippen und bestätigen: Nur die SMS-App darf SMS eintragen.")
            point("2", "Die SMS werden eingetragen. Bitte warten, bis hier „Fertig“ steht.")
            point("3", "Danach ist ${if (now.isEmpty() || now == packageName) "Ihre gewohnte SMS-App" else "„${Role.label(this@SmsActivity, now)}“"} wieder dran. Klappt das nicht von selbst, steht hinterher da, was zu tun ist.")
            text("Erwarten Sie gerade einen wichtigen Code per SMS? Dann warten Sie ihn bitte erst ab: Während Android die SMS-App wechselt, kann eine SMS verloren gehen.")
        }
        if (refused) page.card(R.color.warn) {
            heading("Android hat nicht gewechselt")
            text("Kam keine Frage, sperrt Android die App noch: auf der nächsten Seite oben rechts auf ⋮ tippen, „Eingeschränkte Einstellungen zulassen“ wählen und hierher zurückkommen.", R.color.ink)
            button("Seite öffnen", main = false) { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self())) }
        }
        page.button("Zurückholen") { begin() }
        page.button("Nicht zurückholen", main = false, tone = R.color.bad) { leave() }
    }

    private fun begin() {
        Role.holder(this).let { if (it.isNotEmpty() && it != packageName) Restore.remember(this, it) }
        asking = ROLE
        runCatching { Role.ask(this, ROLE) }.onFailure { asking = 0; refused = true; Role.parts(this, false); show() }
    }

    private fun running(page: Page) {
        page.head("SMS werden eingetragen", "Bitte diese Seite offen lassen")
        page.card {
            line = text(progress(), R.color.ink, 17f)
            busy()
        }
    }

    private fun done(page: Page) {
        val before = Restore.before(this)
        page.head("Fertig", "SMS: ${Restore.result}")
        if (returning) page.card {
            text("Android setzt jetzt Ihre SMS-App wieder ein. Das dauert ein paar Sekunden. Danach geht es in „RIMPERIO Verwaltung“ weiter.", R.color.ink)
            busy()
        } else if (before.isNotEmpty() && Role.holder(this) != before) page.card(R.color.warn) {
            heading("Ihre SMS-App ist gerade eine andere")
            text("Vor dem Zurückholen war es „${Role.label(this@SmsActivity, before)}“. Zum Ändern auf der nächsten Seite „SMS-App“ antippen.", R.color.ink)
            button("Einstellungen öffnen") { runCatching { startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)) } }
        }
        page.card {
            text("In der SMS-App dauert es manchmal einen Moment, bis alles zu sehen ist.")
            Restore.note().let { if (it.isNotEmpty()) text(it, R.color.ink) }
        }
        page.button("Fertig") { leave() }
    }

    private fun self() = Uri.parse("package:$packageName")

    /** Die Fragen von Android: SMS lesen, SMS-App werden und (bis Android 9) die Aufgabe zurückgeben. */
    private companion object {
        const val READ = 1
        const val ROLE = 2
        const val BACK = 3
    }
}
