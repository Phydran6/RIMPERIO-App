/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Backup.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.31.12.00.00
 * Beschreibung: Sicherung (nur Family): der tägliche Lauf und die Apps mit Rechten und abgelegten Dateien. Kontakte und Ähnliches: Records.kt, Bilder und Dateien: Media.kt.
 */
package de.phytech.rimperio.mdm

import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import android.os.Environment
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.locks.ReentrantLock
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import kotlin.concurrent.thread
import kotlin.concurrent.withLock

/**
 * Android gibt das Innenleben einer App (/data/data) auch der Geräteverwaltung nicht heraus. Gesichert wird darum,
 * was erreichbar ist: die App selbst, ihre Rechte und die Dateien, die sie im gemeinsamen Speicher ablegt.
 */
class Backup(private val context: Context, private val store: Store = Store(context)) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)
    private val manager = context.packageManager
    private val rules get() = store.policy.optJSONObject("app_backup")

    class Listed(val path: String, val file: File)

    /** Was ein Lauf neu zum Server gebracht hat. */
    class Run(val apps: Int, val files: Int, val data: List<String>) {
        override fun toString() = (listOfNotNull(if (apps == 0) null else if (apps == 1) "1 App" else "$apps Apps",
            if (files == 0) null else if (files == 1) "1 Datei" else "$files Dateien") + data)
            .let { if (it.isEmpty()) "Alles war schon gesichert" else it.joinToString(", ") + " neu gesichert" }
    }

    // --- Sichern ---------------------------------------------------------------------------
    /** Alles sichern, was sich geändert hat. [all] = false: nur Kontakte und Ähnliches, das dauert Sekunden. */
    fun run(all: Boolean = true): Run = SAVING.withLock { Calm.background { save(all) } }

    private fun save(all: Boolean): Run {
        val rules = rules ?: throw Problem("Sicherungen sind für dieses Gerät ausgeschaltet")
        if (!unmetered(context)) throw Problem("Das Gerät ist gerade nicht im WLAN. Es sichert von selbst, sobald es dort am Ladekabel hängt")
        val (fresh, data) = records()
        if (!all) {
            store.putJson("backup_last", store.json("backup_last").put("data", data))
            Watch.end(store)
            Api(store).post("$PATH/report", JSONObject().put("partial", true).put("data", data))
            return Run(0, 0, fresh)
        }
        val files = rules.optBoolean("files")
        val failed = JSONArray()
        var saved = 0
        var trouble = ""
        try {
            val marks = JSONObject(Api(store).get("$PATH/marks"))
            var broken = 0
            val apps = candidates()
            var same = 0
            for ((index, app) in apps.withIndex()) {
                Calm.cool(context)
                val name = label(app)
                Watch.step(store, Watch.BACKUP, "App ${index + 1} von ${apps.size} wird geprüft: $name", index, apps.size)
                try {
                    // Je App eine Sperre: Eine Wiederherstellung kommt so dazwischen.
                    val note = ONE.withLock { save(app, name, files, marks) }
                    if (note == null) { same++; continue }
                    saved++
                    broken = 0
                    if (note.isNotEmpty()) failed.put(failure(app.packageName, name, note))
                } catch (error: Refused) {
                    if (error.status != 409) throw error
                    failed.put(failure(app.packageName, name, error.message.orEmpty()))
                } catch (error: IOException) {
                    if (!unmetered(context) || ++broken >= 3) throw error
                    failed.put(failure(app.packageName, name, error.message ?: "Übertragung abgebrochen"))
                }
            }
            if (same > 0) Watch.line(store, Watch.BACKUP, "Apps: $same von ${apps.size} sind unverändert.")
        } catch (error: Exception) {
            trouble = Engine.explain(error)
            store.log("Sicherung: $error")
        }
        val media = Saves(context, store).media()
        val title = if (media == listOf("")) "Dateien" else "Bilder"
        var pictures = 0
        if (media.isNotEmpty() && trouble.isEmpty()) try {
            val found = Media(context, store).save(media)
            pictures = found.saved
            if (found.failed > 0) failed.put(failure("", title, "${found.failed} nicht gesichert: ${found.note}"))
        } catch (error: Exception) {
            trouble = "$title: ${Engine.explain(error)}"
            store.log("$title: $error")
        }
        val report = JSONObject().put("saved", saved).put("failed", failed).put("error", trouble).put("data", data)
        if (media.isNotEmpty()) report.put("media", pictures)
        if ((files || rules.optJSONArray("media").strings().isNotEmpty()) && Build.VERSION.SDK_INT >= 30) report.put("access", access())
        store.putJson("backup_last", JSONObject(report.toString()).put("at", System.currentTimeMillis()))
        store.log("Sicherung: $saved Apps und $pictures $title neu, ${failed.length()} mit Hinweis${if (trouble.isEmpty()) "" else ", $trouble"}")
        Watch.end(store)
        runCatching { Api(store).post("$PATH/report", report) }.onFailure { store.log("Sicherung melden: ${it.message}") }
        if (trouble.isNotEmpty()) throw Problem(trouble)
        return Run(saved, pictures, fresh)
    }

    /** Kontakte und Ähnliches zuerst: Es ist klein und nicht zu ersetzen. Scheitert etwas davon, läuft der Rest trotzdem. */
    private fun records(): Pair<List<String>, JSONObject> {
        val saves = Saves(context, store)
        val fresh = mutableListOf<String>()
        val out = JSONObject()
        for (record in rules?.optJSONArray("data").strings().mapNotNull { Record.of(it) }) {
            val obstacle = record.obstacle(context)
            if (obstacle.isNotEmpty()) {            // kein Fehler: Hier gibt es das nicht. Der Server zeigt, warum.
                out.put(record.key, JSONObject().put("count", 0).put("error", obstacle))
                continue
            }
            if (saves.state(record.key) != Saves.OK) continue
            val row = JSONObject()
            Watch.step(store, Watch.BACKUP, "${record.label}: wird gelesen")
            try {
                val found = Records(context, store).save(record)
                if (found.fresh) fresh += record.label
                row.put("count", found.count).put("error", "")
            } catch (error: Exception) {
                store.log("${record.label}: $error")
                row.put("error", Engine.explain(error))
            }
            out.put(record.key, row)
        }
        return fresh to out
    }

    private fun failure(name: String, title: String, text: String) = JSONObject().put("package", name).put("name", title).put("text", text.take(300))

    /** Was die Person installiert hat. Vorinstalliertes bringt das Gerät selbst wieder mit, die eigenen Apps kommen von der Verwaltung. */
    private fun candidates(): List<PackageInfo> = manager.getInstalledPackages(PackageManager.GET_PERMISSIONS)
        .filter { !Apps.system(it) && it.packageName !in listOf(context.packageName, Addon.NAME) && it.applicationInfo?.sourceDir != null }

    private fun label(app: PackageInfo) = app.applicationInfo?.loadLabel(manager)?.toString().orEmpty().ifEmpty { app.packageName }.take(200)

    /** null = unverändert, sonst ein Hinweis oder "". */
    private fun save(app: PackageInfo, name: String, files: Boolean, marks: JSONObject): String? {
        val info = app.applicationInfo ?: return null
        val roots = roots(app.packageName)
        val found = if (files && access()) roots.flatMap { list(app.packageName, it) } else emptyList()
        val granted = granted(app)
        val mark = mark(app, granted, found)
        if (marks.optString(app.packageName) == mark) return null

        val apks = listOf(File(info.sourceDir) to "base.apk") + info.splitSourceDirs.orEmpty().map { File(it) to File(it).name }
        val body = JSONObject().put("package", app.packageName).put("name", name).put("version", app.versionName.orEmpty())
            .put("version_code", app.longVersionCode.toString()).put("mark", mark).put("permissions", JSONArray(granted))
        val sums = HashMap<String, File>()
        body.put("apks", JSONArray(apks.map { (file, title) ->
            val sum = sum(file)
            sums[sum] = file
            JSONObject().put("name", title).put("size", file.length()).put("sha256", sum)
        }))
        val zip = File(context.cacheDir, "sicherung.zip")
        var note = ""
        try {
            val size = found.sumOf { it.file.length() }
            when {
                found.isEmpty() -> Unit
                size > LIMIT -> note = "Die Dateien sind zu groß (${size / 1_000_000} MB). Gesichert sind nur App und Rechte."
                context.cacheDir.usableSpace < size + SPARE -> note = "Für die Dateien ist am Gerät zu wenig Speicher frei. Gesichert sind nur App und Rechte."
                else -> {
                    Watch.line(store, Watch.BACKUP, "$name: ${found.size} Dateien werden gepackt (${size / 1_000_000} MB)")
                    val count = pack(found, zip)
                    val sum = sum(zip)
                    sums[sum] = zip
                    body.put("data", JSONObject().put("size", zip.length()).put("sha256", sum).put("count", count).put("roots", JSONArray(roots)))
                }
            }
            body.put("note", note)
            val answer = Api(store).json(PATH, body)
            for (sum in answer.optJSONArray("missing").strings())
                Api(store).upload("$PATH/files/$sum", sums[sum] ?: throw IOException("Der Server verlangt eine unbekannte Datei"))
            Api(store).post("$PATH/${answer.getInt("id")}/done", JSONObject())
        } finally {
            zip.delete()
        }
        return note
    }

    private fun roots(name: String) = listOf("Android/media/$name") + rules?.optJSONObject("folders")?.optJSONArray(name).strings()

    private fun granted(app: PackageInfo): List<String> = app.requestedPermissions.orEmpty().filterIndexed { index, name ->
        (app.requestedPermissionsFlags?.getOrNull(index) ?: 0) and PackageInfo.REQUESTED_PERMISSION_GRANTED != 0 && runCatching {
            manager.getPermissionInfo(name, 0).protection == android.content.pm.PermissionInfo.PROTECTION_DANGEROUS
        }.getOrDefault(false)
    }.sorted()

    // --- Zurückholen -----------------------------------------------------------------------
    /**
     * Erst alles laden und prüfen, dann erst etwas ändern. [replace]: eine neuere Fassung vorher entfernen –
     * Android geht sonst nicht zurück, und ihre Daten sind danach weg. [keep]: Dateien, die schon da sind, bleiben.
     * Rückgabe: was gemacht wurde.
     */
    fun restore(id: Int, app: Boolean, permissions: Boolean, files: Boolean, replace: Boolean, keep: Boolean = false): String = ONE.withLock {
        val found = JSONObject(Api(store).get("$PATH/$id"))
        val name = found.getString("package")
        if (name == context.packageName) throw Problem("Die Verwaltungs-App stellt sich nicht selbst wieder her")
        val version = found.optString("version_code").toLongOrNull() ?: 0
        val current = Apps.info(context, name)
        val newer = current != null && current.longVersionCode > version
        if (app && newer && !replace)
            throw Problem("Auf dem Gerät ist eine neuere Fassung (${current?.versionName}). Android geht nur zurück, wenn sie vorher entfernt wird – dabei gehen ihre Daten verloren")
        if (app && current != null && Apps.system(current) && newer) throw Problem("Diese App gehört zum Gerät und lässt sich nicht zurücksetzen")
        if (!app && current == null) throw Problem("Die App ist nicht installiert")
        val data = found.optJSONObject("data").takeIf { files }
        if (data != null && !access()) throw Problem("Für die Dateien fehlt der Dateizugriff. Am Gerät in MDM RIMPERIO einschalten")

        val folder = File(context.cacheDir, "zurueck").apply { deleteRecursively(); mkdirs() }
        try {
            val apks = if (app) found.getJSONArray("apks").objects() else emptyList()
            val needed = 2 * (apks.sumOf { it.getLong("size") } + (data?.optLong("size") ?: 0)) + SPARE
            if (folder.usableSpace < needed) throw Problem("Am Gerät ist zu wenig Speicher frei (${needed / 1_000_000} MB nötig)")
            val title = found.optString("name").ifEmpty { name }
            val parts = apks.mapIndexed { index, part ->
                Watch.step(store, Watch.RESTORE, "$title wird geladen, Teil ${index + 1} von ${apks.size}", index, apks.size)
                val file = File(folder, "$index.apk")
                Api(store).download("$PATH/$id/files/${part.getString("sha256")}", file, part.getString("sha256"))
                part.getString("name") to file
            }
            parts.firstOrNull { it.first == "base.apk" }?.let { (_, base) ->
                if (manager.getPackageArchiveInfo(base.path, 0)?.packageName != name) throw Problem("Die gesicherte App-Datei ist unbrauchbar")
            }
            if (data != null) Watch.step(store, Watch.RESTORE, "$title: Dateien werden geladen")
            val zip = data?.let { File(folder, "dateien.zip").also { file -> Api(store).download("$PATH/$id/files/${it.getString("sha256")}", file, it.getString("sha256")) } }
            val work = { put(name, parts, newer, if (permissions) found.optJSONArray("permissions").strings() else emptyList(), zip, data?.optJSONArray("roots").strings(), keep) }
            // Ohne volle Verwaltung wartet Android auf die Person, bis zu fünf Minuten. So lange darf der Abgleich nicht stehen.
            return if (Setup.manages(context)) Engine.exclusive(work) else work()
        } finally {
            folder.deleteRecursively()
        }
    }

    private fun put(name: String, parts: List<Pair<String, File>>, newer: Boolean, permissions: List<String>, zip: File?, roots: List<String>, keep: Boolean): String {
        val done = mutableListOf<String>()
        val apps = Apps(context, store)
        if (parts.isNotEmpty()) {
            Watch.step(store, Watch.RESTORE, "$name wird installiert")
            if (newer) apps.remove(name)
            apps.place(name, parts)
            done += "App installiert"
        }
        if (zip != null) {
            Watch.step(store, Watch.RESTORE, "$name: Dateien werden zurückgelegt")
            // Solange die Dateien zurückkommen, soll die App nicht mitschreiben.
            val open = runCatching { !dpm.isPackageSuspended(admin, name) }.getOrDefault(false)
            if (open) dpm.setPackagesSuspended(admin, arrayOf(name), true)
            try {
                done += "${unpack(zip, Environment.getExternalStorageDirectory(), roots, keep)} Dateien zurückgelegt"
            } finally {
                if (open) dpm.setPackagesSuspended(admin, arrayOf(name), false)
            }
        }
        if (permissions.isNotEmpty() && !Setup.manages(context)) done += "nach Rechten fragt die App selbst"
        else if (permissions.isNotEmpty()) {
            // Was eine Richtlinie vorgibt, bleibt ihre Sache.
            val ruled = store.applied.optJSONObject("app_rules")?.optJSONArray("permissions").strings().toSet()
            val count = permissions.filter { "$name $it" !in ruled }.count { permission ->
                runCatching {
                    dpm.setPermissionGrantState(admin, name, permission, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED).also {
                        // Erteilt bleibt erteilt, aber die Person darf es wieder ändern.
                        dpm.setPermissionGrantState(admin, name, permission, DevicePolicyManager.PERMISSION_GRANT_STATE_DEFAULT)
                    }
                }.getOrDefault(false)
            }
            done += "$count von ${permissions.size} Rechten gesetzt"
        }
        return done.joinToString(", ")
    }

    companion object {
        const val PATH = "/api/mdm/android/backup"
        /** Befehle, die nebenher laufen ([command]). */
        val LONG = setOf("app_backup", "app_restore", "file_restore", "data_restore")
        private const val LIMIT = 2_000_000_000L
        private const val SPARE = 200_000_000L
        private val SAVING = ReentrantLock()
        private val ONE = ReentrantLock(true)
        private val running = java.util.Collections.synchronizedSet(mutableSetOf<String>())

        /** Darf die App Dateien anderer Apps lesen? Das schaltet nur die Person selbst ein. Kurz nach dem Start fehlt der Speicher noch. */
        fun access() = Build.VERSION.SDK_INT >= 30 && runCatching { Environment.isExternalStorageManager() }.getOrDefault(false)

        fun unmetered(context: Context) = context.getSystemService(ConnectivityManager::class.java).let { it.activeNetwork != null && !it.isActiveNetworkMetered }

        /** Befehl des Servers. Läuft nebenher, sonst stünde der Abgleich still; das Ergebnis geht danach hinaus. */
        fun command(context: Context, uuid: String, kind: String, values: JSONObject) {
            if (!running.add(uuid)) return
            thread(name = "sicherung") {
                val store = Store(context)
                val outcome = try {
                    val backup = Backup(context, store)
                    val name = values.optString("name")
                    fun tell(text: String) { runCatching { Notify.message(context, store.org.ifEmpty { "Verwaltung" }, text) } }
                    Outcome(JSONObject().put("text", when (kind) {
                        "app_backup" -> backup.run().toString()
                        "file_restore" -> Media(context, store).restore(values.optJSONArray("ids").let { ids -> (0 until (ids?.length() ?: 0)).map { ids!!.getInt(it) } })
                            .also { tell("Dateien: $it.") }
                        "data_restore" -> Records(context, store).restore(values.getInt("backup_id")).also { tell("$name: $it.") }
                        else -> backup.restore(values.getInt("backup_id"), values.optBoolean("app"), values.optBoolean("permissions"), values.optBoolean("files"), values.optBoolean("replace"))
                            .also { tell("„$name“ ist wiederhergestellt.") }
                    }))
                } catch (error: Exception) {
                    store.log("$kind: $error")
                    Outcome(error = Engine.explain(error))
                }
                Watch.end(store)
                Engine.finish(context, uuid, outcome)
                running.remove(uuid)
                runCatching { Engine.sync(context) }
            }
        }

        fun mark(app: PackageInfo, granted: List<String>, files: List<Listed>): String {
            val digest = MessageDigest.getInstance("SHA-256")
            digest.update("${app.longVersionCode} ${app.lastUpdateTime}\n${granted.joinToString(" ")}\n".toByteArray())
            for (entry in files) digest.update("${entry.path} ${entry.file.length()} ${entry.file.lastModified()}\n".toByteArray())
            return Api.hex(digest.digest())
        }

        fun digest(text: String) = Api.hex(MessageDigest.getInstance("SHA-256").digest(text.toByteArray()))

        fun sum(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            DigestInputStream(file.inputStream(), digest).use { input -> val buffer = ByteArray(65_536); while (input.read(buffer) >= 0) Unit }
            return Api.hex(digest.digest())
        }

        /** WhatsApp: ohne Bilder und Videos, und von den täglichen Chat-Kopien nur die neueste. */
        fun skip(name: String, path: String): Boolean {
            if (name != "com.whatsapp" && name != "com.whatsapp.w4b") return false
            val inside = path.substringAfter("Android/media/$name/", "").substringAfter('/')
            return inside == "Media" || inside.startsWith("Media/") || Regex(".*/msgstore-\\d{4}-\\d\\d-\\d\\d.*").matches(path)
        }

        fun list(name: String, root: String, base: File = Environment.getExternalStorageDirectory()): List<Listed> {
            val top = File(base, root)
            if (!top.isDirectory) return emptyList()
            return top.walkTopDown().onEnter { it == top || !skip(name, it.relativeTo(base).path) && !link(it) }
                .filter { it.isFile && !link(it) }.map { Listed(it.relativeTo(base).path, it) }
                .filter { !skip(name, it.path) }.sortedBy { it.path }.toList()
        }

        private fun link(file: File) = java.nio.file.Files.isSymbolicLink(file.toPath())

        fun pack(files: List<Listed>, target: File): Int {
            var count = 0
            ZipOutputStream(target.outputStream().buffered()).use { zip ->
                zip.setLevel(Deflater.BEST_SPEED)
                for (entry in files.distinctBy { it.path }) {
                    // Zwischendurch gelöscht? Dann ohne sie weiter.
                    val input = try { entry.file.inputStream() } catch (_: java.io.FileNotFoundException) { continue }
                    input.use {
                        zip.putNextEntry(ZipEntry(entry.path).apply { time = entry.file.lastModified() })
                        it.copyTo(zip)
                        zip.closeEntry()
                    }
                    count++
                }
            }
            return count
        }

        /** Nur in die Ordner, aus denen die Sicherung stammt – ein Eintrag wie „../x“ kommt nicht durch. Rückgabe: Zahl der Dateien. */
        fun unpack(source: File, base: File, roots: List<String>, keep: Boolean = false): Int {
            val allowed = roots.map { File(base, it).canonicalFile }.filter { it != base.canonicalFile && it.startsWith(base.canonicalFile) }
            ZipFile(source).use { zip ->
                val entries = zip.entries().asSequence().filter { !it.isDirectory }.toList()
                val targets = entries.map { entry ->
                    File(base, entry.name).canonicalFile.also { target ->
                        if (allowed.none { target != it && target.startsWith(it) }) throw Problem("Die Sicherung enthält eine Datei außerhalb ihrer Ordner")
                    }
                }
                val wanted = entries.zip(targets).filter { (_, target) -> !keep || !target.exists() }
                wanted.forEach { (entry, target) ->
                    target.parentFile?.mkdirs()
                    val temp = File(target.parentFile, ".${target.name}.rimperio")
                    try {
                        zip.getInputStream(entry).use { input -> temp.outputStream().use { input.copyTo(it) } }
                        if (!temp.renameTo(target)) throw IOException("${target.name} lässt sich nicht zurücklegen")
                    } finally {
                        temp.delete()
                    }
                    target.setLastModified(entry.time)
                }
                return wanted.size
            }
        }
    }
}
