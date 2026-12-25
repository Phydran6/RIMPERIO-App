# RIMPERIO Verwaltung

Verwaltungs-App (Device Policy Controller) für Android-Geräte, die ein [RIMPERIO-Server](https://github.com/Phydran6/RIMPERIO-Server)
verwaltet. Sie ist **nicht** die RIMPERIO-App fürs Handy des Administrators, sondern läuft auf den verwalteten Geräten.
Bedienung und Einrichtung: [Mobilgeräte (MDM)](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/mdm/README.md).

← [RIMPERIO-App](../README.md)

## Prinzip

- **Der Server rechnet, die App führt aus.** Der Server vereint alle Richtlinien zu einem Soll-Zustand mit Kennung. Die App
  stellt ihn her, nimmt Weggefallenes zurück und meldet je Teil Erfolg oder Grund.
- **Zwei Betriebsarten:** `owner` (vollständig verwaltet) und `work` (Arbeitsprofil).
- **Kindersicherung** ([Familie](https://github.com/Phydran6/RIMPERIO-Server/blob/main/docs/family/README.md)): Für Zeiten je App braucht die
  App den *Nutzungsdatenzugriff* – den schaltet man am Gerät in der App ein. Zeiten und Pause gehen ohne.
- **Nur Android-Bordmittel**, keine fremden Bibliotheken, keine Google-Dienste. Ab Android 9.
- **Nur HTTPS.** Mit einer eigenen Zertifizierungsstelle gilt genau das Zertifikat, dessen Fingerabdruck in der Einladung steht.

## Quelltext

| Datei | Zweck |
|-------|-------|
| `Engine.kt` | Anmelden, Abgleich, Abmelden |
| `Policy.kt`, `Wifi.kt`, `Certs.kt`, `Apps.kt` | Soll-Zustand herstellen |
| `Commands.kt` | Fernbefehle |
| `Family.kt` | Kindersicherung: Zeiten, Minuten und Apps nach dem Plan des Servers, auch ohne Netz |
| `Kiosk.kt` | Kiosk und Verloren-Modus |
| `Schedule.kt` | regelmäßiger Abgleich und offene Verbindung |
| `Info.kt` | Bestand und Sicherheitslage |
| `Admin.kt`, `Screens.kt` | Einrichtung und Seiten auf dem Gerät |

## Bauen

```bash
cd android-agent
./gradlew lintRelease testReleaseUnitTest assembleRelease
```

Signiert wird mit `../key.properties` (derselbe Schlüssel wie die App), sonst mit dem Debug-Schlüssel. **Ein Gerät nimmt nur
Updates mit demselben Schlüssel an** – ein Schlüsselwechsel heißt: Gerät neu einrichten.

Bei jeder Änderung `version` in `agent.properties` anheben; die CI prüft das.

## Freigabe durch Google

Beim Einrichten per QR-Code lässt Google Play Protect nur geprüfte Verwaltungs-Apps zu. Den Antrag stellt, wer die App
veröffentlicht: [Hinweise für Entwickler](https://developers.google.com/android/play-protect/warning-dev-guidance).
