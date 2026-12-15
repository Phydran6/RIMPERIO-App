// ---------------------------------------------------------------------------
// Datei:        test/patch_snapshots_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.15.14.00.00
//
// Beschreibung: Mehrere Snapshots auf einmal löschen gegen einen simulierten
//               Server: Sicherungen der Patch-Läufe (Auswahl, mit und ohne
//               Prüfung, Leser ohne Auswahl) und die Snapshots eines
//               Proxmox-Gasts (Auswählen, Löschauftrag mit Fortschritt).
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/patch_snapshots_page.dart';
import 'package:rimperio_app/screens/pve_manage.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final sent = <String, Object?>{};
var jobPolls = 0;

Map<String, dynamic> _snap(int id, String host, {String state = 'open'}) => {
      'run_id': id, 'host': host, 'run_status': 'succeeded', 'name': 'rimperio_20261201_0${id}0000',
      'mode': 'snapshot', 'vmid': 100 + id, 'node': 'pve1', 'created_at': '2026-12-01T01:00:00Z',
      'delete_after': '2026-12-04T01:00:00Z', 'keep': false, 'state': state, 'error': null,
    };

Object? _route(http.Request r) {
  final p = r.url.path;
  if (r.method == 'POST' && p == '/api/app/patching/snapshots/delete') {
    final ids = ((jsonDecode(r.body) as Map)['run_ids'] as List).cast<int>();
    return {'items': [for (final i in ids) {'run_id': i, 'ok': true, 'error': null}], 'queued': ids.length};
  }
  if (r.method == 'POST' && p == '/api/pve/manage/7/guests/pve1/qemu/101/snapshots/delete') {
    final names = ((jsonDecode(r.body) as Map)['names'] as List).cast<String>();
    return {'job': _job(names, running: true)};
  }
  switch (p) {
    case '/api/app/patching/snapshots':
      return {'items': [_snap(1, 'web01'), _snap(2, 'db01'), _snap(3, 'mail01', state: 'deleting')]};
    case '/api/pve/manage/7/snapshot-jobs/j1':
      jobPolls++;
      return {'job': _job(const ['alt_a', 'alt_b'], running: false)};
    case '/api/pve/manage/7/guests/pve1/qemu/101':
      return {
        'host_id': 7, 'host': 'pve', 'node': 'pve1', 'type': 'qemu', 'vmid': 101, 'name': 'web',
        'status': 'running', 'cpus': 2, 'mem': 1 << 30, 'maxmem': 4 << 30, 'maxdisk': 32 << 30, 'uptime': 60,
        'ips': [], 'config': {'name': 'web', 'disks': [], 'nets': []},
        'snapshots': [
          {'name': 'alt_a', 'description': '', 'snaptime': 1765000000, 'vmstate': false},
          {'name': 'alt_b', 'description': '', 'snaptime': 1765100000, 'vmstate': false},
        ],
        'backups': [], 'tasks': [], 'nodes': ['pve1'], 'backup_storages': [],
      };
  }
  return {'detail': 'unbekannt'};
}

Map<String, dynamic> _job(List<String> names, {required bool running}) => {
      'id': 'j1', 'host_id': 7, 'status': running ? 'running' : 'done',
      'items': [for (final n in names) {'name': n, 'status': running ? 'pending' : 'deleted', 'error': null}],
      'done': running ? 0 : names.length, 'failed': 0, 'total': names.length,
    };

Session _session({bool admin = true, List<String> caps = const ['pve-manage', 'snapshot-bulk-delete']}) {
  final client = MockClient((r) async {
    if (r.method != 'GET') sent['${r.method} ${r.url.path}'] = r.body.isEmpty ? null : jsonDecode(r.body);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': caps, 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': admin, 'role': admin ? 'admin' : 'viewer'},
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
  setUp(() {
    sent.clear();
    jobPolls = 0;
  });

  testWidgets('Sicherungen: mehrere auswählen und löschen', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const PatchSnapshotsPage()));
    await t.pump();
    await t.pump();
    expect(find.text('web01 · Snapshot'), findsOneWidget);
    expect(find.text('wird gerade gelöscht …'), findsOneWidget);

    // Alle auswählen nimmt nur, was nicht schon gelöscht wird.
    await t.tap(find.text('Alle auswählen'));
    await t.pump();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await t.tap(find.text('2 löschen'));
    await t.pumpAndSettle();
    expect(find.textContaining('alle Systeme des Rechners geprüft'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await t.pump();
    await t.pump();
    final body = sent['POST /api/app/patching/snapshots/delete'] as Map;
    expect(body['run_ids'], [1, 2]);
    expect(body['force'], false);
    expect(find.text('Sicherungen'), findsOneWidget);   // Auswahl ist wieder leer

    // Ohne Prüfung über das Menü
    sent.clear();
    await t.tap(find.text('db01 · Snapshot'));
    await t.pump();
    await t.tap(find.byType(PopupMenuButton<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('Ohne Prüfung löschen'));
    await t.pumpAndSettle();
    expect(find.textContaining('OHNE Prüfung'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await t.pump();
    await t.pump();
    final forced = sent['POST /api/app/patching/snapshots/delete'] as Map;
    expect(forced['run_ids'], [2]);
    expect(forced['force'], true);
    // Der Timer zum Nachladen (wegen „wird gerade gelöscht“) läuft noch – Seite schließen.
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Sicherungen: Leser sehen keine Auswahl', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(admin: false), const PatchSnapshotsPage()));
    await t.pump();
    await t.pump();
    expect(find.text('web01 · Snapshot'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Alle auswählen'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Gast: mehrere Snapshots auswählen und nacheinander löschen', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    await t.tap(find.text('Auswählen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Alle auswählen'));
    await t.pumpAndSettle();
    await t.tap(find.text('2 löschen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final body = sent['POST /api/pve/manage/7/guests/pve1/qemu/101/snapshots/delete'] as Map;
    expect(body['names'], ['alt_a', 'alt_b']);
    expect(find.text('Snapshots löschen · 0/2'), findsOneWidget);
    expect(jobPolls, 0);
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    await t.pump();
    expect(jobPolls, 1);
    expect(find.text('Snapshots löschen · 2/2'), findsOneWidget);
    await t.tap(find.text('Schließen'));
    await t.pumpAndSettle();
    expect(find.text('Auswählen'), findsOneWidget);
  });

  testWidgets('Gast: ohne Fähigkeit keine Mehrfachauswahl', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(caps: const ['pve-manage']),
        const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    expect(find.text('alt_a'), findsOneWidget);
    expect(find.text('Auswählen'), findsNothing);
  });
}
