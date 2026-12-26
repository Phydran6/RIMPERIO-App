// ---------------------------------------------------------------------------
// Datei:        test/pages_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.26.15.53.25
//
// Beschreibung: Die neuen Bereiche gegen einen simulierten Server: Logs
//               ansehen (ohne Info/Hinweis, Filter ohne „ab“), Logs suchen
//               (mit Info/Hinweis), Log-Bereich, Installieren-Reiter,
//               DB-Updates, Proxmox (Patch-Lauf, Zeitplan), NAS, Backup. Prüft vor allem, dass nichts abstürzt
//               oder überläuft und die richtigen Anfragen rausgehen.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/backups_page.dart';
import 'package:rimperio_app/screens/db_updates_page.dart';
import 'package:rimperio_app/screens/log_hub_page.dart';
import 'package:rimperio_app/screens/logs_page.dart';
import 'package:rimperio_app/screens/nas_page.dart';
import 'package:rimperio_app/screens/patches_page.dart';
import 'package:rimperio_app/screens/pve_page.dart';
import 'package:rimperio_app/screens/systems_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <Uri>[];
final posted = <String, Object?>{};

Map<String, dynamic> _log(int id, String level, String summary) => {
      'id': id,
      'ts': '2026-11-23T05:00:00',
      'host': 'srv1',
      'level': level,
      'source': 'sshd',
      'message': 'raw $id',
      'summary': summary,
      'category': 'auth',
      'category_label': 'Anmeldung',
      'has_hint': true,
      'repeat': id == 1 ? 12 : null,
    };

Object? _route(http.Request r) {
  final p = r.url.path;
  switch (p) {
    case '/api/app/logs':
      return {
        // Die Info-Zeile schickt hier ein Server, der exclude_low nicht kennt.
        'items': [
          _log(1, 'critical', 'Arbeitsspeicher voll – Prozess java wurde beendet'),
          _log(2, 'warning', 'SSH-Anmeldung fehlgeschlagen'),
          _log(3, 'info', 'Dienst gestartet'),
        ],
        'has_more': false,
        'next_before_id': null,
        'newest_id': 2,
      };
    case '/api/log-handling/overview':
      return {
        'tiers': {'debug': 1, 'info': 7, 'notice': 14, 'warning': 60, 'error': 180, 'critical': 365},
        'default_tiers': {'debug': 1, 'info': 7, 'notice': 14, 'warning': 60, 'error': 180, 'critical': 365},
        'global_days': 90,
        'dedup': {'enabled': true, 'window_seconds': 300},
        'rules': [],
        'last_24h': {'info': 120000, 'notice': 3000, 'warning': 12, 'error': 2},
      };
    case '/api/app/patching/open':
      return {
        'hosts': [
          {
            'agent_uid': 'u1', 'host': 'web01', 'platform': 'linux', 'online': true, 'snapshot_possible': true,
            'active_run': null, 'installable': 2, 'counts': {'approved': 1, 'auto': 1, 'needs_approval': 1},
            'items': [
              {'id': 1, 'title': 'openssl 3.0.15', 'kind': 'os', 'status': 'auto', 'status_label': 'automatisch',
               'installable': true, 'security': true, 'to': '3.0.15'},
              {'id': 2, 'title': 'db (postgres:16)', 'kind': 'docker', 'status': 'approved', 'status_label': 'freigegeben',
               'installable': true, 'db': true},
              {'id': 3, 'title': 'Kernel 6.1', 'kind': 'os', 'status': 'needs_approval', 'status_label': 'Freigabe nötig',
               'installable': false, 'reboot': true},
            ],
          },
        ],
        'totals': {'hosts': 1, 'installable': 2, 'needs_approval': 1, 'reviewing': 0},
      };
    case '/api/pve/updates':
      return {'hosts': [], 'jobs': [], 'total': 0};
    case '/api/patching/pve/hosts':
      return [];
    case '/api/pve/patching':
      return {
        'hosts': [
          {
            'host_id': 7, 'host': 'pve-cluster', 'window_open': false, 'next_window': '2026-11-28T02:00:00Z',
            'running': null,
            'config': {'enabled': true, 'days': [5], 'start': '03:00', 'duration_minutes': 240,
                       'reboot': 'kernel', 'refresh': true, 'only_security': false, 'timezone': 'Europe/Berlin'},
          },
        ],
        'runs': [],
        'history': [
          {'id': 'abc', 'host': 'pve-cluster', 'status': 'succeeded', 'started_at': '2026-11-21T02:00:00Z',
           'trigger': 'schedule', 'nodes': []},
        ],
        'reboot_modes': ['never', 'kernel', 'always'],
      };
    case '/api/app/patching/approvals':
      return {
        'items': [
          {'id': 7, 'host': 'web01', 'agent_uid': 'u1', 'kind': 'os', 'platform': 'linux',
           'title': 'openssh-server', 'from': '9.6p1-3', 'to': '9.6p1-4', 'security': true, 'urgent': true,
           'reboot': false, 'status': 'needs_approval', 'tier': 'critical', 'tier_label': 'Kritisch',
           'urgency': 'immediate', 'urgency_label': 'sofort', 'escalated': false,
           'reason': 'Regel „Anmeldung / Zugang“ · Kritisch: nie ohne Freigabe', 'ai': null, 'advisories': []},
          {'id': 8, 'host': 'web02', 'agent_uid': 'u2', 'kind': 'os', 'platform': 'linux',
           'title': 'htop', 'security': false, 'urgent': false, 'reboot': false, 'status': 'needs_approval',
           'tier': 'important', 'tier_label': 'Wichtig', 'urgency': 'low', 'urgency_label': 'irgendwann',
           'escalated': true, 'reason': 'hochgestuft', 'ai': null, 'advisories': []},
        ],
      };
    case '/api/app/patching/runs':
      return {'items': []};
    case '/api/db-updates':
      return {
        'candidates': [
          {'agent_uid': 'u1', 'hostname': 'web01', 'container': 'db-1', 'image': 'postgres:16', 'engine': 'postgres',
           'update_available': true, 'migration': null},
        ],
        'items': [
          {'id': 1, 'hostname': 'web01', 'container': 'db-1', 'status': 'awaiting_approval',
           'status_label': 'wartet auf Freigabe', 'old_version': '16.4', 'new_version': '17.2', 'can_approve': true},
        ],
      };
    case '/api/nas':
      return [
        {'id': 1, 'name': 'DS920+', 'vendor_label': 'Synology DSM', 'status': 'warning', 'model': 'DS920+',
         'firmware': 'DSM 7.2.1-69057 Update 5', 'last_ok_at': '2026-11-26T19:58:21Z', 'temperature': 41,
         'updates_summary': {'dsm': 'DSM 7.2.2-72806', 'packages': 1, 'checked_at': '2026-11-26T19:58:21Z'},
         'volumes': [{'name': '/volume1', 'percent': 85.7, 'status': 'normal'}],
         'problems': [{'level': 'warning', 'what': 'volfull:v1', 'text': 'Volume /volume1 zu 86 % belegt'}]},
        {'id': 2, 'name': 'DS224-Filiale', 'vendor_label': 'Synology DSM', 'status': 'ok', 'model': 'DS224+',
         'firmware': 'DSM 7.2.2-72806', 'last_ok_at': '2026-11-26T19:58:21Z',
         'updates_summary': {'dsm': null, 'packages': 0, 'checked_at': '2026-11-26T19:58:21Z'},
         'volumes': [], 'problems': [], 'via_agent_id': 9,
         'via_agent': {'id': 9, 'hostname': 'DS224-Filiale', 'site': 'Filiale', 'on_nas': true, 'ready': true}},
      ];
    case '/api/nas/1':
      return {
        'id': 1, 'name': 'DS920+', 'vendor': 'synology', 'vendor_label': 'Synology DSM', 'status': 'warning',
        'url': 'https://10.0.0.5:5001',
        'busy': false, 'snmp_device_id': 3, 'last_error': null,
        'problems': [{'level': 'warning', 'what': 'volfull:v1', 'text': 'Volume /volume1 zu 86 % belegt'}],
        'state': {
          'system': {'model': 'DS920+', 'firmware': 'DSM 7.2.1-69057 Update 5', 'temperature': 41, 'uptime': '10:00:00'},
          'load': {'cpu': 9, 'mem': 37},
          'volumes': [{'name': '/volume1', 'status': 'normal', 'percent': 85.7, 'used': 3e12, 'total': 3.5e12}],
          'disks': [{'name': 'Laufwerk 1', 'model': 'WD40EFRX', 'status': 'normal', 'smart': 'normal', 'temp': 34, 'size': 4e12}],
          'backup_tasks': [{'id': 3, 'name': 'USB-Sicherung', 'last_time': '2026/11/25 02:00', 'last_result': 'done'}],
        },
        'updates': {
          'checked_at': '2026-11-26T19:58:21Z',
          'dsm': {'available': true, 'version': 'DSM 7.2.2-72806'},
          'packages': [{'id': 'Docker', 'name': 'Container Manager', 'installed': '20.10.23-1437', 'available': '24.0.2-1535'}],
        },
        'jobs': [
          {'id': 2, 'kind': 'package_update', 'status': 'done', 'started_at': '2026-11-26T19:58:30Z', 'error': null,
           'log': [{'at': '2026-11-26T19:58:30Z', 'text': 'Docker: ok'}]},
        ],
      };
    case '/api/nas/2':
      return {
        'id': 2, 'name': 'DS224-Filiale', 'vendor': 'synology', 'vendor_label': 'Synology DSM', 'status': 'ok',
        'url': 'https://127.0.0.1:5001', 'busy': false, 'last_error': null, 'problems': [], 'jobs': [],
        'state': {'system': {'model': 'DS224+', 'firmware': 'DSM 7.2.2-72806'}},
        'updates': {'dsm': {'available': false}, 'packages': []},
        'via_agent_id': 9,
        'via_agent': {'id': 9, 'agent_uid': 'nas-uid-9', 'hostname': 'DS224-Filiale', 'site': 'Filiale',
                      'on_nas': true, 'ready': true},
      };
    case '/api/backups/overview':
      return {'jobs': 2, 'enabled': 2, 'ok': 1, 'failed': 1, 'overdue': 0, 'targets': 1, 'stored_bytes': 20480,
              'key': {'name': 'Backup-Schlüssel', 'backend': 'vaultwarden'}, 'vault_active': true};
    case '/api/backups/jobs':
      return [
        {'id': 1, 'name': 'RIMPERIO täglich', 'kind': 'rimperio', 'kind_label': 'RIMPERIO-Server', 'source_label': 'Bereiche: Standard',
         'target': {'id': 1, 'name': 'NAS SMB', 'kind': 'smb'}, 'encrypt': true, 'overdue': false, 'running': false,
         'next_run_at': '2026-11-27T01:30:00Z',
         'last_run': {'status': 'done', 'started_at': '2026-11-26T19:54:40Z', 'size_bytes': 8776, 'error': null}},
        {'id': 2, 'name': 'Pi Ordner', 'kind': 'files', 'kind_label': 'Ordner auf einem Rechner', 'source_label': 'pi: /etc',
         'target': {'id': 1, 'name': 'NAS SMB', 'kind': 'smb'}, 'encrypt': true, 'overdue': true, 'running': false,
         'next_run_at': null, 'last_run': {'status': 'error', 'started_at': '2026-11-26T19:54:40Z', 'error': 'Rechner offline'}},
      ];
    case '/api/patching/systems':
      return [
        {'agent_uid': 'u1', 'hostname': 'web01', 'platform': 'linux', 'status': 'pending', 'required': true,
         'online': true, 'detecting': false, 'detected_count': 3, 'confirmed_count': 0, 'new_count': 0,
         'gone_count': 0, 'last_check': null, 'error': null},
        {'agent_uid': 'u2', 'hostname': 'pve1', 'platform': 'linux', 'status': 'confirmed', 'required': true,
         'online': true, 'detecting': false, 'detected_count': 2, 'confirmed_count': 2, 'new_count': 0,
         'gone_count': 0, 'last_check': {'ok': false, 'at': '2026-11-30T10:00:00Z', 'context': 'x', 'problems': ['a']},
         'error': null},
        for (final (host, check) in [('ok1', {'ok': true, 'at': '2026-11-30T10:00:00Z'}), ('neu1', null)])
          {'agent_uid': host, 'hostname': host, 'platform': 'linux', 'status': 'confirmed', 'required': true,
           'online': false, 'detecting': false, 'detected_count': 1, 'confirmed_count': 1, 'new_count': 0,
           'gone_count': 0, 'last_check': check, 'error': null},
      ];
    case '/api/patching/agents/u1/systems':
    case '/api/patching/agents/u1/systems/confirm':
      return {
        'agent_uid': 'u1', 'hostname': 'web01', 'status': 'pending', 'required': true, 'detecting': false,
        'detected_at': '2026-11-30T10:00:00Z', 'confirmed_at': null, 'confirmed_by': '', 'last_check': null,
        'error': null, 'new': [], 'gone': [], 'confirmed': [],
        'detected': [
          {'kind': 'service', 'name': 'nginx.service', 'label': 'nginx.service', 'kind_label': 'Dienst'},
          {'kind': 'service', 'name': 'cron.service', 'label': 'cron.service', 'kind_label': 'Dienst'},
          {'kind': 'container', 'name': 'db', 'label': 'db', 'kind_label': 'Container'},
        ],
      };
    case '/api/patching/agents/u3/systems':
    case '/api/patching/agents/u3/systems/confirm':
      return {
        'agent_uid': 'u3', 'hostname': 'app01', 'status': 'confirmed', 'required': true, 'detecting': false,
        'detected_at': '2026-12-26T10:00:00Z', 'rated_at': null, 'confirmed_at': '2026-12-26T10:00:00Z',
        'confirmed_by': 'admin', 'last_check': null, 'error': null, 'new': [], 'gone': [], 'confirmed': [],
        'detected': [
          for (final (name, on, source, reason) in [
            ('nginx.service', true, 'rule', 'zentraler Dienst'),
            ('user@1000.service', false, 'rule', 'läuft nur zeitweise'),
            ('foo.service', false, 'ai', 'Hilfsdienst'),
          ])
            {'kind': 'service', 'name': name, 'label': name, 'important': on, 'suggested': on, 'confirmed': on,
             'source': source, 'reason': reason},
        ],
      };
    case '/api/backups/runs':
      return [
        {'id': 5, 'job_name': 'RIMPERIO täglich', 'status': 'done', 'started_at': '2026-11-26T19:54:40Z', 'size_bytes': 8776,
         'location': r'\\10.0.0.5\Backup\rimperio\x.zip.rimpbak', 'file_name': 'x.zip.rimpbak', 'detail': {'target_id': 1},
         'log': [{'text': 'Abgelegt'}], 'error': null},
      ];
  }
  return {'detail': 'unbekannt'};
}

Session _session() {
  final client = MockClient((r) async {
    requests.add(r.url);
    if (r.method == 'POST') posted[r.url.path] = r.body.isEmpty ? null : jsonDecode(r.body);
    final body = _route(r);
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': [
        'log-handling', 'patch-installable', 'db-updates', 'patch-approvals', 'remote-console',
        'pve-updates', 'pve-patching', 'nas', 'backup-jobs',
      ],
      'version': 'test',
    },
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
    'filters': {'hostnames': ['srv1', 'web01']},
  };
  return s;
}

Widget _wrap(Session s, Widget child) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void main() {
  setUp(requests.clear);

  testWidgets('Logs ansehen: ohne Info/Hinweis, Filter ohne „ab“', (t) async {
    await t.pumpWidget(_wrap(_session(), const Scaffold(body: LogsPage())));
    await t.pumpAndSettle();
    expect(find.text('Arbeitsspeicher voll – Prozess java wurde beendet'), findsOneWidget);
    expect(find.text('Kritisch'), findsOneWidget);
    expect(find.text('Fehler'), findsOneWidget);
    expect(find.text('Warnung'), findsOneWidget);
    expect(find.text('Info'), findsNothing);
    expect(find.text('Hinweis'), findsNothing);
    expect(find.textContaining('ab '), findsNothing);
    expect(find.text('×12'), findsOneWidget);
    expect(find.text('Dienst gestartet'), findsNothing); // Info nie beim Ansehen
    final q = requests.firstWhere((u) => u.path == '/api/app/logs').queryParameters;
    expect(q['exclude_low'], 'true');

    await t.tap(find.text('Fehler'));
    await t.pumpAndSettle();
    final q2 = requests.lastWhere((u) => u.path == '/api/app/logs').queryParameters;
    expect(q2['levels'], 'error');
    expect(q2.containsKey('exclude_low'), isFalse);
  });

  testWidgets('Logs suchen: Info und Hinweis wählbar', (t) async {
    await t.pumpWidget(_wrap(_session(), const Scaffold(body: LogsPage(mode: LogMode.search, initialSearch: 'ssh'))));
    await t.pumpAndSettle();
    expect(find.text('Info'), findsOneWidget);
    expect(find.text('Hinweis'), findsOneWidget);
    expect(find.text('Dienst gestartet'), findsOneWidget); // in der Suche schon
    await t.tap(find.text('Info'));
    await t.pumpAndSettle();
    final q = requests.lastWhere((u) => u.path == '/api/app/logs').queryParameters;
    expect(q['levels'], 'info');
    expect(q['search'], 'ssh');
  });

  testWidgets('Log-Bereich zeigt alle Einstiege', (t) async {
    t.view.physicalSize = const Size(1080, 2600);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session(), const LogHubPage()));
    await t.pumpAndSettle();
    for (final s in ['Logs ansehen', 'Logs suchen', 'Themenbereiche', 'Rauschen & Sperren', 'Sperrregeln', 'Aufbewahrung']) {
      expect(find.text(s), findsOneWidget);
    }
  });

  testWidgets('Installieren-Reiter: je Rechner und „Alle installieren“', (t) async {
    await t.pumpWidget(_wrap(_session(), const PatchesPage(initialTab: 1)));
    await t.pumpAndSettle();
    expect(find.text('web01'), findsOneWidget);
    expect(find.text('Alle installieren (2)'), findsOneWidget);
    expect(find.text('Installieren (2)'), findsOneWidget);
    expect(find.text('DB mit Probelauf'), findsOneWidget);
    expect(find.text('Freigeben (1)'), findsOneWidget); // Freigabe direkt hier
  });

  testWidgets('Freigaben: Stufe und Dringlichkeit', (t) async {
    await t.pumpWidget(_wrap(_session(), const PatchesPage()));
    await t.pumpAndSettle();
    expect(find.text('openssh-server'), findsOneWidget);
    expect(find.text('Kritisch'), findsOneWidget);
    expect(find.text('sofort'), findsOneWidget);
    expect(find.text('Wichtig ↑'), findsOneWidget); // hochgestuft
    expect(find.text('irgendwann'), findsOneWidget);
    await t.tap(find.text('openssh-server'));
    await t.pumpAndSettle();
    expect(find.textContaining('nie ohne Freigabe installiert'), findsOneWidget);
    expect(find.textContaining('nicht erst im Wartungsfenster'), findsOneWidget);
  });

  testWidgets('Installieren aus „Geräte“: nur dieser Rechner', (t) async {
    await t.pumpWidget(_wrap(_session(), const PatchesPage(initialTab: 1, agentUid: 'anders', host: 'db02')));
    await t.pumpAndSettle();
    expect(find.text('Updates · db02'), findsOneWidget);
    expect(find.text('web01'), findsNothing);
  });

  testWidgets('Proxmox: Patch-Lauf mit Zeitplan und Verlauf', (t) async {
    t.view.physicalSize = const Size(1080, 2800);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session(), const PvePage()));
    await t.pumpAndSettle();
    expect(find.text('Patch-Lauf'), findsOneWidget);
    await t.tap(find.text('Patch-Lauf'));
    await t.pumpAndSettle();
    expect(find.text('pve-cluster'), findsWidgets);
    expect(find.text('Alle Knoten patchen'), findsOneWidget);
    expect(find.textContaining('Zeitplan an: Sa ab 03:00'), findsOneWidget);
    expect(find.text('pve-cluster · erfolgreich'), findsOneWidget);
    await t.tap(find.text('Zeitplan'));
    await t.pumpAndSettle();
    expect(find.text('Zeitplan pve-cluster'), findsOneWidget);
    expect(find.text('Speichern'), findsOneWidget);
  });

  testWidgets('DB-Updates: Vorgang und Container', (t) async {
    await t.pumpWidget(_wrap(_session(), const DbUpdatesPage()));
    await t.pumpAndSettle();
    expect(find.text('web01 / db-1'), findsOneWidget);
    expect(find.text('Update prüfen'), findsOneWidget);
    expect(find.text('Freigabe'), findsOneWidget);
  });

  testWidgets('NAS: Liste und Detail mit Updates', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session(), const NasPage()));
    await t.pumpAndSettle();
    expect(find.text('DS920+'), findsOneWidget);
    expect(find.text('DSM DSM 7.2.2-72806'), findsOneWidget);
    expect(find.text('1 Pakete'), findsOneWidget);
    expect(find.text('über Agent auf dem NAS · Filiale'), findsOneWidget);
    await t.tap(find.text('DS920+'));
    await t.pumpAndSettle();
    expect(find.text('Container Manager'), findsOneWidget);
    expect(find.text('Installieren'), findsOneWidget);
    expect(find.text('Alle 1 Pakete aktualisieren'), findsOneWidget);
    expect(find.text('USB-Sicherung'), findsOneWidget);
    expect(requests.any((u) => u.path == '/api/nas/1'), isTrue);
    // Kein Agent auf dem NAS: nur der Hinweis, kein Knopf
    expect(find.textContaining('RIMPERIO-Paket aufs NAS'), findsOneWidget);
  });

  testWidgets('NAS: Shell über den Agent auf dem NAS', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session(), const NasDetailPage(id: 2)));
    await t.pumpAndSettle();
    expect(find.text('Shell auf dem NAS'), findsOneWidget);
    expect(find.textContaining('RIMPERIO-Paket aufs NAS'), findsNothing);
    await t.tap(find.text('Shell auf dem NAS'));
    await t.pumpAndSettle();
    expect(find.textContaining('als Paketbenutzer, ohne root'), findsOneWidget);
    expect(find.textContaining('rimperio@'), findsNothing);
  });

  testWidgets('NAS: ohne Konsolen-Recht kein Shell-Knopf', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    final s = _session();
    s.bootstrap!['user'] = {'username': 'leser', 'is_admin': false, 'role': 'viewer'};
    await t.pumpWidget(_wrap(s, const NasDetailPage(id: 2)));
    await t.pumpAndSettle();
    expect(find.text('DS224-Filiale'), findsOneWidget);
    expect(find.text('Shell auf dem NAS'), findsNothing);
  });

  testWidgets('Backup: Aufträge und Verlauf', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session(), const BackupsPage()));
    await t.pumpAndSettle();
    expect(find.text('RIMPERIO täglich'), findsOneWidget);
    expect(find.text('Pi Ordner'), findsOneWidget);
    expect(find.text('Rechner offline'), findsOneWidget);
    expect(find.text('überfällig'), findsOneWidget);
    await t.tap(find.byIcon(Icons.history_rounded));
    await t.pumpAndSettle();
    expect(find.text('Backup-Verlauf'), findsOneWidget);
    expect(find.text('RIMPERIO täglich'), findsOneWidget);
  });

  testWidgets('Systemliste: erkannt, Häkchen, einmal bestätigen', (t) async {
    t.view.physicalSize = const Size(1080, 2800);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    posted.clear();
    await t.pumpWidget(_wrap(_session(), const SystemsPage()));
    await t.pumpAndSettle();
    expect(find.text('1 Rechner warten auf Bestätigung'), findsOneWidget);
    expect(find.text('wartet auf Bestätigung'), findsOneWidget);
    expect(find.text('pve1'), findsOneWidget);
    // Jedes Schild benennt, was seine Farbe meint – nie „bestätigt“ in Rot.
    expect(find.text('Problem'), findsOneWidget);
    expect(find.text('alle laufen'), findsOneWidget);
    expect(find.text('noch nicht geprüft'), findsOneWidget);
    expect(find.text('bestätigt'), findsNothing);
    expect(find.text('online'), findsNWidgets(2));
    expect(find.text('offline'), findsNWidgets(2));
    await t.tap(find.text('web01'));
    await t.pumpAndSettle();
    expect(find.text('DIENSTE (2)'), findsOneWidget);
    expect(find.text('CONTAINER (1)'), findsOneWidget);
    expect(find.text('Bestätigen (3)'), findsOneWidget);
    await t.tap(find.text('cron.service'));
    await t.pumpAndSettle();
    expect(find.text('Bestätigen (2)'), findsOneWidget);
    await t.tap(find.text('Bestätigen (2)'));
    await t.pumpAndSettle();
    expect(find.text('2 Systeme bestätigen?'), findsOneWidget);
    await t.tap(find.text('Bestätigen'));
    await t.pumpAndSettle();
    expect(posted['/api/patching/agents/u1/systems/confirm'], {
      'exclude': [
        {'kind': 'service', 'name': 'cron.service'}
      ]
    });
  });

  testWidgets('Systemliste: nur Wichtiges vorausgewählt, von Hand umstellbar', (t) async {
    t.view.physicalSize = const Size(1080, 2800);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    posted.clear();
    await t.pumpWidget(_wrap(_session(), const SystemDetailPage(agentUid: 'u3')));
    await t.pumpAndSettle();
    expect(find.text('Erneut bestätigen (1)'), findsOneWidget);
    expect(find.text('KI: Hilfsdienst'), findsOneWidget);
    expect(find.text('läuft nur zeitweise'), findsOneWidget);
    await t.tap(find.text('foo.service'));
    await t.pumpAndSettle();
    await t.tap(find.text('Erneut bestätigen (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bestätigen'));
    await t.pumpAndSettle();
    expect(posted['/api/patching/agents/u3/systems/confirm'], {
      'exclude': [
        {'kind': 'service', 'name': 'user@1000.service'}
      ],
      'include': [
        {'kind': 'service', 'name': 'nginx.service'},
        {'kind': 'service', 'name': 'foo.service'}
      ]
    });
  });
}
