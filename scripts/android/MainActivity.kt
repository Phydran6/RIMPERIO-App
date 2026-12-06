// ---------------------------------------------------------------------------
// Datei:        scripts/android/MainActivity.kt  (Vorlage)
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.06.12.00.00
//
// Beschreibung: MainActivity der Android-App. scripts/setup_platforms.sh
//               kopiert diese Vorlage nach android/app/src/main/kotlin/…
//               (dort nicht von Hand ändern — beim nächsten Lauf weg).
//
//               * FlutterFragmentActivity: local_auth zeigt den
//                 Biometrie-Dialog als Fragment.
//               * Kanal "de.phytech.rimperio/updater": App-Update aus dem
//                 GitHub-Release. Download, Prüfsumme (SHA-256 aus dem
//                 Release) und Übergabe an den PackageInstaller macht
//                 AppUpdater.kt – im System, also auch bei geschlossener App.
//                 Android spielt nur ein, was mit demselben Schlüssel
//                 signiert ist wie die installierte App.
//               * Kanal "de.phytech.rimperio/links": Rückweg der
//                 Microsoft-Anmeldung, wenn flutter_web_auth_2 ihn nicht mehr
//                 angenommen hat (SsoCallbackActivity.kt).
//
//               * Kanal "de.phytech.rimperio/tunnel": Vordergrunddienst
//                 für den RDP-Tunnel ein/aus (TunnelService.kt) und
//                 rdp://-Adresse an die RDP-App („openRdp“).
//
//               Die Berechtigung REQUEST_INSTALL_PACKAGES kommt nur in die
//               APK (scripts/self_update_permission.sh) — das Play-Store-
//               Bundle hat sie nicht, dort meldet "info" declared=false und
//               die App bietet kein Selbst-Update an.
// ---------------------------------------------------------------------------
package __PACKAGE__

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var updater: MethodChannel? = null
    private var tunnel: MethodChannel? = null
    private var links: MethodChannel? = null
    private var pendingSsoLink: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        updater = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success(
                    mapOf(
                        "cacheDir" to cacheDir.absolutePath,
                        "declared" to declaresInstallPermission(),
                        "canInstall" to canInstall(),
                        "sdk" to Build.VERSION.SDK_INT,
                        "abis" to Build.SUPPORTED_ABIS.toList(),
                        // Neuer Ablauf: Download/Installation ohne offene App.
                        "background" to true,
                    )
                )
                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(null)
                }
                // Download und Installation laufen im System weiter, auch wenn
                // die App geschlossen wird (AppUpdater.kt).
                "start" -> {
                    val url = call.argument<String>("url")
                    if (url == null) {
                        result.error("args", "Adresse fehlt", null)
                    } else {
                        try {
                            AppUpdater.start(
                                applicationContext, url, call.argument<String>("sha256"),
                                call.argument<String>("version"),
                                (call.argument<Number>("size") ?: 0).toLong(),
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("start", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
                "progress" -> result.success(AppUpdater.progress(applicationContext))
                "cancel" -> {
                    AppUpdater.cancel(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        AppUpdater.listener = { st -> updater?.invokeMethod("status", st) }

        val linkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LINKS_CHANNEL)
        links = linkChannel
        linkChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Beim Start: kam die App über den Rückweg der Anmeldung?
                "initial" -> {
                    result.success(pendingSsoLink)
                    pendingSsoLink = null
                }
                else -> result.notImplemented()
            }
        }

        val tunnelChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TUNNEL_CHANNEL)
        tunnel = tunnelChannel
        tunnelChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        TunnelService.start(this, call.argument<String>("title"), call.argument<String>("text"))
                        result.success(null)
                    }
                    "stop" -> {
                        TunnelService.stop(this)
                        result.success(null)
                    }
                    // rdp://full%20address=s:127.0.0.1:13389 – unverändert an die
                    // RDP-App (Dart kann diese Form nicht als Uri lesen).
                    "openRdp" -> {
                        val raw = call.argument<String>("uri")
                        if (raw == null || !raw.startsWith("rdp://")) {
                            result.error("args", "rdp://-Adresse fehlt", null)
                        } else {
                            try {
                                startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse(raw)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                                result.success(true)
                            } catch (e: ActivityNotFoundException) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("tunnel", e.message ?: e.javaClass.simpleName, null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updater?.setMethodCallHandler(null)
        updater = null
        tunnel?.setMethodCallHandler(null)
        tunnel = null
        links?.setMethodCallHandler(null)
        links = null
        AppUpdater.listener = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun declaresInstallPermission(): Boolean = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(
                packageName, PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong())
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, PackageManager.GET_PERMISSIONS)
        }
        info.requestedPermissions?.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES) == true
    } catch (e: Exception) {
        false
    }

    /** Darf RIMPERIO Apps installieren („Unbekannte Apps installieren“)? */
    private fun canInstall(): Boolean =
        declaresInstallPermission() &&
            (Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())

    private fun openInstallSettings() {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
        } else {
            @Suppress("DEPRECATION")
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        }
    }

    override fun onResume() {
        super.onResume()
        AppUpdater.onResume(this)
    }

    override fun onPause() {
        if (AppUpdater.foreground?.get() === this) AppUpdater.foreground = null
        super.onPause()
    }

    override fun onDestroy() {
        if (AppUpdater.foreground?.get() === this) AppUpdater.foreground = null
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Beim Start läuft der Dart-Teil noch nicht: die Adresse holt er mit
        // "initial" ab, sobald er bereit ist.
        if (savedInstanceState == null && intent?.action == ACTION_SSO) {
            pendingSsoLink = intent.dataString
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Rückweg der Microsoft-Anmeldung, den flutter_web_auth_2 nicht mehr
        // annahm – an die laufende App.
        if (intent.action == ACTION_SSO) {
            val url = intent.dataString ?: return
            val ch = links
            if (ch != null) ch.invokeMethod("sso", url) else pendingSsoLink = url
        }
    }

    companion object {
        private const val CHANNEL = "de.phytech.rimperio/updater"
        private const val TUNNEL_CHANNEL = "de.phytech.rimperio/tunnel"
        private const val LINKS_CHANNEL = "de.phytech.rimperio/links"
        const val ACTION_SSO = "de.phytech.rimperio.SSO_CALLBACK"
    }
}
