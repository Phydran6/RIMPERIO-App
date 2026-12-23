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

## Wann die CI läuft

Bei jedem Pull Request und bei jedem Push auf `main`. Ein Branch ohne PR wird
nicht automatisch geprüft (von Hand über „Run workflow“ möglich).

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
