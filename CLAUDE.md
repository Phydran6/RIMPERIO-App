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

## Hauptversion: nur der Besitzer

Die erste stabile Fassung heißt: **Alles, was drin ist, funktioniert.**

| App | Jetzt | Stabil ab | Wann |
|---|---|---|---|
| MGMT RIMPERIO | `0.y.z` | `1.0.0` | zusammen mit dem Server 1.0.0 |
| MDM RIMPERIO | `1.y.z` (Beta) | `2.0.0` | sobald dort alles geht |

- Der Besitzer gibt eine Hauptversion ausdrücklich und je App frei. Claude hebt `MAJOR` nie von sich aus an, auch nicht bei
  Inkompatiblem oder nach `0.99` (dann kommt `0.100`). Im Zweifel fragen.
- MDM nie zurück auf `0.x` oder `1.0.0`: Android und Server nehmen nur höhere Versionen an, und der Server schaltet Funktionen ab
  bestimmten 1.x-Nummern frei.
- Sperre: `.github/hauptversionen`, geprüft von `scripts/check_major.sh` (auch in der CI). Nur mit Freigabe ändern, im selben PR.

## Version

`version:` in `pubspec.yaml` (MAJOR.MINOR.PATCH, ohne `+Code`). Neue Funktion:
MINOR anheben, auch für Inkompatibles. Gibt es das Tag schon, zählt die CI PATCH selbst hoch.
Braucht eine Funktion einen neueren Server, fragt die App die Fähigkeit
(`capabilities` aus `/api/app/bootstrap`) ab und zeigt sonst den Hinweis auf
ein Server-Update.

## Vor dem Push prüfen

```bash
bash scripts/check_major.sh
flutter analyze
flutter test
```

Dateiköpfe (`Datei`, `Projekt`, `Autor`, `Version`, `Beschreibung`) bei
Änderungen mitpflegen; `Version` ist der Zeitstempel `JJJJ.MM.TT.HH.MM.SS`.
