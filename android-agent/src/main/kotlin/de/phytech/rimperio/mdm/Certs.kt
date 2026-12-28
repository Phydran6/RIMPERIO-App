/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Certs.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.00.00
 * Beschreibung: Zertifizierungsstellen und Zertifikate: Schlüssel entstehen auf dem Gerät, RIMPERIO stellt das Zertifikat aus.
 */
package de.phytech.rimperio.mdm

import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.PublicKey
import java.security.Signature
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Base64

class Certs(private val context: Context, private val store: Store, private val applied: JSONObject,
            private val part: (String, () -> Unit) -> Unit) {
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = Admin.component(context)

    fun apply(policy: JSONObject) {
        authorities(policy.optJSONArray("ca").objects())
        val known = applied.optJSONObject("certs") ?: JSONObject()
        applied.put("certs", known)
        val wanted = policy.optJSONArray("certs").objects()
        val ids = wanted.map { it.getString("id") }.toSet()
        for (id in known.keyList()) if (id !in ids) {
            forget(known.getJSONObject(id).getString("alias"))
            known.remove(id)
        }
        for (entry in wanted) part("cert:${entry.getString("id")}") {
            val before = known.optJSONObject(entry.getString("id"))
            if (entry.has("issue")) issue(entry, known, before) else import(entry, known, before)
        }
    }

    private fun authorities(wanted: List<JSONObject>) {
        val known = applied.optJSONObject("ca") ?: JSONObject()
        val ids = wanted.map { it.getString("id") }.toSet()
        for (id in known.keyList()) {
            val pem = known.getString(id)
            if (id in ids && wanted.any { it.getString("id") == id && it.getString("pem") == pem }) continue
            if (wanted.none { it.getString("pem") == pem }) runCatching { dpm.uninstallCaCert(admin, Api.certificate(pem).encoded) }
            known.remove(id)
        }
        for (entry in wanted) part("ca:${entry.getString("id")}") {
            val raw = Api.certificate(entry.getString("pem")).encoded
            if (!dpm.hasCaCertInstalled(admin, raw) && !dpm.installCaCert(admin, raw)) throw Problem("nimmt dieses Gerät nicht an")
            known.put(entry.getString("id"), entry.getString("pem"))
        }
        applied.put("ca", known)
    }

    /** Neues Zertifikat holen: beim ersten Mal, nach einer Änderung und bevor das alte abläuft. */
    private fun issue(entry: JSONObject, known: JSONObject, before: JSONObject?) {
        val id = entry.getString("id")
        val mark = "${entry.getString("issue")} ${entry.optInt("days")}"
        if (before != null && before.optString("mark") == mark && !due(before)) return
        val alias = "rimperio-$id-${System.currentTimeMillis() / 1000}"
        val algorithm = "SHA256withECDSA"
        val pem: (List<X509Certificate>) -> Unit
        val privateKey: PrivateKey
        val publicKey: PublicKey
        if (Build.VERSION.SDK_INT >= 31) {
            val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                .build()
            val pair = dpm.generateKeyPair(admin, "EC", spec, 0)?.keyPair ?: throw Problem("Der Schlüssel ließ sich nicht erzeugen")
            privateKey = pair.private
            publicKey = pair.public
            pem = { chain -> if (!dpm.setKeyPairCertificate(admin, alias, chain, true)) throw Problem("Das Zertifikat ließ sich nicht ablegen") }
        } else {
            // Vor Android 12 kommt das WLAN an Schlüssel im Schlüsselspeicher nicht heran.
            val pair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
            privateKey = pair.private
            publicKey = pair.public
            pem = { chain -> install(alias, privateKey, chain, "EC") }
        }
        val chain = try {
            Api(store).json("/api/mdm/android/certificate", JSONObject().put("section", entry.getString("issue"))
                .put("csr", Pkcs10.pem(publicKey) { Signature.getInstance(algorithm).run { initSign(privateKey); update(it); sign() } }))
                .getJSONArray("chain").strings().map { Api.certificate(it) }
        } catch (error: Exception) {
            forget(alias)
            throw if (error is Refused) Problem(error.message.orEmpty()) else error
        }
        pem(chain)
        known.put(id, JSONObject().put("alias", alias).put("mark", mark)
            .put("from", chain[0].notBefore.time).put("until", chain[0].notAfter.time))
        before?.let { forget(it.getString("alias")) }
    }

    private fun import(entry: JSONObject, known: JSONObject, before: JSONObject?) {
        val mark = Api.hex(java.security.MessageDigest.getInstance("SHA-256").digest(entry.toString().toByteArray()))
        if (before != null && before.optString("mark") == mark) return
        val alias = "rimperio-${entry.getString("id")}-${System.currentTimeMillis() / 1000}"
        val algorithm = entry.getString("algorithm")
        val key = KeyFactory.getInstance(algorithm).generatePrivate(PKCS8EncodedKeySpec(Base64.getDecoder().decode(entry.getString("key"))))
        install(alias, key, entry.getJSONArray("certs").strings().map { Api.certificate(it) }, algorithm)
        known.put(entry.getString("id"), JSONObject().put("alias", alias).put("mark", mark))
        before?.let { forget(it.getString("alias")) }
    }

    private fun install(alias: String, key: PrivateKey, chain: List<X509Certificate>, algorithm: String) {
        if (!dpm.installKeyPair(admin, key, chain.toTypedArray(), alias, DevicePolicyManager.INSTALLKEY_SET_USER_SELECTABLE))
            throw Problem("Das Zertifikat ließ sich nicht ablegen")
        if (Build.VERSION.SDK_INT < 31) store.putJson("key-$alias", JSONObject().put("algorithm", algorithm)
            .put("key", Base64.getEncoder().encodeToString(key.encoded))
            .put("chain", JSONArray(chain.map { Base64.getEncoder().encodeToString(it.encoded) })))
    }

    private fun forget(alias: String) {
        runCatching { dpm.removeKeyPair(admin, alias) }
        if (Build.VERSION.SDK_INT < 31) store.putJson("key-$alias", JSONObject())
    }

    companion object {
        /** Fällig nach vier Fünfteln der Laufzeit. */
        fun due(entry: JSONObject, now: Long = System.currentTimeMillis()): Boolean {
            val from = entry.optLong("from")
            return now > from + (entry.optLong("until") - from) * 4 / 5
        }

        fun anyDue(applied: JSONObject): Boolean {
            val known = applied.optJSONObject("certs") ?: return false
            return known.keyList().any { known.getJSONObject(it).has("until") && due(known.getJSONObject(it)) }
        }

        fun alias(applied: JSONObject, id: String): String? = applied.optJSONObject("certs")?.optJSONObject(id)?.optString("alias")

        /** Nur vor Android 12: Schlüssel samt Kette, wie ihn das WLAN dort braucht. */
        fun softwareKey(store: Store, alias: String): Pair<PrivateKey, List<X509Certificate>>? {
            val entry = store.json("key-$alias")
            if (!entry.has("key")) return null
            val key = KeyFactory.getInstance(entry.getString("algorithm"))
                .generatePrivate(PKCS8EncodedKeySpec(Base64.getDecoder().decode(entry.getString("key"))))
            val factory = java.security.cert.CertificateFactory.getInstance("X.509")
            return key to entry.getJSONArray("chain").strings().map {
                factory.generateCertificate(Base64.getDecoder().decode(it).inputStream()) as X509Certificate
            }
        }
    }
}

/** ASN.1 in der Schreibweise DER, gerade so viel, wie Zertifikate und Anfragen brauchen. */
object Der {
    fun node(tag: Int, vararg parts: ByteArray): ByteArray {
        val body = parts.fold(ByteArray(0)) { all, one -> all + one }
        val size = body.size
        val length = when {
            size < 128 -> byteArrayOf(size.toByte())
            size < 256 -> byteArrayOf(0x81.toByte(), size.toByte())
            else -> byteArrayOf(0x82.toByte(), (size shr 8).toByte(), size.toByte())
        }
        return byteArrayOf(tag.toByte()) + length + body
    }

    fun hex(text: String) = ByteArray(text.length / 2) { text.substring(2 * it, 2 * it + 2).toInt(16).toByte() }
}

/** Zertifikatsanfrage (PKCS#10) von Hand – Android bringt dafür nichts mit. Der Name bleibt leer: Ihn bestimmt der Server. */
object Pkcs10 {
    fun pem(key: PublicKey, sign: (ByteArray) -> ByteArray): String {
        val info = Der.node(0x30, Der.node(0x02, byteArrayOf(0)), Der.node(0x30), key.encoded, Der.node(0xA0))
        val ecdsaWithSha256 = Der.node(0x30, Der.node(0x06, Der.hex("2A8648CE3D040302")))
        val request = Der.node(0x30, info, ecdsaWithSha256, Der.node(0x03, byteArrayOf(0), sign(info)))
        return "-----BEGIN CERTIFICATE REQUEST-----\n" + Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(request) +
            "\n-----END CERTIFICATE REQUEST-----\n"
    }
}
