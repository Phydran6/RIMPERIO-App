// ---------------------------------------------------------------------------
// Datei:        test/fritzbox_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.07.19.00.00
//
// Beschreibung: FRITZ!Box gegen einen simulierten Server: Abschnitt „Alles an
//               der Box“ nur mit Fähigkeit „fritzbox-full“, Protokolle mit
//               Filter, Anrufliste, WLAN und Portfreigaben, Sicherung, alle
//               Funktionen (TR-064) mit Lesen und Ausführen nach Rückfrage.
//               Prüft, dass nichts abstürzt und die richtigen Anfragen
//               rausgehen.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/fritzbox_page.dart';
import 'package:rimperio_app/screens/fritzbox_tools.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];

Object? _route(http.Request r) {
  switch (r.url.path) {
    case '/api/fritzbox/1':
      return {
        'id': 1, 'name': 'Büro-Box', 'status': 'ok', 'model': 'FRITZ!Box 7590', 'last_ok_at': '2026-12-07T10:00:00Z',
        'state': {
          'system': {'model': 'FRITZ!Box 7590', 'firmware': '8.02', 'uptime': 3600},
          'wan': {'connection_status': 'Connected', 'uptime': 60},
          'wlan': [{'index': 1, 'ssid': 'Buero', 'enabled': true, 'band': '2400'}],
          'hosts': [{'name': 'nas', 'ip': '192.168.178.20', 'mac': 'AA', 'active': true}],
          'hosts_active': 1,
        },
        'problems': [],
      };
    case '/api/fritzbox/1/logs':
      return {
        'items': [
          {'id': 9, 'timestamp': '2026-12-07T09:00:00Z', 'level': 'warning', 'source': 'fritzbox-wlan',
           'message': 'WLAN-Gerät abgemeldet', 'event_id': 501, 'group': 'wlan'},
        ],
        'device_id': 4,
        'more': false,
      };
    case '/api/fritzbox/1/calls':
      return [
        {'id': '1', 'type': '2', 'type_label': 'verpasst', 'timestamp': '2026-12-07T08:00:00Z', 'number': '0301234',
         'name': 'Kunde A', 'device': 'Mobilteil', 'duration': '0:00'},
        {'id': '2', 'type': '3', 'type_label': 'ausgehend', 'timestamp': '2026-12-07T07:00:00Z', 'number': '0405678',
         'name': '', 'device': 'Mobilteil', 'duration': '0:12'},
      ];
    case '/api/fritzbox/1/wlan':
      return [
        {'index': 1, 'ssid': 'Buero', 'enabled': true, 'channel': 6, 'band': '2400', 'possible_channels': [1, 6, 11],
         'visible': true, if (r.url.queryParameters['keys'] == 'true') 'passphrase': 'geheim123'},
        {'index': 3, 'ssid': 'Gast', 'enabled': false, 'channel': 0, 'band': '2400', 'possible_channels': []},
      ];
    case '/api/fritzbox/1/wlan/1':
      return {'status': 'ok', 'message': 'WLAN gespeichert.'};
    case '/api/fritzbox/1/ports':
      if (r.method == 'POST') return {'status': 'ok', 'message': 'Portfreigabe gespeichert.'};
      return {
        'service': 'WANPPPConnection:1',
        'items': [
          {'remote_host': '', 'external_port': 443, 'protocol': 'TCP', 'internal_port': 443,
           'internal_client': '192.168.178.20', 'enabled': true, 'description': 'NAS https', 'lease': 0, 'index': 0},
        ],
      };
    case '/api/fritzbox/1/ports/delete':
      return {'status': 'ok', 'message': 'Portfreigabe entfernt.'};
    case '/api/fritzbox/1/tr064':
      if (r.method == 'POST') {
        final b = jsonDecode(r.body) as Map;
        return {'status': 'ok', 'result': b['action'] == 'GetInfo' ? {'NewEnable': '1', 'NewSSID': 'Buero'} : {}};
      }
      return [
        {
          'service': 'urn:dslforum-org:service:WLANConfiguration:1', 'name': 'WLANConfiguration:1', 'version': 1,
          'control': '/upnp/control/wlanconfig1', 'error': null,
          'actions': [
            {'name': 'GetInfo', 'in': [], 'out': [], 'readonly': true},
            {'name': 'SetEnable', 'in': [{'name': 'NewEnable', 'type': 'boolean', 'allowed': [], 'default': ''}],
             'out': [], 'readonly': false},
          ],
        },
      ];
    case '/api/fritzbox/1/backups':
      return {
        'jobs': [
          {'id': 7, 'name': 'Box täglich', 'kind': 'fritz_config', 'target': {'id': 1, 'name': 'NAS-Freigabe'},
           'last_status': 'done', 'last_ok_at': '2026-12-07T03:00:00Z', 'running': false},
        ],
        'runs': [
          {'id': 3, 'job_id': 7, 'status': 'done', 'started_at': '2026-12-07T03:00:00Z', 'size_bytes': 40960,
           'detail': {'firmware': '8.02'}, 'error': null},
        ],
        'export_secret_id': 12,
      };
    case '/api/fritzbox/1/export-password':
      return {'password': 'Sicher-1234', 'secret_id': 12};
    case '/api/backups/jobs/7/run':
      return {'status': 'started'};
  }
  return {'detail': 'unbekannt'};
}

Session _session({bool full = true, bool admin = true}) {
  final client = MockClient((r) async {
    requests.add(r);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['fritzbox', if (full) 'fritzbox-full', 'backup-jobs'],
      'version': 'test',
    },
    'user': admin
        ? {'username': 'admin', 'is_admin': true, 'role': 'admin'}
        : {'username': 'leser', 'is_admin': false, 'role': 'viewer'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void _big(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 3200);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

Iterable<http.Request> _sent(String method, String path) =>
    requests.where((r) => r.method == method && r.url.path == path);

void main() {
  setUp(requests.clear);

  testWidgets('Detail: „Alles an der Box“ nur mit fritzbox-full', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(full: false), const FritzBoxDetailPage(id: 1)));
    await t.pumpAndSettle();
    expect(find.text('Büro-Box'), findsOneWidget);
    expect(find.text('Protokolle'), findsNothing);

    await t.pumpWidget(_wrap(_session(), const FritzBoxDetailPage(id: 1)));
    await t.pumpAndSettle();
    for (final s in ['Oberfläche der Box öffnen', 'Protokolle', 'Einstellungen', 'Sicherung', 'Alle Funktionen']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  testWidgets('Detail: Leser sieht nur Protokolle und Sicherung', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(admin: false), const FritzBoxDetailPage(id: 1)));
    await t.pumpAndSettle();
    expect(find.text('Protokolle'), findsOneWidget);
    expect(find.text('Sicherung'), findsOneWidget);
    expect(find.text('Oberfläche der Box öffnen'), findsNothing);
    expect(find.text('Einstellungen'), findsNothing);
    expect(find.text('Alle Funktionen'), findsNothing);
  });

  testWidgets('Protokolle: Ereignisse, Filter, Anrufliste', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const FritzLogsPage(id: 1, name: 'Büro-Box')));
    await t.pumpAndSettle();
    expect(find.text('WLAN-Gerät abgemeldet'), findsOneWidget);
    expect(find.textContaining('ID 501'), findsOneWidget);

    await t.tap(find.text('alle Stufen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Fehler').last);
    await t.pumpAndSettle();
    expect(requests.last.url.queryParameters['level'], 'emergency,alert,critical,error');

    await t.tap(find.text('Anrufliste'));
    await t.pumpAndSettle();
    expect(find.text('Kunde A'), findsOneWidget);
    expect(find.text('0405678'), findsOneWidget);
    await t.tap(find.widgetWithText(ChoiceChip, 'verpasst'));
    await t.pumpAndSettle();
    expect(find.text('Kunde A'), findsOneWidget);
    expect(find.text('0405678'), findsNothing);
  });

  testWidgets('Einstellungen: WLAN ändern, Portfreigabe schalten und entfernen', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const FritzSettingsPage(id: 1, name: 'Büro-Box')));
    await t.pumpAndSettle();
    expect(find.text('Buero'), findsOneWidget);
    expect(find.text('Gast'), findsOneWidget);
    expect(find.text('NAS https'), findsOneWidget);

    await t.tap(find.text('Schlüssel anzeigen'));
    await t.pumpAndSettle();
    expect(find.textContaining('Schlüssel: geheim123'), findsOneWidget);

    await t.tap(find.text('Buero'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Name (SSID)'), 'Buero-Neu');
    await t.tap(find.text('Speichern'));
    await t.pumpAndSettle();
    final put = _sent('PUT', '/api/fritzbox/1/wlan/1').single;
    expect(jsonDecode(put.body), {'ssid': 'Buero-Neu'});

    await t.tap(find.byType(Switch).first);
    await t.pumpAndSettle();
    final post = jsonDecode(_sent('POST', '/api/fritzbox/1/ports').single.body) as Map;
    expect(post['enabled'], false);
    expect(post['external_port'], 443);
    expect(post['internal_client'], '192.168.178.20');

    await t.tap(find.byTooltip('Entfernen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Entfernen'));
    await t.pumpAndSettle();
    final del = jsonDecode(_sent('POST', '/api/fritzbox/1/ports/delete').single.body) as Map;
    expect(del, {'external_port': 443, 'protocol': 'TCP', 'remote_host': ''});
  });

  testWidgets('Sicherung: Aufträge, Läufe, Kennwort, jetzt sichern', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const FritzBackupPage(id: 1, name: 'Büro-Box')));
    await t.pumpAndSettle();
    expect(find.text('Box täglich'), findsOneWidget);
    expect(find.textContaining('FRITZ!OS 8.02'), findsOneWidget);
    await t.tap(find.text('Kennwort der Sicherung anzeigen'));
    await t.pumpAndSettle();
    expect(find.text('Sicher-1234'), findsOneWidget);
    await t.tap(find.text('Jetzt'));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(_sent('POST', '/api/backups/jobs/7/run'), hasLength(1));
  });

  testWidgets('Alle Funktionen: lesen ohne, ändern mit Rückfrage', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const FritzFunctionsPage(id: 1, name: 'Büro-Box')));
    await t.pumpAndSettle();
    expect(find.text('WLANConfiguration:1'), findsOneWidget);
    await t.tap(find.text('WLANConfiguration:1'));
    await t.pumpAndSettle();
    await t.tap(find.text('GetInfo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Lesen'));
    await t.pumpAndSettle();
    expect(find.text('Buero'), findsOneWidget);
    final read = jsonDecode(_sent('POST', '/api/fritzbox/1/tr064').single.body) as Map;
    expect(read['confirm'], false);

    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('nur lesende Funktionen'));
    await t.pumpAndSettle();
    expect(find.text('SetEnable'), findsNothing);
    await t.tap(find.text('nur lesende Funktionen'));
    await t.pumpAndSettle();
    await t.tap(find.text('SetEnable'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ausführen'));
    await t.pumpAndSettle();
    expect(find.text('SetEnable ausführen?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Ausführen').last);
    await t.pumpAndSettle();
    final set = jsonDecode(_sent('POST', '/api/fritzbox/1/tr064').last.body) as Map;
    expect(set['action'], 'SetEnable');
    expect(set['args'], {'NewEnable': '0'});
    expect(set['confirm'], true);
    expect(find.text('Ausgeführt – keine Rückgabewerte.'), findsOneWidget);
  });

  test('fritzFull hängt an der Fähigkeit', () {
    expect(_session().hasCapability('fritzbox-full'), isTrue);
    expect(_session(full: false).hasCapability('fritzbox-full'), isFalse);
  });
}
