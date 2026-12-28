// ---------------------------------------------------------------------------
// Datei:        lib/core/api.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.06.48.00
//
// Beschreibung: Schlanker Client für die RIMPERIO-API. Anmeldung über
//               /api/auth/*, alles Weitere über die App-Schnittstelle
//               /api/app/* (kompakte Antworten, Cursor-Blättern). Klare
//               Meldungen für 502/503/504 ohne JSON (Proxy vor dem Server).
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'server_address.dart';

class ApiException implements Exception {
  final String message;
  final int? status;
  const ApiException(this.message, {this.status});

  bool get isUnauthorized => status == 401;
  bool get isForbidden => status == 403;

  @override
  String toString() => message;
}

/// Ergebnis von /api/auth/login: entweder fertig oder es fehlt der Zweitfaktor.
class LoginResult {
  final String? accessToken;
  final String? mfaToken;
  const LoginResult.done(String token)
      : accessToken = token,
        mfaToken = null;
  const LoginResult.mfa(String token)
      : accessToken = null,
        mfaToken = token;
  bool get needsMfa => mfaToken != null;
}

class Api {
  final ServerAddress server;
  String? token;

  /// Mandant, auf den ein Betreiber umgeschaltet hat (Kopf X-Rimperio-Tenant).
  /// Null = alle. Bei Kunden-Konten ignoriert der Server den Kopf.
  String? tenantScope;

  /// Wird aufgerufen, wenn der Server den Token ablehnt (abgelaufen/entzogen).
  void Function()? onUnauthorized;

  final http.Client _http;
  static const _timeout = Duration(seconds: 20);

  Api(this.server, {this.token, http.Client? client}) : _http = client ?? http.Client();

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
        if (tenantScope != null && tenantScope!.isNotEmpty) 'X-Rimperio-Tenant': tenantScope!,
      };

  // ---- Anmeldung ----------------------------------------------------------

  /// Prüft, ob unter der Adresse wirklich ein RIMPERIO-Server antwortet.
  /// Liefert die Server-Version.
  Future<String> ping() async {
    final res = await _send(() => _http.get(server.resolve('/api/health'), headers: _headers),
        auth: false);
    Object? data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {}
    if (res.statusCode != 200 || data is! Map || data['version'] == null) {
      throw ApiException(
          'Unter ${server.host} antwortet kein RIMPERIO-Server (HTTP ${res.statusCode}).');
    }
    return '${data['version']}';
  }

  Future<LoginResult> login(String username, String password) async {
    final res = await _send(
      () => _http.post(
        server.resolve('/api/auth/login'),
        headers: {..._headers, 'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'username': username, 'password': password},
      ),
      auth: false,
    );
    final data = _decode(res);
    if (data is Map && data['mfa_required'] == true) {
      return LoginResult.mfa(data['mfa_token'] as String);
    }
    return LoginResult.done((data as Map)['access_token'] as String);
  }

  Future<String> loginMfa(String mfaToken, String code) async {
    final res = await _send(
      () => _http.post(
        server.resolve('/api/auth/login/mfa'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'mfa_token': mfaToken, 'code': code.replaceAll(' ', '')}),
      ),
      auth: false,
    );
    return (_decode(res) as Map)['access_token'] as String;
  }

  /// QR-Code-Weg: Einmal-Token gegen eine Sitzung tauschen.
  Future<String> exchangeQrToken(String oneTimeToken) async {
    final res = await _send(
      () => _http.post(
        server.resolve('/api/auth/app-token/exchange'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'token': oneTimeToken}),
      ),
      auth: false,
    );
    return (_decode(res) as Map)['access_token'] as String;
  }

  /// Single Sign-on: gibt es den Knopf, und kann der Server zurück in die App?
  /// Ältere Server ohne App-Rückweg (kein `app`) gelten als „nein“.
  Future<({bool enabled, String label})> ssoStatus() async {
    final res = await _send(() => _http.get(server.resolve('/api/auth/sso/status'), headers: _headers),
        auth: false);
    final data = _decode(res);
    if (data is! Map) return (enabled: false, label: '');
    return (
      enabled: data['enabled'] == true && data['app'] == true,
      label: (data['label'] as String?) ?? '',
    );
  }

  /// Single Sign-on: Einmal-Code aus dem Browser + Prüfwert der App → Sitzung.
  /// Liefert (Token, Benutzername).
  Future<({String token, String? username})> exchangeSso(String code, String verifier) async {
    final res = await _send(
      () => _http.post(
        server.resolve('/api/auth/sso/app/exchange'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'code': code, 'verifier': verifier}),
      ),
      auth: false,
    );
    final data = _decode(res) as Map;
    return (token: data['access_token'] as String, username: data['username'] as String?);
  }

  // ---- App-Schnittstelle --------------------------------------------------

  /// [timeout]: länger als die üblichen 20 s – etwa für die erste Prüfung der
  /// Zusatzdienste, bei der der Server Registries und GitHub fragt.
  Future<Map<String, dynamic>> getJson(String path, [Map<String, Object?>? query, Duration? timeout]) async {
    final q = <String, String>{
      for (final e in (query ?? const {}).entries)
        if (e.value != null && '${e.value}'.isNotEmpty) e.key: '${e.value}',
    };
    final res = await _send(() => _http.get(server.resolve(path, q), headers: _headers), timeout: timeout);
    return _decode(res) as Map<String, dynamic>;
  }

  /// Für Endpunkte, die eine Liste statt eines Objekts liefern.
  Future<Object?> getRaw(String path, [Map<String, Object?>? query]) async {
    final q = <String, String>{
      for (final e in (query ?? const {}).entries)
        if (e.value != null && '${e.value}'.isNotEmpty) e.key: '${e.value}',
    };
    final res = await _send(() => _http.get(server.resolve(path, q), headers: _headers));
    return _decode(res);
  }

  /// Eine Datei statt JSON, etwa eine Vorschau. Null = der Server hat keine (204).
  Future<Uint8List?> getBytes(String path, {Duration? timeout}) async {
    final res = await _send(() => _http.get(server.resolve(path), headers: {..._headers, 'Accept': '*/*'}), timeout: timeout);
    if (res.statusCode == 200) return res.bodyBytes;
    if (res.statusCode != 204) _decode(res); // wirft mit Klartext
    return null;
  }

  /// [timeout]: länger als die üblichen 20 s – etwa für den Analyse-Chat,
  /// bei dem der Server erst sammelt und dann auf die KI wartet.
  Future<Map<String, dynamic>> postJson(String path, Object body, {Duration? timeout}) async {
    final res = await _send(
        () => _http.post(
              server.resolve(path),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body),
            ),
        timeout: timeout);
    final data = _decode(res);
    return data is Map<String, dynamic> ? data : {'result': data};
  }

  /// [timeout]: wie bei [postJson] – etwa für Einstellungen, die der Server
  /// erst mit docker compose prüft.
  Future<Map<String, dynamic>> putJson(String path, Object body, {Duration? timeout}) async {
    final res = await _send(
        () => _http.put(
              server.resolve(path),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body),
            ),
        timeout: timeout);
    final data = _decode(res);
    return data is Map<String, dynamic> ? data : {'result': data};
  }

  Future<Map<String, dynamic>> delete(String path, {Duration? timeout}) async {
    final res = await _send(() => _http.delete(server.resolve(path), headers: _headers), timeout: timeout);
    final data = _decode(res);
    return data is Map<String, dynamic> ? data : {'result': data};
  }

  /// Hintergrundabfrage mit Geräteschlüssel statt Sitzung (läuft nicht nach
  /// 24 h ab und darf nur neue Meldungen abholen).
  Future<Map<String, dynamic>> pushPoll(String deviceKey, int? sinceId, int limit) async {
    final q = <String, String>{'limit': '$limit', if (sinceId != null) 'since_id': '$sinceId'};
    final res = await _send(
      () => _http.get(server.resolve('/api/app/push', q), headers: {
        'Accept': 'application/json',
        'X-Device-Key': deviceKey,
      }),
      auth: false,
    );
    return _decode(res) as Map<String, dynamic>;
  }

  /// Eine Anfrage zum Prüfen abschicken und die Antwort roh zurückgeben —
  /// wirft nicht bei 4xx/5xx und meldet bei 401 nicht ab (Dienste-Status:
  /// man will gerade sehen, was der Server antwortet).
  Future<ProbeResult> probe(String path, {bool withAuth = true}) async {
    final watch = Stopwatch()..start();
    try {
      final res = await _send(
        () => _http.get(server.resolve(path),
            headers: withAuth ? _headers : const {'Accept': 'application/json'}),
        auth: false,
      );
      watch.stop();
      var body = utf8.decode(res.bodyBytes, allowMalformed: true);
      try {
        body = const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
      } catch (_) {}
      if (body.length > 8000) body = '${body.substring(0, 8000)}\n…';
      return ProbeResult(res.statusCode, watch.elapsedMilliseconds, body);
    } on ApiException catch (e) {
      watch.stop();
      return ProbeResult(0, watch.elapsedMilliseconds, '', error: e.message);
    }
  }

  /// Kurzlebiges Ticket (60 s) für WebSocket-Verbindungen (Konsole).
  Future<String> ticket(String purpose) async {
    final d = await postJson('/api/auth/ticket', {'purpose': purpose});
    return d['ticket'] as String;
  }

  // ---- Intern -------------------------------------------------------------

  Future<http.Response> _send(Future<http.Response> Function() call,
      {bool auth = true, Duration? timeout}) async {
    http.Response res;
    try {
      res = await call().timeout(timeout ?? _timeout);
    } on TimeoutException {
      throw ApiException('Zeitüberschreitung — ${server.host} antwortet nicht.');
    } on HandshakeException {
      throw ApiException(
          'Das HTTPS-Zertifikat von ${server.host} ist ungültig oder nicht vertrauenswürdig.');
    } on SocketException catch (e) {
      throw ApiException('Keine Verbindung zu ${server.host} (${e.osError?.message ?? e.message}).');
    } on http.ClientException catch (e) {
      throw ApiException('Verbindung fehlgeschlagen: ${e.message}');
    } catch (e) {
      // Android/iOS sperren http:// ab Werk ("Insecure HTTP is not allowed by platform").
      if ('$e'.contains('Insecure HTTP')) {
        throw ApiException('${server.host} spricht nur unverschlüsseltes HTTP, das diese App-Version '
            'sperrt. Bitte am Server HTTPS einschalten.');
      }
      throw ApiException('Verbindung fehlgeschlagen: $e');
    }
    if (auth && res.statusCode == 401) {
      onUnauthorized?.call();
    }
    return res;
  }

  Object? _decode(http.Response res) {
    Object? data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      data = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (data == null && res.body.isNotEmpty) {
        throw ApiException('Unerwartete Antwort von ${server.host} — ist das ein RIMPERIO-Server?',
            status: res.statusCode);
      }
      return data;
    }
    throw ApiException(_detail(data) ?? _fallback(res.statusCode), status: res.statusCode);
  }

  static String? _detail(Object? data) {
    if (data is! Map) return null;
    final d = data['detail'];
    if (d is String) return d;
    if (d is List && d.isNotEmpty && d.first is Map) return (d.first as Map)['msg']?.toString();
    return null;
  }

  static String _fallback(int status) => switch (status) {
        401 => 'Anmeldung abgelaufen oder ungültig.',
        403 => 'Dafür fehlen die Rechte (Admin nötig).',
        404 => 'Nicht gefunden — ist der Server aktuell?',
        423 => 'Vorübergehend gesperrt.',
        429 => 'Zu viele Versuche — bitte kurz warten.',
        // Kommen ohne JSON meist von einem Proxy vor dem Server.
        502 => 'Der Proxy vor dem Server erreicht RIMPERIO nicht (HTTP 502).',
        503 => 'Der Server ist gerade nicht verfügbar (HTTP 503) — läuft vielleicht ein Update?',
        504 || 524 => 'Zeitüberschreitung (HTTP $status): Der Proxy vor dem Server hat zu lange auf die '
            'Antwort gewartet und abgebrochen.',
        _ => 'Fehler vom Server (HTTP $status).',
      };

  void close() => _http.close();
}

/// Ergebnis von [Api.probe]: Statuscode (0 = keine Antwort), Dauer, Rumpf.
class ProbeResult {
  final int status;
  final int ms;
  final String body;
  final String? error;
  const ProbeResult(this.status, this.ms, this.body, {this.error});
  bool get ok => status >= 200 && status < 300;
}
