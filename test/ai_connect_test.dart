// ---------------------------------------------------------------------------
// Datei:        test/ai_connect_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.21.10.00.00
//
// Beschreibung: Mehr → KI verbinden gegen einen simulierten Server: Übersicht
//               nach Art, Assistent für Ollama (Adresse, Modelle laden, wählen,
//               verbinden, Test), für das Claude-Abo (Token aus „claude
//               setup-token“, Modelle ohne Token laden), für Claude über die
//               API (Schlüssel, Knopf zur Console) und
//               für OpenRouter (Liste ohne Schlüssel, „Nur kostenlose“, Suche,
//               Hinweis bei Modellen mit Guthaben) und für Gemini (Gruppe
//               KI-Dienst, Knopf zu Google AI Studio, Hinweis kostenlose Stufe).
//               Claude-Abo mit Server-Fähigkeit "ai-claude-login": Anmelden per
//               Assistent (Start, Code, Fertig mit Modell), Übersicht mit Token
//               gültig bis und Abo-Auslastung bzw. Limit.
//               Mehrere KIs (ai-connections): Ollama als weitere KI hinzufügen
//               (ans Ende der Ausweich-Reihenfolge), Übersicht, Ausweich aus.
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
    'id': 'claude_code', 'label': 'Claude-Abo (Pro/Max) — ohne API-Guthaben', 'hint': 'Nutzt dein Claude-Abo.',
    'needs_key': true, 'needs_url': false, 'default_model': 'sonnet',
    'key_url': 'https://code.claude.com/docs/en/authentication#generate-a-long-lived-token',
    'key_hint': 'claude setup-token ausführen und das Token einfügen.',
  },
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
  {
    'id': 'gemini', 'label': 'Gemini (Google) — direkt', 'hint': 'Direkt an die Gemini-API.',
    'needs_key': true, 'needs_url': false, 'default_model': 'gemini-helium',
    'key_url': 'https://aistudio.google.com/api-keys', 'key_hint': 'Schlüssel aus Google AI Studio (beginnt meist mit AIza…).',
  },
  {
    'id': 'openrouter', 'label': 'OpenRouter — viele Modelle, ein Schlüssel', 'hint': 'Über openrouter.ai.',
    'needs_key': true, 'needs_url': false, 'default_model': 'openrouter/free',
    'key_url': 'https://openrouter.ai/settings/keys', 'key_hint': 'Schlüssel beginnt mit sk-or-…',
  },
  {'id': 'n8n_local', 'label': 'n8n', 'hint': 'n8n-Container', 'needs_url': true, 'default_url': 'http://rimperio-n8n:5678/webhook/rimperio'},
  {'id': 'kuenftig', 'label': 'Neuer Weg', 'hint': 'Kennt die App noch nicht'},
];

Session _session({bool claudeLogin = false, Map<String, dynamic>? config, bool multi = false}) {
  final client = MockClient((r) async {
    final key = '${r.method} ${r.url.path}';
    sent.putIfAbsent(key, () => []).add(r.body.isEmpty ? null : jsonDecode(r.body));
    final Object body = switch (key) {
      'GET /api/ai/config' => {
          'config': config ?? {'provider': 'off', 'model': '', 'webhook_url': '', 'api_key_set': false},
          'providers': providers,
        },
      'POST /api/ai/claude-login/start' => {
          'login_id': 'login-1',
          'url': 'https://claude.ai/oauth/authorize?code=true',
          'expires_in': 900,
        },
      'POST /api/ai/claude-login/finish' => {
          'config': {'provider': 'claude_code'},
          'providers': providers,
          'test': {'ok': true, 'message': 'Die Verbindung steht – über dein Claude-Abo.'},
        },
      'POST /api/ai/claude-login/cancel' => {'ok': true},
      'POST /api/ai/models' when (jsonDecode(r.body) as Map)['provider'] == 'claude_code' => {
          'models': [
            {'id': 'sonnet', 'label': 'Claude Sonnet (neuestes)'},
            {'id': 'opus', 'label': 'Claude Opus (neuestes)'},
          ],
          'error': '',
          'base': '',
        },
      'POST /api/ai/models' when (jsonDecode(r.body) as Map)['provider'] == 'openrouter' => {
          'models': [
            {'id': 'openrouter/free', 'label': 'Free Models Router · kostenlos', 'free': true},
            {'id': 'google/gemma-4-31b-it:free', 'label': 'Google: Gemma 4 31B (free) · kostenlos', 'free': true},
            for (var i = 0; i < 40; i++) {'id': 'meta-llama/llama-$i', 'label': 'Meta: Llama $i', 'free': false},
            {'id': 'google/gemini-2.5-pro', 'label': 'Google: Gemini 2.5 Pro · 1.25 \$ / 10 \$ je 1 Mio. Token', 'free': false},
          ],
          'error': '',
          'base': '',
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
      'POST /api/ai/connections' => {'connection': {'id': 'k1', 'name': 'Ollama Keller', 'provider': 'ollama'}},
      'PUT /api/ai/routing' => {'config': {}},
      'POST /api/ai/test' => {'ok': true, 'model': 'qwen2.5:7b', 'answer': 'Die Verbindung steht.'},
      _ => {'detail': 'unbekannt'},
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['ai-connect', if (claudeLogin) 'ai-claude-login', if (multi) 'ai-connections'],
      'version': 'test'
    },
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
    expect(find.text('Claude (API)'), findsOneWidget);
    expect(find.text('Claude-Abo (Pro/Max)'), findsOneWidget);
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

  testWidgets('Claude-Abo: Token statt Schlüssel, Modelle ohne Token, verbinden', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude-Abo (Pro/Max)'));
    await t.pumpAndSettle();

    expect(find.textContaining('claude setup-token'), findsWidgets);
    expect(find.text('Anleitung öffnen'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Adresse'), findsNothing);

    // Die Liste kommt vom Server, auch ohne Token.
    await t.tap(find.text('Modelle laden'));
    await t.pumpAndSettle();
    expect(sent['POST /api/ai/models']!.single, containsPair('provider', 'claude_code'));
    expect(find.text('Claude Opus (neuestes)'), findsOneWidget);

    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    expect(find.text('Bitte das Token aus „claude setup-token“ einfügen.'), findsOneWidget);
    expect(sent['PUT /api/ai/config'], isNull);

    await t.enterText(find.widgetWithText(TextField, 'Abo-Token'), 'sk-ant-oat01-test');
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    final put = sent['PUT /api/ai/config']!.single as Map;
    expect(put['provider'], 'claude_code');
    expect(put['api_key'], 'sk-ant-oat01-test');
    expect(put['model'], 'sonnet');
    expect(t.takeException(), isNull);
  });

  testWidgets('Claude-Abo per Assistent: anmelden, Code einfügen, fertig', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session(claudeLogin: true)));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude-Abo (Pro/Max)'));
    await t.pumpAndSettle();

    // Kein Token-Feld vorne, sondern der Anmelde-Knopf; das Feld steckt unter „von Hand“.
    expect(find.text('Bei Claude anmelden'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Abo-Token'), findsNothing);
    expect(find.text('Token lieber von Hand einfügen'), findsOneWidget);
    expect(find.text('Verbinden und testen'), findsNothing);

    await t.tap(find.text('Modelle laden'));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude Opus (neuestes)'));
    await t.pumpAndSettle();

    await t.tap(find.text('Mit Claude-Konto anmelden'));
    await t.pumpAndSettle();
    expect(sent['POST /api/ai/claude-login/start'], hasLength(1));
    expect(find.text('Anmeldeseite erneut öffnen'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Code von Claude'), ' abc#state ');
    await t.tap(find.text('Fertig'));
    await t.pumpAndSettle();
    final fin = sent['POST /api/ai/claude-login/finish']!.single as Map;
    expect(fin['login_id'], 'login-1');
    expect(fin['code'], 'abc#state');
    expect(fin['model'], 'opus');
    expect(find.text('Angemeldet'), findsOneWidget);
    expect(sent['PUT /api/ai/config'], isNull);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('Claude-Abo: Übersicht zeigt Token-Ablauf und Limit', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session(claudeLogin: true, config: {
      'provider': 'claude_code',
      'model': 'sonnet',
      'api_key_set': true,
      'claude': {
        'token_state': 'soon',
        'token_expires_at': '2027-01-10T12:00:00Z',
        'token_days_left': 21,
        'token_estimated': false,
        'usage': {
          'limited': true,
          'warning': false,
          'utilization': 100.0,
          'resets_text': 'um 15:45 Uhr',
          'message': 'Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 15:45 Uhr.',
        },
      },
    })));
    await t.pumpAndSettle();
    expect(find.text('Verbunden: Claude-Abo (Pro/Max)'), findsOneWidget);
    expect(find.textContaining('Token läuft bald ab'), findsOneWidget);
    expect(find.textContaining('noch 21 Tage'), findsOneWidget);
    expect(find.text('Dein Claude-Nutzungslimit ist erreicht. Wieder verfügbar um 15:45 Uhr.'), findsOneWidget);
    expect(find.text('Token erneuern'), findsOneWidget);

    // Neu anmelden: der Assistent weiß, dass schon ein Token da ist.
    await t.tap(find.text('Token erneuern'));
    await t.pumpAndSettle();
    expect(find.text('Neu anmelden (Token erneuern)'), findsOneWidget);
    expect(find.text('Nur Modell speichern und testen'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Claude: ohne Schlüssel nicht speichern, Console-Knopf da', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    await t.tap(find.text('Claude (API)'));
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

  testWidgets('Gemini: unter KI-Dienst, Knopf zu AI Studio, Hinweis kostenlose Stufe', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('KI-DIENST IM INTERNET'), findsOneWidget);
    expect(find.text('Gemini'), findsOneWidget);
    expect(find.text('Schlüssel in Google AI Studio erstellen und einfügen'), findsOneWidget);
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();

    expect(find.text('Google AI Studio öffnen'), findsOneWidget);
    expect(find.textContaining('kostenlose Stufe'), findsWidgets);
    expect(find.widgetWithText(TextField, 'Adresse'), findsNothing);
    await t.enterText(find.widgetWithText(TextField, 'API-Schlüssel'), 'AIza-test');
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    final put = sent['PUT /api/ai/config']!.single as Map;
    expect(put['provider'], 'gemini');
    expect(put['api_key'], 'AIza-test');
    expect(put['model'], 'gemini-helium');
    expect(t.takeException(), isNull);
  });

  testWidgets('OpenRouter: kostenlos vorgewählt, Filter, Suche, Hinweis bei Guthaben', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('KI-DIENST IM INTERNET'), findsOneWidget);
    await t.tap(find.text('OpenRouter'));
    await t.pumpAndSettle();

    expect(find.text('OpenRouter öffnen'), findsOneWidget);
    expect(find.textContaining('ohne Guthaben'), findsWidgets);
    expect(find.widgetWithText(TextField, 'Adresse'), findsNothing);
    await t.tap(find.text('Modelle laden'));
    await t.pumpAndSettle();
    expect(sent['POST /api/ai/models']!.single, containsPair('provider', 'openrouter'));
    // Vorgabe openrouter/free bleibt, „Nur kostenlose“ ist an: nur die zwei freien.
    expect(find.widgetWithText(TextField, 'openrouter/free'), findsOneWidget);
    expect(t.widget<FilterChip>(find.byType(FilterChip)).selected, isTrue);
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.textContaining('kostet Guthaben'), findsNothing);

    // Filter aus: alle, mit „Alle … zeigen“.
    await t.tap(find.text('Nur kostenlose'));
    await t.pumpAndSettle();
    expect(find.text('Alle 43 zeigen'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Modelle durchsuchen'), 'gemini');
    await t.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsOneWidget);
    await t.tap(find.textContaining('Gemini 2.5 Pro'));
    await t.pumpAndSettle();
    expect(find.textContaining('kostet Guthaben'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'API-Schlüssel'), 'sk-or-test');
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();
    final put = sent['PUT /api/ai/config']!.single as Map;
    expect(put['provider'], 'openrouter');
    expect(put['model'], 'google/gemini-2.5-pro');
    expect(put['api_key'], 'sk-or-test');
    expect(t.takeException(), isNull);
  });

  testWidgets('Handy hochkant: Assistenten laufen nicht über', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    for (final name in ['Ollama', 'Claude-Abo (Pro/Max)', 'Claude (API)', 'OpenRouter']) {
      await t.ensureVisible(find.text(name));
      await t.pumpAndSettle();
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pageBack();
      await t.pumpAndSettle();
    }
  });

  testWidgets('Mehrere KIs: Ollama als Ausweich hinzufügen, Haupt-KI bleibt', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session(multi: true, config: {
      'provider': 'claude_code', 'model': 'sonnet', 'api_key_set': true, 'connections': [], 'fallback': ['k0'],
    })));
    await t.pumpAndSettle();
    expect(find.text('WEITERE KIS (AUSWEICHEN)'), findsOneWidget);
    await t.tap(find.text('Weitere KI hinzufügen'));
    await t.pumpAndSettle();
    // Das Claude-Abo gibt es nur einmal – nicht nochmal anbieten.
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text('Claude-Abo (Pro/Max)')), findsNothing);
    await t.tap(find.descendant(of: sheet, matching: find.text('Ollama')));
    await t.pumpAndSettle();

    expect(find.text('Weitere KI: Ollama'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Name (optional)'), 'Ollama Keller');
    await t.enterText(find.widgetWithText(TextField, 'Adresse'), '10.0.0.5:11434');
    await t.tap(find.text('Modelle laden'));
    await t.pumpAndSettle();
    expect(sent['POST /api/ai/models']!.single, containsPair('connection', ''));
    await t.tap(find.text('qwen2.5:7b (4.7 GB)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Verbinden'));
    await t.pumpAndSettle();

    expect(sent['PUT /api/ai/config'], isNull);                 // Haupt-KI unverändert
    final post = sent['POST /api/ai/connections']!.single as Map;
    expect(post['provider'], 'ollama');
    expect(post['name'], 'Ollama Keller');
    expect(post['model'], 'qwen2.5:7b');
    expect(sent['PUT /api/ai/routing']!.single, {'fallback': ['k0', 'k1']});
    expect(sent['POST /api/ai/test'], hasLength(1));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(sent['GET /api/ai/config'], hasLength(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('Mehrere KIs: Übersicht zeigt Ausweich, abschalten', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session(multi: true, config: {
      'provider': 'claude_code', 'model': 'sonnet', 'api_key_set': true, 'fallback': ['k1'],
      'connections': [
        {'id': 'k1', 'name': 'Ollama Keller', 'provider': 'ollama', 'model': 'qwen2.5:7b', 'api_key_set': false},
      ],
    })));
    await t.pumpAndSettle();
    expect(find.text('Ollama Keller'), findsOneWidget);
    expect(find.textContaining('Ausweich 1'), findsOneWidget);
    await t.tap(find.descendant(of: find.widgetWithText(ListTile, 'Ollama Keller'), matching: find.byType(PopupMenuButton<String>)));
    await t.pumpAndSettle();
    await t.tap(find.text('Nicht mehr ausweichen'));
    await t.pumpAndSettle();
    expect(sent['PUT /api/ai/routing']!.single, {'fallback': []});
    expect(t.takeException(), isNull);
  });

  testWidgets('Ältere Server ohne ai-connections: kein Bereich für weitere KIs', (t) async {
    _tall(t);
    await t.pumpWidget(_wrap(_session()));
    await t.pumpAndSettle();
    expect(find.text('WEITERE KIS (AUSWEICHEN)'), findsNothing);
  });
}
