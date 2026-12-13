// ---------------------------------------------------------------------------
// Datei:        test/security_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.13.20.30.00
//
// Beschreibung: Tests für die Hilfsfunktionen der Sicherheitsseite.
// ---------------------------------------------------------------------------
import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/screens/security_page.dart';

void main() {
  test('vulnCounts', () {
    expect(vulnCounts({'kev': 1, 'critical': 2, 'high': 3, 'config': 0}), '1 ausgenutzt · 2 kritisch · 3 hoch');
    expect(vulnCounts({'critical': 0, 'high': 0, 'config': 2, 'eol': true}),
        '0 kritisch · 0 hoch · 2 Konfiguration · ohne Support');
  });

  test('Bezeichnungen', () {
    expect(vulnSeverityLabel['critical'], 'kritisch');
    expect(vulnSeverityLabel['unknown'], 'unbekannt');
  });
}
