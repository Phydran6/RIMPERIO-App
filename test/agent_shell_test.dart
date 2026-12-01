// ---------------------------------------------------------------------------
// Datei:        test/agent_shell_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.11.30.23.30.00
//
// Beschreibung: Live-Shell auf Rechnern mit Agent (agent_shell_page.dart):
//               Server mit „live-shell“ öffnet das Live-Terminal und legt die
//               Sitzung über /api/remote/{uid}/sessions an; ältere Server
//               bekommen die Einzelbefehle; scheitert der Aufbau, steht der
//               Grund da und der Ausweg „Einzelbefehle“.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/agent_shell_page.dart';
import 'package:rimperio_app/screens/console_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';
import 'package:xterm/xterm.dart';

final requests = <http.Request>[];

Session _session(List<String> caps) {
  final client = MockClient((r) async {
    requests.add(r);
    if (r.url.path == '/api/remote/pc1/sessions') {
      // Wie ein Server, der den Rechner nicht kennt.
      return http.Response.bytes(utf8.encode(jsonEncode({'detail': 'Unbekannter Rechner.'})), 404,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 200, headers: {'content-type': 'application/json'});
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

Widget _launcher(Session s) => SessionScope(
      session: s,
      child: MaterialApp(
        theme: RimTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => AgentShellPage.open(context, uid: 'pc1', host: 'pc1', windows: false),
                child: const Text('öffnen'),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  setUp(requests.clear);

  testWidgets('Server mit live-shell: Live-Terminal, Sitzung angefragt, Fehler mit Ausweg', (t) async {
    await t.pumpWidget(_launcher(_session(['remote-console', 'live-shell'])));
    await t.tap(find.text('öffnen'));
    await t.pumpAndSettle();

    expect(find.byType(AgentShellPage), findsOneWidget);
    expect(find.byType(TerminalView), findsOneWidget);
    final post = requests.firstWhere((r) => r.url.path == '/api/remote/pc1/sessions');
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body['kind'], 'shell');
    expect(body['cols'], greaterThanOrEqualTo(20));
    expect(body['rows'], greaterThanOrEqualTo(5));

    // Der Grund steht über dem Terminal, daneben der Weg zu den Einzelbefehlen.
    expect(find.textContaining('Unbekannter Rechner'), findsOneWidget);
    await t.tap(find.text('Einzelbefehle'));
    await t.pumpAndSettle();
    expect(find.byType(AgentConsolePage), findsOneWidget);
    expect(find.byType(AgentShellPage), findsNothing);
  });

  testWidgets('Server ohne live-shell: Einzelbefehle wie bisher', (t) async {
    await t.pumpWidget(_launcher(_session(['remote-console'])));
    await t.tap(find.text('öffnen'));
    await t.pumpAndSettle();
    expect(find.byType(AgentConsolePage), findsOneWidget);
    expect(find.byType(AgentShellPage), findsNothing);
    expect(requests.where((r) => r.url.path.startsWith('/api/remote/')), isEmpty);
  });
}
