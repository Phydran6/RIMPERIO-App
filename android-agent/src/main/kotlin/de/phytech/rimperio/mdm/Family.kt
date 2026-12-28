/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Family.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.21.00.00
 * Beschreibung: Kindersicherung: Plan durchsetzen, Bildschirmzeit zählen, neue Apps zurückhalten – auch ohne Netz.
 */
package de.phytech.rimperio.mdm

import android.app.AppOpsManager
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.provider.AlarmClock
import android.provider.Settings
import android.provider.Telephony
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Dieselbe Rechnung wie auf dem Server (app/family/plan.py); family_cases.json prüft beide gegen dieselben Fälle. */
data class Verdict(val mode: String, val reason: String, val until: Long = 0, val left: Int? = null) {
    val blocked get() = mode == "blocked"

    companion object {
        private const val FOREVER = 32_503_680_000L
        private const val WEEK = 7 * 86_400L

        fun of(plan: JSONObject, now: Long, used: Int): Verdict {
            val pause = plan.optLong("pause")
            val free = plan.optLong("free")
            val learning = plan.optLong("learning")
            if (now < pause) return Verdict("blocked", "pause", if (pause >= FOREVER) 0 else pause)
            if (now < free) return Verdict("open", "free", free)
            val days = plan.optJSONArray("days").objects()
            var shift = 0L
            while (days.isNotEmpty() && now >= days.last().getLong("end") + shift) shift += WEEK     // länger offline, als der Plan reicht
            val day = days.firstOrNull { now >= it.getLong("start") + shift && now < it.getLong("end") + shift }
            val windows = days.flatMap { windows(it) }.map { (a, b) -> a + shift to b + shift }
            fun next(after: Long) = windows.map { it.first }.filter { it > after }.minOrNull() ?: 0
            val window = windows.firstOrNull { (a, b) -> now in a until b }
            if (day == null || window == null) return Verdict("blocked", "time", next(now))
            var left: Int? = null
            if (!day.isNull("limit")) {
                left = (day.getInt("limit") - used).coerceAtLeast(0)
                if (left == 0) return Verdict("blocked", "limit", next(day.getLong("end") + shift - 1), 0)
            }
            if (now < learning) return Verdict("learning", "learning", learning, left)
            return Verdict("open", "", window.second, left)
        }

        private fun windows(day: JSONObject): List<Pair<Long, Long>> = day.optJSONArray("open").let { list ->
            (0 until (list?.length() ?: 0)).map { list!!.getJSONArray(it).let { row -> row.getLong(0) to row.getLong(1) } }
        }
    }
}

object Family {
    private const val KEEP = 8                      // Tage, die auf die nächste Meldung warten können
    private const val STEP = 60_000L                // mehr zählt ein einzelner Schritt nie
    private val lock = Any()
    private var last = 0L                           // SystemClock.elapsedRealtime des letzten Schritts, 0 = Bildschirm war aus
    private var front = ""                          // App im Vordergrund
    private var seen = 0L                           // bis hierhin sind die Ereignisse gelesen
    private var warned = 0
    private var phone: Phone? = null

    /** Was am Handy selten wechselt. Danach alle 15 Sekunden neu zu fragen, hielte es wach und warm. */
    private class Phone(val context: Context) {
        val since = SystemClock.elapsedRealtime()
        val home = home(context)
        val apps by lazy { Apps.launchable(context) }
        val own by lazy { apps.filter { Apps.info(context, it)?.let { info -> !Apps.system(info) } == true }.toSet() }
        val basics by lazy { basics(context) }
    }

    private fun phone(context: Context): Phone = phone?.takeIf { it.context === context.applicationContext && SystemClock.elapsedRealtime() - it.since < 5 * 60_000 }
        ?: Phone(context.applicationContext).also { phone = it }

    /** Eine App kam dazu oder ist weg. */
    fun forget() = synchronized(lock) { phone = null }

    fun plan(store: Store): JSONObject? = store.policy.optJSONObject("family")

    private fun today(plan: JSONObject): String {
        val now = Instant.now().epochSecond
        return plan.optJSONObject("plan")?.optJSONArray("days").objects().firstOrNull { now >= it.getLong("start") && now < it.getLong("end") }
            ?.getString("day") ?: LocalDate.now().toString()
    }

    private fun usage(store: Store, day: String): JSONObject = store.json("family_use").optJSONObject(day) ?: JSONObject()

    /** Heute verbraucht: hier gezählt und – laut Server – auf den anderen Geräten. */
    fun used(store: Store, family: JSONObject): Int {
        val day = today(family)
        val planned = family.optJSONObject("plan")?.optJSONArray("days").objects().firstOrNull()?.optString("day")
        return (usage(store, day).optLong("ms") / 60_000).toInt() + if (planned == day) family.optInt("other") else 0
    }

    fun verdict(store: Store): Verdict? = plan(store)?.let { Verdict.of(it.optJSONObject("plan") ?: JSONObject(), Instant.now().epochSecond, used(store, it)) }

    // --- Schritt: zählen, prüfen, sperren ------------------------------------------------------------
    /** Rückgabe: true = der Server sollte es gleich erfahren. */
    fun step(context: Context, force: Boolean = false): Boolean = synchronized(lock) {
        val store = Store(context)
        val family = plan(store)
        if (force) phone = null
        if (family == null) {
            release(context, store)
            return false
        }
        val before = used(store, family)
        count(context, store, family)
        val now = verdict(store) ?: return false
        val error = runCatching { enforce(context, store, family, now, force) }.exceptionOrNull()
        val state = store.json("family_state")
        // Der nächste Schritt kommt in Sekunden: Derselbe Fehler steht nur einmal im Protokoll.
        if (error != null && state.optString("error") != error.message.orEmpty()) store.log("Familie: $error")
        val changed = state.optString("mode") != now.mode || state.optString("reason") != now.reason
        if (changed || state.optString("error") != error?.message.orEmpty())
            store.putJson("family_state", JSONObject().put("mode", now.mode).put("reason", now.reason).put("error", error?.message.orEmpty()))
        if (changed && now.blocked && active(context)) Notify.family(context, title(now), hint(now), stop = true)
        if (!now.blocked) warn(context, now)
        return changed || used(store, family) / 5 != before / 5
    }

    fun active(context: Context): Boolean = context.getSystemService(PowerManager::class.java).isInteractive &&
        !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun count(context: Context, store: Store, family: JSONObject) {
        val now = SystemClock.elapsedRealtime()
        val spent = if (last == 0L) 0 else (now - last).coerceIn(0, STEP)
        val on = active(context)
        last = if (on) now else 0
        val app = foreground(context)
        // Gesperrt zählt nicht: Dann geht nur, was immer erlaubt ist.
        if (!on || spent == 0L || verdict(store)?.blocked == true) return
        val all = store.json("family_use")
        val day = today(family)
        val row = all.optJSONObject(day) ?: JSONObject()
        row.put("ms", row.optLong("ms") + spent)
        if (app.isNotEmpty() && app != context.packageName && app != phone(context).home) {
            val apps = row.optJSONObject("apps") ?: JSONObject()
            row.put("apps", apps.put(app, apps.optLong(app) + spent))
        }
        all.put(day, row)
        for (old in all.keyList().sorted().dropLast(KEEP)) all.remove(old)
        store.putJson("family_use", all)
    }

    fun usageAccess(context: Context): Boolean {
        val ops = context.getSystemService(AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        val mode = runCatching { ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName) }.getOrNull()
        return mode == AppOpsManager.MODE_ALLOWED ||
            mode == AppOpsManager.MODE_DEFAULT && context.checkSelfPermission(android.Manifest.permission.PACKAGE_USAGE_STATS) == PackageManager.PERMISSION_GRANTED
    }

    @Suppress("DEPRECATION")
    private fun foreground(context: Context): String {
        if (!usageAccess(context)) return ""
        val now = System.currentTimeMillis()
        val events = context.getSystemService(UsageStatsManager::class.java).queryEvents(if (seen == 0L) now - 3_600_000 else seen, now) ?: return front
        val event = UsageEvents.Event()
        while (events.getNextEvent(event)) if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) front = event.packageName
        seen = now
        return front
    }

    // --- Sperren ----------------------------------------------------------------------------------------
    private fun enforce(context: Context, store: Store, family: JSONObject, now: Verdict, force: Boolean) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        if (!Setup.owner(context)) throw Problem("Kindersicherung geht nur auf vollständig verwalteten Geräten")
        val wanted = wanted(context, store, family, now)
        val saved = store.json("family_locked").optJSONArray("apps").strings().toSet()
        if (!force && wanted == saved) return
        val admin = Admin.component(context)
        // Was die Richtlinie sperrt, bleibt gesperrt, auch wenn die Familie es freigibt.
        val free = (saved - wanted - store.applied.optJSONObject("app_rules")?.optJSONArray("suspended").strings().toSet())
            .filter { Apps.installed(context, it) }
        if (free.isNotEmpty()) dpm.setPackagesSuspended(admin, free.toTypedArray(), false)
        val failed = if (wanted.isEmpty()) emptyArray() else dpm.setPackagesSuspended(admin, wanted.toTypedArray(), true)
        store.putJson("family_locked", JSONObject().put("apps", JSONArray(wanted.toList())))
        dpm.setShortSupportMessage(admin, if (wanted.isEmpty()) null else
            if (now.mode == "open") "Diese App ist noch nicht erlaubt oder ihre Zeit ist um." else "${title(now)} ${hint(now)}")
        if (failed.isNotEmpty()) throw Problem("lässt sich nicht sperren: ${failed.joinToString(", ").take(200)}")
    }

    private fun wanted(context: Context, store: Store, family: JSONObject, now: Verdict): Set<String> {
        val phone = phone(context)
        val out = mutableSetOf<String>()
        if (now.mode != "open") {
            out += phone.apps - family.optJSONArray("always").strings().toSet()
            if (now.mode == "learning") out -= family.optJSONArray("learning").strings().toSet()
        }
        if (family.has("known")) {                              // neue Apps warten auf ein Ja
            val known = family.optJSONArray("known").strings().toSet()
            val managed = store.policy.optJSONArray("apps").objects().map { it.optString("package") }.toSet()
            out += phone.own.filter { it !in known && it !in managed }
        }
        val limits = family.optJSONObject("limits") ?: JSONObject()
        val spent = usage(store, today(family)).optJSONObject("apps") ?: JSONObject()
        if (now.reason != "free") out += limits.keyList().filter { it in phone.apps && spent.optLong(it) >= limits.getLong(it) * 60_000 }
        return if (out.isEmpty()) out else out - essential(context)
    }

    /** Geht immer: telefonieren, Nachrichten, Wecker, Einstellungen – und was Android zum Laufen braucht. */
    private fun essential(context: Context): Set<String> = buildSet {
        addAll(listOf(context.packageName, "com.android.settings", "com.android.systemui", "com.google.android.gms",
            "com.google.android.packageinstaller", "com.google.android.deskclock", "com.google.android.contacts", "com.android.contacts"))
        addAll(phone(context).basics)
        context.getSystemService(android.telecom.TelecomManager::class.java)?.defaultDialerPackage?.let(::add)
        Telephony.Sms.getDefaultSmsPackage(context)?.let(::add)
        Settings.Secure.getString(context.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)?.let { add(it.substringBefore('/')) }
    }

    private fun basics(context: Context): Set<String> = buildSet {
        home(context)?.let(::add)
        for (intent in listOf(Intent(AlarmClock.ACTION_SHOW_ALARMS), Intent(Intent.ACTION_DIAL, Uri.parse("tel:"))))
            context.packageManager.queryIntentActivities(intent, 0).filter { it.activityInfo.applicationInfo.flags and
                android.content.pm.ApplicationInfo.FLAG_SYSTEM != 0 }.forEach { add(it.activityInfo.packageName) }
    }

    private fun home(context: Context): String? = context.packageManager
        .resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName

    /** Gehört keinem Kind mehr: alles freigeben. */
    private fun release(context: Context, store: Store) {
        last = 0
        val locked = store.json("family_locked").optJSONArray("apps").strings()
        if (!store.json("family_state").has("mode") && locked.isEmpty()) return
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val free = (locked - store.applied.optJSONObject("app_rules")?.optJSONArray("suspended").strings().toSet()).filter { Apps.installed(context, it) }
        runCatching {
            if (free.isNotEmpty()) dpm.setPackagesSuspended(Admin.component(context), free.toTypedArray(), false)
            dpm.setShortSupportMessage(Admin.component(context), null)
        }.onFailure { store.log("Familie freigeben: $it") }
        for (key in listOf("family_locked", "family_state", "family_use")) store.putJson(key, JSONObject())
        Notify.family(context, "", "")
    }

    // --- Texte -----------------------------------------------------------------------------------------------
    fun title(now: Verdict): String = when {
        now.reason == "pause" -> "Gerade ist Pause."
        now.reason == "limit" -> "Die Zeit für heute ist aufgebraucht."
        now.blocked -> "Jetzt ist keine Gerätezeit."
        now.mode == "learning" -> "Lernzeit: Nur Lern-Apps gehen."
        now.left != null -> "Noch ${now.left} Minuten"
        else -> "Du hast Zeit"
    }

    fun hint(now: Verdict): String = when {
        now.until == 0L -> ""
        now.blocked -> "Weiter geht es: ${clock(now.until)}."
        else -> "Bis ${clock(now.until)}."
    }

    private fun clock(stamp: Long): String {
        val time = Instant.ofEpochSecond(stamp).atZone(ZoneId.systemDefault())
        val text = time.format(DateTimeFormatter.ofPattern("HH:mm")) + " Uhr"
        return when (time.toLocalDate().toEpochDay() - LocalDate.now().toEpochDay()) {
            0L -> text
            1L -> "morgen, $text"
            else -> time.format(DateTimeFormatter.ofPattern("dd.MM., ")) + text
        }
    }

    private fun warn(context: Context, now: Verdict) {
        val rest = listOfNotNull(now.left, if (now.until > 0) ((now.until - Instant.now().epochSecond + 59) / 60).toInt() else null).minOrNull() ?: return
        val step = if (rest <= 5) 5 else if (rest <= 10) 10 else 0
        if (step != 0 && (warned == 0 || step < warned)) Notify.family(context, "Noch $rest Minuten", "Danach ist Schluss. In „RIMPERIO Verwaltung“ kannst du nach mehr Zeit fragen.")
        warned = step
    }

    // --- Meldung an den Server ----------------------------------------------------------------------------------
    fun report(context: Context, store: Store): JSONObject? {
        if (plan(store) == null) return null
        val all = store.json("family_use")
        val rows = JSONArray()
        for (day in all.keyList().sorted()) {
            val row = all.getJSONObject(day)
            val apps = row.optJSONObject("apps") ?: JSONObject()
            val minutes = JSONObject()
            for (name in apps.keyList()) (apps.getLong(name) / 60_000).toInt().let { if (it > 0) minutes.put(name, it) }
            rows.put(JSONObject().put("day", day).put("minutes", (row.optLong("ms") / 60_000).toInt()).put("apps", minutes))
        }
        return JSONObject().put("usage", rows).put("usage_access", usageAccess(context)).put("error", store.json("family_state").optString("error"))
    }
}
