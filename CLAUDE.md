# Hinweise für Claude-Sessions

## Mergen: CI grün → sofort mergen

Wunsch des Besitzers: **Ist die CI eines eigenen Pull Requests grün, sofort
selbst mergen** – ohne nachzufragen. Das Release (Tag `v<Version>`, APK und
AAB) entsteht danach automatisch beim Push auf `main`
(`.github/workflows/ci.yml`). Ist die CI rot: Ursache beheben, erneut prüfen,
dann mergen. Gemergt wird über die API:

```bash
gh api -X PUT repos/Phydran6/RIMPERIO-App/pulls/<NR>/merge -f merge_method=merge
```

Der Prod-Server des Besitzers nimmt MDM RIMPERIO nur mit dessen Unterschrift
(RIMPERIO-Server: `docs/security/release-signing.md`). Claude unterschreibt nie
und fügt keine `release-manifest.txt.sig` an Releases an.

## Wann die CI läuft

Bei jedem Pull Request und bei jedem Push auf `main`. Ein Branch ohne PR wird
nicht automatisch geprüft (von Hand über „Run workflow“ möglich).
Der iOS-Probebau läuft nur im Pull Request und von Hand, nicht beim Push auf
`main`.

Eine Aufgabe ist erst fertig, wenn nach dem Merge auch der Lauf auf `main` grün
ist und das Release da ist. Vorher die Sitzung nicht archivieren.

## Zwei Apps

- **MGMT RIMPERIO** (`lib/`, Flutter): die App fürs eigene Handy. Tag `v<Version>`.
- **MDM RIMPERIO** (`android-agent/`, Kotlin): läuft auf verwalteten Geräten. Tag `mdm-v<Version>`,
  Version in `android-agent/agent.properties`.

Wunsch des Besitzers: **höchstens diese zwei Apps.** Neue Funktionen kommen in eine der beiden, nie in eine
weitere (Zusatz-App „RIMPERIO SMS“: abgelehnt und wieder entfernt).

Nie ändern: Paketnamen (`de.phytech.rimperio_app`, `de.phytech.rimperio.mdm`), Signaturschlüssel, der
Dateiname `rimperio-mdm-*.apk`. Sonst gibt es keine Updates mehr.

## Version

`version:` in `pubspec.yaml` (MAJOR.MINOR.PATCH, ohne `+Code`). Neue Funktion:
MINOR anheben. Gibt es das Tag schon, zählt die CI PATCH selbst hoch.
Braucht eine Funktion einen neueren Server, fragt die App die Fähigkeit
(`capabilities` aus `/api/app/bootstrap`) ab und zeigt sonst den Hinweis auf
ein Server-Update.

## Vor dem Push prüfen

```bash
flutter analyze
flutter test
```

Dateiköpfe (`Datei`, `Projekt`, `Autor`, `Version`, `Beschreibung`) bei
Änderungen mitpflegen; `Version` ist der Zeitstempel `JJJJ.MM.TT.HH.MM.SS`.
