// ---------------------------------------------------------------------------
// Datei:        test/backup_job_edit_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.06.48.00
//
// Beschreibung: Backup-Aufträge in der App bearbeiten, gegen einen simulierten
//               Server: Menü am Auftrag → Bearbeiten-Seite, Name, Ordner und
//               Zeitplan ändern, PUT /api/backups/jobs/{id} mit vollständigem
//               Auftrag; Wochentage nur bei „wöchentlich“; Mandanten-Konten
//               und Leser sehen kein Menü. „Weiteres Ziel“: belegte Orte
//               markiert, erster freier vorgeschlagen, je Ort ein POST mit
//               „Name → Ort“. FRITZ!Box → Sicherung: ersten Auftrag direkt
//               anlegen. Server ab 0.48.0 („backup-multi-target“): Orte
//               im Auftrag ankreuzen, PUT mit target_ids, ein POST beim
//               Anlegen, Stand je Ort, neue Aufträge je Art, Löschen, gleiche Aufträge zusammenführen.
//               Handys: Auftrag nur verschlüsselt, vom Ort zurück auf den Server.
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
import 'package:rimperio_app/screens/backups_page.dart';
import 'package:rimperio_app/screens/fritzbox_tools.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];

/// Server ab 0.48.0: Aufträge mit mehreren Orten.
bool multi = false;
List<Map<String, dynamic>>? jobsOverride;

Map<String, dynamic> _job() => {
      'id': 3,
      'name': 'Fileserver',
      'kind': 'files',
      'kind_label': 'Ordner auf einem Rechner',
      'source': {
        'agent_uid': 'a1',
        'paths': ['/etc'],
        'excludes': <String>[],
      },
      'source_label': 'fs01: /etc',
      'target_id': 1,
      'target': {'id': 1, 'name': 'NAS1', 'kind': 'smb'},
      'encrypt': true,
      'key_secret_id': null,
      'schedule': {
        'type': 'daily',
        'time': '02:30',
        'days': [6],
        'every_hours': 6,
        'tz': 'Europe/Berlin',
      },
      'keep_last': 14,
      'keep_days': 0,
      'max_age_hours': 0,
      'enabled': true,
      'note': '',
      'overdue': false,
      'last_run': null,
      'next_run_at': null,
      'running': false,
    };

Map<String, dynamic> _multiJob({int id = 3, String name = 'Fileserver', List<int> ids = const [1]}) {
  const names = {1: 'NAS1', 4: 'Wolke', 5: 'HiDrive'};
  return {
    ..._job(),
    'id': id,
    'name': name,
    'system_key': 'files:a1',
    'target_id': ids.first,
    'target_ids': ids,
    'targets': [
      for (final t in ids) {'id': t, 'name': names[t], 'kind': 'smb', 'last_run': null},
    ],
  };
}

Object? _route(http.Request r) {
  switch (r.url.path) {
    case '/api/fritzbox/7/backups':
      return {'jobs': <Object>[], 'runs': <Object>[]};
    case '/api/backups/overview':
      return {'jobs': 1, 'failed': 0, 'overdue': 0, 'stored_bytes': 0, 'key': null};
    case '/api/backups/jobs':
      if (r.method == 'POST') {
        return {..._job(), ...(jsonDecode(r.body) as Map).cast<String, dynamic>(), 'id': 9, if (multi) 'merged': false};
      }
      return jobsOverride ?? [_job()];
    case '/api/backups/jobs/3/merge':
      return {..._multiJob(), 'target_ids': [1, 4]};
    case '/api/backups/jobs/3':
      if (r.method == 'DELETE') return {'status': 'ok', 'removed': 0};
      return {..._job(), ...(jsonDecode(r.body) as Map).cast<String, dynamic>()};
    case '/api/rmm/agents':
      return [
        {'agent_uid': 'a1', 'hostname': 'fs01', 'platform': 'linux', 'online': true},
      ];
    case '/api/fritzbox':
      return [
        {'id': 7, 'name': 'Box', 'model': '7590'},
      ];
    case '/api/nas':
      return [
        {'id': 2, 'name': 'DS', 'host': '10.0.0.5', 'vendor': 'synology'},
        {'id': 3, 'name': 'TN', 'host': '10.0.0.6', 'vendor': 'truenas'},
      ];
    case '/api/nas/2/backup-tasks':
      return [
        {'id': 4, 'name': 'Nachts'},
      ];
    case '/api/mdm/devices':
      return [
        {'id': 8, 'display_name': 'Papas Handy', 'user_name': 'Papa', 'model': 'SM-A556B', 'status': 'enrolled', 'channel': 'app'},
        {'id': 9, 'display_name': 'Altes iPhone', 'user_name': '', 'model': 'iPhone 12', 'status': 'removed', 'channel': 'device'},
        {'id': 10, 'display_name': 'Arbeitshandy', 'user_name': '', 'model': 'Pixel 8', 'status': 'enrolled', 'channel': 'work'},
      ];
    case '/api/backups/runs':
      return [
        {
          'id': 71, 'job_name': 'Papas Handy', 'target_id': 5, 'target_name': 'HiDrive', 'status': 'done', 'file_name': 'papas-handy.rimpbak', 'size_bytes': 900000000,
          'started_at': '2026-12-27T02:00:00Z', 'log': <Object>[], 'detail': {'content': 'rimperio-mobile', 'device_id': 8},
        },
      ];
    case '/api/patching/pve/hosts':
      return [
        {
          'id': 1,
          'name': 'pve',
          'guests': [
            {'vmid': 101, 'name': 'web', 'type': 'lxc', 'node': 'n1'},
          ],
        },
      ];
    case '/api/backup/overview':
      return {
        'scopes': [
          {'id': 'users', 'label': 'Benutzer', 'default': true, 'sensitive': true},
        ],
      };
    case '/api/backups/targets':
      return [
        {'id': 1, 'name': 'NAS1', 'kind': 'smb', 'enabled': true},
        {'id': 2, 'name': 'Server-Ordner', 'kind': 'local', 'enabled': true},
        {'id': 4, 'name': 'Wolke', 'kind': 's3', 'enabled': true},
        {'id': 5, 'name': 'HiDrive', 'kind': 'hidrive', 'enabled': true},
      ];
  }
  return {'detail': 'unbekannt'};
}

Session _session({bool admin = true, bool provider = true}) {
  final client = MockClient((r) async {
    requests.add(r);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['backup-jobs', if (multi) ...['backup-multi-target', 'backup-mobile']],
      'version': 'test',
    },
    'user': {'username': 'admin', 'is_admin': admin, 'role': admin ? 'admin' : 'viewer'},
    if (!provider)
      'tenancy': {
        'enabled': true,
        'is_provider': false,
        'tenant': {'id': 2, 'name': 'Kunde'},
      },
  };
  return s;
}

Widget _wrap(Session s) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: const BackupsPage()),
    );

void _big(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

/// Menü am ersten Auftrag öffnen und einen Eintrag antippen.
Future<void> _menu(WidgetTester t, String entry) async {
  await t.tap(find.byTooltip('Weitere Aktionen').first);
  await t.pumpAndSettle();
  await t.tap(find.text(entry));
}

void main() {
  setUp(() {
    requests.clear();
    multi = false;
    jobsOverride = null;
  });

  testWidgets('Auftrag bearbeiten: Name, Ordner, wöchentlich – PUT mit allem', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Bearbeiten');
    await t.pumpAndSettle();
    expect(find.text('Auftrag bearbeiten'), findsOneWidget);
    // Nur Orte außerhalb des Servers zur Auswahl
    await t.tap(find.text('NAS1 (smb)'));
    await t.pumpAndSettle();
    expect(find.text('Wolke (s3)'), findsWidgets);
    expect(find.text('Server-Ordner (local)'), findsNothing);
    await t.tap(find.text('Wolke (s3)').last);
    await t.pumpAndSettle();

    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Fileserver neu');
    await t.enterText(find.widgetWithText(TextField, 'Ordner (je Zeile einer)'), '/etc\n /srv \n');
    await t.tap(find.text('wöchentl.'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilterChip, 'Mi'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();

    final put = requests.singleWhere((r) => r.method == 'PUT');
    expect(put.url.path, '/api/backups/jobs/3');
    final body = jsonDecode(put.body) as Map<String, dynamic>;
    expect(body['name'], 'Fileserver neu');
    expect(body['kind'], 'files');
    expect(body['target_id'], 4);
    expect(body['source'], {
      'agent_uid': 'a1',
      'paths': ['/etc', '/srv'],
      'excludes': <String>[],
    });
    expect(body['schedule'], {
      'tz': 'Europe/Berlin',
      'type': 'weekly',
      'time': '02:30',
      'days': [2, 6],
    });
    expect(body['encrypt'], true);
    expect(body['own_key'], false);
    expect(body['keep_last'], 14);
    // zurück in der Übersicht, neu geladen
    expect(find.text('Auftrag bearbeiten'), findsNothing);
    expect(requests.where((r) => r.url.path == '/api/backups/jobs' && r.method == 'GET').length, 2);
  });

  testWidgets('Täglich: keine Wochentage mitschicken', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Fileserver'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();
    final body = jsonDecode(requests.singleWhere((r) => r.method == 'PUT').body) as Map;
    expect(body['schedule'], {'tz': 'Europe/Berlin', 'type': 'daily', 'time': '02:30'});
  });

  testWidgets('Ohne Aufbewahrung wird nicht gespeichert', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Bearbeiten');
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Behalten: letzte n Sicherungen'), '0');
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'PUT'), isEmpty);
    expect(find.text('Bitte angeben, wie viele Sicherungen (oder wie viele Tage) behalten werden.'), findsOneWidget);
  });

  testWidgets('Mandant und Leser: kein Bearbeiten', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(provider: false)));
    await t.pumpAndSettle();
    expect(find.byTooltip('Weitere Aktionen'), findsNothing);
    expect(find.text('Auftrag anlegen'), findsNothing);
    expect(find.byTooltip('Jetzt sichern'), findsOneWidget);

    await t.pumpWidget(_wrap(_session(admin: false)));
    await t.pumpAndSettle();
    expect(find.byTooltip('Weitere Aktionen'), findsNothing);
    expect(find.text('Auftrag anlegen'), findsNothing);
    await t.tap(find.text('Fileserver'));
    await t.pumpAndSettle();
    expect(find.text('Auftrag bearbeiten'), findsNothing);
  });

  testWidgets('Weiteres Ziel: belegter Ort markiert, je Ort ein Auftrag', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Weiteres Ziel');
    await t.pumpAndSettle();
    expect(find.text('Weiteres Ziel'), findsOneWidget);
    expect(find.text('smb · schon vorhanden'), findsOneWidget);
    expect(find.text('Server-Ordner'), findsNothing);
    // erster freier Ort ist vorgeschlagen
    expect(t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Wolke')).value, true);
    expect(t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'NAS1')).value, false);
    await t.tap(find.widgetWithText(CheckboxListTile, 'HiDrive'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '2 Aufträge anlegen'));
    await t.pumpAndSettle();

    final posts = requests.where((r) => r.method == 'POST' && r.url.path == '/api/backups/jobs').toList();
    expect(posts.length, 2);
    final a = jsonDecode(posts[0].body) as Map<String, dynamic>;
    final b = jsonDecode(posts[1].body) as Map<String, dynamic>;
    expect([a['target_id'], b['target_id']], [4, 5]);
    expect([a['name'], b['name']], ['Fileserver → Wolke', 'Fileserver → HiDrive']);
    expect(a['kind'], 'files');
    expect(a['source'], {
      'agent_uid': 'a1',
      'paths': ['/etc'],
      'excludes': <String>[],
    });
    expect(a['keep_last'], 14);
    expect(requests.where((r) => r.method == 'PUT'), isEmpty);
    expect(find.text('Weiteres Ziel'), findsNothing);
  });

  testWidgets('Weiteres Ziel ohne Ort wird nicht angelegt', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Weiteres Ziel');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckboxListTile, 'Wolke'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    expect(find.text('Bitte mindestens einen Ort ankreuzen.'), findsOneWidget);
  });

  testWidgets('FRITZ!Box ohne Auftrag: direkt anlegen', (t) async {
    _big(t);
    await t.pumpWidget(SessionScope(
      session: _session(),
      child: MaterialApp(theme: RimTheme.dark(), home: const FritzBackupPage(id: 7, name: 'Box')),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('Backup-Auftrag anlegen'));
    await t.pumpAndSettle();
    expect(find.text('Auftrag anlegen'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();
    final body = jsonDecode(requests.singleWhere((r) => r.method == 'POST').body) as Map<String, dynamic>;
    expect(body['name'], 'Box – Konfiguration');
    expect(body['kind'], 'fritz_config');
    expect(body['source'], {'fritz_id': 7});
    expect(body['target_id'], 1);
    expect(body['encrypt'], true);
    expect((body['schedule'] as Map)['type'], 'weekly');
  });

  testWidgets('Mehrere Orte: im Auftrag ankreuzen, PUT mit target_ids', (t) async {
    _big(t);
    multi = true;
    jobsOverride = [_multiJob()];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    // kein „Weiteres Ziel“ mehr, Orte stecken im Auftrag
    await t.tap(find.byTooltip('Weitere Aktionen'));
    await t.pumpAndSettle();
    expect(find.text('Weiteres Ziel'), findsNothing);
    await t.tap(find.text('Bearbeiten'));
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'NAS1')).value, true);
    expect(t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Wolke')).value, false);
    expect(find.widgetWithText(CheckboxListTile, 'Server-Ordner'), findsNothing);
    await t.tap(find.widgetWithText(CheckboxListTile, 'Wolke'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();
    final body = jsonDecode(requests.singleWhere((r) => r.method == 'PUT').body) as Map<String, dynamic>;
    expect(body['target_ids'], [1, 4]);
    expect(body['target_id'], 1);
  });

  testWidgets('Mehrere Orte: ohne Ort nicht speichern', (t) async {
    _big(t);
    multi = true;
    jobsOverride = [_multiJob()];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Bearbeiten');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckboxListTile, 'NAS1'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Speichern'));
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  testWidgets('Mehrere Orte: Stand und Fehler je Ort', (t) async {
    _big(t);
    multi = true;
    final j = _multiJob(ids: [1, 4]);
    (j['targets'] as List)[0]['last_run'] = {'status': 'done'};
    (j['targets'] as List)[1]['last_run'] = {'status': 'error', 'error': 'kein Platz'};
    jobsOverride = [j];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('NAS1'), findsOneWidget);
    expect(find.text('Wolke · Fehler'), findsOneWidget);
    expect(find.text('Wolke: kein Platz'), findsOneWidget);
  });

  testWidgets('Mehrere Orte: gleiche Aufträge zusammenführen', (t) async {
    _big(t);
    multi = true;
    jobsOverride = [
      _multiJob(id: 6, name: 'Fileserver → Wolke', ids: [4]),
      _multiJob(),
    ];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('fs01: /etc: 2 Aufträge'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Zusammenführen'));
    await t.pumpAndSettle();
    // der älteste Auftrag bleibt
    expect(find.text('Zu „Fileserver“ zusammenführen?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Zusammenführen'));
    await t.pumpAndSettle();
    final post = requests.singleWhere((r) => r.method == 'POST');
    expect(post.url.path, '/api/backups/jobs/3/merge');
    expect(jsonDecode(post.body), {
      'job_ids': [6],
    });
  });

  testWidgets('Älterer Server: kein Zusammenführen-Hinweis', (t) async {
    _big(t);
    jobsOverride = [
      _multiJob(id: 6, name: 'Fileserver → Wolke', ids: [4]),
      _multiJob(),
    ];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('Zusammenführen'), findsNothing);
    await t.tap(find.byTooltip('Weitere Aktionen').first);
    await t.pumpAndSettle();
    expect(find.text('Weiteres Ziel'), findsOneWidget);
  });

  testWidgets('FRITZ!Box mit mehreren Orten: ein POST mit target_ids', (t) async {
    _big(t);
    multi = true;
    await t.pumpWidget(SessionScope(
      session: _session(),
      child: MaterialApp(theme: RimTheme.dark(), home: const FritzBackupPage(id: 7, name: 'Box')),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('Backup-Auftrag anlegen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckboxListTile, 'HiDrive'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();
    final posts = requests.where((r) => r.method == 'POST').toList();
    expect(posts.length, 1);
    final body = jsonDecode(posts.single.body) as Map<String, dynamic>;
    expect(body['name'], 'Box – Konfiguration');
    expect(body['target_ids'], [1, 5]);
    expect(body['target_id'], 1);
  });

  Future<Map<String, dynamic>> create(WidgetTester t, List<String> taps, {String? paths}) async {
    _big(t);
    multi = true;
    jobsOverride = [];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Auftrag anlegen'));
    await t.pumpAndSettle();
    for (final x in taps) {
      await t.tap(find.text(x));
      await t.pumpAndSettle();
    }
    if (paths != null) await t.enterText(find.widgetWithText(TextField, 'Ordner (je Zeile einer)'), paths);
    await t.tap(find.widgetWithText(FilledButton, 'Anlegen'));
    await t.pumpAndSettle();
    expect(find.text('Backup'), findsOneWidget); // zurück in der Übersicht
    return jsonDecode(requests.singleWhere((r) => r.method == 'POST').body) as Map<String, dynamic>;
  }

  testWidgets('Anlegen: Ordner auf einem Rechner', (t) async {
    final body = await create(t, ['Ordner auf einem Rechner', 'fs01'], paths: '/srv');
    expect(body['kind'], 'files');
    expect(body['name'], 'fs01 – Ordner');
    expect(body['source'], {
      'agent_uid': 'a1',
      'paths': ['/srv'],
      'excludes': <String>[],
    });
    expect(body['target_ids'], [1]);
  });

  testWidgets('Anlegen: RIMPERIO-Server', (t) async {
    final body = await create(t, ['RIMPERIO-Server']);
    expect(body['kind'], 'rimperio');
    expect(body['source'], {'scopes': <String>[]});
    expect(body['encrypt'], true);
  });

  testWidgets('Anlegen: FRITZ!Box', (t) async {
    final body = await create(t, ['FRITZ!Box-Konfiguration', 'Box']);
    expect(body['source'], {'fritz_id': 7});
  });

  testWidgets('Anlegen: NAS-Konfiguration, nur Synology', (t) async {
    final body = await create(t, ['NAS-Konfiguration', 'DS']);
    expect(body['kind'], 'nas_config');
    expect(body['source'], {'nas_id': 2});
  });

  testWidgets('Anlegen: Hyper Backup ohne Ort', (t) async {
    final body = await create(t, ['Hyper Backup', 'DS', 'Nachts']);
    expect(body['source'], {'nas_id': 2, 'task_id': 4, 'task_name': 'Nachts'});
    expect(body['target_ids'], isEmpty);
    expect(body['encrypt'], false);
  });

  testWidgets('Anlegen: Proxmox-Gast', (t) async {
    final body = await create(t, ['Proxmox-VM oder -Container', 'pve', '101 · web']);
    expect(body['kind'], 'pve');
    expect(body['source'], containsPair('vmid', 101));
    expect(body['source'], containsPair('guest_type', 'lxc'));
    expect(body['source'], containsPair('node', 'n1'));
  });

  testWidgets('Anlegen: Handy, nur verschlüsselt', (t) async {
    final body = await create(t, ['Handy oder Tablet', 'Papas Handy']);
    expect(body['kind'], 'mdm_device');
    expect(body['name'], 'Papas Handy');
    expect(body['source'], {'device_id': 8, 'media': true});
    expect(body['encrypt'], true);
    expect(body['keep_last'], 2);
  });

  testWidgets('Verlauf: Handy vom Ort zurück auf den Server holen', (t) async {
    _big(t);
    multi = true;
    await t.pumpWidget(SessionScope(session: _session(), child: MaterialApp(theme: RimTheme.dark(), home: const BackupRunsPage())));
    await t.pumpAndSettle();
    await t.tap(find.text('Papas Handy → HiDrive'));
    await t.pumpAndSettle();
    await t.tap(find.text('Auf den Server zurückholen'));
    await t.pumpAndSettle();
    expect(find.text('Von hier stammt die Sicherung'), findsOneWidget);
    expect(find.text('Arbeitshandy'), findsNothing); // Arbeitsprofil: dort gibt es keine Sicherungen
    await t.tap(find.text('Papas Handy'));
    await t.pumpAndSettle();
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect([sent.url.path, jsonDecode(sent.body)], ['/api/backups/runs/71/to-device', {'device_id': 8}]);
    expect(find.textContaining('Wird geholt.'), findsOneWidget);
  });

  testWidgets('Anlegen: Quelle gibt es schon – vorhandenen öffnen', (t) async {
    _big(t);
    multi = true;
    jobsOverride = [
      {
        ..._multiJob(name: 'Meine Box'),
        'kind': 'fritz_config',
        'source': {'fritz_id': 7},
      },
    ];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Auftrag anlegen'));
    await t.pumpAndSettle();
    await t.tap(find.text('FRITZ!Box-Konfiguration'));
    await t.pumpAndSettle();
    await t.tap(find.text('Box'));
    await t.pumpAndSettle();
    await t.tap(find.text('Vorhandenen öffnen'));
    await t.pumpAndSettle();
    expect(find.text('Auftrag bearbeiten'), findsOneWidget);
  });

  testWidgets('Anlegen am älteren Server: Proxmox und Hyper Backup gesperrt', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Auftrag anlegen'));
    await t.pumpAndSettle();
    expect(find.text('Braucht ein Server-Update (ab 0.48.0)'), findsNWidgets(2));
  });

  testWidgets('Löschen: Dateien bleiben ohne Haken', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await _menu(t, 'Löschen');
    await t.pumpAndSettle();
    await t.tap(find.text('Abbrechen'));
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
    await _menu(t, 'Löschen');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await t.pumpAndSettle();
    final del = requests.singleWhere((r) => r.method == 'DELETE');
    expect(del.url.path, '/api/backups/jobs/3');
    expect(del.url.queryParameters, {'delete_files': 'false'});
    expect(requests.where((r) => r.url.path == '/api/backups/jobs').length, 2);
  });

  testWidgets('Löschen aus dem Auftrag, mit Dateien', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Fileserver'));
    await t.pumpAndSettle();
    await t.tap(find.text('Auftrag löschen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Auch die gespeicherten Sicherungen löschen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await t.pumpAndSettle();
    expect(requests.singleWhere((r) => r.method == 'DELETE').url.queryParameters, {'delete_files': 'true'});
    expect(find.text('Auftrag bearbeiten'), findsNothing);
  });

  testWidgets('Schmales Handy mit großer Schrift: nichts läuft über', (t) async {
    t.view.physicalSize = const Size(720, 1560);
    t.view.devicePixelRatio = 2.0;
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    multi = true;
    jobsOverride = [_multiJob(ids: [1, 4, 5])];
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final label = t.getRect(find.text('Fehlgeschlagen'));
    final card = t.getRect(find.ancestor(of: find.text('Fehlgeschlagen'), matching: find.byType(Card)));
    expect(label.bottom, lessThan(card.bottom));
  });

  test('Name ohne Ort und gleiche Quelle', () {
    expect(BackupJobEditPage.baseName('Box – Konfiguration → NAS'), 'Box – Konfiguration');
    expect(BackupJobEditPage.baseName('Fileserver'), 'Fileserver');
    Map fritz(int id) => {
          'kind': 'fritz_config',
          'source': {'fritz_id': id},
        };
    expect(BackupJobEditPage.sameSource(fritz(1), fritz(1)), true);
    expect(BackupJobEditPage.sameSource(fritz(2), fritz(1)), false);
  });
}
