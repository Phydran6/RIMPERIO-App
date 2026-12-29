#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Datei:        scripts/setup_platforms.sh
# Projekt:      RIMPERIO-App
# Autor:        Phydran6
# Version:      2026.12.29.19.40.00
#
# Beschreibung: Erzeugt die Plattform-Ordner (android/, ios/) und richtet sie
#               für RIMPERIO ein: App-Name, Berechtigungen (Internet, Kamera
#               für den QR-Code, Benachrichtigungen, Biometrie),
#               MainActivity (FragmentActivity für local_auth, App-Update),
#               Vordergrunddienst für den RDP-Tunnel (TunnelService),
#               Selbst-Update (Berechtigung, AppUpdater mit Empfängern –
#               abschaltbar), gleicher Versionscode für Teil-APKs je
#               Prozessortyp, Desugaring für flutter_local_notifications,
#               Rückweg der Microsoft-Anmeldung (SsoCallbackActivity,
#               de.phytech.rimperio://), keine Android-Sicherung der
#               App-Daten (Token, Zugangsdaten), App-Symbol. Läuft lokal (Linux,
#               macOS, Git Bash unter Windows) und in der CI gleich.
#               Mehrfach ausführbar.
#
# Aufruf:       bash scripts/setup_platforms.sh
#               RIMPERIO_CLEARTEXT=1 bash scripts/setup_platforms.sh
#                 → erlaubt zusätzlich unverschlüsseltes http:// (Android und
#                   iOS), z. B. für einen Server im LAN ohne HTTPS. Die App
#                   warnt dann trotzdem bei jeder http-Verbindung.
#               RIMPERIO_SELF_UPDATE=0 bash scripts/setup_platforms.sh
#                 → ohne Selbst-Update (REQUEST_INSTALL_PACKAGES) — für ein
#                   Bundle, das in den Play Store geht. Vorgabe: an.
# ---------------------------------------------------------------------------
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="MGMT RIMPERIO"

# sed -i ist unter GNU und BSD/macOS verschieden — so geht es auf beiden.
sedi() { sed -i.bak "$@" && rm -f "${@: -1}.bak"; }

echo "==> Plattform-Ordner erzeugen (bestehende Dateien bleiben unangetastet)"
flutter create --org de.phytech --project-name rimperio_app \
  --platforms android,ios .

# flutter create legt einen Beispieltest an, falls keiner da ist; unser Test
# liegt unter test/widget_test.dart und wird deshalb nicht überschrieben.

echo "==> Abhängigkeiten holen"
flutter pub get

# --- Android ---------------------------------------------------------------
MANIFEST="android/app/src/main/AndroidManifest.xml"
GRADLE="android/app/build.gradle.kts"

echo "==> Android: App-Name '${APP_NAME}'"
sedi "s/android:label=\"[^\"]*\"/android:label=\"${APP_NAME}\"/" "$MANIFEST"

# Die Vorlage erlaubt Internet nur in den debug/profile-Manifesten — eine
# Release-APK könnte den Server sonst gar nicht erreichen. Kamera (QR-Code),
# Benachrichtigungen (Android 13+) und Biometrie bringen die Plugins zwar
# meist selbst mit; ausdrücklich steht es hier trotzdem.
# FOREGROUND_SERVICE(_SPECIAL_USE): RDP-Tunnel bleibt wach, während die
# RDP-App vorne ist (scripts/android/TunnelService.kt).
for perm in INTERNET CAMERA POST_NOTIFICATIONS USE_BIOMETRIC RECEIVE_BOOT_COMPLETED \
            FOREGROUND_SERVICE FOREGROUND_SERVICE_SPECIAL_USE; do
  if ! grep -q "android.permission.${perm}\"" "$MANIFEST"; then
    echo "==> Android: Berechtigung ${perm}"
    sedi "s#<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\">#&\\
    <uses-permission android:name=\"android.permission.${perm}\"/>#" "$MANIFEST"
  fi
done
if ! grep -q 'android.hardware.camera' "$MANIFEST"; then
  # Kamera ist kein Muss — ohne geht die Anmeldung per Passwort.
  sedi 's#<manifest xmlns:android="http://schemas.android.com/apk/res/android">#&\
    <uses-feature android:name="android.hardware.camera" android:required="false"/>#' "$MANIFEST"
fi

# Android 11+: Apps, die die App öffnen will, müssen angekündigt sein – hier
# die RDP-App (rdp://) für den Fernzugriff auf Windows-Rechner.
if ! grep -q 'android:scheme="rdp"' "$MANIFEST"; then
  echo "==> Android: RDP-Apps sichtbar machen (queries)"
  sedi 's#</manifest>#    <queries>\
        <intent>\
            <action android:name="android.intent.action.VIEW"/>\
            <data android:scheme="rdp"/>\
        </intent>\
    </queries>\
</manifest>#' "$MANIFEST"
fi

# Single Sign-on (Microsoft 365): der Server schickt nach der Anmeldung im
# Browser zurück an de.phytech.rimperio://sso. Das nimmt unsere
# SsoCallbackActivity entgegen (scripts/android/SsoCallbackActivity.kt): sie
# gibt die Adresse an flutter_web_auth_2 und – falls dort niemand mehr wartet –
# an die App selbst. Schema wie SsoLogin.callbackScheme (lib/core/sso_login.dart)
# und APP_CALLBACK im Server (routes/sso.py).
# iOS braucht nichts: ASWebAuthenticationSession fängt das Schema selbst ab.
if grep -q 'flutter_web_auth_2.CallbackActivity' "$MANIFEST"; then
  # Ältere Einrichtung: die CallbackActivity des Plugins ersetzen – zwei
  # Activities mit demselben Schema ergäben eine Auswahl-Rückfrage.
  echo "==> Android: CallbackActivity des Plugins durch SsoCallbackActivity ersetzen"
  perl -0pi -e 's#\s*<activity\s+android:name="com\.linusu\.flutter_web_auth_2\.CallbackActivity".*?</activity>##s' "$MANIFEST"
fi
if ! grep -q 'android:name=".SsoCallbackActivity"' "$MANIFEST"; then
  echo "==> Android: Rückweg der Microsoft-Anmeldung (de.phytech.rimperio://)"
  sedi 's#</application>#    <activity\
            android:name=".SsoCallbackActivity"\
            android:exported="true"\
            android:noHistory="true"\
            android:excludeFromRecents="true"\
            android:taskAffinity=""\
            android:theme="@android:style/Theme.Translucent.NoTitleBar">\
            <intent-filter android:label="MGMT RIMPERIO">\
                <action android:name="android.intent.action.VIEW"/>\
                <category android:name="android.intent.category.DEFAULT"/>\
                <category android:name="android.intent.category.BROWSABLE"/>\
                <data android:scheme="de.phytech.rimperio"/>\
            </intent-filter>\
        </activity>\
    </application>#' "$MANIFEST"
fi

if [ "${RIMPERIO_CLEARTEXT:-0}" = "1" ] && ! grep -q 'usesCleartextTraffic' "$MANIFEST"; then
  echo "==> Android: unverschlüsseltes HTTP erlaubt (RIMPERIO_CLEARTEXT=1)"
  sedi 's#<application#<application android:usesCleartextTraffic="true"#' "$MANIFEST"
fi

# Keine Android-Sicherung der App-Daten: dort liegen Sitzungs-Token,
# Geräteschlüssel und (bei Biometrie-Anmeldung) die Zugangsdaten. Weder in die
# Google-Cloud-Sicherung noch per Geräteumzug (Android 12+: dataExtractionRules)
# – auf einem anderen Gerät wären sie ohnehin nicht entschlüsselbar
# (Schlüssel im Keystore dieses Geräts), und die App käme dort mit einer
# kaputten Ablage hoch.
RULES="android/app/src/main/res/xml/data_extraction_rules.xml"
if [ ! -f "$RULES" ]; then
  echo "==> Android: App-Daten von Sicherung und Geräteumzug ausnehmen"
  mkdir -p "$(dirname "$RULES")"
  cat > "$RULES" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<!-- Von scripts/setup_platforms.sh angelegt: nichts sichern, nichts umziehen. -->
<data-extraction-rules>
    <cloud-backup>
        <exclude domain="root"/>
        <exclude domain="file"/>
        <exclude domain="database"/>
        <exclude domain="sharedpref"/>
        <exclude domain="external"/>
    </cloud-backup>
    <device-transfer>
        <exclude domain="root"/>
        <exclude domain="file"/>
        <exclude domain="database"/>
        <exclude domain="sharedpref"/>
        <exclude domain="external"/>
    </device-transfer>
</data-extraction-rules>
XML
fi
if ! grep -q 'android:allowBackup' "$MANIFEST"; then
  sedi 's#<application#<application android:allowBackup="false" android:dataExtractionRules="@xml/data_extraction_rules"#' "$MANIFEST"
fi

# MainActivity kommt aus der Vorlage scripts/android/MainActivity.kt:
# FlutterFragmentActivity (local_auth zeigt den Biometrie-Dialog als Fragment)
# und der Kanal für das App-Update (Prüfsumme, PackageInstaller).
MAIN_ACTIVITY="$(find android/app/src/main -name 'MainActivity.kt' | head -1)"
if [ -n "$MAIN_ACTIVITY" ]; then
  echo "==> Android: MainActivity aus der Vorlage (Biometrie, App-Update)"
  PKG="$(sed -n 's/^package[[:space:]]*\([A-Za-z0-9_.]*\).*/\1/p' "$MAIN_ACTIVITY" | head -1)"
  sed "s/__PACKAGE__/${PKG:-de.phytech.rimperio_app}/" scripts/android/MainActivity.kt > "$MAIN_ACTIVITY"
  # Weitere Klassen im gleichen Paket wie die MainActivity:
  #   TunnelService       – RDP-Tunnel im Hintergrund
  #   AppUpdater          – App-Update, das auch bei geschlossener App fertig wird
  #   SsoCallbackActivity – Rückweg der Microsoft-Anmeldung
  for cls in TunnelService AppUpdater SsoCallbackActivity; do
    echo "==> Android: ${cls}"
    sed "s/__PACKAGE__/${PKG:-de.phytech.rimperio_app}/" "scripts/android/${cls}.kt" \
      > "$(dirname "$MAIN_ACTIVITY")/${cls}.kt"
  done
fi

# Dienst ins Manifest (Android 14+: Art "specialUse" mit Begründung).
if ! grep -q 'android:name=".TunnelService"' "$MANIFEST"; then
  echo "==> Android: TunnelService im Manifest"
  sedi 's#</application>#    <service\
            android:name=".TunnelService"\
            android:exported="false"\
            android:foregroundServiceType="specialUse">\
            <property\
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"\
                android:value="Leitet eine vom Nutzer gestartete RDP-Verbindung der Remote-Desktop-App über 127.0.0.1 durch einen verschlüsselten Tunnel zum verwalteten Windows-Rechner weiter."/>\
        </service>\
    </application>#' "$MANIFEST"
fi

# Selbst-Update aus dem GitHub-Release: nur mit REQUEST_INSTALL_PACKAGES.
# Für ein Play-Store-Bundle aus: RIMPERIO_SELF_UPDATE=0
if [ "${RIMPERIO_SELF_UPDATE:-1}" = "0" ]; then
  bash scripts/self_update_permission.sh off
else
  bash scripts/self_update_permission.sh on
fi

# Kleinere APKs je Prozessortyp (flutter build apk --split-per-abi, siehe
# .github/workflows/ci.yml): ohne diesen Schalter bekäme jede Teil-APK einen
# eigenen Versionscode (1000 × ABI + Code) – die App vergleicht aber den
# Versionscode mit dem des Releases (lib/core/app_update.dart).
PROPS="android/gradle.properties"
if [ -f "$PROPS" ] && ! grep -q '^force-version-code-ignoring-abi=' "$PROPS"; then
  echo "==> Android: gleicher Versionscode für alle Teil-APKs"
  printf '\nforce-version-code-ignoring-abi=true\n' >> "$PROPS"
fi

# flutter_local_notifications braucht Core-Library-Desugaring.
if [ -f "$GRADLE" ] && ! grep -q 'isCoreLibraryDesugaringEnabled' "$GRADLE"; then
  echo "==> Android: Core-Library-Desugaring"
  sedi 's/^    compileOptions {/    compileOptions {\
        isCoreLibraryDesugaringEnabled = true/' "$GRADLE"
  cat >> "$GRADLE" <<'EOF'

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
EOF
fi

# Play Store: Release mit dem eigenen Upload-Schlüssel signieren. Die Daten
# stehen in key.properties im Repo-Wurzelordner (nicht eingecheckt, siehe
# scripts/create_upload_key.sh). Fehlt die Datei, bleibt es beim
# Debug-Schlüssel — gut zum Installieren, vom Play Store aber abgelehnt.
if [ -f "$GRADLE" ] && ! grep -q 'keystoreProperties' "$GRADLE"; then
  echo "==> Android: Release-Signatur aus key.properties"
  export RIMPERIO_GRADLE_LOADER='// Upload-Schlüssel für den Play Store: key.properties im Repo-Wurzelordner.
val keystorePropertiesFile = rootProject.file("../key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
} else {
    logger.warn("key.properties fehlt - Release wird mit dem Debug-Schluessel signiert (nicht Play-Store-tauglich).")
}
'
  export RIMPERIO_GRADLE_SIGNING='    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystorePropertiesFile.parentFile.resolve(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }
'
  export RIMPERIO_GRADLE_RELEASE='            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }'
  awk '
    /^android \{/ { print ENVIRON["RIMPERIO_GRADLE_LOADER"] }
    /^    buildTypes \{/ { print ENVIRON["RIMPERIO_GRADLE_SIGNING"] }
    /signingConfig = signingConfigs\.getByName\("debug"\)/ { print ENVIRON["RIMPERIO_GRADLE_RELEASE"]; next }
    { print }
  ' "$GRADLE" > "$GRADLE.tmp" && mv "$GRADLE.tmp" "$GRADLE"
fi

# Kotlin-Skript: "java.util.Properties" direkt geht nicht (java = Gradle-
# Erweiterung) — deshalb Import ganz oben in der Datei.
if [ -f "$GRADLE" ] && grep -q 'keystoreProperties' "$GRADLE" \
   && ! grep -q '^import java.util.Properties' "$GRADLE"; then
  sedi 's/java\.util\.Properties()/Properties()/' "$GRADLE"
  { echo 'import java.util.Properties'; echo; cat "$GRADLE"; } > "$GRADLE.tmp" \
    && mv "$GRADLE.tmp" "$GRADLE"
fi

# Kleinerer Download: die nativen Bibliotheken (Flutter, App-Code, Barcode-
# Erkennung) komprimiert in die APK statt unkomprimiert – das halbiert die
# Datei etwa. Android entpackt sie beim Installieren einmal.
if [ -f "$GRADLE" ] && ! grep -q 'RIMPERIO: komprimierte Bibliotheken' "$GRADLE"; then
  echo "==> Android: native Bibliotheken komprimiert (kleinere APK)"
  cat >> "$GRADLE" <<'EOF'

// RIMPERIO: komprimierte Bibliotheken (kleinerer Download, scripts/setup_platforms.sh)
android {
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}
EOF
fi

# --- iOS -------------------------------------------------------------------
PLIST="ios/Runner/Info.plist"
plist_add() { # $1 = Schlüssel, $2 = XML-Wert; nur wenn noch nicht vorhanden
  if ! grep -q "<key>$1</key>" "$PLIST"; then
    # Das letzte, nicht eingerückte </dict> schließt das Wurzel-Dictionary.
    sedi "s#^</dict>\$#	<key>$1</key>\\
	$2\\
</dict>#" "$PLIST"
  fi
}
if [ -f "$PLIST" ]; then
  echo "==> iOS: App-Name '${APP_NAME}', Kamera- und Face-ID-Texte"
  sedi "/<key>CFBundleDisplayName<\/key>/{n;s#<string>.*</string>#<string>${APP_NAME}</string>#;}" "$PLIST"
  plist_add NSCameraUsageDescription \
    '<string>Zum Scannen des Anmelde-QR-Codes aus der RIMPERIO-Weboberfläche.</string>'
  plist_add NSFaceIDUsageDescription \
    '<string>Zum Entsperren von RIMPERIO mit Face ID.</string>'
  plist_add LSApplicationQueriesSchemes \
    '<array><string>rdp</string></array>'
  if [ "${RIMPERIO_CLEARTEXT:-0}" = "1" ]; then
    echo "==> iOS: unverschlüsseltes HTTP erlaubt (RIMPERIO_CLEARTEXT=1)"
    plist_add NSAppTransportSecurity \
      '<dict><key>NSAllowsArbitraryLoads</key><true/><key>NSAllowsLocalNetworking</key><true/></dict>'
  fi
fi

# --- App-Symbol --------------------------------------------------------------
echo "==> App-Symbol erzeugen"
dart run flutter_launcher_icons

echo "==> Fertig. Weiter mit: flutter run   oder   flutter build apk"
echo "    Play Store:  flutter build appbundle   (braucht key.properties)"
