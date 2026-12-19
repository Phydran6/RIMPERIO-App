// ---------------------------------------------------------------------------
// Datei:        test/rdp_tunnel_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.5.0
//
// Beschreibung: RDP-Tunnel (lib/core/rdp_tunnel.dart) mit echten Sockets:
//               „RDP-App“ = TCP-Client auf 127.0.0.1, „Server“ = lokaler
//               WebSocket, der wie /api/remote/sessions/{id}/tcp antwortet.
//               Dazu: zufälliger Port, Zeitfenster und Höchstzahl für neue
//               Verbindungen.
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/core/rdp_tunnel.dart';

/// Nachgebauter Server: schickt „ready“ und gibt jedes Paket mit Vorsatz
/// „<<“ zurück. Merkt sich, was ankam.
class _FakeServer {
  late HttpServer http;
  final received = <List<int>>[];
  final controls = <String>[];
  int connections = 0;

  Future<void> start() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      connections++;
      ws.add(jsonEncode({'type': 'ready', 'message': 'Verbunden mit PC1.'}));
      ws.listen((m) {
        if (m is String) {
          controls.add(m);
        } else {
          received.add(m as List<int>);
          ws.add([...utf8.encode('<<'), ...m]);
        }
      });
    });
  }

  Future<WebSocket> connect() => WebSocket.connect('ws://127.0.0.1:${http.port}/');
}

/// Verbindet sich und wartet, bis der Tunnel die Verbindung schließt
/// (true) oder sie nach [wait] noch offen ist (false).
Future<bool> _refused(int port, {Duration wait = const Duration(milliseconds: 400)}) async {
  final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final closed = Completer<bool>();
  s.listen((_) {}, onDone: () => closed.isCompleted ? null : closed.complete(true), onError: (_) {
    if (!closed.isCompleted) closed.complete(true);
  });
  final r = await closed.future.timeout(wait, onTimeout: () => false);
  s.destroy();
  return r;
}

Future<List<int>> _read(Stream<List<int>> s, int n) async {
  final out = <int>[];
  final done = Completer<List<int>>();
  late StreamSubscription<List<int>> sub;
  sub = s.listen((d) {
    out.addAll(d);
    if (out.length >= n && !done.isCompleted) {
      done.complete(out);
      sub.cancel();
    }
  });
  return done.future.timeout(const Duration(seconds: 5));
}

void main() {
  test('rdp://-Adresse im Format der Microsoft-Apps', () {
    expect(rdpUri('127.0.0.1', 13389), 'rdp://full%20address=s:127.0.0.1:13389');
    expect(rdpUri('127.0.0.1', 13389, username: r'FIRMA\max'),
        'rdp://full%20address=s:127.0.0.1:13389&username=s:FIRMA%5Cmax');
    // für url_launcher (iOS) muss es ein gültiges Uri sein
    final u = rdpUriForLauncher(rdpUri('10.0.0.5', 3389, username: 'max'));
    expect(u.scheme, 'rdp');
    expect(Uri.decodeComponent(u.toString()), 'rdp://full address=s:10.0.0.5:3389&username=s:max');
  });

  test('Bytes laufen in beide Richtungen, auch die vor dem Verbindungsaufbau', () async {
    final srv = _FakeServer();
    await srv.start();
    // Verbindungsaufbau künstlich verzögert: die RDP-App schickt vorher schon.
    final t = RdpTunnel(
      uid: 'u1',
      host: 'PC1',
      preferredPort: 0,
      keepAlive: false,
      connector: () async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return srv.connect();
      },
    );
    await t.start();
    expect(t.running, isTrue);
    expect(t.address, startsWith('127.0.0.1:'));

    final client = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    client.add(utf8.encode('X224'));
    final echo = await _read(client, 6);
    expect(utf8.decode(echo), '<<X224');
    expect(t.active, 1);
    expect(t.total, 1);

    await client.close();
    client.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(t.active, 0);
    expect(srv.controls.map((c) => jsonDecode(c)['type']), contains('close'));

    await t.stop();
    expect(t.running, isFalse);
    await srv.http.close(force: true);
  });

  test('jede Verbindung der RDP-App bekommt eine eigene Sitzung', () async {
    final srv = _FakeServer();
    await srv.start();
    final t = RdpTunnel(uid: 'u1', host: 'PC1', preferredPort: 0, keepAlive: false, connector: srv.connect);
    await t.start();
    final a = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    final b = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    a.add(utf8.encode('a'));
    b.add(utf8.encode('b'));
    expect(utf8.decode(await _read(a, 3)), '<<a');
    expect(utf8.decode(await _read(b, 3)), '<<b');
    expect(srv.connections, 2);
    a.destroy();
    b.destroy();
    await t.stop();
    await srv.http.close(force: true);
  });

  test('Fehler beim Aufbau landet in lastError, die Verbindung wird geschlossen', () async {
    final t = RdpTunnel(
      uid: 'u1',
      host: 'PC1',
      preferredPort: 0,
      keepAlive: false,
      connector: () async => throw Exception('Der Rechner hat sich nicht gemeldet'),
    );
    await t.start();
    final client = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    final closed = Completer<void>();
    client.listen((_) {}, onDone: closed.complete);
    await closed.future.timeout(const Duration(seconds: 5));
    expect(t.lastError, contains('nicht gemeldet'));
    expect(t.running, isTrue); // der Tunnel bleibt für den nächsten Versuch offen
    client.destroy();
    await t.stop();
  });

  test('ohne Verbindung endet der Tunnel nach der Leerlaufzeit', () async {
    final t = RdpTunnel(
      uid: 'u1',
      host: 'PC1',
      preferredPort: 0,
      keepAlive: false,
      idleTimeout: const Duration(milliseconds: 200),
      connector: () async => throw UnimplementedError(),
    );
    await t.start();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(t.running, isFalse);
    expect(t.lastError, contains('ohne Verbindung'));
  });

  test('Port hört nur auf 127.0.0.1', () async {
    final t = RdpTunnel(
        uid: 'u1', host: 'PC1', preferredPort: 0, keepAlive: false, connector: () async => throw UnimplementedError());
    await t.start();
    final addrs = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final lan = addrs.expand((i) => i.addresses).where((a) => !a.isLoopback).toList();
    for (final a in lan) {
      await expectLater(Socket.connect(a, t.port, timeout: const Duration(seconds: 1)), throwsA(isA<SocketException>()));
    }
    await t.stop();
  });

  test('Port ist zufällig, nicht der alte feste 13389', () async {
    final a = RdpTunnel(uid: 'u1', host: 'PC1', keepAlive: false, connector: () async => throw UnimplementedError());
    await a.start();
    expect(a.preferredPort, 0);
    expect(a.port, isNot(13389));
    expect(a.port, greaterThan(0));
    await a.stop();
  });

  test('neue Verbindungen nur im Zeitfenster nach dem Öffnen', () async {
    var calls = 0;
    final srv = _FakeServer();
    await srv.start();
    final t = RdpTunnel(
      uid: 'u1',
      host: 'PC1',
      keepAlive: false,
      acceptWindow: const Duration(milliseconds: 300),
      connector: () {
        calls++;
        return srv.connect();
      },
    );
    await t.start();
    expect(t.accepting, isTrue);
    final first = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    final firstIn = first.asBroadcastStream(); // wird zweimal gelesen
    first.add(utf8.encode('a'));
    expect(utf8.decode(await _read(firstIn, 3)), '<<a');

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(t.accepting, isFalse);
    // nach Ablauf: abgewiesen, ohne Sitzung am Server …
    expect(await _refused(t.port), isTrue);
    expect(t.refused, 1);
    expect(calls, 1);
    // … die laufende Verbindung bleibt
    first.add(utf8.encode('b'));
    expect(utf8.decode(await _read(firstIn, 3)), '<<b');

    // „RDP-App öffnen“ erlaubt wieder neue
    t.allowConnections();
    expect(t.accepting, isTrue);
    final again = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    again.add(utf8.encode('c'));
    expect(utf8.decode(await _read(again, 3)), '<<c');
    expect(calls, 2);

    first.destroy();
    again.destroy();
    await t.stop();
    await srv.http.close(force: true);
  });

  test('je Zeitfenster höchstens acceptsPerWindow Verbindungen', () async {
    final srv = _FakeServer();
    await srv.start();
    final t = RdpTunnel(uid: 'u1', host: 'PC1', keepAlive: false, acceptsPerWindow: 2, connector: srv.connect);
    await t.start();
    final a = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    final b = await Socket.connect(InternetAddress.loopbackIPv4, t.port);
    a.add(utf8.encode('a'));
    b.add(utf8.encode('b'));
    expect(utf8.decode(await _read(a, 3)), '<<a');
    expect(utf8.decode(await _read(b, 3)), '<<b');
    expect(t.accepting, isFalse);
    expect(await _refused(t.port), isTrue);
    expect(srv.connections, 2);
    a.destroy();
    b.destroy();
    await t.stop();
    await srv.http.close(force: true);
  });
}
