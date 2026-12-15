// ---------------------------------------------------------------------------
// Datei:        test/pve_offsite_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.15.22.00.00
//
// Beschreibung: Proxmox-VM in die Cloud sichern gegen einen simulierten
//               Server: Knopf „Cloud“ am Gast nur mit Fähigkeit
//               „pve-offsite-backup“, Aufträge des Gasts, neuen Auftrag zu
//               HiDrive anlegen, Proxmox-Auftrag mit Ort bearbeiten.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/backup_job_edit_page.dart';
import 'package:rimperio_app/screens/pve_manage.dart';
import 'package:rimperio_app/screens/pve_offsite_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final sent = <String, Object?>{};

final _targets = [
  {'id': 1, 'name': 'NAS', 'kind': 'smb', 'kind_label': 'SMB-Freigabe', 'enabled': true},
  {'id': 2, 'name': 'HiDrive', 'kind': 'hidrive', 'kind_label': 'STRATO HiDrive', 'enabled': true},
];

Map<String, dynamic> _pveJob({int id = 5, int vmid = 101, int? targetId}) => {
      'id': id, 'name': 'Proxmox web', 'kind': 'pve', 'kind_label': 'Proxmox-VM/-Container (vzdump)',
      'source': {'host_id': 7, 'node': 'pve1', 'vmid': vmid, 'guest_type': 'qemu', 'storage': ''},
      'target_id': targetId, 'target': targetId == null ? null : {'name': 'NAS', 'kind': 'smb'},
      'encrypt': false, 'schedule': {'type': 'daily', 'time': '02:30', 'tz': 'Europe/Berlin'},
      'keep_last': 14, 'keep_days': 0, 'max_age_hours': 0, 'enabled': true, 'note': '', 'source_label': 'pve · qemu 101',
    };

Object? _route(http.Request r) {
  final p = r.url.path;
  if (r.method == 'POST' && p == '/api/backups/jobs') return [_pveJob(id: 9, targetId: 2)];
  if (r.method == 'PUT' && p.startsWith('/api/backups/jobs/')) return _pveJob(targetId: 2);
  switch (p) {
    case '/api/backups/targets':
      return _targets;
    case '/api/backups/jobs':
      return [_pveJob(targetId: 1), _pveJob(id: 6, vmid: 999)];
    case '/api/pve/manage/7/guests/pve1/qemu/101':
      return {
        'host_id': 7, 'host': 'pve', 'node': 'pve1', 'type': 'qemu', 'vmid': 101, 'name': 'web',
        'status': 'running', 'cpus': 2, 'mem': 1 << 30, 'maxmem': 4 << 30, 'maxdisk': 32 << 30, 'uptime': 60,
        'ips': [], 'config': {'name': 'web', 'disks': [], 'nets': []},
        'snapshots': [], 'backups': [], 'tasks': [], 'nodes': ['pve1'], 'backup_storages': ['local'],
      };
  }
  return {'detail': 'unbekannt'};
}

Session _session({List<String> caps = const ['pve-manage', 'pve-offsite-backup']}) {
  final client = MockClient((r) async {
    if (r.method != 'GET') sent['${r.method} ${r.url.path}'] = r.body.isEmpty ? null : jsonDecode(r.body);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': caps, 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) =>
    SessionScope(session: s, child: MaterialApp(theme: RimTheme.dark(), home: child));

void _big(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4200);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

void main() {
  setUp(sent.clear);

  testWidgets('Gast: Knopf „Cloud“ nur mit Fähigkeit', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    expect(find.text('Cloud'), findsOneWidget);
    await t.pumpWidget(_wrap(_session(caps: const ['pve-manage']),
        const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    expect(find.text('Cloud'), findsNothing);
    expect(find.text('Jetzt'), findsOneWidget);
  });

  testWidgets('Cloud: Aufträge des Gasts und neuer Auftrag zu HiDrive', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(),
        const PveOffsitePage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101, name: 'web')));
    await t.pumpAndSettle();
    expect(find.text('NAS'), findsOneWidget);                 // Auftrag dieses Gasts
    expect(find.textContaining('999'), findsNothing);          // anderer Gast nicht

    await t.tap(find.text('Neu'));
    await t.pumpAndSettle();
    // HiDrive ist vorgewählt, NAS ist schon vorhanden.
    final hidrive = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'HiDrive'));
    final nas = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'NAS'));
    expect(hidrive.value, isTrue);
    expect(nas.value, isFalse);
    expect(find.textContaining('schon vorhanden'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();

    final body = sent['POST /api/backups/jobs'] as Map;
    expect(body['kind'], 'pve');
    expect(body['target_ids'], [2]);
    expect(body['encrypt'], isTrue);
    expect(body['source'], containsPair('vmid', 101));
    expect(body['source'], containsPair('host_id', 7));
    expect(body['source'], containsPair('keep_on_pve', false));
    expect(body['schedule'], containsPair('type', 'daily'));
    expect(sent.keys.where((k) => k.endsWith('/run')), isEmpty);
    expect(find.text('Auftrag angelegt.'), findsOneWidget);
  });

  testWidgets('Bearbeiten: Proxmox-Auftrag bekommt einen Ort', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), BackupJobEditPage(job: _pveJob())));
    await t.pumpAndSettle();
    expect(find.text('WOHIN'), findsOneWidget);
    expect(find.text('Verschlüsseln (empfohlen)'), findsNothing);   // nur Proxmox-Speicher
    await t.tap(find.text('nur Proxmox-Speicher'));
    await t.pumpAndSettle();
    await t.tap(find.text('HiDrive (hidrive)').last);
    await t.pumpAndSettle();
    expect(find.text('Verschlüsseln (empfohlen)'), findsOneWidget);
    expect(find.text('Kopie zusätzlich in Proxmox behalten'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();
    final body = sent['PUT /api/backups/jobs/5'] as Map;
    expect(body['target_id'], 2);
    expect(body['encrypt'], isTrue);
    expect(body['keep_last'], 14);
  });

  testWidgets('Bearbeiten: ältere Server ohne Fähigkeit – kein Ort', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(caps: const ['pve-manage']), BackupJobEditPage(job: _pveJob())));
    await t.pumpAndSettle();
    expect(find.text('WOHIN'), findsNothing);
    expect(find.text('ORT'), findsNothing);
  });
}
