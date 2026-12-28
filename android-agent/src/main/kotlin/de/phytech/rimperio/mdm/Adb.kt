/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Adb.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.19.00.00
 * Beschreibung: Spricht mit der Debug-Schnittstelle des eigenen Handys („Debugging über WLAN“): koppeln, verbinden, Befehl ausführen.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.annotation.TargetApi
import android.net.ssl.SSLSockets
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.io.OutputStream
import java.math.BigInteger
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.Principal
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.interfaces.RSAPrivateCrtKey
import java.security.interfaces.RSAPublicKey
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.RSAPublicKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509ExtendedKeyManager
import javax.net.ssl.X509TrustManager

/** Schlüssel, mit dem sich die App beim eigenen Handy ausweist. Lebt nur, solange die Freischaltung läuft. */
class AdbKey(private val private: PrivateKey, private val public: RSAPublicKey) {
    /** So speichert ihn die App, falls Android sie zwischendurch beendet. */
    val text: String get() = Base64.getEncoder().encodeToString(private.encoded)

    /** Schreibweise von adb: Zahlen rückwärts, dazu zwei vorberechnete Werte, dann Base64 und ein Name. */
    fun peer(name: String): ByteArray {
        val n = public.modulus
        val word = BigInteger.ONE.shiftLeft(32)
        val raw = ByteBuffer.allocate(524).order(ByteOrder.LITTLE_ENDIAN).putInt(64).putInt(word.subtract(n.mod(word).modInverse(word)).toInt())
            .put(little(n, 256)).put(little(BigInteger.ONE.shiftLeft(4096).mod(n), 256)).putInt(public.publicExponent.toInt()).array()
        return "${Base64.getEncoder().encodeToString(raw)} $name\u0000".toByteArray()
    }

    fun socket(line: Socket, port: Int): SSLSocket = (context.socketFactory.createSocket(line, HOST, port, true) as SSLSocket).apply { useClientMode = true }

    private val certificate: X509Certificate by lazy {
        val sha256WithRsa = Der.node(0x30, Der.node(0x06, Der.hex("2A864886F70D01010B")), Der.node(0x05))
        val name = Der.node(0x30, Der.node(0x31, Der.node(0x30, Der.node(0x06, Der.hex("550403")), Der.node(0x0C, "RIMPERIO".toByteArray()))))
        val valid = Der.node(0x30, Der.node(0x17, "200101000000Z".toByteArray()), Der.node(0x17, "491231235959Z".toByteArray()))
        val body = Der.node(0x30, Der.node(0xA0, Der.node(0x02, byteArrayOf(2))), Der.node(0x02, byteArrayOf(1)), sha256WithRsa, name, valid, name, public.encoded)
        val sign = Signature.getInstance("SHA256withRSA").run { initSign(private); update(body); sign() }
        val raw = Der.node(0x30, body, sha256WithRsa, Der.node(0x03, byteArrayOf(0), sign))
        CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(raw)) as X509Certificate
    }

    private val context: SSLContext by lazy { SSLContext.getInstance("TLSv1.3").apply { init(arrayOf(mine), arrayOf(own), SecureRandom()) } }

    private val mine = object : X509ExtendedKeyManager() {
        override fun chooseClientAlias(types: Array<out String>?, issuers: Array<out Principal>?, socket: Socket?) = ALIAS
        override fun chooseEngineClientAlias(types: Array<out String>?, issuers: Array<out Principal>?, engine: SSLEngine?) = ALIAS
        override fun getClientAliases(type: String?, issuers: Array<out Principal>?) = arrayOf(ALIAS)
        override fun getCertificateChain(alias: String?) = arrayOf(certificate)
        override fun getPrivateKey(alias: String?) = private
        override fun getServerAliases(type: String?, issuers: Array<out Principal>?): Array<String>? = null
        override fun chooseServerAlias(type: String?, issuers: Array<out Principal>?, socket: Socket?): String? = null
    }

    /** Die Gegenstelle ist dieses Handy selbst (nur [HOST], siehe [Adb.dial]); ihr Zertifikat ist selbst ausgestellt. Ausgewiesen wird sie durch den Code. */
    @SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
    private val own = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, type: String?) = Unit
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, type: String?) = Unit
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    companion object {
        const val HOST = "127.0.0.1"
        private const val ALIAS = "adb"

        fun create(): AdbKey = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair().let { AdbKey(it.private, it.public as RSAPublicKey) }

        fun load(text: String): AdbKey {
            val factory = KeyFactory.getInstance("RSA")
            val key = factory.generatePrivate(PKCS8EncodedKeySpec(Base64.getDecoder().decode(text))) as RSAPrivateCrtKey
            return AdbKey(key, factory.generatePublic(RSAPublicKeySpec(key.modulus, key.publicExponent)) as RSAPublicKey)
        }

        fun little(value: BigInteger, size: Int): ByteArray = ByteArray(size).also { out -> value.toByteArray().reversedArray().let { it.copyInto(out, 0, 0, minOf(size, it.size)) } }
    }
}

/** Koppeln mit dem sechsstelligen Code, den Android unter „Gerät über einen Kopplungscode koppeln“ zeigt. */
@TargetApi(31)
object Pairing {
    private const val INFO = 8192

    /** Wirft [Problem], wenn der Code nicht stimmt, und [IOException], wenn dort niemand (oder etwas anderes) antwortet. */
    fun pair(port: Int, code: String, key: AdbKey, patience: Int = 20_000) = Adb.dial(port, patience).use { line ->
        key.socket(line, port).use { safe ->
            safe.startHandshake()
            val material = SSLSockets.exportKeyingMaterial(safe, "adb-label\u0000", null, 64) ?: throw IOException("Kein Schlüsselmaterial")
            talk(DataInputStream(safe.inputStream), safe.outputStream, code, material, key)
        }
    }

    /** Beide Seiten beweisen sich mit [Spake2], dass sie den Code kennen; dann tauschen sie verschlüsselt ihre Schlüssel aus. */
    fun talk(input: DataInputStream, output: OutputStream, code: String, material: ByteArray, key: AdbKey) {
        val side = Spake2(true, "adb pair client\u0000".toByteArray(), "adb pair server\u0000".toByteArray(), code.toByteArray() + material)
        send(output, 0, side.message)
        val shared = side.finish(receive(input, 0))
        val secret = SecretKeySpec(hkdf(shared, "adb pairing_auth aes-128-gcm key".toByteArray()), "AES")
        val mine = ByteArray(INFO).also { key.peer("rimperio@handy").copyInto(it, 1) }           // erstes Byte 0: öffentlicher RSA-Schlüssel
        send(output, 1, crypt(Cipher.ENCRYPT_MODE, secret, mine))
        val answer = try { receive(input, 1) } catch (_: IOException) { throw Problem(WRONG) }     // Android legt bei einem falschen Code einfach auf
        runCatching { crypt(Cipher.DECRYPT_MODE, secret, answer) }.getOrElse { throw Problem(WRONG) }
    }

    private const val WRONG = "Der Code stimmt nicht. Bitte noch einmal ansehen."

    /** Jede Richtung verschlüsselt genau eine Nachricht, der Zähler steht also auf null. */
    private fun crypt(mode: Int, secret: SecretKeySpec, data: ByteArray): ByteArray =
        Cipher.getInstance("AES/GCM/NoPadding").run { init(mode, secret, GCMParameterSpec(128, ByteArray(12))); doFinal(data) }

    private fun send(output: OutputStream, kind: Int, data: ByteArray) {
        output.write(ByteBuffer.allocate(6 + data.size).put(1).put(kind.toByte()).putInt(data.size).put(data).array())
        output.flush()
    }

    private fun receive(input: DataInputStream, kind: Int): ByteArray {
        val version = input.readUnsignedByte()
        val found = input.readUnsignedByte()
        val size = input.readInt()
        if (version != 1 || found != kind || size !in 1..2 * INFO) throw IOException("Unerwartete Antwort beim Koppeln")
        return ByteArray(size).also { input.readFully(it) }
    }

    fun hkdf(secret: ByteArray, info: ByteArray): ByteArray {
        fun mac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }
        return mac(mac(ByteArray(32), secret), info + 1).copyOf(16)
    }
}

/** Eine Verbindung zur Shell des eigenen Handys. */
@TargetApi(31)
class Adb private constructor(private val safe: SSLSocket) : Closeable {
    private val input = DataInputStream(safe.inputStream)
    private val output = safe.outputStream
    private var streams = 0

    /** Ausgabe eines Befehls; wirft [Problem] mit der Ausgabe, wenn er scheitert. */
    fun run(command: String): String {
        val (code, text) = attempt(command)
        if (code != 0) throw Problem(text.ifEmpty { "Fehler $code" })
        return text
    }

    fun attempt(command: String): Pair<Int, String> {
        val id = ++streams
        send(output, OPEN, id, 0, "shell:$command 2>&1; echo; echo \"$MARK$?\"\u0000".toByteArray())
        val out = ByteArrayOutputStream()
        while (true) {
            val packet = receive(input)
            if (packet.second != id) continue                       // Reste des vorigen Befehls
            when (packet.command) {
                WRITE -> { out.write(packet.data); send(output, OKAY, id, packet.first) }
                CLOSE -> { send(output, CLOSE, id, packet.first); break }
            }
        }
        val text = out.toString("UTF-8")
        return (text.substringAfterLast(MARK, "").trim().toIntOrNull() ?: -1) to text.substringBeforeLast(MARK).trim()
    }

    override fun close() { runCatching { safe.close() } }

    class Packet(val command: Int, val first: Int, val second: Int, val data: ByteArray)

    companion object {
        private const val MARK = "@rimperio:"
        const val CONNECT = 0x4e584e43
        const val TLS = 0x534c5453
        const val OPEN = 0x4e45504f
        const val OKAY = 0x59414b4f
        const val WRITE = 0x45545257
        const val CLOSE = 0x45534c43
        private const val VERSION = 0x01000001
        private const val MOST = 1024 * 1024

        /** Nur zum eigenen Handy, nie ins Netz. */
        fun dial(port: Int, patience: Int): Socket = Socket().apply {
            tcpNoDelay = true
            connect(InetSocketAddress(InetAddress.getByName(AdbKey.HOST), port), 5_000)
            soTimeout = patience
        }

        /** Wirft [IOException], wenn dort niemand antwortet oder das Handy den Schlüssel nicht kennt. */
        fun connect(port: Int, key: AdbKey, patience: Int = 20_000): Adb {
            val line = dial(port, patience)
            try {
                val input = DataInputStream(line.getInputStream())
                send(line.getOutputStream(), CONNECT, VERSION, MOST, "host::features=cmd\u0000".toByteArray())
                if (receive(input).command != TLS) throw IOException("Dort antwortet kein Debugging über WLAN")
                send(line.getOutputStream(), TLS, 0x01000000, 0)
                val safe = key.socket(line, port)
                safe.startHandshake()
                val adb = Adb(safe)
                if (receive(adb.input).command != CONNECT) throw IOException("Das Handy kennt den Schlüssel nicht")
                line.soTimeout = 90_000                 // mancher Befehl braucht seine Zeit
                return adb
            } catch (error: IOException) {
                runCatching { line.close() }
                throw error
            }
        }

        fun send(output: OutputStream, command: Int, first: Int, second: Int, data: ByteArray = ByteArray(0)) {
            output.write(ByteBuffer.allocate(24 + data.size).order(ByteOrder.LITTLE_ENDIAN).putInt(command).putInt(first).putInt(second).putInt(data.size)
                .putInt(data.sumOf { it.toInt() and 0xff }).putInt(command.inv()).put(data).array())
            output.flush()
        }

        fun receive(input: DataInputStream): Packet {
            val head = ByteBuffer.wrap(ByteArray(24).also { input.readFully(it) }).order(ByteOrder.LITTLE_ENDIAN)
            val command = head.getInt()
            val first = head.getInt()
            val second = head.getInt()
            val size = head.getInt()
            head.getInt()
            if (head.getInt() != command.inv() || size !in 0..MOST) throw IOException("Unerwartete Antwort der Debug-Schnittstelle")
            return Packet(command, first, second, ByteArray(size).also { input.readFully(it) })
        }
    }
}

/**
 * Passwort-Abgleich nach SPAKE2, so wie BoringSSL ihn rechnet (spake25519.c): Beide Seiten beweisen, dass sie denselben Code kennen,
 * ohne ihn zu verraten. Android verlangt genau diese Fassung samt ihren Eigenheiten.
 */
class Spake2(private val alice: Boolean, private val mine: ByteArray, private val theirs: ByteArray, password: ByteArray, random: ByteArray? = null) {
    private val hash = MessageDigest.getInstance("SHA-512").digest(password)
    private val scalar = number(random ?: ByteArray(64).also { SecureRandom().nextBytes(it) }).mod(L).shiftLeft(3)
    /** Vielfaches von acht, ohne den Rest zu ändern. */
    private val word = (0..2).fold(number(hash).mod(L)) { value, bit -> if (value.testBit(bit)) value + L.shiftLeft(bit) else value }

    val message: ByteArray = encode(add(times(BASE, scalar), times(if (alice) M else N, word)))

    fun finish(their: ByteArray): ByteArray {
        val mask = times(if (alice) N else M, word)
        val shared = encode(times(add(decode(their) ?: throw IOException("Ungültige Antwort beim Koppeln"), Point((P - mask.x).mod(P), mask.y)), scalar))
        val digest = MessageDigest.getInstance("SHA-512")
        val (a, b) = if (alice) mine to theirs else theirs to mine
        val (x, y) = if (alice) message to their else their to message
        for (part in listOf(a, b, x, y, shared, hash)) {
            digest.update(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(part.size.toLong()).array())
            digest.update(part)
        }
        return digest.digest()
    }

    /** Punkt auf Edwards25519. */
    class Point(val x: BigInteger, val y: BigInteger)

    private companion object {
        val ONE: BigInteger = BigInteger.ONE
        val P: BigInteger = ONE.shiftLeft(255) - BigInteger.valueOf(19)
        val L: BigInteger = ONE.shiftLeft(252) + BigInteger("27742317777372353535851937790883648493")
        val D: BigInteger = (BigInteger.valueOf(-121665) * BigInteger.valueOf(121666).modInverse(P)).mod(P)
        val ROOT: BigInteger = BigInteger.valueOf(2).modPow((P - ONE).shiftRight(2), P)

        fun number(raw: ByteArray) = BigInteger(1, raw.reversedArray())

        fun decode(raw: ByteArray): Point? {
            val value = number(raw)
            val y = value.clearBit(255)
            val square = ((y * y - ONE) * (D * y * y + ONE).modInverse(P)).mod(P)
            var x = square.modPow((P + BigInteger.valueOf(3)).shiftRight(3), P)
            if ((x * x - square).mod(P).signum() != 0) x = (x * ROOT).mod(P)
            if (raw.size != 32 || (x * x - square).mod(P).signum() != 0) return null
            return Point(if (x.testBit(0) == value.testBit(255)) x else P - x, y)
        }

        fun encode(point: Point) = AdbKey.little(if (point.x.testBit(0)) point.y.setBit(255) else point.y, 32)

        fun add(a: Point, b: Point): Point {
            val k = (D * a.x * b.x * a.y * b.y).mod(P)
            return Point(((a.x * b.y + b.x * a.y) * (ONE + k).modInverse(P)).mod(P), ((a.y * b.y + a.x * b.x) * (ONE - k).mod(P).modInverse(P)).mod(P))
        }

        fun times(point: Point, factor: BigInteger): Point {
            var out = Point(BigInteger.ZERO, ONE)
            for (bit in factor.bitLength() - 1 downTo 0) {
                out = add(out, out)
                if (factor.testBit(bit)) out = add(out, point)
            }
            return out
        }

        val BASE = decode(Der.hex("5866666666666666666666666666666666666666666666666666666666666666"))!!
        val M = decode(Der.hex("5ada7e4bf6ddd9adb6626d32131c6b5c51a1e347a3478f53cfcf441b88eed12e"))!!
        val N = decode(Der.hex("10e3df0ae37d8e7a99b5fe74b44672103dbddcbd06af680d71329a11693bc778"))!!
    }
}
