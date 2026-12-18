// ---------------------------------------------------------------------------
// Datei:        test/pve_manage_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.17.12.00.00
//
// Beschreibung: Proxmox komplett verwalten gegen einen simulierten Server:
//               Reiter je nach Fähigkeit, Übersicht mit Knoten und Gästen,
//               Gast-Seite (Starten, Stopp nur mit Wort, Snapshot anlegen,
//               Task-Dialog), Knoten-Seite, Hosts verbinden.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/pve_manage.dart';
import 'package:rimperio_app/screens/pve_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

const upid = 'UPID:pve1:0000ABCD:0012ABCD:65A1B2C3:qmstart:101:root@pam!rimperio:';
final sent = <String, Object?>{};
final calls = <String>[];

Object? _route(http.Request r) {
  final p = r.url.path;
  if (r.method != 'GET') return {'upid': upid};
  switch (p) {
    case '/api/pve/manage':
      return {
        'hosts': [
          {
            'host_id': 7, 'host': 'pve-cluster', 'cluster': 'firma', 'quorate': true, 'error': null,
            'nodes': [
              {'node': 'pve1', 'status': 'online', 'cpu': 0.12, 'maxcpu': 16, 'mem': 8 << 30, 'maxmem': 64 << 30,
               'disk': 20 << 30, 'maxdisk': 100 << 30, 'uptime': 90000},
            ],
            'guests': [
              {'vmid': 101, 'name': 'web', 'node': 'pve1', 'type': 'qemu', 'status': 'running', 'cpu': 0.05,
               'maxcpu': 2, 'mem': 1 << 30, 'maxmem': 4 << 30, 'tags': ['prod'], 'lock': null,
               'agent': {'agent_uid': 'u1', 'hostname': 'web01'}},
              {'vmid': 200, 'name': 'dns', 'node': 'pve1', 'type': 'lxc', 'status': 'stopped', 'tags': []},
            ],
            'templates': [],
            'storages': [
              {'storage': 'local', 'node': 'pve1', 'status': 'available', 'content': ['backup'], 'shared': false,
               'disk': 1 << 30, 'maxdisk': 10 << 30},
            ],
          },
        ],
        'totals': {'nodes': 1, 'guests': 2, 'running': 1},
      };
    case '/api/pve/manage/7/guests/pve1/qemu/101':
      return {
        'host_id': 7, 'host': 'pve-cluster', 'node': 'pve1', 'type': 'qemu', 'vmid': 101, 'name': 'web',
        'status': 'running', 'qmpstatus': 'running', 'lock': null, 'cpu': 0.05, 'cpus': 2,
        'mem': 1 << 30, 'maxmem': 4 << 30, 'disk': 0, 'maxdisk': 32 << 30, 'netin': 1000, 'netout': 2000,
        'uptime': 3600, 'ips': ['10.0.0.10'], 'default_storage': 'local',
        'agent': {'agent_uid': 'u1', 'hostname': 'web01'},
        'config': {
          'name': 'web', 'cores': 2, 'sockets': 1, 'memory': 4096, 'onboot': true, 'protection': false,
          'agent': true, 'tags': ['prod'], 'ostype': 'l26',
          'disks': [
            {'key': 'scsi0', 'value': 'local-lvm:vm-101-disk-0,size=32G', 'size': '32G', 'cdrom': false, 'resizable': true},
          ],
          'nets': [
            {'key': 'net0', 'value': 'virtio=BC:24:11:AA:BB:CC,bridge=vmbr0', 'mac': 'BC:24:11:AA:BB:CC', 'bridge': 'vmbr0', 'ip': ''},
          ],
        },
        'snapshots': [
          {'name': 'vor_update', 'description': 'RIMPERIO', 'snaptime': 1765000000, 'vmstate': false},
        ],
        'backups': [
          {'volid': 'local:backup/vzdump-qemu-101.vma.zst', 'storage': 'local', 'size': 2 << 30,
           'ctime': 1765000000, 'notes': 'web', 'protected': false},
        ],
        'tasks': [
          {'upid': upid, 'node': 'pve1', 'type': 'qmstart', 'id': '101', 'user': 'root@pam', 'starttime': 1765000000,
           'endtime': 1765000005, 'status': 'OK', 'ok': true, 'running': false},
        ],
        'nodes': ['pve1', 'pve2'],
        'backup_storages': ['local'],
      };
    case '/api/pve/manage/7/task':
      return {'upid': upid, 'node': 'pve1', 'type': 'qmstart', 'id': '101', 'status': 'OK', 'ok': true,
              'running': false, 'starttime': 1765000000, 'log': ['TASK OK']};
    case '/api/pve/manage/7/nodes/pve1':
      return {
        'node': 'pve1', 'cpu': 0.1, 'wait': 0.01, 'loadavg': ['0.5', '0.4', '0.3'], 'cpu_model': 'Xeon',
        'cpus': 16, 'sockets': 1, 'mem': 8 << 30, 'maxmem': 64 << 30, 'swap': 0, 'maxswap': 8 << 30,
        'rootfs': 10 << 30, 'maxrootfs': 100 << 30, 'uptime': 90000, 'kernel': 'Linux 6.8', 'pveversion': 'pve-manager/8.3.0',
        'storages': [
          {'storage': 'local', 'type': 'dir', 'active': true, 'shared': false, 'content': ['backup', 'iso'],
           'used': 1 << 30, 'total': 10 << 30},
        ],
        'services': [{'name': 'pvedaemon', 'state': 'running'}],
        'tasks': [],
      };
    case '/api/pve/manage/7/tasks':
      return {'items': []};
    case '/api/patching/pve/hosts':
      return [
        {'id': 7, 'name': 'pve-cluster', 'url': 'https://10.0.0.5:8006', 'auth_type': 'token',
         'token_id': 'root@pam!rimperio', 'username': '', 'secret_set': true, 'secret_id': 4, 'secret_in_vault': true,
         'verify_tls': false, 'enabled': true,
         'default_storage': 'local', 'last_ok_at': '2026-12-12T10:00:00Z', 'last_error': null, 'guests': []},
      ];
    case '/api/pve/updates':
      return {'hosts': [], 'jobs': [], 'total': 0};
  }
  return {'detail': 'unbekannt'};
}

Session _session({List<String> caps = const ['pve-updates', 'pve-patching', 'pve-manage'], bool admin = true}) {
  final client = MockClient((r) async {
    calls.add('${r.method} ${r.url.path}');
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
    calls.clear();
  });

  testWidgets('Reiter: mit pve-manage Übersicht, Tasks, Hosts – ohne die alten', (t) async {
    await t.pumpWidget(_wrap(_session(), const PvePage()));
    await t.pumpAndSettle();
    for (final tab in ['Übersicht', 'Updates', 'Patch-Lauf', 'Tasks', 'Hosts']) {
      expect(find.widgetWithText(Tab, tab), findsOneWidget, reason: tab);
    }
    expect(find.widgetWithText(Tab, 'Gäste'), findsNothing);

    await t.pumpWidget(_wrap(_session(caps: const ['pve-updates']), const PvePage()));
    await t.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Knoten & Updates'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Gäste'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Übersicht'), findsNothing);
  });

  testWidgets('Übersicht: Knoten, Gäste, Filter', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const Scaffold(body: PveOverviewTab())));
    await t.pumpAndSettle();
    expect(find.text('PVE-CLUSTER · CLUSTER FIRMA'), findsOneWidget);
    expect(find.text('pve1'), findsOneWidget);
    expect(find.text('101 · web'), findsOneWidget);
    expect(find.text('200 · dns'), findsOneWidget);
    expect(find.textContaining('Rechner web01'), findsOneWidget);
    await t.tap(find.text('Laufend'));
    await t.pumpAndSettle();
    expect(find.text('200 · dns'), findsNothing);
    await t.enterText(find.byType(TextField), 'prod');
    await t.pumpAndSettle();
    expect(find.text('101 · web'), findsOneWidget);
  });

  testWidgets('Gast: Starten, Stopp mit Wort, Snapshot', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    expect(find.text('101 · web'), findsOneWidget);
    expect(find.text('vor_update'), findsOneWidget);
    expect(find.textContaining('local:backup').evaluate().isEmpty, isTrue); // volid steht erst im Dialog
    expect(find.text('scsi0 · 32G'), findsOneWidget);
    expect(find.text('Rechner web01 öffnen'), findsOneWidget);

    // Neustart: ohne Rückfrage, Task-Dialog meldet „Fertig.“
    await t.tap(find.text('Neustart'));
    await t.pumpAndSettle();
    expect(sent['POST /api/pve/manage/7/guests/pve1/qemu/101/power'], {'action': 'reboot', 'confirm': ''});
    expect(find.text('Fertig.'), findsOneWidget);
    await t.tap(find.text('Schließen'));
    await t.pumpAndSettle();

    // Stopp: erst nach dem Wort STOP
    sent.clear();
    await t.tap(find.text('Stopp'));
    await t.pumpAndSettle();
    expect(find.text('Zur Bestätigung STOP eingeben'), findsOneWidget);
    await t.tap(find.text('Abbrechen'));
    await t.pumpAndSettle();
    expect(sent, isEmpty);

    // Snapshot anlegen
    await t.tap(find.text('Anlegen'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'test_snap');
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();
    final body = sent['POST /api/pve/manage/7/guests/pve1/qemu/101/snapshots'] as Map;
    expect(body['name'], 'test_snap');
    expect(body['vmstate'], false);
  });

  testWidgets('Gast: Leser sehen keine Knöpfe', (t) async {
    _big(t);
    await t.pumpWidget(
        _wrap(_session(admin: false), const PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101)));
    await t.pumpAndSettle();
    expect(find.text('vor_update'), findsOneWidget);
    expect(find.text('Neustart'), findsNothing);
    expect(find.text('Anlegen'), findsNothing);
    expect(find.byType(PopupMenuButton<String>), findsNothing);
  });

  testWidgets('Knoten: Zustand, Speicher, Dienste', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const PveNodePage(hostId: 7, node: 'pve1')));
    await t.pumpAndSettle();
    expect(find.text('pve-manager/8.3.0'), findsOneWidget);
    expect(find.text('local · dir'), findsOneWidget);
    expect(find.text('pvedaemon'), findsOneWidget);
  });

  testWidgets('Hosts: Liste und Verbinden-Formular', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const Scaffold(body: PveHostsTab())));
    await t.pumpAndSettle();
    expect(find.text('pve-cluster'), findsOneWidget);
    expect(find.text('Token root@pam!rimperio'), findsOneWidget);
    await t.tap(find.text('Proxmox verbinden'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Adresse'), '10.0.0.9');
    await t.enterText(find.widgetWithText(TextField, 'Passwort'), 'geheim');
    await t.tap(find.widgetWithText(FilledButton, 'Verbinden'));
    await t.pumpAndSettle();
    final body = sent['POST /api/patching/pve/hosts/connect'] as Map;
    expect(body['url'], '10.0.0.9');
    expect(body['username'], 'root@pam');
    expect(body['password'], 'geheim');
    expect(body.containsKey('host_id'), isFalse);
  });

  testWidgets('Hosts: Zugang (Tresor) nur mit system-access-pve', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const Scaffold(body: PveHostsTab())));
    await t.pumpAndSettle();
    expect(find.text('Login im Tresor'), findsOneWidget);
    await t.tap(find.byType(PopupMenuButton<String>).first);
    await t.pumpAndSettle();
    expect(find.text('Zugang (Tresor)'), findsNothing); // älterer Server
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await t.pumpWidget(_wrap(
        _session(caps: const ['pve-updates', 'pve-patching', 'pve-manage', 'system-access', 'system-access-pve']),
        const Scaffold(body: PveHostsTab())));
    await t.pumpAndSettle();
    await t.tap(find.byType(PopupMenuButton<String>).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Zugang (Tresor)'));
    await t.pumpAndSettle();
    expect(find.text('Zugang · pve-cluster'), findsOneWidget);
    expect(calls, contains('GET /api/vault/systems/pve/7'));
  });

  testWidgets('Schmales Handy (360 dp): nichts läuft über', (t) async {
    t.view.physicalSize = const Size(720, 1400);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    for (final page in const [
      Scaffold(body: PveOverviewTab()),
      PveGuestPage(hostId: 7, node: 'pve1', type: 'qemu', vmid: 101),
      PveNodePage(hostId: 7, node: 'pve1'),
      Scaffold(body: PveHostsTab()),
      PvePage(),
    ]) {
      await t.pumpWidget(_wrap(_session(), page));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '${page.runtimeType}');
    }
  });
}
