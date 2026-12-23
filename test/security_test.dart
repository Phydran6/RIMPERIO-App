// ---------------------------------------------------------------------------
// Datei:        test/security_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.23.13.23.16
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

  test('groupCves', () {
    Map<String, dynamic> cve(String state, [bool escalated = false]) => {
          'id': state,
          'fix': {'state': state, 'escalated': escalated},
        };
    final g = groupCves([
      cve('patching'),
      cve('reboot'),
      cve('approval'),
      cve('waiting', true),
      cve('failed', true),
      {'id': 'neu'},
    ]);
    expect(g.keys, ['failed', 'you', 'auto']);
    expect(g['you']!.map((i) => i['id']), ['approval', 'waiting']);
    expect(g['auto']!.map((i) => i['id']), ['patching', 'reboot', 'neu']);
    expect(cveGroup(cve('declined')), 'declined');
    expect(groupCves([{'id': 'alt'}]), isEmpty);
  });

  test('Bezeichnungen', () {
    expect(vulnSeverityLabel['critical'], 'kritisch');
    expect(vulnSeverityLabel['unknown'], 'unbekannt');
  });
}
