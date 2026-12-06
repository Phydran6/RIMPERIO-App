// ---------------------------------------------------------------------------
// Datei:        lib/core/sso_login.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.06.12.00.00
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
//
//               Android: der Rückweg landet in SsoCallbackActivity
//               (scripts/android). Wartet flutter_web_auth_2 nicht mehr
//               darauf (App zwischendurch beendet, Wechsel in die
//               Authenticator-App …), kommt er über den Kanal
//               "de.phytech.rimperio/links" an ([SsoLinks]); der Prüfwert ist
//               dafür 10 Minuten verschlüsselt gemerkt ([SsoPending]).
// ---------------------------------------------------------------------------
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'server_address.dart';
import 'storage.dart';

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

/// Eine begonnene Anmeldung: Prüfwert und Server, verschlüsselt gemerkt –
/// so lässt sie sich auch zu Ende bringen, wenn Android die App inzwischen
/// beendet hat.
class SsoPending {
  static const _key = 'sso_pending';
  static const maxAge = Duration(minutes: 10);

  final String verifier;
  final String server;
  final DateTime started;
  const SsoPending(this.verifier, this.server, this.started);

  bool expired(DateTime now) => now.difference(started) > maxAge || now.isBefore(started);

  static Future<void> save(SsoLogin flow, ServerAddress server, {DateTime? now}) => Storage.setValue(
      _key,
      jsonEncode({
        'verifier': flow.verifier,
        'server': server.base,
        'started': (now ?? DateTime.now()).toUtc().toIso8601String(),
      }));

  static Future<void> clear() => Storage.setValue(_key, null);

  /// Gemerkte Anmeldung holen und dabei vergessen (nur einmal einlösbar).
  static Future<SsoPending?> take() async {
    final raw = await Storage.getValue(_key);
    if (raw == null) return null;
    await clear();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final started = DateTime.tryParse('${j['started']}');
      if (started == null) return null;
      return SsoPending('${j['verifier']}', '${j['server']}', started);
    } catch (_) {
      return null;
    }
  }
}

/// Rückweg der Anmeldung, den die Android-Seite direkt an die App gibt.
class SsoLinks {
  static const _channel = MethodChannel('de.phytech.rimperio/links');
  static bool _set = false;

  /// [onLink] bekommt jede Rückweg-Adresse; die beim Start mitgegebene
  /// liefert [initial].
  static void listen(Future<void> Function(String url) onLink) {
    if (_set || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _set = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sso' && call.arguments is String) await onLink(call.arguments as String);
    });
  }

  static Future<String?> initial() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<String>('initial');
    } catch (_) {
      return null;
    }
  }
}
