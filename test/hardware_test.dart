// ---------------------------------------------------------------------------
// Datei:        test/hardware_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.12.15.00.00
//
// Beschreibung: Tests für die Hilfsfunktionen der Hardware-Seite.
// ---------------------------------------------------------------------------
import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/screens/hardware_page.dart';

void main() {
  test('fmtGB', () {
    expect(fmtGB(null), '–');
    expect(fmtGB(0), '–');
    expect(fmtGB(480.1), '480 GB');
    expect(fmtGB(4000.8), '4.0 TB');
    expect(fmtGB(12000), '12 TB');
  });

  test('specRows lässt leere Werte weg', () {
    final rows = specRows(const [MapEntry('A', 'x'), MapEntry('B', ''), MapEntry('C', null), MapEntry('D', 3)]);
    expect(rows.map((r) => r.key).toList(), ['A', 'D']);
    expect(rows.last.value, '3');
  });

  test('Bezeichnungen', () {
    expect(hwHealthLabel['critical'], 'kritisch');
    expect(diskHealthLabel['failed'], 'Ausfall droht');
  });
}
