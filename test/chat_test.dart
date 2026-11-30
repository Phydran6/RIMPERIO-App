// ---------------------------------------------------------------------------
// Datei:        test/chat_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.11.30.22.00.00
//
// Beschreibung: Analyse-Chat gegen einen simulierten Server: Vorschläge,
//               Frage mit Verlauf, Antwort mit „Geprüft“-Zeile und Belegen,
//               Fehler mit „Nochmal“, gesperrt ohne KI.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/chat_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final bodies = <Map<String, dynamic>>[];

Session _session({bool allowed = true, bool fail = false}) {
  final client = MockClient((r) async {
    Object body;
    var status = 200;
    if (r.url.path == '/api/app/chat/status') {
      body = {
        'available': allowed,
        'allowed': allowed,
        'reason': allowed ? '' : 'Die KI-Anbindung ist nicht eingerichtet.',
        'provider': 'ollama',
        'provider_label': 'Ollama — direkt',
        'local': true,
        'suggestions': ['Was ist los?', 'Welche Geräte machen Ärger?'],
      };
    } else if (r.url.path == '/api/app/chat') {
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      if (fail) {
        status = 502;
        body = {'detail': 'Ollama: keine Verbindung'};
      } else {
        body = {
          'answer': 'Das hier könnte es sein: Die Platte auf srv-db01 ist voll [#10].',
          'summary': 'Geprüft: 80 Logzeilen (von 12.345) · 1 Alarm · 24 h',
          'evidence': [
            {
              'id': 10,
              'ts': '2026-11-30T21:36:00',
              'host': 'srv-db01',
              'level': 'error',
              'source': 'postgres',
              'text': 'Kein Platz mehr auf dem Datenträger'
            },
          ],
          'model': 'llama3',
          'duration_seconds': 4.2,
        };
      }
    } else {
      body = {'detail': 'unbekannt'};
      status = 404;
    }
    return http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['ai-chat'],
      'version': 'test'
    },
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) =>
    SessionScope(session: s, child: MaterialApp(theme: RimTheme.dark(), home: child));

void main() {
  setUp(() {
    bodies.clear();
    ChatPage.conversations.clear();
  });

  testWidgets('Vorschlag antippen: Antwort, Geprüft-Zeile, Belege', (t) async {
    await t.pumpWidget(_wrap(_session(), const ChatPage()));
    await t.pumpAndSettle();
    expect(find.text('Frag einfach, was los ist.'), findsOneWidget);
    expect(find.textContaining('Bleibt im eigenen Netz'), findsOneWidget);

    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(bodies.single['question'], 'Was ist los?');
    expect(bodies.single['history'], isEmpty);
    expect(find.textContaining('Das hier könnte es sein'), findsOneWidget);
    expect(find.textContaining('Geprüft: 80 Logzeilen'), findsOneWidget);
    expect(find.text('Belege (1)'), findsOneWidget);

    await t.tap(find.text('Belege (1)'));
    await t.pumpAndSettle();
    expect(find.text('Kein Platz mehr auf dem Datenträger'), findsOneWidget);

    // Zweite Frage schickt den Verlauf mit.
    await t.enterText(find.byType(TextField), 'Und warum?');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(bodies.length, 2);
    expect((bodies[1]['history'] as List).map((m) => m['role']), ['user', 'assistant']);
  });

  testWidgets('Gerät: Fragen zugespitzt, host geht mit', (t) async {
    await t.pumpWidget(_wrap(_session(), const ChatPage(host: 'srv-db01')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ActionChip, 'Was ist mit srv-db01 los?'));
    await t.pumpAndSettle();
    expect(bodies.single['host'], 'srv-db01');
  });

  testWidgets('Fehler: Meldung und Nochmal', (t) async {
    await t.pumpWidget(_wrap(_session(fail: true), const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(find.text('Ollama: keine Verbindung'), findsOneWidget);
    await t.tap(find.text('Nochmal'));
    await t.pumpAndSettle();
    expect(bodies.length, 2);
    expect(find.text('Ollama: keine Verbindung'), findsOneWidget); // nur einmal, der alte ist weg
  });

  testWidgets('Ohne KI: Hinweis statt Eingabe', (t) async {
    await t.pumpWidget(_wrap(_session(allowed: false), const ChatPage()));
    await t.pumpAndSettle();
    expect(find.text('Analyse-Chat nicht verfügbar'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
}
