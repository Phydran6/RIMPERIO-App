// ---------------------------------------------------------------------------
// Datei:        test/modules_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.21.00.00
//
// Beschreibung: Module des Servers (RMM, MDM, LogM): „Mehr“ und die Übersicht
//               zeigen nur, was dort läuft. Ältere Server nennen keine Module.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/dashboard_page.dart';
import 'package:rimperio_app/screens/more_page.dart';
import 'package:rimperio_app/ui/scope.dart';

const _caps = {
  'rmm': ['patch-approvals', 'nas', 'hypervisors'],
  'mdm': ['mdm', 'family'],
};

Session _session(List<String>? modules) => Session()
  ..api = Api(ServerAddress.parse('https://rmm.test'),
      client: MockClient((r) async => http.Response(
          jsonEncode({'logs_today': 1, 'logs_total': 1, 'problems_today': 0, 'devices': {'online': 1, 'total': 1}}), 200,
          headers: {'content-type': 'application/json'})))
  ..bootstrap = {
    'server': {
      'capabilities': [for (final m in modules ?? _caps.keys) ...?_caps[m]],
      if (modules != null) 'modules': modules,
    },
  };

Future<void> _pump(WidgetTester t, Session s, Widget page) async {
  t.view.physicalSize = const Size(1200, 9000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(SessionScope(session: s, child: MaterialApp(home: Scaffold(body: page))));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  test('hasModule: älterer Server = alles', () {
    expect(_session(null).hasModule(const ['logs']), isTrue);
    expect(_session(['mdm']).hasModule(const ['mdm']), isTrue);
    expect(_session(['mdm']).hasModule(const ['rmm', 'logs']), isFalse);
  });

  testWidgets('Mehr: nur MDM', (t) async {
    await _pump(t, _session(['mdm']), const MorePage());
    expect(find.text('Mobilgeräte'), findsOneWidget);
    expect(find.text('Kindersicherung'), findsOneWidget);
    for (final gone in ['NAS', 'Logs', 'Updates & Freigaben', 'Hypervisoren', 'Agent-Update']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
  });

  testWidgets('Mehr: RMM und LogM, ohne MDM', (t) async {
    await _pump(t, _session(['rmm', 'logs']), const MorePage());
    expect(find.text('Logs'), findsOneWidget);
    expect(find.text('NAS'), findsOneWidget);
    expect(find.text('Mobilgeräte'), findsNothing);
    expect(find.text('Kindersicherung'), findsNothing);
  });

  testWidgets('Übersicht: Kacheln je Modul', (t) async {
    await _pump(t, _session(['mdm']), DashboardPage(onOpenTab: (_) {}));
    expect(find.text('Mobilgeräte'), findsOneWidget);
    expect(find.text('Logs heute'), findsNothing);
    expect(find.text('Geräte online'), findsNothing);
    await _pump(t, _session(['logs']), DashboardPage(key: UniqueKey(), onOpenTab: (_) {}));
    expect(find.text('Logs heute'), findsOneWidget);
    expect(find.text('Mobilgeräte'), findsNothing);
  });
}
