// ---------------------------------------------------------------------------
// Datei:        lib/core/rdp_tunnel.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.5.0
//
// Beschreibung: RDP mit der RDP-App des Handys (Microsoft „Windows App“ /
//               Remote Desktop) durch den Agent-Tunnel – ohne VPN, ohne
//               offenen Port am Rechner.
//
//                 RDP-App ──TCP──► 127.0.0.1:<zufällig> (diese App)
//                                    │  wss, je Verbindung eine Sitzung
//                                    ▼
//                                RIMPERIO ◄──wss── Agent ──► 127.0.0.1:3389
//
//               * Der Port hört nur auf 127.0.0.1 – aus dem WLAN ist er
//                 nicht erreichbar.
//               * Andere Apps auf dem Handy erreichen 127.0.0.1 auch. Darum
//                 ist der Port zufällig, und neue Verbindungen nimmt der
//                 Tunnel nur kurz nach dem Öffnen der RDP-App an
//                 ([acceptWindow], höchstens [acceptsPerWindow] Stück).
//                 Laufende Verbindungen bleiben danach bestehen.
//               * Jede TCP-Verbindung der RDP-App bekommt eine eigene
//                 Sitzung (POST /api/app/remote/{uid}/rdp/tunnel) und einen
//                 eigenen WebSocket (/api/remote/sessions/{id}/tcp, Ticket
//                 „console“). Was die RDP-App vorher schickt, wird gepuffert.
//               * Zugangsdaten gibt man nur in der RDP-App ein; NLA/TLS
//                 laufen Ende zu Ende, RIMPERIO sieht sie nie.
//               * Der Tunnel gehört nicht zu einer Seite: Er läuft weiter,
//                 wenn die App in den Hintergrund geht oder sich sperrt.
//                 Android hält die App dafür mit einem Vordergrunddienst
//                 (Benachrichtigung „RDP-Tunnel aktiv“) wach. Ende: von Hand,
//                 beim Abmelden oder nach [idleTimeout] ohne Verbindung.
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';

/// Baut für eine neue TCP-Verbindung den WebSocket zum Server auf.
typedef TunnelConnector = Future<WebSocket> Function();

/// rdp://-Adresse im Format der Microsoft-RDP-Apps (Android, iOS, macOS),
/// z. B. `rdp://full%20address=s:127.0.0.1:41234&username=s:max`.
///
/// Bewusst ein String: Dart kann das nicht als [Uri] lesen (hält
/// „127.0.0.1:41234“ für den Port) – unter Android geht er deshalb über den
/// eigenen Kanal unverändert an Android (siehe [launchRdpApp]).
String rdpUri(String address, int port, {String username = ''}) {
  final attrs = <String>['full%20address=s:$address:$port'];
  if (username.isNotEmpty) attrs.add('username=s:${Uri.encodeComponent(username)}');
  return 'rdp://${attrs.join('&')}';
}

/// Dieselbe Adresse als [Uri] für url_launcher (iOS): die Doppelpunkte als %3A.
Uri rdpUriForLauncher(String raw) => Uri.parse('rdp://${raw.substring(6).replaceAll(':', '%3A')}');

const _appChannel = MethodChannel('de.phytech.rimperio/tunnel');

/// Öffnet die RDP-App. false = keine App, die rdp:// öffnet.
Future<bool> launchRdpApp(String raw) async {
  if (Platform.isAndroid) {
    try {
      return await _appChannel.invokeMethod<bool>('openRdp', {'uri': raw}) ?? false;
    } on MissingPluginException {
      // Plattform-Ordner ohne Kanal: unten über url_launcher
    } on PlatformException {
      return false;
    }
  }
  try {
    return await launchUrl(rdpUriForLauncher(raw), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

class RdpTunnel extends ChangeNotifier {
  RdpTunnel({
    required this.uid,
    required this.host,
    required TunnelConnector connector,
    this.preferredPort = 0,
    this.idleTimeout = const Duration(minutes: 15),
    this.maxConnections = 4,
    this.acceptWindow = const Duration(seconds: 60),
    this.acceptsPerWindow = 3,
    this.keepAlive = true,
  }) : _connector = connector;

  /// Der eine laufende Tunnel (oder null). Ein neuer ersetzt den alten.
  static RdpTunnel? current;

  final String uid;
  final String host;

  /// 0 = zufälliger freier Port (Standard). Ein fester Port wäre für andere
  /// Apps auf dem Handy leicht zu finden.
  final int preferredPort;
  final Duration idleTimeout;

  /// Höchstens so viele Verbindungen gleichzeitig.
  final int maxConnections;

  /// So lange nach [allowConnections] (Tunnel öffnen, RDP-App öffnen) nimmt
  /// der Tunnel neue Verbindungen an …
  final Duration acceptWindow;

  /// … und höchstens so viele (die RDP-App braucht eine, bei einem
  /// Zertifikatshinweis oder Wiederverbinden eine weitere).
  final int acceptsPerWindow;

  /// Android-Vordergrunddienst ein-/ausschalten (in Tests aus).
  final bool keepAlive;
  final TunnelConnector _connector;

  ServerSocket? _server;
  final _conns = <_Bridge>{};
  Timer? _idle;
  Timer? _window;
  DateTime? _acceptUntil;
  int _acceptLeft = 0;
  bool _stopped = false;

  /// Wie viele Verbindungen insgesamt durchgereicht wurden.
  int total = 0;

  /// Wie viele Verbindungen abgewiesen wurden (außerhalb des Zeitfensters
  /// oder zu viele).
  int refused = 0;
  String? lastError;
  DateTime? lastActivity;

  bool get running => _server != null && !_stopped;
  int get port => _server?.port ?? preferredPort;
  String get address => '127.0.0.1:$port';
  int get active => _conns.length;

  /// Nimmt der Tunnel gerade neue Verbindungen an?
  bool get accepting {
    final until = _acceptUntil;
    return running && _acceptLeft > 0 && until != null && DateTime.now().isBefore(until);
  }

  /// Bis wann neue Verbindungen angenommen werden (null = gerade nicht).
  DateTime? get acceptUntil => accepting ? _acceptUntil : null;

  /// Neue Verbindungen für [acceptWindow] zulassen – vor dem Öffnen der RDP-App.
  void allowConnections() {
    if (!running) return;
    _acceptUntil = DateTime.now().add(acceptWindow);
    _acceptLeft = acceptsPerWindow;
    _window?.cancel();
    _window = Timer(acceptWindow, _closeWindow);
    notifyListeners();
  }

  void _closeWindow() {
    _window?.cancel();
    _window = null;
    _acceptUntil = null;
    _acceptLeft = 0;
    if (!_stopped) notifyListeners();
  }

  String uri({String username = ''}) => rdpUri('127.0.0.1', port, username: username);

  /// Tunnel über die App-Schnittstelle des Servers öffnen.
  static Future<RdpTunnel> open(Api api, {required String uid, required String host}) async {
    final old = current;
    if (old != null && old.running && old.uid == uid) return old;
    await old?.stop();
    final t = RdpTunnel(uid: uid, host: host, connector: () => connectViaApi(api, uid));
    await t.start();
    current = t;
    return t;
  }

  /// Sitzung anlegen, Ticket holen, WebSocket zum Server öffnen.
  static Future<WebSocket> connectViaApi(Api api, String uid) async {
    final d = await api.postJson('/api/app/remote/$uid/rdp/tunnel', const {});
    final ticket = await api.ticket('console');
    final base = api.server.resolve('${d['ws']}', {'token': ticket});
    final url = base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws');
    final ws = await WebSocket.connect(url.toString()).timeout(const Duration(seconds: 20));
    ws.pingInterval = const Duration(seconds: 20);
    return ws;
  }

  /// Alles beenden, z. B. beim Abmelden.
  static Future<void> stopCurrent() async {
    final t = current;
    current = null;
    await t?.stop();
  }

  Future<void> start() async {
    if (_server != null) return;
    ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, preferredPort);
    } on SocketException {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    }
    _server = server;
    server.listen(_accept, onError: (Object e) => _fail('$e'), onDone: () {
      if (!_stopped) stop();
    });
    _touch();
    allowConnections();
    if (keepAlive) {
      await _native('start', {
        'title': 'RDP-Tunnel zu $host',
        'text': 'RDP-App → $address · tippen zum Öffnen',
      });
    }
    notifyListeners();
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _idle?.cancel();
    _closeWindow();
    for (final c in _conns.toList()) {
      c.close();
    }
    _conns.clear();
    await _server?.close();
    _server = null;
    if (identical(current, this)) current = null;
    if (keepAlive) await _native('stop');
    notifyListeners();
  }

  void _accept(Socket socket) {
    if (!accepting || _conns.length >= maxConnections) {
      refused++;
      socket.destroy();
      notifyListeners();
      return;
    }
    _acceptLeft--;
    if (_acceptLeft <= 0) _closeWindow();
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    late final _Bridge b;
    b = _Bridge(socket, _connector, onError: _fail, onData: _touch, onClosed: () {
      _conns.remove(b);
      _touch();
      notifyListeners();
    });
    _conns.add(b);
    total++;
    _touch();
    notifyListeners();
    b.run();
  }

  void _fail(String message) {
    lastError = message;
    notifyListeners();
  }

  /// Ohne offene Verbindung beendet sich der Tunnel nach [idleTimeout].
  void _touch() {
    lastActivity = DateTime.now();
    _idle?.cancel();
    if (_stopped) return;
    _idle = Timer(idleTimeout, () {
      if (_conns.isEmpty) {
        lastError = 'Nach ${idleTimeout.inMinutes} min ohne Verbindung beendet.';
        stop();
      } else {
        _touch();
      }
    });
  }

  static Future<void> _native(String method, [Map<String, String>? args]) async {
    if (!Platform.isAndroid) return;
    try {
      await _appChannel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // ältere Plattform-Ordner ohne Dienst: läuft trotzdem, solange die App lebt
    } on PlatformException catch (e) {
      debugPrint('RDP-Tunnel: Vordergrunddienst $method: ${e.message}');
    }
  }
}

/// Eine TCP-Verbindung der RDP-App ⇄ ein WebSocket zum Server.
class _Bridge {
  _Bridge(this.socket, this.connector, {required this.onError, required this.onData, required this.onClosed});

  final Socket socket;
  final TunnelConnector connector;
  final void Function(String) onError;
  final void Function() onData;
  final void Function() onClosed;

  WebSocket? _ws;
  final _pending = <List<int>>[];
  bool _closed = false;
  DateTime _lastTouch = DateTime.fromMillisecondsSinceEpoch(0);

  void _activity() {
    // nicht bei jedem Paket – einmal je Sekunde reicht für den Leerlauf-Zähler
    final now = DateTime.now();
    if (now.difference(_lastTouch) > const Duration(seconds: 1)) {
      _lastTouch = now;
      onData();
    }
  }

  Future<void> run() async {
    socket.listen((data) {
      final ws = _ws;
      if (ws != null) {
        ws.add(data);
      } else {
        _pending.add(data);
      }
      _activity();
    }, onDone: close, onError: (_) => close(), cancelOnError: true);

    final WebSocket ws;
    try {
      ws = await connector();
    } catch (e) {
      onError(e is ApiException ? e.message : 'Tunnel: $e');
      close();
      return;
    }
    if (_closed) {
      ws.close();
      return;
    }
    _ws = ws;
    for (final p in _pending) {
      ws.add(p);
    }
    _pending.clear();
    ws.listen((msg) {
      if (msg is String) {
        _control(msg);
      } else {
        socket.add(msg as List<int>);
        _activity();
      }
    }, onDone: close, onError: (_) => close(), cancelOnError: true);
  }

  void _control(String text) {
    try {
      final m = jsonDecode(text) as Map<String, dynamic>;
      if (m['type'] == 'error') {
        onError('${m['message'] ?? 'Fehler im Tunnel'}');
        close();
      } else if (m['type'] == 'closed') {
        close();
      }
    } catch (_) {}
  }

  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _ws?.add(jsonEncode({'type': 'close'}));
    } catch (_) {}
    _ws?.close();
    // erst ausliefern, was schon da ist, dann zu
    socket.close().timeout(const Duration(seconds: 2)).catchError((_) => null).whenComplete(socket.destroy);
    onClosed();
  }
}
