// ---------------------------------------------------------------------------
// Datei:        test/status_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.4.0
//
// Beschreibung: Dienste-Status gegen einen simulierten Server: Gesamtzustand,
//               Dienste je Gruppe, gestörter Dienst aufgeklappt mit Befund,
//               „Prüfen“ zeigt Statuscode und Rumpf (auch 503, ohne Abmelden),
//               „Jetzt prüfen“ fragt mit force=true.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/status_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];

Map<String, dynamic> _svc(String id, String name, String group, String status, String summary,
        {String detail = '', num? ms}) =>
    {
      'id': id, 'name': name, 'group': group, 'status': status, 'summary': summary,
      'detail': detail, 'latency_ms': ms, 'critical': true, 'values': {},
    };

final _services = {
  'overall': 'fail',
  'counts': {'ok': 2, 'warn': 0, 'fail': 1, 'skip': 0},
  'groups': ['Kern', 'Dienste', 'Anbindung'],
  'version': '0.8.0',
  'checked_at': '2026-11-30T22:00:00Z',
  'duration_ms': 40,
  'cache_seconds': 10,
  'services': [
    _svc('api', 'Backend-API', 'Kern', 'ok', 'Version 0.8.0'),
    _svc('database', 'Datenbank (PostgreSQL)', 'Kern', 'ok', 'Antwortet in 2 ms', ms: 2.1),
    _svc('syslog', 'Syslog-Empfänger', 'Dienste', 'fail', 'Nicht erreichbar',
        detail: 'syslog:514/tcp - Connection refused', ms: 1),
  ],
};

Session _session() {
  final client = MockClient((r) async {
    requests.add(r);
    switch (r.url.path) {
      case '/api/health/services':
        return http.Response.bytes(utf8.encode(jsonEncode(_services)), 200,
            headers: {'content-type': 'application/json'});
      case '/api/health/ready':
        return http.Response('{"status": "degraded", "problems": ["silence"]}', 503,
            headers: {'content-type': 'application/json'});
    }
    return http.Response('{"detail": "unbekannt"}', 404);
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': ['service-status'], 'version': '0.8.0'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void main() {
  setUp(requests.clear);

  testWidgets('Dienste-Status: Ampel, Gruppen, Befund, Prüfen', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    final s = _session();
    var unauthorized = false;
    s.api!.onUnauthorized = () => unauthorized = true;

    await t.pumpWidget(_wrap(s, const StatusPage()));
    await t.pumpAndSettle();

    expect(find.text('1 System gestört'), findsOneWidget);
    expect(find.text('Backend-API'), findsOneWidget);
    expect(find.text('Syslog-Empfänger'), findsOneWidget);
    expect(find.text('DIENSTE (CONTAINER)'), findsOneWidget);
    expect(find.text('gestört'), findsOneWidget);
    expect(find.text('2 ms'), findsOneWidget);
    // Gestörter Dienst ist aufgeklappt, mit Befund.
    expect(find.textContaining('Connection refused'), findsOneWidget);

    // Backend-API aufklappen und die Bereitschaft prüfen: 503 wird gezeigt,
    // nicht als Fehler geworfen, und meldet nicht ab.
    await t.tap(find.text('Backend-API'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Prüfen').at(1));
    await t.pumpAndSettle();
    expect(find.textContaining('HTTP 503'), findsOneWidget);
    expect(find.textContaining('"silence"'), findsOneWidget);
    expect(unauthorized, isFalse);
    final ready = requests.lastWhere((r) => r.url.path == '/api/health/ready');
    expect(ready.headers.containsKey('Authorization'), isFalse); // öffentlich: ohne Token

    // Jetzt prüfen: am Zwischenspeicher vorbei.
    await t.tap(find.byTooltip('Jetzt prüfen'));
    await t.pumpAndSettle();
    expect(requests.last.url.queryParameters['force'], 'true');

    // Für externe Monitore: Adressen mit dem Server davor.
    expect(find.text('https://rmm.test/api/health/ready'), findsOneWidget);
  });
}
