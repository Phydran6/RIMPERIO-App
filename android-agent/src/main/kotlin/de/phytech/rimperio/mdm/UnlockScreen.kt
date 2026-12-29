/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/UnlockScreen.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.29.18.10.00
 * Beschreibung: Seite „Alle Einstellungen freischalten“: erst zustimmen, dann Schritt für Schritt durch Androids Einstellungen.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.InputType
import android.view.inputmethod.EditorInfo
import android.widget.CheckBox
import android.widget.EditText

/** Die Seite merkt selbst, welcher Schritt schon erledigt ist. */
class UnlockActivity : Activity() {
    private val store by lazy { Store(this) }
    private val clock = Handler(Looper.getMainLooper())
    private val org get() = store.org.ifEmpty { "RIMPERIO" }
    private var full = false
    private var shown = ""

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        full = state?.getBoolean(FULL) ?: (Unlock.full(store) || intent.getBooleanExtra(FULL, false))
    }

    /** Das Ergebnis bleibt stehen, bis die Person es gesehen hat – auch wenn sie erst über die Benachrichtigung zurückkommt. */
    override fun onDestroy() {
        if (isFinishing && !Unlock.running) Unlock.stop(this)
        super.onDestroy()
    }

    override fun onSaveInstanceState(state: Bundle) { super.onSaveInstanceState(state); state.putBoolean(FULL, full) }
    override fun onStart() { super.onStart(); Front.start() }
    override fun onStop() { Front.stop(); super.onStop() }
    override fun onResume() { super.onResume(); shown = ""; tick() }
    override fun onPause() { clock.removeCallbacksAndMessages(null); super.onPause() }

    @Deprecated("Ohne Zusatzbibliothek der einzige Weg")
    override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) { shown = "" }

    private fun tick() {
        if (!store.enrolled) return finish()                    // Verwaltung inzwischen beendet
        val now = listOf(Unlock.stage, Unlock.text, Unlock.hurdles, Unlock.way, Unlock.asking, steps().map { it.done }, Access.unlocked(this)).toString()
        if (now != shown) { shown = now; show() }
        clock.postDelayed(::tick, 700)
    }

    private fun show() {
        val page = Page(this)
        page.head(if (full && Access.unlocked(this)) "Volle Verwaltung einrichten" else "Alle Einstellungen freischalten", org)
        when (Unlock.stage) {
            Unlock.Stage.OFF -> consent(page)
            Unlock.Stage.WAIT -> guide(page)
            Unlock.Stage.WORK -> page.card { heading("Einen Moment"); text("Die Freischaltung läuft. Bitte das Handy so lange nicht sperren."); busy() }
            Unlock.Stage.BLOCKED -> blocked(page)
            Unlock.Stage.DONE -> page.card(R.color.good) {
                heading("Fertig")
                text(Unlock.text, R.color.ink)
                text("„Debugging über WLAN“ und die Entwickleroptionen stehen wieder so wie vorher.")
                if (Setup.owner(this@UnlockActivity)) text("Falls Sie vorher Konten entfernt haben: Die können Sie jetzt wieder anmelden.", R.color.ink)
                button("Zurück") { finish() }
            }
            Unlock.Stage.FAILED -> page.card(R.color.bad) {
                heading("Das hat nicht geklappt")
                text(Unlock.text, R.color.ink)
                button("Noch einmal beginnen") { Unlock.begin(this@UnlockActivity, full) }
                button("Abbrechen", main = false) { Unlock.stop(this@UnlockActivity); finish() }
            }
        }
    }

    // --- Zustimmen ---------------------------------------------------------------------------------------
    private fun consent(page: Page) {
        page.card {
            heading("Worum es geht")
            text("Android lässt eine App nur wenige Einstellungen ändern. Für alle anderen verlangt es, dass jemand sie einmal am Handy selbst freischaltet. " +
                "Dafür braucht es keinen Eingriff ins System, und nichts wird gelöscht.")
        }
        page.card {
            heading("Das erlauben Sie")
            point("✓", "$org darf alle Einstellungen dieses Handys sehen und ändern, zum Beispiel Nachtlicht, Energiesparen, Standort-Schalter oder einen Filter fürs Internet", R.color.good)
            point("✓", "Lautstärke, Klingelton und „Bitte nicht stören“ umstellen", R.color.good)
            point("✓", "Verbunden bleiben, damit Änderungen gleich ankommen", R.color.good)
            point("–", "Nicht: Nachrichten, Passwörter oder Inhalte Ihrer Apps lesen", R.color.soft)
            text("Sie können das in dieser App jederzeit wieder stilllegen. Ganz weg ist die Freischaltung, sobald Sie die App entfernen.", top = 12)
        }
        val offer = store.policy.optJSONObject("report")?.optBoolean("full") == true && !Setup.owner(this)
        if (offer) page.card {
            heading("Auf Wunsch: volle Verwaltung")
            text("Für Kinder-Handys und Geräte, die $org ganz verwalten soll. Ohne sie geht alles aus der Liste oben.")
            add(CheckBox(this@UnlockActivity).apply {
                text = "Volle Verwaltung gleich mit einrichten"
                textSize = 16f
                setTextColor(context.getColor(R.color.ink))
                isChecked = full
                setOnCheckedChangeListener { _, on -> full = on; show() }
            }, 12)
            if (full) terms(org)
        }
        if (!Unlock.possible) return computer(page)
        page.button(if (full) "Beidem zustimmen und beginnen" else "Zustimmen und beginnen") { Unlock.begin(this, full); shown = "" }
        page.button("Zurück", main = false) { finish() }
        page.text("Es dauert ungefähr zwei Minuten.", size = 13f, top = 14)
    }

    /** Android 11 und älter kann das nur mit einem Kabel. */
    private fun computer(page: Page) {
        page.card(R.color.warn) {
            heading("Dafür braucht es einmal einen Computer")
            text("Android ${Build.VERSION.RELEASE} erlaubt die Freischaltung nur über ein USB-Kabel. Ab Android 12 geht sie am Handy allein.", R.color.ink)
            point("1", "In den Telefoninformationen siebenmal auf „Build-Nummer“ tippen, dann in den Entwickleroptionen „USB-Debugging“ einschalten.")
            point("2", "Das Handy an den Computer anschließen und die Frage am Handy bestätigen.")
            point("3", "Am Computer den Befehl ausführen, der in RIMPERIO bei diesem Handy unter „Einstellungen“ steht.")
            if (Access.unlocked(this@UnlockActivity)) text("✓  Die Freischaltung ist da.", R.color.good, 16f)
        }
        page.button("Zurück", main = false) { finish() }
    }

    // --- Schritt für Schritt ---------------------------------------------------------------------------------
    private class Step(val title: String, val done: Boolean, val how: String, val action: String, val open: () -> Unit)

    private fun steps(): List<Step> {
        if (!Unlock.running) return emptyList()
        val notes = getSystemService(NotificationManager::class.java).areNotificationsEnabled()
        val wireless = Unlock.wireless(this)
        return listOf(
            Step("Benachrichtigungen erlauben", notes, "Der Code wird gleich in einer Benachrichtigung eingetragen.", "Erlauben") {
                Access.all(this).firstOrNull { it.title == Access.NOTES }?.open?.invoke(this)
                    ?: go(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
            },
            Step("Mit einem WLAN verbinden", wlan(this), "Das verlangt Android. Die Verbindung bleibt im Handy.", "WLAN öffnen") { go(Intent(Settings.ACTION_WIFI_SETTINGS)) },
            Step("Entwickleroptionen einschalten", wireless || Unlock.developer(this),
                "In den Telefoninformationen siebenmal auf „Build-Nummer“ tippen. Bei Samsung steht sie unter „Softwareinformationen“, bei Xiaomi zählt die „Version des Systems“.",
                "Telefoninformationen öffnen") { go(Intent(Settings.ACTION_DEVICE_INFO_SETTINGS)) },
            Step("„Debugging über WLAN“ einschalten", wireless, "Steht weit unten in den Entwickleroptionen (Einstellungen → System). Android fragt nach, ob es in diesem WLAN erlaubt ist.",
                "Entwickleroptionen öffnen") { developer() },
            Step("Code eintragen", false, "In den Entwickleroptionen auf die Wörter „Debugging über WLAN“ tippen, nicht auf den Schalter. Dort „Gerät über einen " +
                "Kopplungscode koppeln“ wählen. Android zeigt sechs Ziffern, und RIMPERIO fragt oben in einer Benachrichtigung danach. Ist sie schon weg: vom oberen Rand nach unten wischen und dort " +
                "„Code eintragen“ antippen. Das Fenster mit den Ziffern dabei offen lassen.",
                "Entwickleroptionen öffnen") { developer() })
    }

    private fun guide(page: Page) {
        val steps = steps()
        val now = steps.indexOfFirst { !it.done }
        if (Unlock.text.isNotEmpty()) page.card(R.color.bad) { text(Unlock.text, R.color.ink) }
        page.card {
            for ((at, step) in steps.withIndex()) {
                point(if (step.done) "✓" else "${at + 1}", step.title, if (step.done) R.color.good else if (at == now) R.color.accent else R.color.soft)
                if (at != now) continue
                text(step.how)
                button(step.action) { step.open() }
            }
        }
        if (now == steps.lastIndex) page.card(if (Unlock.asking) R.color.good else R.color.line) {
            heading("Keine Benachrichtigung?")
            text("Dann den Bildschirm teilen – oben die Einstellungen, unten RIMPERIO – und den Code hier eintragen.")
            val field = add(EditText(this@UnlockActivity).apply {
                hint = "Sechs Ziffern"
                inputType = InputType.TYPE_CLASS_NUMBER
                imeOptions = EditorInfo.IME_ACTION_DONE
            }, 10)
            button("Koppeln", main = false) { if (Unlock.read(field.text.toString()) == null) field.error = "Der Code hat sechs Ziffern" else Unlock.code(this@UnlockActivity, field.text.toString()) }
        }
        page.button("Abbrechen", main = false) { Unlock.stop(this); finish() }
    }

    private fun go(intent: Intent) { runCatching { startActivity(intent) }.onFailure { runCatching { startActivity(Intent(Settings.ACTION_SETTINGS)) } } }

    /** Springt, wo der Hersteller es zulässt, gleich zur richtigen Zeile. */
    private fun developer() {
        val key = "toggle_adb_wireless"
        val page = Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS).putExtra(":settings:fragment_args_key", key)
            .putExtra(":settings:show_fragment_args", Bundle().apply { putString(":settings:fragment_args_key", key) })
        // Aus der Ferne eingeschaltet? Dann sperrt Androids Einstellungen-App diesen Weg noch. Über ihre Startseite geht es.
        val stale = packageManager.resolveActivity(page, 0)?.activityInfo?.name.orEmpty().contains("Disabled")
        go(if (stale) Intent(Settings.ACTION_SETTINGS) else page)
    }

    // --- Volle Verwaltung: Bereiche oder Konten stehen im Weg -----------------------------------------------------------------
    private fun blocked(page: Page) {
        if (Unlock.text.isNotEmpty()) page.card(R.color.bad) { text(Unlock.text, R.color.ink) }
        when (Unlock.way) {
            Unlock.Way.AREAS -> page.card(R.color.warn) {
                heading("Ein weiterer Bereich ist im Weg")
                text("Android richtet die volle Verwaltung nur ein, wenn es auf dem Handy keinen zweiten Bereich gibt. Ihre normalen Konten und Apps bleiben, wie sie sind.", R.color.ink)
                for (hurdle in Unlock.hurdles) point("•", hurdle, R.color.warn)
                text("Achtung: Was in diesem Bereich liegt, geht beim Entfernen verloren. Bitte vorher sichern. Ein Arbeitsprofil gehört meist dem Arbeitgeber – dort vorher nachfragen.", R.color.ink, top = 14)
                button("Bereich jetzt entfernen und einrichten") { Unlock.resume(this@UnlockActivity, clear = true) }
                button("Lieber selbst entfernen: Einstellungen öffnen", main = false) { go(Intent(Settings.ACTION_SETTINGS)) }
                button("Ist schon entfernt, weiter", main = false) { Unlock.resume(this@UnlockActivity) }
            }
            Unlock.Way.PAUSE -> page.card(R.color.warn) {
                heading("Ihre Konten bleiben")
                text("Android richtet die volle Verwaltung nur ein, solange es kein aktives Konto sieht. RIMPERIO pausiert deshalb diese Apps für höchstens drei Minuten und weckt sie danach wieder. " +
                    "Abmelden oder löschen müssen Sie nichts.", R.color.ink)
                for (hurdle in Unlock.hurdles) point("•", hurdle, R.color.warn)
                text("Solange kommen dort keine Nachrichten und Anrufe an. Danach kann es sein, dass Symbole vom Startbildschirm fehlen oder eine App wieder als Standard-App, für Passwörter oder als " +
                    "Geräteadministrator erlaubt werden muss. Bitte das Handy in dieser Zeit nicht ausschalten.", R.color.ink, top = 14)
                button("Apps kurz pausieren und einrichten") { Unlock.resume(this@UnlockActivity, pause = true) }
            }
            Unlock.Way.REMOVE -> page.card(R.color.warn) {
                heading("Konten kurz entfernen")
                text("Das Pausieren hat auf diesem Handy nicht gereicht. Android verlangt, dass diese Konten kurz verschwinden. Danach melden Sie sich wieder an.", R.color.ink)
                for (hurdle in Unlock.hurdles) point("•", hurdle, R.color.warn)
                text("Vorher bitte sicherstellen, dass Sie die Passwörter kennen. Mit einem Google-Konto verschwinden dessen Kontakte, Termine und Mails vom Handy, bis Sie sich wieder anmelden.",
                    R.color.ink, top = 14)
                button("Konten öffnen") { go(Intent(Settings.ACTION_SYNC_SETTINGS)) }
                button("Noch einmal versuchen") { Unlock.resume(this@UnlockActivity, pause = true) }
            }
        }
        page.button("Ohne volle Verwaltung fertig", main = false) { Unlock.settle(this) }
    }

    companion object {
        /** Der Knopf davor hieß schon „Volle Verwaltung einrichten“. */
        const val FULL = "full"

        /** Ohne Umweg über einen Router ginge es auch, aber Android schaltet „Debugging über WLAN“ nur in einem WLAN ein. */
        fun wlan(context: Context): Boolean = context.getSystemService(ConnectivityManager::class.java).let { manager ->
            @Suppress("DEPRECATION")
            manager.allNetworks.any { manager.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true }
        }
    }
}

/** Was volle Verwaltung heißt – derselbe Text, ob sie am Handy oder am PC eingerichtet wird. */
fun Box.terms(org: String) {
    text("Dann kann $org zusätzlich:", R.color.ink, top = 14)
    point("✓", "Funktionen sperren und Regeln durchsetzen, auch die Kindersicherung", R.color.warn)
    point("✓", "Apps ohne Nachfrage installieren und entfernen", R.color.warn)
    point("✓", "Einen Gerätecode verlangen, das Handy sperren und es vollständig löschen", R.color.warn)
    text("Android zeigt dann an, dass dieses Handy verwaltet wird. Beenden lässt sich die volle Verwaltung nur in RIMPERIO oder durch Zurücksetzen.", R.color.ink)
}
