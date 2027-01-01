# MDM RIMPERIO

Verwaltungs-App (Device Policy Controller) für Android-Geräte, die ein [RIMPERIO-Server](https://github.com/Phydran6/RIMPERIO-Server)
verwaltet. Sie ist **nicht** MGMT RIMPERIO, die App fürs Handy des Administrators, sondern läuft auf den verwalteten Geräten.
Bedienung und Einrichtung: [Mobilgeräte (MDM)](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md).

← [MGMT RIMPERIO](../README.md)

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
- **Volle Verwaltung ohne Zurücksetzen:** geht auf demselben Weg, und die Konten bleiben angemeldet. Android zählt nur Konten, deren
  App aktiv ist; die App lässt diese Apps deshalb nach Rückfrage kurz ruhen (`pm disable-user`) und weckt sie danach. Ein Wecker auf dem
  Handy tut das auch, wenn die Verbindung abreißt. Ein zweiter Bereich (Arbeitsprofil, Sicherer Ordner) steht der vollen Verwaltung im Weg; auf
  Wunsch entfernt die App ihn über dieselbe Verbindung selbst (`pm remove-user`) – nach ausdrücklicher Bestätigung, weil sein Inhalt dabei verloren
  geht. Was ein Hersteller nur von Hand löschen lässt, bleibt der Person überlassen. Hat sie jemand am PC eingerichtet, gilt sie erst, wenn die Person in der App zustimmt.
- **Nichts bleibt halb fertig liegen.** Das Arbeitsprofil wird sichtbar, bevor sich die App anmeldet. Scheitert die Anmeldung,
  geht es dort weiter – von Hand, nach einem Neustart oder nach einem Update der App.
- **Kindersicherung** ([Familie](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/family/README.md)): Für Zeiten je App braucht die
  App den *Nutzungsdatenzugriff* – den schaltet man am Gerät in der App ein. Zeiten und Pause gehen ohne.
- **Sicherungen** (nur Family, [Bedienung](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md#sicherungen-family)):
  einmal am Tag im WLAN am Ladekabel, nur was sich geändert hat – Apps mit Rechten und abgelegten Dateien, Bilder und auf Wunsch alle
  Dateien, Kontakte, Kalender, Anrufliste, Hintergrundbild. Das Innenleben einer App gibt Android nicht heraus.
- **Gesichert wird nur, was die Person erlaubt.** Einschalten kann es nur die Verwaltung, erlauben nur die Person (*Ansehen und
  entscheiden*), auch auf vollständig verwalteten Geräten. Rechte erteilt sich die App dafür nie selbst, Android fragt nach. Ausschalten und
  Löschen auf dem Server geht jederzeit, auf einem Kindergerät nur in der Verwaltung.
- **Beim Zurückholen kommt nur dazu, was fehlt.** Erst wird alles geladen und geprüft, dann etwas geändert. Kontakte, Termine und Anrufe, die es
  schon gibt, bleiben; Dateien bekommen bei gleichem Namen einen Zusatz.
- **SMS sichert die normale Fassung nicht.** Mit `READ_SMS` und `RECEIVE_SMS` kann Google Play Protect die Installation aus Browser, Messenger
  oder Dateimanager sperren ([Hinweise](https://developers.google.com/android/play-protect/warning-dev-guidance)); so geschehen bei 1.14.0. Der Code
  bleibt für eine spätere Fassung im Play Store: `./gradlew -Psms assembleRelease` nimmt `src/sms/AndroidManifest.xml` dazu. Im Release ist er nie
  eingeschaltet, die CI prüft das. Eine zweite App gibt es dafür nicht (Wunsch des Besitzers: höchstens MGMT RIMPERIO und MDM RIMPERIO).
- **Das Handy bleibt kühl.** Die Sicherung läuft mit niedrigem Vorrang und macht Pause, solange der Akku 40 °C oder mehr hat oder Android
  drosselt. Die Richtlinie wird nur neu angewendet, wenn sich an ihr etwas geändert hat; was ein Gerät ablehnt, versucht die App stündlich.
- **Läuft nur bei Bedarf** (ab 1.17.0): Alle 15 Minuten meldet sich die App kurz, dazwischen darf Android sie beenden. Dauerhaft läuft sie nur,
  solange es etwas zu bewachen gibt: offene Verbindung (Vorgabe am Server, ab Werk aus), Kindersicherung, Verloren-Modus, auf verwalteten
  Geräten auch festgehaltene Einstellungen und App-Regeln. Einen Push-Dienst gibt es nicht, der bräuchte Google.
- **Zum Zusehen** (ab 1.18.0, Server ab 0.98.0): Beim Sichern, Zurückholen und Umziehen meldet die App höchstens alle zwei Sekunden, was sie gerade
  tut (`Watch.kt`, `POST /api/mdm/android/live`). Kennt der Server das nicht oder klappt es nicht, läuft die Arbeit ungestört weiter.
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
| `Backup.kt` | Apps sichern: vergleichen, hochladen, zurückholen; Ablauf einer ganzen Sicherung |
| `Calm.kt` | schont das Handy bei langer Arbeit: niedriger Vorrang, Pause bei Wärme |
| `Media.kt` | Bilder und Dateien: abgleichen, hochladen, Gelöschtes zurücklegen |
| `Records.kt` | Kontakte, Kalender, Anrufliste, Hintergrundbild: Zustimmung je Art, Weg zum Server und zurück |
| `Contacts.kt`, `Agenda.kt` | Kontakte und Kalender lesen und wieder eintragen, ohne Doppelte |
| `Sms.kt`, [`sms/`](src/main/kotlin/de/phytech/rimperio/mdm/sms) | SMS lesen und wieder eintragen, siehe [SMS](#sms) |
| `Transfer.kt` | alles von einem anderen Handy holen, auch nach einer Unterbrechung weiter |
| `Kiosk.kt` | Kiosk und Verloren-Modus |
| `Schedule.kt` | regelmäßiger Abgleich; Dienste nur bei Bedarf (`Live`, `Stay`) |
| `Notify.kt` | Benachrichtigungen, auch die zum Eintragen des Kopplungscodes |
| `Info.kt` | Bestand und Sicherheitslage |
| `Details.kt` | alle Gerätedaten, die Android herausgibt – ohne Zugangsdaten |
| `Logs.kt` | eigenes Protokoll, Sicherheits- und Netzwerkprotokoll von Android; wartet auf dem Gerät, bis der Server bestätigt |
| `Setup.kt`, `Admin.kt` | Einrichtung: Einladung, Arbeitsprofil, Hindernisse, Stand an den Server |
| `Access.kt` | Freigaben ohne Arbeitsprofil; Rückfragen von Android nur, wenn die App vorn ist |
| `Screens.kt`, `SavesScreen.kt` | Seiten auf dem Gerät (die Tests zeichnen sie nach `build/seiten`) |
| `Ui.kt`, `Pack.kt` | Bausteine der Seiten, Dateiformat der Stände |

## SMS

Nur in Fassungen, die mit `-Psms` gebaut sind (siehe [Prinzip](#prinzip)); im Release ist das alles aus.

- **Sichern** wie Kontakte: zustimmen, Android fragt, fertig. `RECEIVE_SMS` braucht die App nur für die Minute, in der sie beim Zurückholen die
  SMS-App des Handys ist: Kommt dann eine SMS, landet sie im Eingang. Verschickt wird nie etwas.
- **Zurückholen**: Eintragen darf Android zufolge nur die SMS-App des Handys. Die Teile, die es dafür braucht, sind sonst ausgeschaltet. Die
  Person tippt auf *Zurückholen* und bestätigt den Wechsel.
- **Und zurück** geht es ab Android 10 ohne Frage: Die App schaltet die Teile aus. Nach ein paar Sekunden nimmt Android ihr die Aufgabe ab, setzt
  die SMS-App ab Werk ein **und beendet diese App**. Darum gibt `Sms.release` die Aufgabe erst zurück, wenn das Ergebnis gespeichert ist, SMS
  kommen beim Umzug zuletzt, und der Umzug geht beim nächsten Öffnen von selbst weiter (`Transfer.Progress.resume`). War vorher eine andere App
  dran, steht danach der Weg in die Einstellungen da (`Restore.after`). Android 9 fragt beim Zurückgeben noch einmal.
- **Im Augenblick des Wechsels** nimmt Android von keiner App SMS an. Verhindern lässt sich das nicht, darum weist die Seite vorher darauf hin.
- Nicht dabei: Bilder in Nachrichten (MMS) und Chats über RCS.
- `Addon` räumt die Zusatz-App „RIMPERIO SMS“ weg, die Fassung 1.11.0 dafür installiert hat.

| Datei in `sms/` | Zweck |
|-------|-------|
| `Messages.kt` | SMS lesen und eintragen, ohne Doppelte |
| `Restore.kt` | Ablauf des Zurückholens, und was danach noch offen ist |
| `Role.kt` | für diese Zeit die SMS-App sein und es wieder abgeben |
| `SmsActivity.kt` | die Seite dazu |

## Bauen

```bash
cd android-agent
./gradlew lintRelease testReleaseUnitTest assembleRelease
```

Signiert wird mit `../key.properties` (derselbe Schlüssel wie die App), sonst mit dem Debug-Schlüssel. **Ein Gerät nimmt nur
Updates mit demselben Schlüssel an** – ein Schlüsselwechsel heißt: Gerät neu einrichten.

## Version

[Semantic Versioning](https://semver.org/lang/de/), unabhängig von MGMT RIMPERIO: `version=MAJOR.MINOR.PATCH` in
[`agent.properties`](agent.properties). Neue Funktion: MINOR, Fehlerbehebung: PATCH, MAJOR gibt nur der Besitzer frei (`.github/hauptversionen`). Bis 2.0.0 ist die App eine Beta.
Bei jeder Änderung anheben – die CI prüft das, und der Bau bricht bei einer anderen Schreibweise ab.
Der Versionscode entsteht daraus (1.12.0 → 1012000). Zu sehen ist die Version unten in der App, im Dateinamen am Release und auf dem
Server beim Gerät.

Auf `main` veröffentlicht die CI jede neue Version als eigenes Release: `mdm-v<Version>` und `sms-v<Version>`. MGMT RIMPERIO bekommt
dadurch kein Update. Dieselben Dateien hängen auch an jedem Release von MGMT RIMPERIO, damit der Server sie immer findet. Die Namen
`rimperio-mdm-….apk` und `rimperio-sms-….apk` bleiben, wie sie sind – daran erkennt sie der Server.

## Logo

Symbol und Seitenkopf zeigen das RIMPERIO-Logo in Grün mit einem Handy; das von MGMT RIMPERIO ist blau mit Monitor. Erzeugt wird es mit
`python3 ../scripts/logo/make_mdm_logo.py`: `mipmap-xxxhdpi/ic_launcher_foreground.webp` (432 px, aus
`../assets/icon/mdm_icon_foreground.png`) und `drawable-nodpi/logo.webp` (288 px, aus `../assets/icon/mdm_logo.png`).
Benachrichtigungen und einfarbige Symbole zeigen das Schild (`ic_agent.xml`), Android lässt dort nur eine Farbe zu.

## Freigabe durch Google

Beim Einrichten per QR-Code lässt Google Play Protect nur geprüfte Verwaltungs-Apps zu. Den Antrag stellt, wer die App
veröffentlicht: [Hinweise für Entwickler](https://developers.google.com/android/play-protect/warning-dev-guidance).

**Entwicklerprüfung, weltweit ab 2027** ([Google](https://developer.android.com/developer-verification),
[Fragen und Antworten](https://developer.android.com/developer-verification/guides/faq)): Auch Apps außerhalb von Google Play müssen dann
von einem registrierten Entwickler stammen. Sonst lassen sie sich nur noch mit einer Freischaltung am Handy oder per ADB installieren
**und aktualisieren** – das träfe jedes Handy, das diese App von selbst aktualisiert. Zu tun, vorher und einmal:

- Mit Play-Konsole: dort zusätzlich `de.phytech.rimperio.mdm` samt Signaturschlüssel eintragen, ebenso
  MGMT RIMPERIO als APK.
- Ohne Play-Konsole: Konto in der Android Developer Console. Kostenlos und ohne Ausweis für höchstens 50 Geräte, sonst einmalig 25 $.
