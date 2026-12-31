/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Media.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.31.12.00.00
 * Beschreibung: Bilder, Videos und andere Dateien (nur Family, nur wenn eingeschaltet und erlaubt): zum Server sichern, Gelöschtes zurückholen.
 */
package de.phytech.rimperio.mdm

import android.content.Context
import android.media.MediaScannerConnection
import android.os.Environment
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.Files

/** Läuft mit der App-Sicherung mit, siehe [Backup.run]. Was am Gerät gelöscht wird, hebt der Server noch eine Zeit lang auf. */
class Media(private val context: Context, private val store: Store = Store(context), private val base: File = Environment.getExternalStorageDirectory()) {

    /** [saved]: neu gesichert, [failed]: übersprungen, [note]: der erste Grund dafür. */
    class Result(val saved: Int, val failed: Int, val note: String)

    // --- Sichern ---------------------------------------------------------------------------
    fun save(folders: List<String>): Result {
        Watch.step(store, Watch.BACKUP, "Dateien am Handy werden verglichen")
        val known = JSONArray(Api(store).get("$PATH/state")).let { rows ->
            (0 until rows.length()).associate { index -> rows.getJSONArray(index).let { it.getString(0) to (it.getLong(1) to it.getLong(2)) } }
        }
        var saved = 0
        var failed = 0
        var note = ""
        var broken = 0
        val found = list(folders, base, covered())
        val fresh = found.filter { (path, file) -> known[path] != file.length() to file.lastModified() }
        Watch.line(store, Watch.BACKUP, "Dateien: ${found.size} gefunden, davon ${fresh.size} neu oder geändert.")
        for ((index, entry) in fresh.withIndex()) {
            val (path, file) = entry
            Watch.step(store, Watch.BACKUP, "Datei ${index + 1} von ${fresh.size}", index, fresh.size)
            Calm.cool(context)
            try {
                send(path, file)
                saved++
                broken = 0
            } catch (_: java.io.FileNotFoundException) {              // zwischendurch gelöscht
            } catch (error: Refused) {
                if (error.status != 409) throw error                  // 507: kein Platz – die übrigen gingen auch nicht
                failed++
                note = note.ifEmpty { error.message.orEmpty() }
            } catch (error: IOException) {
                if (!Backup.unmetered(context) || ++broken >= 3) throw error
                failed++
                note = note.ifEmpty { error.message ?: "Übertragung abgebrochen" }
            }
        }
        // Einzeln nachsehen: Ein Ordner, der sich gerade nicht lesen lässt, heißt nicht „gelöscht“.
        val gone = known.keys.filter { !File(base, it).exists() }
        for (part in gone.chunked(CHUNK)) {
            if (!readable()) break
            Api(store).post("$PATH/gone", JSONObject().put("paths", JSONArray(part)))
        }
        return Result(saved, failed, note)
    }

    /** Was Apps in ihrem eigenen Ordner ablegen, nimmt schon die App-Sicherung mit – bis auf große Teile wie die Bilder von WhatsApp. */
    private fun covered(): (String) -> Boolean {
        if (store.policy.optJSONObject("app_backup")?.optBoolean("files") != true) return { false }
        val apps = context.packageManager.getInstalledPackages(0).filter { !Apps.system(it) }.map { it.packageName }.toSet()
        return { path -> path.removePrefix("$APPS/").takeIf { it != path }?.substringBefore('/').let { it != null && it in apps && !Backup.skip(it, path) } }
    }

    private fun send(path: String, file: File) {
        val body = JSONObject().put("path", path).put("size", file.length()).put("modified", file.lastModified()).put("sha256", Backup.sum(file))
        if (Api(store).json(PATH, body).getBoolean("missing")) Api(store).upload("$PATH/files/${body.getString("sha256")}", file)
    }

    // --- Zurückholen -----------------------------------------------------------------------
    /** Legt jede Datei an ihren alten Platz. Nichts wird überschrieben. Eine, die scheitert, hält die anderen nicht auf. */
    fun restore(ids: List<Int>): String {
        if (!readable()) throw Problem("Dafür fehlt der Dateizugriff. Am Gerät in MDM RIMPERIO einschalten")
        var done = 0
        var there = 0
        val trouble = mutableListOf<String>()
        for ((index, id) in ids.withIndex()) {
            Watch.step(store, Watch.RESTORE, "Datei ${index + 1} von ${ids.size} wird geholt", index, ids.size)
            try {
                if (fetch(JSONObject(Api(store).get("$PATH/$id")))) done++ else there++
            } catch (error: Exception) {
                store.log("Datei $id: $error")
                trouble += Engine.explain(error)
            }
        }
        if (done + there == 0) throw Problem(trouble.firstOrNull() ?: "Nichts ausgewählt")
        return listOfNotNull(
            if (done > 0 || there == 0) "$done zurückgeholt" else null,
            if (there > 0) "$there schon da" else null,
            if (trouble.isNotEmpty()) "${trouble.size} nicht möglich (${trouble[0]})" else null).joinToString(", ")
    }

    /** Eine Datei holen; [item] beschreibt sie. false = liegt unverändert schon da. */
    fun fetch(item: JSONObject): Boolean {
        val id = item.getInt("id")
        val sum = item.getString("sha256").lowercase()
        val size = item.getLong("size")
        val wanted = place(base, item.getString("path"))
        val target = free(wanted, size, sum) ?: return false
        val folder = target.parentFile ?: throw Problem("Der Ordner fehlt")
        folder.mkdirs()
        if (folder.usableSpace < size + SPARE) throw Problem("Am Gerät ist zu wenig Speicher frei")
        val temp = File(folder, ".rimperio-$id")
        try {
            Api(store).download("$PATH/$id/file", temp, sum)
            if (target.exists() || !temp.renameTo(target)) throw IOException("${target.name} lässt sich nicht zurücklegen")
        } finally {
            temp.delete()
        }
        item.optLong("modified").takeIf { it > 0 }?.let { target.setLastModified(it) }
        // Damit die Galerie es gleich zeigt, und der Server nicht bis morgen „gelöscht“ schreibt.
        runCatching { MediaScannerConnection.scanFile(context, arrayOf(target.path), null, null) }
        runCatching {
            Api(store).post(PATH, JSONObject().put("path", target.relativeTo(base.canonicalFile).path).put("size", size)
                .put("modified", target.lastModified()).put("sha256", sum))
        }
        return true
    }

    companion object {
        const val PATH = "/api/mdm/android/media"
        private const val APPS = "Android/media"
        private const val CHUNK = 2000
        private const val SPARE = 200_000_000L

        fun readable() = Backup.access() && Environment.getExternalStorageState() == Environment.MEDIA_MOUNTED

        /**
         * Pfad ab dem gemeinsamen Speicher und Datei. Der Ordner "" ist der ganze Speicher. Verstecktes (Papierkorb, Vorschaubilder) und
         * Verknüpfungen bleiben draußen, ebenso was in „Android“ den Apps selbst gehört – das gibt Android nicht her.
         */
        fun list(folders: List<String>, base: File, covered: (String) -> Boolean = { false }): List<Pair<String, File>> =
            folders.map { File(base, it) }.filter { it.isDirectory }.flatMap { top ->
                top.walkTopDown().onEnter { it == top || !it.name.startsWith(".") && !Files.isSymbolicLink(it.toPath()) && !closed(it.relativeTo(base).path) }
                    .filter { it.isFile && it.length() > 0 && !it.name.startsWith(".") && !Files.isSymbolicLink(it.toPath()) }
                    .map { it.relativeTo(base).path to it }.filter { !covered(it.first) }
            }.distinctBy { it.first }

        private fun closed(path: String) = path.startsWith("Android/") && path != APPS && !path.startsWith("$APPS/")

        /** Nur in den gemeinsamen Speicher – „../x“ kommt nicht durch. */
        fun place(base: File, path: String): File {
            val home = base.canonicalFile
            val target = File(home, path).canonicalFile
            if (path.isEmpty() || target == home || !target.startsWith(home) || path.split('/').any { it.isEmpty() || it == "." || it == ".." })
                throw Problem("Der Pfad der Datei ist ungültig")
            return target
        }

        /** Freier Name neben dem alten. null = genau diese Datei liegt schon da. */
        fun free(wanted: File, size: Long, sum: String): File? {
            for (number in 0..99) {
                val mark = when (number) { 0 -> ""; 1 -> " (RIMPERIO)"; else -> " (RIMPERIO $number)" }
                val end = wanted.extension.let { if (it.isEmpty()) "" else ".$it" }
                val file = File(wanted.parentFile, wanted.name.removeSuffix(end) + mark + end)
                if (!file.exists()) return file
                if (file.isFile && file.length() == size && Backup.sum(file) == sum) return null
            }
            throw Problem("${wanted.name} liegt schon zu oft da")
        }
    }
}
