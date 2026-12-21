// ---------------------------------------------------------------------------
// Datei:        test/chat_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.21.10.00.00
//
// Beschreibung: Analyse-Chat gegen einen simulierten Server: Vorschläge,
//               Frage mit Verlauf, Antwort mit „Geprüft“-Zeile und Belegen,
//               Fehler mit „Nochmal“, gesperrt ohne KI, Frage im Hintergrund
//               (ai-chat-jobs) samt Fehler des Auftrags; mehrere KIs
//               (ai-connections): Auswahl je Frage, Ausweichen bei Claude-Limit.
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
var polls = 0;

const _answer = {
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

/// [jobs]: Server ab 0.43.0 – Frage im Hintergrund, Antwort nach zwei Abfragen.
/// [jobError]: der Auftrag scheitert (z. B. Obergrenze erreicht).
Session _session(
    {bool allowed = true,
    bool fail = false,
    bool jobs = false,
    String? jobError,
    Map<String, dynamic>? limit,
    Map<String, dynamic>? jobLimit,
    bool multi = false}) {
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
        if (limit != null) 'limit': limit,
        if (multi) ...{
          'connections': [
            {'id': 'main', 'name': 'Claude-Abo', 'provider': 'claude_code', 'local': false},
            {'id': 'kollama', 'name': 'Ollama', 'provider': 'ollama', 'local': true},
          ],
          'chain': [
            {'id': 'main', 'name': 'Claude-Abo', 'provider': 'claude_code'},
            {'id': 'kollama', 'name': 'Ollama', 'provider': 'ollama'},
          ],
        },
      };
    } else if (jobs && r.url.path == '/api/app/chat/jobs' && r.method == 'POST') {
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      status = 202;
      body = {'job': 'abc', 'status': 'running', 'elapsed_seconds': 0, 'deadline_seconds': 300};
    } else if (jobs && r.url.path == '/api/app/chat/jobs/abc') {
      polls++;
      body = polls < 2
          ? {'job': 'abc', 'status': 'running', 'elapsed_seconds': 30}
          : jobError != null
              ? {'job': 'abc', 'status': 'error', 'error': jobError, if (jobLimit != null) 'limit': jobLimit}
              : {'job': 'abc', 'status': 'done', 'result': _answer};
    } else if (!jobs && r.url.path == '/api/app/chat') {
      bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
      if (fail) {
        status = 502;
        body = {'detail': 'Ollama: keine Verbindung'};
      } else {
        body = multi
            ? {..._answer, 'connection_name': 'Ollama', 'fallback_note': '„Claude-Abo“ Limit erreicht – geantwortet hat „Ollama“.'}
            : _answer;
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
      'capabilities': ['ai-chat', if (jobs) 'ai-chat-jobs', if (multi) 'ai-connections'],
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
    polls = 0;
    ChatPage.pollInterval = const Duration(milliseconds: 50);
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

  testWidgets('Server mit ai-chat-jobs: Frage abgeben, Antwort abholen', (t) async {
    await t.pumpWidget(_wrap(_session(jobs: true), const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(bodies.single['question'], 'Was ist los?');
    expect(polls, 2);
    expect(find.textContaining('Das hier könnte es sein'), findsOneWidget);
    expect(find.text('Belege (1)'), findsOneWidget);
  });

  testWidgets('Server mit ai-chat-jobs: Fehler des Auftrags mit Nochmal', (t) async {
    await t.pumpWidget(_wrap(_session(jobs: true, jobError: 'Die KI hat nach 5 Minuten noch nicht geantwortet.'),
        const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(find.text('Die KI hat nach 5 Minuten noch nicht geantwortet.'), findsOneWidget);
    expect(find.text('Nochmal'), findsOneWidget);
  });

  testWidgets('Ohne KI: Hinweis statt Eingabe', (t) async {
    await t.pumpWidget(_wrap(_session(allowed: false), const ChatPage()));
    await t.pumpAndSettle();
    expect(find.text('Analyse-Chat nicht verfügbar'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Claude-Abo: Limit erreicht – Hinweis mit Zeitpunkt, Fragen gesperrt', (t) async {
    final reset = DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String();
    await t.pumpWidget(_wrap(
        _session(jobs: true, limit: {
          'limited': true,
          'warning': false,
          'utilization': 100.0,
          'resets_at': reset,
          'resets_text': 'um 15:45 Uhr',
          'message': 'Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 15:45 Uhr.',
        }),
        const ChatPage()));
    await t.pumpAndSettle();
    expect(find.text('Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 15:45 Uhr.'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(bodies, isEmpty);
  });

  testWidgets('Claude-Abo: Warnung kurz vor dem Limit, Fragen geht', (t) async {
    await t.pumpWidget(_wrap(
        _session(jobs: true, limit: {'limited': false, 'warning': true, 'utilization': 85.0, 'resets_text': 'um 18:00 Uhr'}),
        const ChatPage()));
    await t.pumpAndSettle();
    expect(find.textContaining('bald erreicht (85 %)'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).enabled, isTrue);
  });

  testWidgets('Claude-Abo: Auftrag scheitert am Limit – Hinweis oben', (t) async {
    final reset = DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String();
    await t.pumpWidget(_wrap(
        _session(jobs: true, jobError: 'Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 16:00 Uhr.', jobLimit: {
          'limited': true,
          'resets_at': reset,
          'resets_text': 'um 16:00 Uhr',
          'message': 'Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 16:00 Uhr.',
        }),
        const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    // Im Verlauf und im Hinweis oben.
    expect(find.text('Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 16:00 Uhr.'), findsNWidgets(2));
    expect(t.widget<TextField>(find.byType(TextField)).enabled, isFalse);
  });

  testWidgets('Mehrere KIs: Claude-Limit, Ollama springt ein – Fragen geht, Antwort sagt wer', (t) async {
    final reset = DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String();
    await t.pumpWidget(_wrap(
        _session(multi: true, limit: {
          'limited': false,
          'claude_limited': true,
          'fallback_to': 'Ollama',
          'resets_at': reset,
          'message': 'Dein Claude-Nutzungslimit ist erreicht. Bis dahin antwortet „Ollama“.',
        }),
        const ChatPage()));
    await t.pumpAndSettle();
    expect(find.textContaining('Bis dahin antwortet „Ollama“'), findsOneWidget);
    expect(find.textContaining('Claude-Abo → Ollama'), findsOneWidget);

    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(bodies.single.containsKey('connection'), isFalse);
    expect(find.textContaining('geantwortet hat „Ollama“'), findsOneWidget);
  });

  testWidgets('Mehrere KIs: bestimmte KI wählen – geht als connection mit', (t) async {
    await t.pumpWidget(_wrap(_session(multi: true), const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('KI wählen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Nur Ollama'));
    await t.pumpAndSettle();
    expect(find.textContaining('Bleibt im eigenen Netz: Ollama'), findsOneWidget);

    await t.tap(find.widgetWithText(ActionChip, 'Was ist los?'));
    await t.pumpAndSettle();
    expect(bodies.single['connection'], 'kollama');
  });

  testWidgets('Mehrere KIs: Claude ausdrücklich gewählt und am Limit – gesperrt', (t) async {
    final reset = DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String();
    await t.pumpWidget(_wrap(
        _session(multi: true, limit: {'limited': false, 'claude_limited': true, 'resets_at': reset, 'message': 'Limit.'}),
        const ChatPage()));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('KI wählen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Nur Claude-Abo'));
    await t.pumpAndSettle();
    final chip = t.widget<ActionChip>(find.widgetWithText(ActionChip, 'Was ist los?'));
    expect(chip.onPressed, isNull);
  });
}
