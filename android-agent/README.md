# RIMPERIO Verwaltung

Verwaltungs-App (Device Policy Controller) für Android-Geräte, die ein [RIMPERIO-Server](https://github.com/Phydran6/RIMPERIO-Server)
verwaltet. Sie ist **nicht** die RIMPERIO-App fürs Handy des Administrators, sondern läuft auf den verwalteten Geräten.
Bedienung und Einrichtung: [Mobilgeräte (MDM)](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md).

← [RIMPERIO-App](../README.md)

## Prinzip

- **Der Server rechnet, die App führt aus.** Der Server vereint alle Richtlinien zu einem Soll-Zustand mit Kennung. Die App
  stellt ihn her, nimmt Weggefallenes zurück und meldet je Teil Erfolg oder Grund.
- **Drei Betriebsarten:** `owner` (vollständig verwaltet), `work` (Arbeitsprofil) und `app` (gewöhnliche App im privaten Bereich,
  ohne Arbeitsprofil). Welche gilt, sagt der Server anhand der Einladung.
- **Ein Arbeitsprofil nur für Firmen.** Die App legt es nur an, wenn der Server ausdrücklich Enterprise *und* Arbeitsprofil nennt
  (Server ab 0.84.0). Bei Family, ohne Antwort oder mit einem älteren Server entsteht keins. Ein Arbeitsprofil von früher zieht mit
  *Jetzt umziehen* in den privaten Bereich um oder lässt sich von dort entfernen.
- **Betriebsart `app`:** keine Richtlinien. Installieren und Entfernen bestätigt die Person; alles Weitere (Systemeinstellungen,
  „Bitte nicht stören“, Bildschirmsperre, Standort, Dateizugriff …) schaltet sie unter *Freigaben* ein.
- **Einstellungen steuern** ([Bedienung](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md#einstellungen-steuern-android)):
  Der Server nennt Name und Wert, die App setzt ihn einmal – oder hält ihn fest, wenn die Vorgabe `hold` sagt. Neue Einstellungen
  brauchen deshalb keine neue App. Werte, mit denen sich mitlesen oder der Schutz des Handys abschalten ließe, lehnt sie immer ab
  (`Controls.FORBIDDEN`).
- **Freischalten am Handy:** Für die meisten Einstellungen verlangt Android `WRITE_SECURE_SETTINGS`, und das gibt es nur über die
  Debug-Schnittstelle. Ab Android 12 verbindet sich die App dafür mit „Debugging über WLAN“ des eigenen Handys – nur nachdem die
  Person zugestimmt, es selbst eingeschaltet und den angezeigten Code eingetragen hat. Danach schaltet sie das Debugging wieder aus
  und vergisst den Schlüssel. Die Verbindung verlässt das Handy nie.
- **Volle Verwaltung ohne Zurücksetzen:** geht auf demselben Weg, wenn kein Konto und kein zweiter Benutzer im Weg ist. Hat sie
  jemand am PC eingerichtet, gilt sie erst, wenn die Person in der App zustimmt.
- **Nichts bleibt halb fertig liegen.** Das Arbeitsprofil wird sichtbar, bevor sich die App anmeldet. Scheitert die Anmeldung,
  geht es dort weiter – von Hand, nach einem Neustart oder nach einem Update der App.
- **Kindersicherung** ([Familie](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/family/README.md)): Für Zeiten je App braucht die
  App den *Nutzungsdatenzugriff* – den schaltet man am Gerät in der App ein. Zeiten und Pause gehen ohne.
- **App-Sicherungen** ([Family](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md#app-sicherungen-family)): App-Dateien,
  Rechte und abgelegte Dateien gehen einmal am Tag zum Server, nur was sich geändert hat. Beim Zurückholen wird erst alles geladen
  und geprüft, dann etwas geändert. Das Innenleben einer App gibt Android nicht heraus. Für Dateien braucht die App den
  *Dateizugriff* (ab Android 11), auch der wird von Hand eingeschaltet.
- **Bilder und Videos** (nur Family, vom Administrator einzuschalten): laufen mit der App-Sicherung mit. Am Gerät Gelöschtes hebt der
  Server eine Zeit lang auf. Zurück holt es die Verwaltung oder die Person selbst unter *Gelöschte Bilder zurückholen*.
  Vorhandene Dateien werden dabei nie überschrieben.
- **Nur Android-Bordmittel**, keine fremden Bibliotheken, keine Google-Dienste. Ab Android 9.
- **Nur HTTPS.** Mit einer eigenen Zertifizierungsstelle gilt genau das Zertifikat, dessen Fingerabdruck in der Einladung steht.

## Quelltext

| Datei | Zweck |
|-------|-------|
| `Engine.kt` | Anmelden, Abgleich, Abmelden |
| `Policy.kt`, `Wifi.kt`, `Certs.kt`, `Apps.kt` | Soll-Zustand herstellen |
| `Commands.kt` | Fernbefehle |
| `Controls.kt` | Einstellungen aus der Ferne: umstellen, festhalten, melden, was gilt |
| `Unlock.kt`, `UnlockScreen.kt` | Freischaltung am Handy: zustimmen, koppeln, Rechte erteilen, volle Verwaltung, aufräumen |
| `Adb.kt` | Debug-Schnittstelle des eigenen Handys: koppeln (SPAKE2), verbinden (TLS), Befehl ausführen |
| `Family.kt` | Kindersicherung: Zeiten, Minuten und Apps nach dem Plan des Servers, auch ohne Netz |
| `Backup.kt` | App-Sicherungen: vergleichen, hochladen, zurückholen |
| `Media.kt` | Bilder und Videos: abgleichen, hochladen, Gelöschtes zurücklegen |
| `Kiosk.kt` | Kiosk und Verloren-Modus |
| `Schedule.kt` | regelmäßiger Abgleich und offene Verbindung |
| `Notify.kt` | Benachrichtigungen, auch die zum Eintragen des Kopplungscodes |
| `Info.kt` | Bestand und Sicherheitslage |
| `Details.kt` | alle Gerätedaten, die Android herausgibt – ohne Zugangsdaten |
| `Logs.kt` | eigenes Protokoll, Sicherheits- und Netzwerkprotokoll von Android; wartet auf dem Gerät, bis der Server bestätigt |
| `Setup.kt`, `Admin.kt` | Einrichtung: Einladung, Arbeitsprofil, Hindernisse, Stand an den Server |
| `Access.kt` | Freigaben ohne Arbeitsprofil; Rückfragen von Android nur, wenn die App vorn ist |
| `Screens.kt`, `Ui.kt` | Seiten auf dem Gerät und ihre Bausteine (die Tests zeichnen sie nach `build/seiten`) |

## Bauen

```bash
cd android-agent
./gradlew lintRelease testReleaseUnitTest assembleRelease
```

Signiert wird mit `../key.properties` (derselbe Schlüssel wie die App), sonst mit dem Debug-Schlüssel. **Ein Gerät nimmt nur
Updates mit demselben Schlüssel an** – ein Schlüsselwechsel heißt: Gerät neu einrichten.

## Version

[Semantic Versioning](https://semver.org/lang/de/), unabhängig von der RIMPERIO-App: `version=MAJOR.MINOR.PATCH` in
[`agent.properties`](agent.properties). Neue Funktion: MINOR, Fehlerbehebung: PATCH, Unverträgliches: MAJOR. Bei jeder Änderung
anheben – die CI prüft das, und der Bau bricht bei einer anderen Schreibweise ab. Der Versionscode entsteht daraus
(1.9.0 → 1009000). Zu sehen ist die Version unten in der App, im Dateinamen am Release und auf dem Server beim Gerät.

## Logo

Symbol und Seitenkopf zeigen das RIMPERIO-Logo: `mipmap-xxxhdpi/ic_launcher_foreground.webp` (432 px, aus
`../assets/icon/icon_foreground.png`) und `drawable-nodpi/logo.webp` (288 px, aus `../assets/icon/rimperio_logo.png`).
Benachrichtigungen und einfarbige Symbole zeigen das Schild (`ic_agent.xml`), Android lässt dort nur eine Farbe zu.

## Freigabe durch Google

Beim Einrichten per QR-Code lässt Google Play Protect nur geprüfte Verwaltungs-Apps zu. Den Antrag stellt, wer die App
veröffentlicht: [Hinweise für Entwickler](https://developers.google.com/android/play-protect/warning-dev-guidance).
