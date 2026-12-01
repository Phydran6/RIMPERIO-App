// ---------------------------------------------------------------------------
// Datei:        lib/core/sso_login.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.11.30.12.00.00
//
// Beschreibung: Anmeldung über Single Sign-on (Microsoft 365 / OIDC), wie in
//               der Weboberfläche. Ablauf:
//                 1. App erzeugt einen geheimen Prüfwert und schickt nur
//                    dessen SHA-256 mit: /api/auth/sso/start?app_challenge=…
//                 2. Der System-Browser (Custom Tab / ASWebAuthenticationSession)
//                    meldet bei Microsoft an — samt der dort eingerichteten MFA
//                    und einer evtl. schon bestehenden Microsoft-Sitzung.
//                 3. Der Server schickt zurück an
//                    de.phytech.rimperio://sso?code=…  (oder ?error=…)
//                 4. Die App löst Code + Prüfwert ein:
//                    POST /api/auth/sso/app/exchange
//               Ein abgefangener Code ist ohne den Prüfwert wertlos. Einen
//               RIMPERIO-Zweitfaktor gibt es auf diesem Weg nicht — die MFA
//               hat Microsoft schon verlangt.
// ---------------------------------------------------------------------------
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'api.dart';
import 'server_address.dart';

class SsoLogin {
  /// Muss zum Server (routes/sso.py, APP_CALLBACK) und zum AndroidManifest
  /// (scripts/setup_platforms.sh) passen.
  static const callbackScheme = 'de.phytech.rimperio';

  final String verifier;
  final String challenge;
  SsoLogin._(this.verifier, this.challenge);

  factory SsoLogin.create() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(48, (_) => rnd.nextInt(256));
    final verifier = _b64(bytes);
    return SsoLogin._(verifier, challengeOf(verifier));
  }

  /// base64url(SHA-256(Prüfwert)) ohne „=“ — wie PKCE (S256).
  static String challengeOf(String verifier) => _b64(sha256.convert(ascii.encode(verifier)).bytes);

  static String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

  Uri startUrl(ServerAddress server) =>
      server.resolve('/api/auth/sso/start', {'app_challenge': challenge});

  /// Liest den Rückweg des Servers. Liefert den Einmal-Code oder wirft
  /// [ApiException] mit der Meldung des Servers bzw. von Microsoft.
  static String codeFrom(String callback) {
    final uri = Uri.tryParse(callback);
    if (uri == null || uri.scheme != callbackScheme) {
      throw const ApiException('Unerwartete Antwort der Anmeldung.');
    }
    final error = uri.queryParameters['error'];
    if (error != null && error.isNotEmpty) throw ApiException(error);
    final code = uri.queryParameters['code'];
    if (code == null || code.isEmpty) {
      throw const ApiException('Die Anmeldung hat keinen Code zurückgegeben.');
    }
    return code;
  }
}
