/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Wifi.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.14.30.00
 * Beschreibung: WLANs aus der Verwaltung: Kennwort, WPA3 und Anmeldung mit Benutzername oder Zertifikat.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiEnterpriseConfig
import android.net.wifi.WifiManager
import android.os.Build
import org.json.JSONObject

@Suppress("DEPRECATION")            // Für verwaltete Geräte bleibt dieser Weg ausdrücklich bestehen.
class Wifi(private val context: Context, private val store: Store, private val applied: JSONObject,
           private val part: (String, () -> Unit) -> Unit) {
    private val manager = context.applicationContext.getSystemService(WifiManager::class.java)
    private val known = applied.optJSONObject("wifi") ?: JSONObject()

    @SuppressLint("MissingPermission")
    fun apply(policy: JSONObject) {
        val wanted = policy.optJSONArray("wifi").objects()
        val ids = wanted.map { it.getString("id") }.toSet()
        for (id in known.keyList()) if (id !in ids) {
            runCatching { manager.removeNetwork(known.getJSONObject(id).getInt("network")) }
            known.remove(id)
        }
        for (entry in wanted) part("wifi:${entry.getString("id")}") { set(entry) }
        applied.put("wifi", known)
    }

    private fun set(entry: JSONObject) {
        val id = entry.getString("id")
        val alias = entry.optJSONObject("eap")?.optString("cert").orEmpty()
            .let { if (it.isEmpty()) "" else Certs.alias(applied, it) ?: throw Problem("Das Zertifikat dafür fehlt noch") }
        val mark = Api.hex(java.security.MessageDigest.getInstance("SHA-256").digest((entry.toString() + alias).toByteArray()))
        val before = known.optJSONObject(id)
        if (before != null && before.optString("mark") == mark) return
        val config = configuration(entry, alias)
        if (before != null) runCatching { manager.removeNetwork(before.getInt("network")) }
        val network = if (Build.VERSION.SDK_INT >= 31) {
            val result = manager.addNetworkPrivileged(config)
            if (result.statusCode != WifiManager.AddNetworkResult.STATUS_SUCCESS) throw Problem("WLAN abgelehnt (Fehler ${result.statusCode})")
            result.networkId
        } else manager.addNetwork(config)
        if (network < 0) throw Problem("Das Gerät nimmt dieses WLAN nicht an")
        manager.enableNetwork(network, false)
        known.put(id, JSONObject().put("network", network).put("mark", mark))
    }

    private fun configuration(entry: JSONObject, alias: String) = WifiConfiguration().apply {
        SSID = "\"${entry.getString("ssid")}\""
        hiddenSSID = entry.optBoolean("hidden")
        val kind = entry.getString("security")
        if (Build.VERSION.SDK_INT >= 31) setSecurityParams(when (kind) {
            "none" -> WifiConfiguration.SECURITY_TYPE_OPEN
            "wpa3" -> WifiConfiguration.SECURITY_TYPE_SAE
            "eap" -> WifiConfiguration.SECURITY_TYPE_EAP
            else -> WifiConfiguration.SECURITY_TYPE_PSK
        }) else when (kind) {
            "none" -> allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
            "wpa3" -> throw Problem("Nur WPA3 braucht Android 12")
            "eap" -> {
                allowedKeyManagement.set(WifiConfiguration.KeyMgmt.WPA_EAP)
                allowedKeyManagement.set(WifiConfiguration.KeyMgmt.IEEE8021X)
            }
            else -> allowedKeyManagement.set(WifiConfiguration.KeyMgmt.WPA_PSK)
        }
        if (entry.has("password")) preSharedKey = "\"${entry.getString("password")}\""
        entry.optJSONObject("eap")?.let { enterpriseConfig = enterprise(it, alias) }
        if (Build.VERSION.SDK_INT >= 33 && !entry.optBoolean("random_mac", true))
            macRandomizationSetting = WifiConfiguration.RANDOMIZATION_NONE
    }

    private fun enterprise(values: JSONObject, alias: String) = WifiEnterpriseConfig().apply {
        eapMethod = when (values.optString("method")) {
            "tls" -> WifiEnterpriseConfig.Eap.TLS
            "ttls" -> WifiEnterpriseConfig.Eap.TTLS
            else -> WifiEnterpriseConfig.Eap.PEAP
        }
        if (eapMethod != WifiEnterpriseConfig.Eap.TLS) phase2Method = when (values.optString("phase2")) {
            "pap" -> WifiEnterpriseConfig.Phase2.PAP
            "gtc" -> WifiEnterpriseConfig.Phase2.GTC
            else -> WifiEnterpriseConfig.Phase2.MSCHAPV2
        }
        identity = values.optString("identity")
        anonymousIdentity = values.optString("anonymous")
        if (values.has("password")) password = values.getString("password")
        // Ohne Namen des Servers könnte sich jeder als dieses WLAN ausgeben.
        if (values.optString("domain").isNotEmpty()) domainSuffixMatch = values.getString("domain")
        if (values.has("ca")) caCertificate = Api.certificate(values.getString("ca"))
        if (alias.isEmpty()) return@apply
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val software = Certs.softwareKey(store, alias)
        if (software != null) setClientKeyEntryWithCertificateChain(software.first, software.second.toTypedArray())
        else if (Build.VERSION.SDK_INT >= 31) {
            if (!dpm.isKeyPairGrantedToWifiAuth(alias)) dpm.grantKeyPairToWifiAuth(alias)
            setClientKeyPairAlias(alias)
        }
    }
}
