// ---------------------------------------------------------------------------
// Datei:        test/live_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Live zusehen gegen einen simulierten Server: Liste, Protokoll
//               läuft mit, aus „wartet“ wird der laufende Vorgang, Einbettung
//               auf anderen Seiten, kein Abruf ohne Fähigkeit oder Rechte.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/live_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final asked = <Uri>[];
List<Map<String, dynamic>> runs = [];
Map<String, List<Map<String, dynamic>>> logs = {};
int failWith = 0;

Map<String, dynamic> run(String id, {String title = 'Handy-Sicherung', String state = 'running', String about = 'mdm:8', String area = 'phone'}) => {
      'id': id, 'area': area, 'about': [about], 'title': title, 'target': 'Papas Handy', 'state': state, 'open': state == 'running' || state == 'waiting',
      'step': 'App 34 von 80: WhatsApp', 'done': 34, 'total': 80, 'percent': 42, 'bytes': 1240000000, 'rate': 4500000,
      'item': {'name': 'base.apk', 'done': 51000000, 'size': 122000000}, 'started_at': '2026-12-31T10:00:00Z',
      'finished_at': state == 'done' ? '2026-12-31T10:20:00Z' : null, 'last': 'zuletzt',
    };

Map<String, dynamic> line(int n, String text, [String level = 'info']) => {'n': n, 'at': '2026-12-31T10:00:00Z', 'level': level, 'text': text};

Session _session({bool admin = true, List<String> caps = const ['live']}) => Session()
  ..server = ServerAddress.parse('https://rimperio.example')
  ..bootstrap = {
    'user': {'username': 'chef', 'is_admin': admin},
    'server': {'capabilities': caps},
  }
  ..api = Api(ServerAddress.parse('https://rimperio.example'), token: 'x', client: MockClient((r) async {
    asked.add(r.url);
    http.Response json(Object o, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), status, headers: {'content-type': 'application/json'});
    if (failWith != 0) return json({'detail': 'weg'}, failWith);
    if (r.url.path == '/api/live') {
      return json({'running': runs.length, 'runs': runs, 'areas': [{'key': 'phone', 'label': 'Handys'}, {'key': 'nas', 'label': 'NAS'}]});
    }
    final id = Uri.decodeComponent(r.url.path.split('/').last);
    final found = runs.where((x) => x['id'] == id).firstOrNull;
    if (found == null) return json({'detail': 'nicht da'}, 404);
    final after = int.parse(r.url.queryParameters['after'] ?? '0');
    final fresh = logs[id]!.where((l) => (l['n'] as int) > after).toList();
    return json({'run': found, 'lines': fresh, 'reset': after == 0, 'after': fresh.isEmpty ? after : fresh.last['n'], 'mark': ''});
  }));

Widget _app(Widget child, {Session? session}) => SessionScope(session: session ?? _session(), child: MaterialApp(theme: RimTheme.dark(), home: child));

Future<void> _settle(WidgetTester t, [Duration d = const Duration(milliseconds: 100)]) async {
  await t.pump(d);
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    asked.clear();
    failWith = 0;
    runs = [run('run:a'), run('nas:4', title: 'DSM-Update', area: 'nas', about: 'nas:1'), run('backup:9', title: 'Backup', state: 'done', area: 'backup')];
    logs = {'run:a': [line(1, 'WhatsApp: gesichert', 'success')]};
  });

  testWidgets('Liste: was läuft, was fertig ist, nach Bereich', (t) async {
    await t.pumpWidget(_app(const LivePage()));
    await _settle(t);
    expect(find.text('LÄUFT GERADE'), findsOneWidget);
    expect(find.text('ZULETZT'), findsOneWidget);
    expect(find.text('34 von 80 · 1,2 GB · 4,5 MB/s'), findsNWidgets(2));
    await t.tap(find.widgetWithText(ChoiceChip, 'NAS'));
    await _settle(t);
    expect(find.text('DSM-Update'), findsOneWidget);
    expect(find.text('Handy-Sicherung'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Protokoll läuft mit und holt nur Neues', (t) async {
    await t.pumpWidget(_app(const LivePage()));
    await _settle(t);
    await t.tap(find.text('Handy-Sicherung'));
    await _settle(t);
    await _settle(t);
    expect(find.textContaining('WhatsApp: gesichert'), findsOneWidget);
    expect(find.textContaining('base.apk · 51,0 MB von 122 MB'), findsOneWidget);
    logs['run:a']!.addAll([for (var i = 2; i < 90; i++) line(i, 'Bild $i')]);
    await _settle(t, const Duration(seconds: 2));
    final after = [for (final u in asked) if (u.path != '/api/live') u.queryParameters['after']];
    expect(after.where((a) => a == '0'), hasLength(1));
    expect(after, contains('1'));
    expect(find.textContaining('Bild 89'), findsOneWidget);
    // hochgeblättert: bleibt stehen, bis man es wieder will
    await t.drag(find.byType(ListView), const Offset(0, 600));
    await t.pump();
    logs['run:a']!.add(line(90, 'Bild 90'));
    await _settle(t, const Duration(seconds: 2));
    expect(find.textContaining('Bild 90'), findsNothing);
    await t.tap(find.byType(FloatingActionButton));
    await _settle(t);
    expect(find.textContaining('Bild 90'), findsOneWidget);
    // Server kurz weg (Update): alles bleibt stehen
    failWith = 502;
    await _settle(t, const Duration(seconds: 2));
    expect(find.textContaining('Verbindung unterbrochen'), findsOneWidget);
    failWith = 0;
    await _settle(t, const Duration(seconds: 2));
    expect(find.textContaining('Verbindung unterbrochen'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Aus „wartet auf das Handy“ wird der laufende Vorgang', (t) async {
    final waiting = run('phone:5', state: 'waiting');
    await t.pumpWidget(_app(LiveRunPage(run: waiting)));
    await _settle(t);
    await _settle(t, const Duration(seconds: 2));
    expect(find.textContaining('WhatsApp: gesichert'), findsOneWidget);
    runs = [];
    await _settle(t, const Duration(seconds: 2));
    expect(find.textContaining('nicht mehr da'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Eingebettet: fragt nur nach seinem Gerät und zeigt nur Laufendes', (t) async {
    await t.pumpWidget(_app(Scaffold(body: ListView(children: const [LiveStrip(about: 'mdm:8')]))));
    await _settle(t);
    expect(asked.single.queryParameters, {'about': 'mdm:8'});
    expect(find.text('Läuft gerade'), findsOneWidget);
    expect(find.text('Backup'), findsNothing);
    runs = [];
    await _settle(t, const Duration(seconds: 5));
    expect(find.text('Läuft gerade'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Älterer Server oder kein Admin: keine Anfrage', (t) async {
    for (final s in [_session(caps: const []), _session(admin: false)]) {
      await t.pumpWidget(_app(Scaffold(key: UniqueKey(), body: const LiveStrip()), session: s));
      await _settle(t, const Duration(seconds: 6));
      expect(asked, isEmpty);
    }
    await t.pumpWidget(const SizedBox());
  });

  test('Größen', () {
    expect([0, 999, 1500, 84e6, 250e6, 2.5e12].map(liveSize), ['0 B', '999 B', '1,5 KB', '84,0 MB', '250 MB', '2500 GB']);
  });
}
