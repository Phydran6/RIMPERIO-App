// ---------------------------------------------------------------------------
// Datei:        lib/core/session.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.21.00.00
//
// Beschreibung: Zustand der App: kein Server → Einrichtung; kein gültiger
//               Token → Anmeldung; Biometrie an → Sperrbildschirm; sonst die
//               App. Der Server stellt 24-h-Tokens ohne Refresh aus. Ist die
//               Biometrie an und wurde mit Passwort angemeldet, meldet die App
//               nach dem Fingerabdruck still neu an; wurde über Single Sign-on
//               angemeldet, wieder über Microsoft (ohne RIMPERIO-Zweitfaktor —
//               die MFA verlangt Microsoft). Die Microsoft-Anmeldung wird
//               nicht abgebrochen, nur weil die App zwischendurch wieder
//               vorne war (z. B. nach der Authenticator-App); sie endet mit
//               dem Rückweg oder mit „Abbrechen“.
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import 'api.dart';
import 'biometrics.dart';
import 'notifications.dart';
import 'rdp_tunnel.dart';
import 'server_address.dart';
import 'sso_login.dart';
import 'storage.dart';

enum Stage { loading, setup, login, locked, ready }

class Session extends ChangeNotifier {
  Stage stage = Stage.loading;
  ServerAddress? server;
  Api? api;
  Map<String, dynamic>? bootstrap;
  String? username;
  bool biometricEnabled = false;
  bool hasStoredPassword = false;

  /// Single Sign-on am Server eingeschaltet (und App-tauglich)?
  bool ssoEnabled = false;
  String ssoLabel = '';

  /// Zuletzt über Single Sign-on angemeldet → nach Ablauf wieder so.
  bool ssoLogin = false;

  /// Lässt sich nach Ablauf der Sitzung ohne Eingabe neu anmelden?
  bool get canRelogin => hasStoredPassword || ssoLogin;

  /// Nutzer will ausdrücklich anders anmelden → Microsoft nicht von selbst öffnen.
  bool skipAutoSso = false;

  /// Hinweis für den Anmeldebildschirm (z. B. „Sitzung abgelaufen“).
  String? loginNotice;

  DateTime? _pausedAt;
  static const lockAfter = Duration(minutes: 2);

  bool get isAdmin => bootstrap?['user']?['is_admin'] == true;

  // ---- Mandanten (Server mit Fähigkeit "tenants") -------------------------
  Map<String, dynamic>? get _tenancy => bootstrap?['tenancy'] as Map<String, dynamic>?;
  bool get tenancyEnabled => _tenancy?['enabled'] == true;

  /// Betreiber = Konto ohne Mandant: sieht alles, kann umschalten.
  bool get isProvider => _tenancy == null || _tenancy!['is_provider'] != false;

  /// ID des eigenen Mandanten (Kunden-Konto, bei Gästen der aktuelle), sonst null.
  String? get ownTenantId => (_tenancy?['tenant'] as Map?)?['id']?.toString();

  /// Name des eigenen Mandanten (Kunden-Konto), sonst null.
  String? get ownTenantName => (_tenancy?['tenant'] as Map?)?['name'] as String?;

  /// Umschalten: Betreiber immer, Gäste mit mehreren Mandanten (ab Server 0.80.0).
  bool get canSwitchTenant => tenancyEnabled && (isProvider || tenants.length > 1);

  /// Wohin dieses Konto umschalten kann: [{id, name, slug}].
  List<Map<String, dynamic>> get tenants =>
      ((_tenancy?['tenants'] as List?) ?? const []).cast<Map>().map((m) => m.cast<String, dynamic>()).toList();

  /// Aktuelle Ansicht: null = alle, "0" = nur Betreiber, sonst Mandanten-ID.
  String? get tenantScope => api?.tenantScope;

  String get tenantScopeLabel {
    // Kunden und Gäste sind immer in genau einem Mandanten.
    if (!isProvider) return ownTenantName ?? '';
    final sc = tenantScope;
    if (sc == null || sc.isEmpty) return 'Alle Mandanten';
    if (sc == '0') return 'Nur Betreiber';
    return tenants.firstWhere((t) => '${t['id']}' == sc, orElse: () => {'name': 'Mandant #$sc'})['name'] as String;
  }

  Future<void> setTenantScope(String? value) async {
    final v = (value == null || value.isEmpty) ? null : value;
    await Storage.setTenantScope(v);
    api?.tenantScope = v;
    await refreshBootstrap();
  }
  String get serverName => bootstrap?['server']?['name'] as String? ?? 'RIMPERIO';
  bool get isSecure => server?.isSecure ?? false;

  Future<void> start() async {
    SsoLinks.listen(handleSsoLink);
    // Kam die App über den Rückweg der Microsoft-Anmeldung (Android hatte sie
    // beendet)? Dann den Browser nicht gleich wieder von selbst öffnen.
    final link = await SsoLinks.initial();
    if (link != null) skipAutoSso = true;
    await _start();
    if (link != null) await handleSsoLink(link);
  }

  Future<void> _start() async {
    final url = await Storage.getUrl();
    if (url == null || url.isEmpty) return _go(Stage.setup);
    _useServer(ServerAddress.parse(url));
    // Gemerkte Mandanten-Ansicht wieder aufnehmen (nur Betreiber nutzen sie).
    api!.tenantScope = await Storage.getTenantScope();
    username = await Storage.getUsername();
    biometricEnabled = await Storage.getBiometric();
    hasStoredPassword = (await Storage.getPassword()) != null;
    ssoLogin = (await Storage.getLoginMethod()) == 'sso';
    final token = await Storage.getToken();

    if (token != null && !_expired(token)) {
      api!.token = token;
      if (biometricEnabled) return _go(Stage.locked);
      return _enter();
    }
    await Storage.setToken(null);
    if (biometricEnabled && canRelogin) return _go(Stage.locked);
    loginNotice = token != null ? 'Die Sitzung ist abgelaufen — bitte neu anmelden.' : null;
    _go(Stage.login);
  }

  // ---- Einrichtung --------------------------------------------------------

  Future<void> setServer(ServerAddress s) async {
    await Storage.clearAll();
    await Storage.setUrl(s.base);
    _useServer(s);
    biometricEnabled = false;
    hasStoredPassword = false;
    ssoLogin = false;
    ssoEnabled = false;
    loginNotice = null;
    _go(Stage.login);
  }

  Future<void> changeServer() async {
    await RdpTunnel.stopCurrent();
    await Notifications.schedule(false);
    await Notifications.unregisterDevice(api);
    await Storage.clearAll();
    api?.close();
    api = null;
    server = null;
    bootstrap = null;
    _go(Stage.setup);
  }

  // ---- Anmeldung ----------------------------------------------------------

  /// Gibt einen MFA-Token zurück, wenn noch der Zweitfaktor fehlt.
  Future<String?> loginWithPassword(String user, String password) async {
    final res = await api!.login(user, password);
    if (res.needsMfa) {
      _pendingUser = user;
      return res.mfaToken;
    }
    await _setMethod('password');
    await _signedIn(res.accessToken!, user: user, password: password);
    return null;
  }

  String? _pendingUser;

  Future<void> loginWithMfa(String mfaToken, String code) async {
    final token = await api!.loginMfa(mfaToken, code);
    await _setMethod('password');
    // Mit Zweitfaktor lässt sich nicht still neu anmelden → Passwort nicht merken.
    await _signedIn(token, user: _pendingUser, password: null);
    _pendingUser = null;
  }

  /// QR-Code-Weg. Der Code bringt die Server-Adresse mit.
  Future<void> loginWithQr(ServerAddress s, String oneTimeToken) async {
    if (server?.base != s.base) {
      await Storage.clearAll();
      await Storage.setUrl(s.base);
      _useServer(s);
      biometricEnabled = false;
    }
    final token = await api!.exchangeQrToken(oneTimeToken);
    await _setMethod('qr');
    await _signedIn(token, user: null, password: null);
  }

  // ---- Single Sign-on -----------------------------------------------------

  /// Fragt beim Server, ob es den Microsoft-Knopf gibt. Fehler = kein Knopf.
  Future<void> loadSso() async {
    final a = api;
    if (a == null) return;
    try {
      final st = await a.ssoStatus();
      ssoEnabled = st.enabled;
      ssoLabel = st.label;
    } catch (e) {
      debugPrint('SSO-Status nicht lesbar: $e');
      ssoEnabled = false;
    }
    notifyListeners();
  }

  /// Läuft gerade eine Microsoft-Anmeldung im Browser?
  bool get ssoWaiting => _ssoWait != null;
  Completer<String>? _ssoWait;

  /// Anmeldung über Microsoft 365 im Browser des Geräts. Abbruch durch den
  /// Nutzer wirft [ApiException] mit leerer Meldung (nichts anzeigen).
  /// Kein RIMPERIO-Zweitfaktor: Microsoft hat die MFA schon verlangt.
  Future<void> loginWithSso() async {
    final flow = SsoLogin.create();
    await SsoPending.save(flow, server!);
    final wait = Completer<String>();
    _ssoWait = wait;
    notifyListeners();
    FlutterWebAuth2.authenticate(
      url: flow.startUrl(server!).toString(),
      callbackUrlScheme: SsoLogin.callbackScheme,
      options: const FlutterWebAuth2Options(
        // Gemeinsame Cookies mit dem Browser: eine bestehende Microsoft-
        // Sitzung (und der Authenticator) greift, oft reicht ein Tipp.
        preferEphemeral: false,
        // Normaler Custom Tab statt „Auth Tab“: dessen Abfangen des
        // Rückwegs klappt nicht in jedem Browser – dann passierte nach der
        // Anmeldung (auch auf „Zur App“) nichts.
        preferAuthTabs: false,
        // Nicht abbrechen, sobald die App wieder vorne ist (Wechsel in die
        // Authenticator-App, kurzer Blick in die App): sonst ginge der
        // Rückweg danach ins Leere. Abbrechen geht über cancelSso().
        cancelOnResume: false,
      ),
    ).then((url) {
      if (!wait.isCompleted) wait.complete(url);
    }, onError: (Object e) {
      if (!wait.isCompleted) wait.completeError(e);
    });
    final String callback;
    try {
      callback = await wait.future;
    } on PlatformException catch (e) {
      await SsoPending.clear();
      if (e.code == 'CANCELED') throw const ApiException('');
      throw ApiException('Die Anmeldung im Browser ist fehlgeschlagen: ${e.message ?? e.code}');
    } finally {
      if (identical(_ssoWait, wait)) _ssoWait = null;
      notifyListeners();
    }
    await SsoPending.clear();
    await _finishSso(callback, flow.verifier);
  }

  /// Laufende Microsoft-Anmeldung aufgeben (Knopf „Abbrechen“).
  void cancelSso() {
    final w = _ssoWait;
    if (w != null && !w.isCompleted) {
      w.completeError(PlatformException(code: 'CANCELED'));
    }
  }

  /// Rückweg der Anmeldung, den Android direkt an die App gegeben hat
  /// (SsoCallbackActivity), weil flutter_web_auth_2 nicht mehr darauf wartete.
  Future<void> handleSsoLink(String url) async {
    final w = _ssoWait;
    if (w != null && !w.isCompleted) {
      w.complete(url);
      return;
    }
    // Die App wurde inzwischen neu gestartet: mit dem gemerkten Prüfwert
    // zu Ende anmelden – nur auf dem Anmelde- oder Sperrbildschirm und nur
    // für denselben Server.
    final pending = await SsoPending.take();
    if (pending == null || pending.expired(DateTime.now())) return;
    if (server == null || pending.server != server!.base) return;
    if (stage != Stage.login && stage != Stage.locked) return;
    try {
      await _finishSso(url, pending.verifier);
    } on ApiException catch (e) {
      if (e.message.isNotEmpty) {
        loginNotice = e.message;
        if (stage == Stage.locked) {
          _go(Stage.login);
        } else {
          notifyListeners();
        }
      }
    }
  }

  Future<void> _finishSso(String callback, String verifier) async {
    final code = SsoLogin.codeFrom(callback);
    final res = await api!.exchangeSso(code, verifier);
    await _setMethod('sso');
    await _signedIn(res.token, user: res.username, password: null);
  }

  Future<void> _setMethod(String method) async {
    ssoLogin = method == 'sso';
    await Storage.setLoginMethod(method);
  }

  Future<void> _signedIn(String token, {String? user, String? password}) async {
    api!.token = token;
    await Storage.setToken(token);
    if (user != null) {
      username = user;
      await Storage.setUsername(user);
    }
    // Passwort nur behalten, wenn die Biometrie es schützt.
    if (biometricEnabled && password != null) {
      await Storage.setPassword(password);
      hasStoredPassword = true;
    } else {
      _lastPassword = password;
    }
    loginNotice = null;
    skipAutoSso = false;
    await _enter();
  }

  /// Passwort der letzten Anmeldung, bis der Nutzer über die Biometrie
  /// entschieden hat (nur im Speicher).
  String? _lastPassword;
  bool get canRememberPassword => _lastPassword != null || hasStoredPassword;

  Future<void> logout() async {
    await RdpTunnel.stopCurrent();
    await Notifications.schedule(false);
    await Notifications.unregisterDevice(api);
    await Storage.clearSession();
    api?.token = null;
    biometricEnabled = false;
    hasStoredPassword = false;
    ssoLogin = false;
    _lastPassword = null;
    bootstrap = null;
    _go(Stage.login);
  }

  // ---- Biometrie ----------------------------------------------------------

  /// `null` = ok, sonst Fehlermeldung ('' = abgebrochen).
  Future<String?> enableBiometric() async {
    final err = await Biometrics.authenticate('Biometrische Anmeldung für RIMPERIO einschalten');
    if (err != null) return err;
    biometricEnabled = true;
    await Storage.setBiometric(true);
    if (_lastPassword != null) {
      await Storage.setPassword(_lastPassword);
      hasStoredPassword = true;
      _lastPassword = null;
    }
    notifyListeners();
    return null;
  }

  Future<void> disableBiometric() async {
    biometricEnabled = false;
    hasStoredPassword = false;
    await Storage.setBiometric(false);
    await Storage.setPassword(null);
    notifyListeners();
  }

  /// Sperrbildschirm → App. `null` = ok, sonst Meldung.
  Future<String?> unlock() async {
    final err = await Biometrics.authenticate('Bei RIMPERIO anmelden');
    if (err != null) return err;

    if (api!.token != null && !_expired(api!.token!)) {
      await _enter();
      return null;
    }
    // Token abgelaufen, zuletzt über Microsoft angemeldet: dort neu anmelden.
    // Die Microsoft-Sitzung im Browser macht das meist ohne Eingabe.
    if (ssoLogin) {
      try {
        await loginWithSso();
        return null;
      } on ApiException catch (e) {
        return e.message; // '' = abgebrochen → gesperrt bleiben
      }
    }
    // Token abgelaufen: mit den geschützten Zugangsdaten still neu anmelden.
    final user = await Storage.getUsername();
    final pw = await Storage.getPassword();
    if (user == null || pw == null) {
      loginNotice = 'Die Sitzung ist abgelaufen — bitte neu anmelden.';
      _go(Stage.login);
      return null;
    }
    try {
      final res = await api!.login(user, pw);
      if (res.needsMfa) {
        loginNotice = 'Für dieses Konto ist ein Zweitfaktor nötig — bitte neu anmelden.';
        _go(Stage.login);
        return null;
      }
      api!.token = res.accessToken;
      await Storage.setToken(res.accessToken);
      await _enter();
      return null;
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await Storage.setPassword(null);
        hasStoredPassword = false;
        loginNotice = 'Das gespeicherte Passwort gilt nicht mehr — bitte neu anmelden.';
        _go(Stage.login);
        return null;
      }
      return e.message;
    }
  }

  /// Ohne Biometrie entsperren (z. B. Sensor kaputt): zur Anmeldung.
  void unlockWithPassword() {
    loginNotice = null;
    skipAutoSso = true;
    _go(Stage.login);
  }

  // ---- Lebenszyklus -------------------------------------------------------

  void paused() => _pausedAt = DateTime.now();

  void resumed() {
    final p = _pausedAt;
    _pausedAt = null;
    if (stage == Stage.ready && biometricEnabled && p != null &&
        DateTime.now().difference(p) > lockAfter) {
      _go(Stage.locked);
    }
  }

  Future<void> refreshBootstrap() async {
    bootstrap = await api!.getJson('/api/app/bootstrap');
    notifyListeners();
  }

  // ---- Intern -------------------------------------------------------------

  void _useServer(ServerAddress s) {
    api?.close();
    server = s;
    api = Api(s)..onUnauthorized = _onUnauthorized;
  }

  Future<void> _enter() async {
    try {
      bootstrap = await api!.getJson('/api/app/bootstrap');
    } on ApiException catch (e) {
      if (e.isUnauthorized) return; // _onUnauthorized hat schon umgeschaltet
      // Offline o. Ä.: trotzdem rein, die Seiten zeigen den Fehler selbst.
      debugPrint('Bootstrap fehlgeschlagen: $e');
    }
    // Gewählter Mandant gibt es nicht mehr oder das Konto kann nicht
    // umschalten: zurück auf die Vorgabe des Servers.
    final sc = api?.tenantScope;
    if (sc != null && !(sc == '0' && isProvider) && (!canSwitchTenant || !tenants.any((t) => '${t['id']}' == sc))) {
      await Storage.setTenantScope(null);
      api?.tenantScope = null;
    }
    _go(Stage.ready);
    if (hasCapability('device-push')) {
      await Notifications.registerDevice(api!, name: username ?? 'Handy');
    }
    if (await Storage.getNotify() && await Notifications.permitted()) {
      await Notifications.schedule(true);
    }
  }

  /// Kann der Server das? (Liste aus /api/app/bootstrap)
  bool hasCapability(String name) =>
      ((bootstrap?['server']?['capabilities'] as List?) ?? const []).contains(name);

  /// Läuft auf dem Server eines dieser Module (rmm, mdm, logs)? Einstellbar bei
  /// der Installation und unter Einstellungen → Module. Ältere Server nennen
  /// keine Module — dort läuft alles.
  bool hasModule(List<String> names) {
    final on = bootstrap?['server']?['modules'] as List?;
    return on == null || on.isEmpty || names.any(on.contains);
  }

  void _onUnauthorized() {
    if (stage != Stage.ready && stage != Stage.loading) return;
    api?.token = null;
    Storage.setToken(null);
    if (biometricEnabled && canRelogin) {
      _go(Stage.locked);
    } else {
      loginNotice = 'Die Sitzung ist abgelaufen — bitte neu anmelden.';
      _go(Stage.login);
    }
  }

  void _go(Stage s) {
    stage = s;
    notifyListeners();
  }

  /// Ablauf aus dem JWT lesen (ohne Prüfung der Signatur — das macht der
  /// Server). Eine Minute Puffer.
  static bool _expired(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = (payload as Map)['exp'];
      if (exp is! num) return false;
      final at = DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000);
      return DateTime.now().isAfter(at.subtract(const Duration(minutes: 1)));
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  static bool isExpired(String jwt) => _expired(jwt);
}
