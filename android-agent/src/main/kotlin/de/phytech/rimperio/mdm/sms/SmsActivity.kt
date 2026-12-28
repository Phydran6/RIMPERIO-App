/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/sms/SmsActivity.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.22.05.00
 * Beschreibung: Seite zum Zurückholen von SMS: fragen, eintragen, und die SMS-App von vorher wieder einsetzen.
 */
package de.phytech.rimperio.mdm.sms

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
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
    /** So lange hat Android Zeit, die SMS-App zurückzuwechseln, 0 = noch nicht so weit. */
    private var until = 0L
    private var line: TextView? = null
    private val redraw: () -> Unit = { runOnUiThread { if (!isDestroyed) line?.takeIf { Restore.running }?.let { it.text = progress() } ?: next() } }

    override fun onStart() { super.onStart(); Restore.page = redraw }
    override fun onResume() { super.onResume(); if (asking == 0) next() }

    override fun onStop() {
        if (Restore.page === redraw) Restore.page = null
        // Wer die Seite verlässt, soll nicht mit einer SMS-App dastehen, die nichts kann. Läuft es noch, folgt das danach (Sms.release).
        if (!Restore.running && Restore.free && asking != ROLE) Role.parts(this, false)
        super.onStop()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    @Suppress("DEPRECATION", "GestureBackNavigation")
    override fun onBackPressed() { if (!Restore.running && Restore.free && until == 0L) leave() }

    private fun leave() {
        Restore.drop(this)
        finish()
    }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        asking = 0
        if (request == ROLE) {
            refused = !Role.held(this)
            if (!refused && Restore.pending) Restore.start(applicationContext) else Role.parts(this, false)
        } else if (request == BACK) giveBack()
    }

    /**
     * Android nimmt der App die Aufgabe nach ein paar Sekunden ab und beendet sie dabei. Diese Seite bleibt so lange offen: Dann öffnet Android
     * danach die darunter wieder, und dort geht es weiter. Läuft die App doch weiter, schließt sich die Seite selbst.
     */
    private fun giveBack() {
        until = System.currentTimeMillis() + 30_000
        Role.parts(this, false)
        watch()
    }

    private val returning get() = System.currentTimeMillis() < until && Role.holder(this).let { it.isEmpty() || it == packageName }

    private fun watch() {
        window.decorView.postDelayed({
            if (!isDestroyed && asking == 0) if (returning) watch() else { Role.parts(this, false); finish() }
        }, 1000)
    }

    /** Sind die SMS eingetragen und ist das Ergebnis notiert, bekommt die App von vorher ihre Aufgabe zurück. */
    private fun next() {
        if (until == 0L && asking == 0 && !Restore.running && Restore.free && Role.parts(this) && Role.held(this)) {
            val before = Restore.before(this)
            if (Build.VERSION.SDK_INT < 29 && before.isNotEmpty() && runCatching { Role.back(this, before, BACK) }.isSuccess) { asking = BACK; until = 1 } else giveBack()
        }
        show()
    }

    private fun progress() = "${Restore.done} von ${Restore.total(this)}"

    // --- Seiten ----------------------------------------------------------------------------
    private fun show() {
        line = null
        if (Restore.running) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        when {
            Restore.running -> running(Page(this))
            !Restore.free || until != 0L -> returning(Page(this))
            Restore.pending -> ready(Page(this))
            else -> finish()                        // nichts (mehr) zu tun
        }
    }

    private fun ready(page: Page) {
        val total = Restore.total(this)
        val now = Role.holder(this)
        page.head("SMS zurückholen", if (total == 1) "Eine SMS steht bereit" else "$total SMS stehen bereit")
        page.card {
            text("Dazu kommt nur, was auf dem Handy fehlt. Gelöscht wird nichts.", R.color.ink)
            point("1", "Android fragt nach der SMS-App. Dort „RIMPERIO-MDM“ antippen und bestätigen: Nur die SMS-App darf SMS eintragen.")
            point("2", "Die SMS werden eingetragen. Bitte so lange warten.")
            point("3", "Danach ist ${if (now.isEmpty() || now == packageName) "Ihre gewohnte SMS-App" else "„${Role.label(this@SmsActivity, now)}“"} wieder dran. Klappt das nicht von selbst, steht hinterher da, was zu tun ist.")
            text("RIMPERIO kann sich dabei kurz schließen. Dann bitte einfach wieder öffnen, es geht von selbst weiter.")
            text("Erwarten Sie gerade einen wichtigen Code per SMS? Dann warten Sie ihn bitte erst ab: Während Android die SMS-App wechselt, kann eine SMS verloren gehen.")
        }
        if (refused) page.card(R.color.warn) {
            heading("Android hat nicht gewechselt")
            text("Kam keine Frage, sperrt Android die App noch: auf der nächsten Seite oben rechts auf ⋮ tippen, „Eingeschränkte Einstellungen zulassen“ wählen und hierher zurückkommen.", R.color.ink)
            button("Seite öffnen", main = false) { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))) }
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

    private fun returning(page: Page) {
        page.head(if (Restore.result.isEmpty()) "Einen Moment" else "SMS: ${Restore.result}")
        page.card {
            text("Android setzt jetzt Ihre SMS-App wieder ein. Das dauert ein paar Sekunden, dabei kann sich RIMPERIO kurz schließen.", R.color.ink)
            busy()
        }
    }

    /** Die Fragen von Android: SMS-App werden und (bis Android 9) die Aufgabe zurückgeben. */
    private companion object {
        const val ROLE = 1
        const val BACK = 2
    }
}
