// ---------------------------------------------------------------------------
// Datei:        test/logs_live_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.25.12.22.22
//
// Beschreibung: Logs bei langsamem Server: Filterwechsel zählt sofort, „Live“
//               bringt keine Zeile doppelt, beachtet die Stufe, ruht im
//               Hintergrund und zeigt nach einem Schwall keine Lücke.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/logs_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

typedef Answer = (Duration, Map<String, dynamic>);

final requests = <Uri>[];

Map<String, dynamic> _log(int id, String text, {String level = 'error'}) => {
      'id': id, 'level': level, 'hostname': 'srv1', 'source': 'x', 'summary': text, 'message': text,
      'timestamp': '2026-12-25T10:00:00Z', 'badges': [],
    };

Map<String, dynamic> _list(List<Map<String, dynamic>> items) =>
    {'items': items, 'has_more': false, 'next_before_id': null, 'newest_id': items.firstOrNull?['id']};

Future<void> _open(WidgetTester t, Answer Function(Uri) route) async {
  requests.clear();
  final client = MockClient((r) async {
    requests.add(r.url);
    final (delay, body) = route(r.url);
    await Future<void>.delayed(delay);
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {'server': {'capabilities': <String>[]}, 'filters': {'hostnames': <String>[]}};
  await t.pumpWidget(SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: const Scaffold(body: LogsPage()))));
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _seconds(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(seconds: 1));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _seconds(t, 15);
}

int _tails() => requests.where((u) => u.path.endsWith('/tail')).length;

void main() {
  testWidgets('Schneller Filterwechsel: es zählt der letzte', (t) async {
    await _open(t, (u) {
      final levels = u.queryParameters['levels'];
      if (levels == null) return (Duration.zero, _list([_log(1, 'Start')]));
      return levels == 'error'
          ? (const Duration(seconds: 3), _list([_log(2, 'nur Fehler')]))
          : (const Duration(seconds: 1), _list([_log(3, 'Fehler und Warnung', level: 'warning')]));
    });
    await t.tap(find.text('Fehler'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Warnung'));
    await _seconds(t, 6);
    expect(find.text('Fehler und Warnung'), findsOneWidget);
    expect(find.text('nur Fehler'), findsNothing);
    await _close(t);
  });

  testWidgets('Live: langsamer Server bringt keine Zeile doppelt', (t) async {
    await _open(t, (u) {
      if (!u.path.endsWith('/tail')) return (Duration.zero, _list([_log(1, 'Start')]));
      final fresh = u.queryParameters['since_id'] == '1';
      return (const Duration(seconds: 8), {'items': fresh ? [_log(2, 'Neu')] : [], 'newest_id': 2, 'truncated': false});
    });
    await t.tap(find.byTooltip('Live'));
    await _seconds(t, 20);
    expect(find.text('Neu'), findsOneWidget);
    await _close(t);
  });

  testWidgets('Live beachtet die gewählte Stufe', (t) async {
    var errors = 0;
    await _open(t, (u) {
      if (u.path.endsWith('/tail')) {
        return (Duration.zero, {'items': [_log(9, 'fremde Zeile', level: 'warning')], 'newest_id': 9, 'truncated': false});
      }
      if (u.queryParameters['levels'] != 'error') return (Duration.zero, _list([_log(1, 'Start')]));
      return (Duration.zero, _list([if (errors++ > 0) _log(2, 'Fehler neu'), _log(1, 'Fehler alt')]));
    });
    await t.tap(find.text('Fehler'));
    await _seconds(t, 1);
    await t.tap(find.byTooltip('Live'));
    await _seconds(t, 12);
    expect(find.text('Fehler neu'), findsOneWidget);
    expect(find.text('Fehler alt'), findsOneWidget);
    expect(find.text('fremde Zeile'), findsNothing);
    await _close(t);
  });

  testWidgets('Live ruht im Hintergrund', (t) async {
    await _open(t, (u) => u.path.endsWith('/tail')
        ? (Duration.zero, {'items': <Object>[], 'newest_id': 1, 'truncated': false})
        : (Duration.zero, _list([_log(1, 'Start')])));
    await t.tap(find.byTooltip('Live'));
    await _seconds(t, 11);
    final before = _tails();
    expect(before, greaterThanOrEqualTo(3));
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await _seconds(t, 30);
    expect(_tails(), before);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await _seconds(t, 6);
    expect(_tails(), greaterThan(before));
    await _close(t);
  });

  testWidgets('Live nach einem Schwall: neu laden statt Lücke', (t) async {
    var lists = 0;
    await _open(t, (u) {
      if (!u.path.endsWith('/tail')) {
        return (Duration.zero, _list(lists++ == 0 ? [_log(1, 'Start')] : [_log(500, 'ganz neu'), _log(499, 'davor')]));
      }
      final burst = u.queryParameters['since_id'] == '1';
      return (Duration.zero, {'items': burst ? [_log(500, 'ganz neu')] : [], 'newest_id': 500, 'truncated': burst});
    });
    await t.tap(find.byTooltip('Live'));
    await _seconds(t, 3);
    expect(find.text('davor'), findsOneWidget);
    expect(find.text('ganz neu'), findsOneWidget);
    await _close(t);
  });
}
