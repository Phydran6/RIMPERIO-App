/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/sms/Role.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.23.55.00
 * Beschreibung: Für das Zurückholen kurz die SMS-App des Handys sein: Teile ein- und ausschalten, Android fragen, zurückgeben. Eine SMS, die in dieser Zeit kommt, trägt die App in den Eingang ein.
 */
package de.phytech.rimperio.mdm.sms

import android.app.Activity
import android.app.Service
import android.app.role.RoleManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.provider.Telephony
import android.provider.Telephony.Sms
import android.widget.Toast
import de.phytech.rimperio.mdm.BuildConfig

/** Android lässt nur die SMS-App des Handys SMS eintragen. Sonst sind diese Teile aus, und die App kommt dafür gar nicht in Frage. */
object Role {
    private const val RECEIVER = "Incoming"
    private val PARTS = listOf("Compose", RECEIVER, "Pushed", "Quick")
    private fun part(context: Context, name: String) = ComponentName(context.packageName, "${Role::class.java.`package`!!.name}.$name")
    private fun on(context: Context, name: String) = context.packageManager.getComponentEnabledSetting(part(context, name)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    /** Die SMS-App des Handys. "" = gerade keine: So antwortet Android, solange es wechselt. */
    fun holder(context: Context): String = Sms.getDefaultSmsPackage(context).orEmpty()

    /** Ist diese App es noch? [holder] sagt das nicht mehr, sobald die Teile aus sind. */
    fun held(context: Context) = if (Build.VERSION.SDK_INT >= 29) context.getSystemService(RoleManager::class.java).isRoleHeld(RoleManager.ROLE_SMS) else holder(context) == context.packageName

    /** Sind die Teile eingeschaltet? */
    fun parts(context: Context) = BuildConfig.SMS && on(context, PARTS[0])

    /**
     * Ausgeschaltet nimmt Android der App die Aufgabe nach ein paar Sekunden ab, setzt die SMS-App ein, die ab Werk dafür da ist, und beendet
     * diese hier. Bis dahin bleibt der Empfang an: Sonst ginge eine SMS verloren, die in diesen Sekunden kommt. Nur im Augenblick des Wechsels
     * selbst trägt Android von keiner App etwas ein; darauf weist die Seite vorher hin.
     */
    fun parts(context: Context, on: Boolean) {
        if (!BuildConfig.SMS) return                    // Die Teile gibt es in dieser Fassung nicht.
        val state = if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val open = PARTS.filter { on(context, it) != on }
        if (open.isEmpty()) return
        val keep = if (!on && held(context)) RECEIVER else ""
        for (name in open) if (name != keep) context.packageManager.setComponentEnabledSetting(part(context, name), state, PackageManager.DONT_KILL_APP)
    }

    fun ask(activity: Activity, code: Int) {
        parts(activity, true)
        val intent = if (Build.VERSION.SDK_INT >= 29) activity.getSystemService(RoleManager::class.java).createRequestRoleIntent(RoleManager.ROLE_SMS) else change(activity.packageName)
        activity.startActivityForResult(intent, code)
    }

    /** Die App von vorher wieder einsetzen. Vorschlagen darf das nur, wer gerade die SMS-App ist, und nur bis Android 9; danach wechselt Android selbst. */
    fun back(activity: Activity, name: String, code: Int) = activity.startActivityForResult(change(name), code)

    @Suppress("DEPRECATION")
    private fun change(name: String) = Intent(Sms.Intents.ACTION_CHANGE_DEFAULT).putExtra(Sms.Intents.EXTRA_PACKAGE_NAME, name)

    fun label(context: Context, name: String): String =
        runCatching { context.packageManager.run { getApplicationLabel(getApplicationInfo(name, 0)).toString() } }.getOrDefault(name)
}

/** Eine SMS, die während des Zurückholens kommt: in den Eingang, ungelesen. Die SMS-App zeigt sie, sobald sie wieder dran ist. */
class Incoming : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Sms.Intents.SMS_DELIVER_ACTION) return
        val parts = Sms.Intents.getMessagesFromIntent(intent)?.filterNotNull().orEmpty()
        val first = parts.firstOrNull() ?: return
        val values = ContentValues().apply {
            put(Sms.ADDRESS, first.displayOriginatingAddress)
            put(Sms.BODY, parts.joinToString("") { it.displayMessageBody.orEmpty() })
            put(Sms.DATE, System.currentTimeMillis())
            put(Sms.DATE_SENT, first.timestampMillis)
            put(Sms.READ, 0)
            put(Sms.SEEN, 0)
            val sim = intent.getIntExtra("android.telephony.extra.SUBSCRIPTION_INDEX", intent.getIntExtra("subscription", -1))
            if (sim >= 0) put(Sms.SUBSCRIPTION_ID, sim)
        }
        if (runCatching { context.contentResolver.insert(Sms.Inbox.CONTENT_URI, values) }.getOrNull() != null) Restore.arrived(context)
    }
}

/** Eine MMS lässt sich hier nicht abholen. Die Person erfährt es, damit sie nachfragen kann. */
class Pushed : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Telephony.Sms.Intents.WAP_PUSH_DELIVER_ACTION) Restore.arrived(context, lost = true)
    }
}

/** „Mit Nachricht ablehnen“: Diese App verschickt nichts. */
class Quick : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        Toast.makeText(this, "Gerade werden SMS zurückgeholt. Bitte gleich noch einmal versuchen.", Toast.LENGTH_LONG).show()
        stopSelf(id)
        return START_NOT_STICKY
    }
}
