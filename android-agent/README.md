# RIMPERIO-MDM

Verwaltungs-App (Device Policy Controller) für Android-Geräte, die ein [RIMPERIO-Server](https://github.com/Phydran6/RIMPERIO-Server)
verwaltet. Sie ist **nicht** RIMPERIO-MGMT, die App fürs Handy des Administrators, sondern läuft auf den verwalteten Geräten.
Bedienung und Einrichtung: [Mobilgeräte (MDM)](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md).

← [RIMPERIO-MGMT](../README.md)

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
  Handy tut das auch, wenn die Verbindung abreißt. Ein zweiter Bereich (Arbeitsprofil, Sicherer Ordner) muss vorher weg. Hat sie jemand am PC eingerichtet, gilt sie erst, wenn die Person in der App zustimmt.
- **Nichts bleibt halb fertig liegen.** Das Arbeitsprofil wird sichtbar, bevor sich die App anmeldet. Scheitert die Anmeldung,
  geht es dort weiter – von Hand, nach einem Neustart oder nach einem Update der App.
- **Kindersicherung** ([Familie](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/family/README.md)): Für Zeiten je App braucht die
  App den *Nutzungsdatenzugriff* – den schaltet man am Gerät in der App ein. Zeiten und Pause gehen ohne.
- **Sicherungen** (nur Family, [Bedienung](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md#sicherungen-family)):
  einmal am Tag im WLAN am Ladekabel, nur was sich geändert hat – Apps mit Rechten und abgelegten Dateien, Bilder und auf Wunsch alle
  Dateien, Kontakte, Kalender, Anrufliste, SMS, Hintergrundbild. Das Innenleben einer App gibt Android nicht heraus.
- **Gesichert wird nur, was die Person erlaubt.** Einschalten kann es nur die Verwaltung, erlauben nur die Person (*Ansehen und
  entscheiden*), auch auf vollständig verwalteten Geräten. Rechte erteilt sich die App dafür nie selbst, Android fragt nach. Ausschalten und
  Löschen auf dem Server geht jederzeit, auf einem Kindergerät nur in der Verwaltung.
- **Beim Zurückholen kommt nur dazu, was fehlt.** Erst wird alles geladen und geprüft, dann etwas geändert. Kontakte, Termine und Anrufe, die es
  schon gibt, bleiben; Dateien bekommen bei gleichem Namen einen Zusatz.
- **SMS nur über die [Zusatz-App](#zusatz-app-rimperio-sms).** Apps, die `READ_SMS` oder `RECEIVE_SMS` anmelden, sperrt Google Play Protect in
  manchen Ländern beim Installieren aus Browser, Messenger oder Dateimanager
  ([Hinweise](https://developers.google.com/android/play-protect/warning-dev-guidance)). Diese Rechte darf das Manifest der Verwaltungs-App
  deshalb nie enthalten: Sonst ließe sich mit den SMS gleich die ganze Verwaltung nicht installieren.
- **Das Handy bleibt kühl.** Die Sicherung läuft mit niedrigem Vorrang und macht Pause, solange der Akku 40 °C oder mehr hat oder Android
  drosselt. Die Richtlinie wird nur neu angewendet, wenn sich an ihr etwas geändert hat; was ein Gerät ablehnt, versucht die App stündlich.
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
| `Addon.kt` | SMS über die Zusatz-App: installieren, fragen, abholen, zurückbringen, entfernen |
| `Transfer.kt` | alles von einem anderen Handy holen, auch nach einer Unterbrechung weiter |
| `Kiosk.kt` | Kiosk und Verloren-Modus |
| `Schedule.kt` | regelmäßiger Abgleich und offene Verbindung |
| `Notify.kt` | Benachrichtigungen, auch die zum Eintragen des Kopplungscodes |
| `Info.kt` | Bestand und Sicherheitslage |
| `Details.kt` | alle Gerätedaten, die Android herausgibt – ohne Zugangsdaten |
| `Logs.kt` | eigenes Protokoll, Sicherheits- und Netzwerkprotokoll von Android; wartet auf dem Gerät, bis der Server bestätigt |
| `Setup.kt`, `Admin.kt` | Einrichtung: Einladung, Arbeitsprofil, Hindernisse, Stand an den Server |
| `Access.kt` | Freigaben ohne Arbeitsprofil; Rückfragen von Android nur, wenn die App vorn ist |
| `Screens.kt`, `SavesScreen.kt` | Seiten auf dem Gerät (die Tests zeichnen sie nach `build/seiten`) |
| [`src/shared/`](src/shared) | was beide Apps nutzen: `Ui.kt` (Bausteine der Seiten), `Pack.kt` (Dateiformat der Stände), Farben, Symbole |
| [`sms/`](sms) | Zusatz-App „RIMPERIO SMS“ |

## Zusatz-App „RIMPERIO SMS“

Eigenes Modul, eigene APK (`de.phytech.rimperio.sms`), nur für Familien. Sie liest SMS und reicht sie weiter, sonst nichts.

- **Getrennt, damit eine Sperre nur die SMS trifft.** Aufs Handy kommt sie erst, wenn die Person dem Sichern der SMS zustimmt; dann lädt die
  Verwaltungs-App sie vom eigenen Server.
- **Kein Internet, kein Versand.** Im Manifest stehen nur `READ_SMS` und `RECEIVE_SMS`. Das zweite braucht sie für die eine Minute, in der sie
  beim Zurückholen die SMS-App des Handys ist: Kommt dann eine SMS, landet sie im Eingang.
- **Ein einziger Zugang** (`Door.kt`), und nur für die Verwaltungs-App mit derselben Unterschrift.
- **Zurückholen** (`Restore.kt`, `Role.kt`): Eintragen darf Android zufolge nur die SMS-App des Handys. Die Teile, die es dafür braucht, sind sonst
  ausgeschaltet. Die Person tippt auf *Zurückholen* und bestätigt den Wechsel.
- **Und zurück** geht es ab Android 10 ohne Frage: Die App schaltet die Teile aus. Nach ein paar Sekunden nimmt Android ihr die Aufgabe ab, setzt
  die SMS-App ab Werk ein und beendet die Zusatz-App. War vorher eine andere App dran, zeigt die Verwaltungs-App den Weg in die Einstellungen
  (`Addon.after`). Android 9 fragt beim Zurückgeben noch einmal.
- **SMS, die währenddessen kommen,** trägt die Zusatz-App ein, solange sie die SMS-App ist; darum bleibt ihr Empfang bis zuletzt an. Im
  Augenblick des Wechsels selbst nimmt Android von keiner App etwas an. Im Dauertest auf dem Emulator (alle zwei Sekunden eine SMS) fehlten
  danach 2 von 42, je eine beim Hin- und beim Rückwechsel. Verhindern lässt sich das nicht, darum weist die Seite vorher darauf hin.
- Nicht dabei: Bilder in Nachrichten (MMS) und Chats über RCS.

| Datei | Zweck |
|-------|-------|
| `Messages.kt` | SMS lesen und eintragen, ohne Doppelte |
| `Restore.kt` | Ablauf des Zurückholens: Stand entgegennehmen, melden, wie weit es ist |
| `Role.kt` | für diese Zeit die SMS-App sein und es wieder abgeben |
| `Door.kt` | Zugang für die Verwaltungs-App |
| `SmsActivity.kt` | die einzige Seite |

## Bauen

```bash
cd android-agent
./gradlew lintRelease testReleaseUnitTest assembleRelease   # beide Apps
```

Signiert wird mit `../key.properties` (derselbe Schlüssel wie die App), sonst mit dem Debug-Schlüssel. **Ein Gerät nimmt nur
Updates mit demselben Schlüssel an** – ein Schlüsselwechsel heißt: Gerät neu einrichten.

## Version

[Semantic Versioning](https://semver.org/lang/de/), unabhängig von RIMPERIO-MGMT: `version=MAJOR.MINOR.PATCH` in
[`agent.properties`](agent.properties), für die Zusatz-App `sms=`. Neue Funktion: MINOR, Fehlerbehebung: PATCH, Unverträgliches: MAJOR.
Bei jeder Änderung anheben, bei einer in `src/shared` beide – die CI prüft das, und der Bau bricht bei einer anderen Schreibweise ab.
Der Versionscode entsteht daraus (1.12.0 → 1012000). Zu sehen ist die Version unten in der App, im Dateinamen am Release und auf dem
Server beim Gerät.

Auf `main` veröffentlicht die CI jede neue Version als eigenes Release: `mdm-v<Version>` und `sms-v<Version>`. RIMPERIO-MGMT bekommt
dadurch kein Update. Dieselben Dateien hängen auch an jedem Release von RIMPERIO-MGMT, damit der Server sie immer findet. Die Namen
`rimperio-mdm-….apk` und `rimperio-sms-….apk` bleiben, wie sie sind – daran erkennt sie der Server.

## Logo

Symbol und Seitenkopf zeigen das RIMPERIO-Logo in Grün mit einem Handy; das von RIMPERIO-MGMT ist blau mit Monitor. Erzeugt wird es mit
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

- Mit Play-Konsole: dort zusätzlich `de.phytech.rimperio.mdm` und `de.phytech.rimperio.sms` samt Signaturschlüssel eintragen, ebenso
  RIMPERIO-MGMT als APK.
- Ohne Play-Konsole: Konto in der Android Developer Console. Kostenlos und ohne Ausweis für höchstens 50 Geräte, sonst einmalig 25 $.
