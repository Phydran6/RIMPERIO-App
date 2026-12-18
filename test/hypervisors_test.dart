// ---------------------------------------------------------------------------
// Datei:        test/hypervisors_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.18.12.00.00
//
// Beschreibung: Tests für die Hilfsfunktionen der Hypervisor-Seite.
// ---------------------------------------------------------------------------
import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/screens/hypervisors_page.dart';

void main() {
  test('fmtBytes', () {
    expect(fmtBytes(null), '–');
    expect(fmtBytes(512), '512 B');
    expect(fmtBytes(1536), '1,5 KB');
    expect(fmtBytes(64e9), '59,6 GB');
    expect(fmtBytes(500 * 1073741824), '500 GB');
    expect(fmtBytes(2 * 1099511627776), '2,0 TB');
  });

  test('pctOf', () {
    expect(pctOf(5, null), isNull);
    expect(pctOf(5, 0), isNull);
    expect(pctOf(25, 100), 25);
    expect(pctOf(200, 100), 100);
  });

  test('fmtUptime', () {
    expect(fmtUptime(null), '–');
    expect(fmtUptime(3660), '1 h 1 min');
    expect(fmtUptime(90061), '1 T 1 h');
  });

  test('sortedGuests: Probleme zuerst, ohne Vorlagen', () {
    final list = sortedGuests([
      {'name': 'b', 'state': 'running'},
      {'name': 'a', 'state': 'stopped'},
      {'name': 'tpl', 'state': 'stopped', 'template': true},
      {'name': 'c', 'state': 'critical'},
      {'name': 'd', 'state': 'running', 'heartbeat': 'lost'},
    ]);
    expect(list.map((g) => g['name']).toList(), ['c', 'd', 'b', 'a']);
  });

  test('Bezeichnungen', () {
    expect(guestStateLabel['critical'], 'Speicher weg');
    expect(heartbeatLabel['lost'], 'reagiert nicht');
  });

  test('VMware: Tools-Hinweis und Bezeichnungen', () {
    Map<String, dynamic> vm(String status, {bool running = true, String state = 'running'}) => {
          'state': state,
          'tools': {'status': status, 'running': running},
        };
    expect(toolsHint(vm('guestToolsNotInstalled', running: false)), 'ohne VMware Tools');
    expect(toolsHint(vm('guestToolsCurrent', running: false)), 'VMware Tools aus');
    expect(toolsHint(vm('guestToolsTooOld')), 'VMware Tools veraltet');
    expect(toolsHint(vm('guestToolsNeedUpgrade')), 'Tools-Update verfügbar');
    expect(toolsHint(vm('guestToolsCurrent')), isNull);
    expect(toolsHint(vm('guestToolsNotInstalled', state: 'stopped')), isNull);
    expect(toolsHint({'state': 'running'}), isNull);   // Proxmox/Hyper-V: keine Tools-Angabe
    expect(nodeStateLabel['maintenance'], 'Wartungsmodus');
    expect(applianceLabel['database-storage'], 'Datenbank-Speicher');
  });
}
