// ---------------------------------------------------------------------------
// Datei:        test/alerts_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.12.12.00.00
//
// Beschreibung: Alarme quittieren und RAID-Ansicht gegen einen simulierten
//               Server: Liste, Filter, Quittieren mit Notiz, alle offenen
//               quittieren, RAID je Rechner mit Platten.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/alerts_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <Uri>[];
final posted = <String, Object?>{};

Object? _route(http.Request r) {
  switch (r.url.path) {
    case '/api/rmm/alerts':
      return [
        {
          'id': 7, 'agent_uid': 'u1', 'hostname': 'srv-dc01', 'kind': 'raid:perccli:c0/v0', 'category': 'raid',
          'severity': 'critical', 'message': 'srv-dc01: RAID c0/v0 (RAID1) eingeschränkt', 'active': true,
          'acknowledged': false, 'created_at': '2026-12-12T08:00:00Z',
        },
        {
          'id': 8, 'agent_uid': 'u2', 'hostname': 'web01', 'kind': 'cpu', 'category': 'threshold',
          'severity': 'warning', 'message': 'web01: CPU bei 95 %', 'active': true, 'acknowledged': true,
          'acknowledged_by': 'anna', 'acknowledged_at': '2026-12-12T09:00:00Z', 'created_at': '2026-12-12T08:30:00Z',
        },
      ];
    case '/api/rmm/alerts/7/ack':
    case '/api/rmm/alerts/ack':
      return {'acknowledged': 1};
    case '/api/rmm/agents/u1/raid':
      return {
        'collected_at': '2026-12-12T10:00:00Z',
        'sources': ['perccli'],
        'source_labels': {'perccli': 'Dell PERC (perccli)'},
        'unmonitored': [],
        'missing': [],
        'errors': [],
        'arrays': [
          {
            'source': 'perccli', 'name': 'c0/v0 OS', 'level': 'RAID1', 'state': 'rebuilding', 'progress': 42.0,
            'controller': 'PERC H730P Mini', 'size': '558 GB',
            'members': [
              {'name': '32:0', 'state': 'ok', 'model': 'ST600MM0208'},
              {'name': '32:1', 'state': 'rebuilding', 'model': 'ST600MM0208'},
            ],
          },
        ],
      };
  }
  return {'detail': 'unbekannt'};
}

Session _session() {
  final client = MockClient((r) async {
    requests.add(r.url);
    if (r.method == 'POST') posted[r.url.path] = r.body.isEmpty ? null : jsonDecode(r.body);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200,
        headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': ['rmm-alerts'], 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) =>
    SessionScope(session: s, child: MaterialApp(theme: RimTheme.dark(), home: child));

void main() {
  setUp(() {
    requests.clear();
    posted.clear();
  });

  testWidgets('Alarme: offene Liste, Quittieren mit Notiz', (t) async {
    await t.pumpWidget(_wrap(_session(), const AlertsPage()));
    await t.pumpAndSettle();
    expect(find.text('srv-dc01: RAID c0/v0 (RAID1) eingeschränkt'), findsOneWidget);
    expect(requests.firstWhere((u) => u.path == '/api/rmm/alerts').queryParameters['state'], 'open');
    expect(find.textContaining('quittiert von anna'), findsOneWidget);

    await t.tap(find.byTooltip('Quittieren'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Platte bestellt');
    await t.tap(find.widgetWithText(FilledButton, 'Quittieren'));
    await t.pumpAndSettle();
    expect(posted['/api/rmm/alerts/7/ack'], {'note': 'Platte bestellt'});

    await t.tap(find.text('Erledigt'));
    await t.pumpAndSettle();
    expect(requests.last.queryParameters['state'], 'resolved');
  });

  testWidgets('Alarme: alle offenen eines Rechners quittieren', (t) async {
    await t.pumpWidget(_wrap(_session(), const AlertsPage(agentUid: 'u1', host: 'srv-dc01')));
    await t.pumpAndSettle();
    expect(requests.first.queryParameters['agent_uid'], 'u1');
    await t.tap(find.byTooltip('Alle offenen quittieren'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Quittieren'));
    await t.pumpAndSettle();
    expect(posted['/api/rmm/alerts/ack'], {'all_open': true, 'agent_uid': 'u1', 'note': null});
  });

  testWidgets('RAID je Rechner: Verbund mit Wiederaufbau und Platten', (t) async {
    await t.pumpWidget(_wrap(_session(), const RaidPage(agentUid: 'u1', host: 'srv-dc01')));
    await t.pumpAndSettle();
    expect(find.text('c0/v0 OS'), findsOneWidget);
    expect(find.textContaining('Wiederaufbau · 42.0 %'), findsOneWidget);
    await t.tap(find.text('c0/v0 OS'));
    await t.pumpAndSettle();
    expect(find.text('32:1'), findsOneWidget);
    expect(find.textContaining('wird aufgebaut'), findsOneWidget);
  });
}
