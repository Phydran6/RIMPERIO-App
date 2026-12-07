// ---------------------------------------------------------------------------
// Datei:        test/ai_connect_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.07.20.00.00
//
// Beschreibung: Mehr → KI verbinden gegen einen simulierten Server: Übersicht
//               nach Art, Assistent für Ollama (Adresse, Modelle laden, wählen,
//               verbinden, Test) und für Claude (Schlüssel, Knopf zur Console).
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/ai_connect_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final sent = <String, List<Object?>>{};

final providers = [
  {'id': 'off', 'label': 'Aus', 'hint': 'Keine Logdaten verlassen den Server.'},
  {
    'id': 'anthropic', 'label': 'Claude (Anthropic) — direkt', 'hint': 'Direkt an die Anthropic-API.',
    'needs_key': true, 'needs_url': false, 'default_model': 'claude-opus-5-5',
    'key_url': 'https://console.anthropic.com/settings/keys',
  },
  {
    'id': 'ollama', 'label': 'Ollama — direkt', 'hint': 'Direkt an Ollama.', 'needs_key': false,
    'key_optional': true, 'needs_url': true, 'url_placeholder': 'http://192.168.1.50:11434', 'local': true,
    'key_hint': 'Nur falls ein Reverse Proxy davor einen Bearer-Token verlangt.',
  },
  {'id': 'n8n_local', 'label': 'n8n', 'hint': 'n8n-Container', 'needs_url': true, 'default_url': 'http://rimperio-n8n:5678/webhook/rimperio'},
  {'id': 'kuenftig', 'label': 'Neuer Weg', 'hint': 'Kennt die App noch nicht'},
];

Session _session() {
  final client = MockClient((r) async {
    final key = '${r.method} ${r.url.path}';
    sent.putIfAbsent(key, () => []).add(r.body.isEmpty ? null : jsonDecode(r.body));
    final Object body = switch (key) {
      'GET /api/ai/config' => {
          'config': {'provider': 'off', 'model': '', 'webhook_url': '', 'api_key_set': false},
          'providers': providers,
        },
      'POST /api/ai/models' => {
          'models': [
            {'id': 'llama3.2:latest', 'label': 'llama3.2:latest (2.0 GB)'},
            {'id': 'qwen2.5:7b', 'label': 'qwen2.5:7b (4.7 GB)'},
          ],
          'error': '',
          'base': 'http://10.0.0.5:11434',
        },
      'PUT /api/ai/config' => {'config': {}, 'providers': providers},
      'POST /api/ai/test' => {'ok': true, 'model': 'qwen2.5:7b', 'answer': 'Die Verbindung steht.'},
      _ => {'detail': 'unbekannt'},
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': ['ai-connect'], 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

/// Hoch genug, dass Übersicht und Assistent ohne Scrollen ganz da sind.
void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(900, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget _wrap(Session s) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: const AiConnectPage()),
    );

void main() {
  setUp(sent.clear);

  testWidgets('Übersicht: Wege nach Art, unbekannte unter „Weitere“', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('Keine KI verbunden'), findsOneWidget);
    expect(find.text('EIGENE KI IM NETZ'), findsOneWidget);
    expect(find.text('Ollama'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('WEITERE'), findsOneWidget);
    expect(find.text('Aus'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Ollama: Adresse, Modelle laden, wählen, verbinden, testen', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Ollama'));
    await t.pumpAndSettle();

    expect(find.textContaining('OLLAMA_HOST=0.0.0.0'), findsWidgets);
    await t.enterText(find.widgetWithText(TextField, 'Adresse'), '10.0.0.5:11434');
    await t.tap(find.text('Modelle laden'));
    await t.pumpAndSettle();
    expect(sent['POST /api/ai/models']!.single, containsPair('provider', 'ollama'));
    expect(find.text('qwen2.5:7b (4.7 GB)'), findsOneWidget);

    await t.tap(find.text('qwen2.5:7b (4.7 GB)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();

    final put = sent['PUT /api/ai/config']!.single as Map;
    expect(put['provider'], 'ollama');
    expect(put['model'], 'qwen2.5:7b');
    expect(put['webhook_url'], 'http://10.0.0.5:11434');
    expect(put.containsKey('api_key'), isFalse);
    expect(sent['POST /api/ai/test'], hasLength(1));
    expect(find.text('Verbindung steht'), findsOneWidget);

    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    // Zurück auf der Übersicht, die neu geladen hat.
    expect(sent['GET /api/ai/config'], hasLength(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('Claude: ohne Schlüssel nicht speichern, Console-Knopf da', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude'));
    await t.pumpAndSettle();

    expect(find.text('Anthropic Console öffnen'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Adresse'), findsNothing);
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    expect(find.text('Bitte den Schlüssel einfügen.'), findsOneWidget);
    expect(sent['PUT /api/ai/config'], isNull);

    await t.enterText(find.widgetWithText(TextField, 'API-Schlüssel'), 'sk-ant-test');
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    final put = sent['PUT /api/ai/config']!.single as Map;
    expect(put['api_key'], 'sk-ant-test');
    expect(put['model'], 'claude-opus-5-5');
    expect(t.takeException(), isNull);
  });

  testWidgets('Handy hochkant: Assistenten laufen nicht über', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    for (final name in ['Ollama', 'Claude']) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pageBack();
      await t.pumpAndSettle();
    }
  });
}
