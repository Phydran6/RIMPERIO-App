// ---------------------------------------------------------------------------
// Datei:        test/sso_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.11.30.12.00.00
//
// Beschreibung: Single Sign-on (Microsoft 365): Prüfwert und Fingerabdruck
//               wie beim Server, Rückweg in die App, Einlösen ohne
//               RIMPERIO-Zweitfaktor, und der Knopf auf dem Anmeldeschirm —
//               nur, wenn der Server den App-Rückweg kennt.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/core/sso_login.dart';
import 'package:rimperio_app/screens/login_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

void main() {
  final server = ServerAddress.parse('https://rmm.test');

  group('SsoLogin', () {
    test('Fingerabdruck = base64url(SHA-256(Prüfwert)) ohne „=“', () {
      final f = SsoLogin.create();
      expect(f.verifier.length, greaterThanOrEqualTo(43));
      expect(f.challenge, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      final expected = base64Url.encode(sha256.convert(ascii.encode(f.verifier)).bytes).replaceAll('=', '');
      expect(f.challenge, expected);
      expect(SsoLogin.create().verifier, isNot(f.verifier));
    });

    test('Start-Adresse trägt nur den Fingerabdruck', () {
      final f = SsoLogin.create();
      final url = f.startUrl(server);
      expect(url.path, '/api/auth/sso/start');
      expect(url.queryParameters['app_challenge'], f.challenge);
      expect(url.toString(), isNot(contains(f.verifier)));
    });

    test('Rückweg: Code, Fehler, fremdes Schema', () {
      expect(SsoLogin.codeFrom('de.phytech.rimperio://sso?code=abc123'), 'abc123');
      expect(
          () => SsoLogin.codeFrom('de.phytech.rimperio://sso?error=Konto%20gesperrt'),
          throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Konto gesperrt')));
      expect(() => SsoLogin.codeFrom('https://boese.example/sso?code=x'), throwsA(isA<ApiException>()));
      expect(() => SsoLogin.codeFrom('de.phytech.rimperio://sso'), throwsA(isA<ApiException>()));
    });
  });

  group('Api', () {
    test('alter Server ohne App-Rückweg → kein Knopf', () async {
      final api = Api(server,
          client: MockClient((_) async => _json({'enabled': true, 'label': 'Mit Microsoft 365 anmelden'})));
      expect((await api.ssoStatus()).enabled, isFalse);
    });

    test('Einlösen schickt Code und Prüfwert, kein Zweitfaktor', () async {
      late Map<String, dynamic> sent;
      final api = Api(server, client: MockClient((r) async {
        expect(r.url.path, '/api/auth/sso/app/exchange');
        sent = jsonDecode(r.body) as Map<String, dynamic>;
        return _json({'access_token': 'jwt', 'token_type': 'bearer', 'username': 'anna@firma.de'});
      }));
      final res = await api.exchangeSso('code1', 'v' * 64);
      expect(sent, {'code': 'code1', 'verifier': 'v' * 64});
      expect(res.token, 'jwt');
      expect(res.username, 'anna@firma.de');
    });
  });

  group('Anmeldeschirm', () {
    Session session(Map<String, dynamic> status) {
      final s = Session();
      s.server = server;
      s.api = Api(server, client: MockClient((r) async {
        if (r.url.path == '/api/auth/sso/status') return _json(status);
        return _json({'detail': 'nicht erwartet'}, 404);
      }));
      return s;
    }

    Widget wrap(Session s) => SessionScope(
          session: s,
          child: MaterialApp(theme: RimTheme.dark(), home: const LoginPage()),
        );

    testWidgets('Microsoft-Knopf, wenn der Server ihn anbietet', (t) async {
      await t.pumpWidget(wrap(session({'enabled': true, 'label': 'Mit Microsoft 365 anmelden', 'app': true})));
      await t.pumpAndSettle();
      expect(find.text('Mit Microsoft 365 anmelden'), findsOneWidget);
      expect(find.text('Mit Passwort anmelden'), findsOneWidget);
      expect(find.text('Die Mehrfaktor-Anmeldung übernimmt Microsoft.'), findsOneWidget);
    });

    testWidgets('ohne Single Sign-on wie bisher', (t) async {
      await t.pumpWidget(wrap(session({'enabled': false, 'label': '', 'app': true})));
      await t.pumpAndSettle();
      expect(find.text('Mit Microsoft 365 anmelden'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Anmelden'), findsOneWidget);
    });
  });
}
