/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Api.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Verbindung zum RIMPERIO-Server – nur HTTPS, auf Wunsch mit eigener Zertifizierungsstelle (Homelab).
 */
package de.phytech.rimperio.mdm

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManager
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

/** Antwort des Servers, die kein Erfolg ist. */
class Refused(val status: Int, message: String) : IOException(message)

class Api(private val store: Store) {

    fun post(path: String, body: JSONObject, timeout: Int = 60_000): String = call("POST", path, body, timeout)
    fun get(path: String): String = call("GET", path, null, 60_000)

    /** Kein JSON heißt: Es antwortet jemand anderes, etwa ein Proxy oder die Anmeldeseite eines WLANs. Das zählt wie „nicht erreichbar“. */
    fun json(path: String, body: JSONObject, timeout: Int = 60_000): JSONObject = post(path, body, timeout).let { text ->
        try { JSONObject(text) } catch (_: JSONException) { throw IOException("Die Antwort kommt nicht vom RIMPERIO-Server") }
    }
    fun list(path: String) = JSONArray(get(path))

    private fun call(method: String, path: String, body: JSONObject?, timeout: Int): String {
        val connection = open(path, timeout)
        try {
            connection.requestMethod = method
            if (body != null) {
                val raw = body.toString().toByteArray()
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(raw.size)
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(raw) }
            }
            val status = connection.responseCode
            if (status !in 200..299) throw refused(connection, status)
            return connection.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
        } catch (error: IOException) {
            connection.disconnect()                 // sonst bleibt die Leitung offen für die nächste Anfrage: Ein neuer Aufbau kostet am meisten
            throw error
        }
    }

    private fun refused(connection: HttpURLConnection, status: Int): Refused {
        val text = runCatching { connection.errorStream?.use { it.readBytes().toString(Charsets.UTF_8) } }.getOrNull().orEmpty()
        val known = runCatching { JSONObject(text) }.getOrNull()
        return Refused(status, known?.optString("error")?.ifEmpty { null } ?: known?.optString("detail")?.ifEmpty { null }
            ?: "Der Server antwortet mit Fehler $status")
    }

    /** Kleines Bild (Vorschau). null = keine. */
    fun bytes(path: String): ByteArray? {
        val connection = open(path, 60_000)
        try {
            val status = connection.responseCode
            if (status !in 200..299) throw refused(connection, status)
            return if (status == 204) null else connection.inputStream.use { it.readBytes() }.takeIf { it.isNotEmpty() }
        } finally {
            connection.disconnect()
        }
    }

    /** Datei roh hochladen, ohne sie ganz in den Speicher zu holen. */
    fun upload(path: String, file: File) {
        val connection = open(path, 600_000)
        try {
            connection.requestMethod = "PUT"
            connection.doOutput = true
            connection.setFixedLengthStreamingMode(file.length())
            connection.setRequestProperty("Content-Type", "application/octet-stream")
            connection.outputStream.use { output -> file.inputStream().use { it.copyTo(output, 65_536) } }
            val status = connection.responseCode
            if (status !in 200..299) throw refused(connection, status)
            connection.inputStream.use { it.readBytes() }           // erst ganz gelesen ist die Leitung wieder frei
        } catch (error: IOException) {
            connection.disconnect()
            throw error
        }
    }

    /** Datei laden und ihre Prüfsumme vergleichen. Stimmt sie nicht, bleibt nichts liegen. */
    fun download(path: String, target: File, sha256: String) {
        val connection = open(path, 60_000)
        try {
            val status = connection.responseCode
            if (status != 200) throw refused(connection, status)
            val digest = MessageDigest.getInstance("SHA-256")
            connection.inputStream.use { input ->
                target.outputStream().use { output ->
                    val buffer = ByteArray(65_536)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                    }
                }
            }
            if (hex(digest.digest()) != sha256.lowercase()) throw IOException("Die geladene Datei ist beschädigt")
        } catch (error: IOException) {
            target.delete()
            throw error
        } finally {
            connection.disconnect()
        }
    }

    private fun open(path: String, timeout: Int): HttpURLConnection {
        val base = store.server
        if (!base.startsWith("https://")) throw IOException("Die Adresse des Servers beginnt nicht mit https://")
        val connection = URL(base + path).openConnection() as HttpURLConnection
        connection.connectTimeout = 20_000
        connection.readTimeout = timeout
        connection.instanceFollowRedirects = false          // der Schlüssel geht nirgendwo anders hin
        connection.useCaches = false
        if (store.ca.isNotEmpty() && connection is HttpsURLConnection) connection.sslSocketFactory = trusting(store.ca)
        if (store.token.isNotEmpty()) connection.setRequestProperty("Authorization", "Bearer ${store.token}")
        connection.setRequestProperty("User-Agent", "RIMPERIO-MDM/${BuildInfo.version(store.context)}")
        return connection
    }

    /**
     * Eigene Zertifizierungsstelle holen. Hier ist die Verbindung noch nicht geprüft – darum zählt nur, was zur
     * Prüfsumme aus QR-Code oder Link passt. Geheimes geht dabei nicht über die Leitung.
     */
    fun fetchCa(code: String, pin: String): String {
        val connection = URL("${store.server}/api/mdm/enroll/$code/ca").openConnection() as HttpURLConnection
        connection.connectTimeout = 20_000
        connection.readTimeout = 20_000
        connection.instanceFollowRedirects = false
        val collector = Collector()
        if (connection is HttpsURLConnection) {
            connection.sslSocketFactory = context(collector).socketFactory
        }
        try {
            if (connection.responseCode != 200) throw IOException("Das Zertifikat des Servers fehlt")
            val pem = connection.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
            if (fingerprint(certificate(pem)) != pin.lowercase()) throw IOException("Das Zertifikat des Servers passt nicht zur Einladung")
            return pem
        } finally {
            connection.disconnect()
        }
    }

    /** Nimmt jede Kette an – nur für [fetchCa], wo der Inhalt selbst geprüft wird. */
    @android.annotation.SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
    private class Collector : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, type: String) = Unit
        override fun checkServerTrusted(chain: Array<X509Certificate>, type: String) = Unit
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    companion object {
        fun hex(raw: ByteArray) = raw.joinToString("") { "%02x".format(it) }

        fun certificate(pem: String): X509Certificate =
            CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(pem.toByteArray())) as X509Certificate

        fun fingerprint(cert: X509Certificate) = hex(MessageDigest.getInstance("SHA-256").digest(cert.encoded))

        private fun context(manager: TrustManager): SSLContext =
            SSLContext.getInstance("TLS").apply { init(null, arrayOf(manager), null) }

        @Volatile private var trusted: Pair<String, SSLSocketFactory>? = null

        /** Vertraut der eigenen Stelle – und nur ihr. Immer dasselbe Objekt, sonst ließe sich keine Verbindung wiederverwenden. */
        private fun trusting(pem: String): SSLSocketFactory =
            trusted?.takeIf { it.first == pem }?.second ?: factory(pem).also { trusted = pem to it }

        private fun factory(pem: String): SSLSocketFactory = KeyStore.getInstance(KeyStore.getDefaultType()).let { keys ->
            keys.load(null, null)
            keys.setCertificateEntry("ca", certificate(pem))
            val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(keys) }
            context(factory.trustManagers.first()).socketFactory
        }
    }
}

object BuildInfo {
    fun version(context: android.content.Context): String =
        context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0"

    /** Bis 2.0.0 gilt die App als Beta. Dieselbe Grenze kennt die Oberfläche des Servers (utils/mdmBeta.js). */
    fun beta(version: String): Boolean = (version.substringBefore('.').toIntOrNull() ?: 0) < 2

    fun code(context: android.content.Context): Long = context.packageManager.getPackageInfo(context.packageName, 0).longVersionCode
}
