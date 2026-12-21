// ---------------------------------------------------------------------------
// Datei:        test/backup_job_edit_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.21.09.00.00
//
// Beschreibung: Backup-Aufträge in der App bearbeiten, gegen einen simulierten
//               Server: Stift am Auftrag → Bearbeiten-Seite, Name, Ordner und
//               Zeitplan ändern, PUT /api/backups/jobs/{id} mit vollständigem
//               Auftrag; Wochentage nur bei „wöchentlich“; Mandanten-Konten
//               und Leser sehen keinen Stift. „Weiteres Ziel“: belegte Orte
//               markiert, erster freier vorgeschlagen, je Ort ein POST mit
//               „Name → Ort“. FRITZ!Box → Sicherung: ersten Auftrag direkt
//               anlegen. Server ab 0.48.0 („backup-multi-target“): Orte
//               im Auftrag ankreuzen, PUT mit target_ids, ein POST beim
//               Anlegen, Stand je Ort, gleiche Aufträge zusammenführen.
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
      return {..._job(), ...(jsonDecode(r.body) as Map).cast<String, dynamic>()};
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
      'capabilities': ['backup-jobs', if (multi) 'backup-multi-target'],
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
    await t.tap(find.byTooltip('Bearbeiten'));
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
    await t.tap(find.byTooltip('Bearbeiten'));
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
    expect(find.byTooltip('Bearbeiten'), findsNothing);
    expect(find.byTooltip('Jetzt sichern'), findsOneWidget);

    await t.pumpWidget(_wrap(_session(admin: false)));
    await t.pumpAndSettle();
    expect(find.byTooltip('Bearbeiten'), findsNothing);
    await t.tap(find.text('Fileserver'));
    await t.pumpAndSettle();
    expect(find.text('Auftrag bearbeiten'), findsNothing);
  });

  testWidgets('Weiteres Ziel: belegter Ort markiert, je Ort ein Auftrag', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Weiteres Ziel'));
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
    await t.tap(find.byTooltip('Weiteres Ziel'));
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
    expect(find.byTooltip('Weiteres Ziel'), findsNothing);
    await t.tap(find.byTooltip('Bearbeiten'));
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
    await t.tap(find.byTooltip('Bearbeiten'));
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
    expect(find.text('→ NAS1 ✓'), findsOneWidget);
    expect(find.text('→ Wolke · Fehler'), findsOneWidget);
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
    expect(find.byTooltip('Weiteres Ziel'), findsWidgets);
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
