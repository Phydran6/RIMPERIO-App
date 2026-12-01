// ---------------------------------------------------------------------------
// Datei:        lib/screens/agent_shell_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.11.30.23.30.00
//
// Beschreibung: Live-Shell auf einem Rechner mit RIMPERIO-Agent – in Echtzeit
//               mit dem System verbunden, wie in der Weboberfläche:
//
//                 App ──wss──► RIMPERIO ◄──wss── Agent (ausgehend)
//                                                 └─ Linux: PTY (Dienstkonto)
//                                                    Windows: ConPTY (SYSTEM)
//
//               Ablauf: POST /api/remote/{uid}/sessions (kind=shell) legt die
//               Sitzung an und weckt den Agent; danach WebSocket
//               /api/remote/sessions/{id}/shell mit Ticket „console“.
//               Die Ausgabe kommt als Bytes und läuft durch einen echten
//               Terminal-Emulator (Paket xterm) – Farben, top, vim, less und
//               Passwortabfragen funktionieren.
//
//               Server ohne Fähigkeit „live-shell“ (vor 0.9.0) oder ein
//               Agent ohne Tunnel: Ausweg über die Einzelbefehle
//               (AgentConsolePage).
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'console_page.dart';

enum _State { connecting, connected, closed }

class AgentShellPage extends StatefulWidget {
  final String agentUid;
  final String host;
  final bool windows;

  /// Agent läuft als Paket auf einem Synology-NAS (Paketbenutzer statt „rimperio“).
  final bool nas;

  const AgentShellPage(
      {super.key, required this.agentUid, required this.host, required this.windows, this.nas = false});

  /// Öffnet die Live-Shell, wenn der Server sie kann – sonst die Einzelbefehle.
  static Future<void> open(BuildContext context,
      {required String uid, required String host, required bool windows, bool nas = false}) {
    if (!context.session.hasCapability('live-shell')) {
      return AgentConsolePage.open(context, uid: uid, host: host, windows: windows, nas: nas);
    }
    return Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AgentShellPage(agentUid: uid, host: host, windows: windows, nas: nas)));
  }

  @override
  State<AgentShellPage> createState() => _AgentShellPageState();
}

/// Reicht fertig dekodierten Text an das Terminal weiter.
class _TerminalSink implements Sink<String> {
  final Terminal terminal;
  _TerminalSink(this.terminal);

  @override
  void add(String data) => terminal.write(data);

  @override
  void close() {}
}

class _AgentShellPageState extends State<AgentShellPage> {
  late final Terminal _terminal = Terminal(maxLines: 5000);
  final _focus = FocusNode();
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  ByteConversionSink? _utf8;
  Timer? _ping;
  _State _state = _State.connecting;
  String? _error;

  /// Erhöht sich bei jedem Verbindungsaufbau – Nachzügler alter Verbindungen
  /// schreiben dann nicht mehr ins Terminal.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (data) => _send({'type': 'input', 'data': data});
    _terminal.onResize = (cols, rows, _, __) => _send({'type': 'resize', 'cols': cols, 'rows': rows});
    // Erst nach dem ersten Bild: dann kennt das Terminal seine Größe.
    WidgetsBinding.instance.addPostFrameCallback((_) => _connect());
  }

  @override
  void dispose() {
    _disconnect();
    _focus.dispose();
    super.dispose();
  }

  void _disconnect() {
    _ping?.cancel();
    _ping = null;
    _sub?.cancel();
    _sub = null;
    try {
      _ws?.close();
    } catch (_) {}
    _ws = null;
    _utf8 = null;
  }

  void _note(String text, {String color = '90'}) => _terminal.write('\r\n\x1b[${color}m$text\x1b[0m\r\n');

  Future<void> _connect() async {
    if (!mounted) return;
    _disconnect();
    final gen = ++_generation;
    final s = context.session;
    setState(() {
      _state = _State.connecting;
      _error = null;
    });
    _note('Verbinde mit ${widget.host} …');
    try {
      final cols = _terminal.viewWidth > 0 ? _terminal.viewWidth : 80;
      final rows = _terminal.viewHeight > 0 ? _terminal.viewHeight : 24;
      final session = await s.api!.postJson('/api/remote/${widget.agentUid}/sessions', {
        'kind': 'shell',
        'cols': cols.clamp(20, 500),
        'rows': rows.clamp(5, 300),
      });
      if (session['online'] == false) {
        _note('Der Rechner wirkt offline – der Aufbau kann bis zu 40 s dauern oder scheitern.', color: '33');
      }
      final ticket = await s.api!.ticket('console');
      final base = s.server!.resolve('${session['ws']}', {'token': ticket});
      final url = base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws');
      final ws = await WebSocket.connect(url.toString()).timeout(const Duration(seconds: 20));
      if (!mounted || gen != _generation) {
        ws.close();
        return;
      }
      _ws = ws;
      _utf8 = const Utf8Decoder(allowMalformed: true).startChunkedConversion(_TerminalSink(_terminal));
      _sub = ws.listen((raw) => _onMessage(raw, gen), onDone: () {
        if (!mounted || gen != _generation) return;
        if (_state != _State.closed) _note('Verbindung beendet.');
        setState(() => _state = _State.closed);
      }, onError: (Object e) {
        if (!mounted || gen != _generation) return;
        setState(() {
          _error = '$e';
          _state = _State.closed;
        });
      });
      // Hält die Verbindung durch Mobilfunk-NAT und Proxys wach.
      _ping = Timer.periodic(const Duration(seconds: 25), (_) => _send({'type': 'ping'}));
    } catch (e) {
      if (!mounted || gen != _generation) return;
      _note('$e', color: '31');
      setState(() {
        _error = '$e';
        _state = _State.closed;
      });
    }
  }

  void _onMessage(dynamic raw, int gen) {
    if (!mounted || gen != _generation) return;
    if (raw is List<int>) {
      _utf8?.add(raw);
      return;
    }
    final Map<String, dynamic> m;
    try {
      m = jsonDecode('$raw') as Map<String, dynamic>;
    } catch (_) {
      _terminal.write('$raw');
      return;
    }
    switch (m['type']) {
      case 'status':
        _note('${m['message']}');
      case 'ready':
        _terminal.write('\r\n');
        setState(() => _state = _State.connected);
        _send({'type': 'resize', 'cols': _terminal.viewWidth, 'rows': _terminal.viewHeight});
        _focus.requestFocus();
      case 'error':
        _note('${m['message']}', color: '31');
        setState(() => _error = '${m['message']}');
      case 'closed':
        _note('${m['message'] ?? 'Verbindung beendet.'}');
        setState(() => _state = _State.closed);
    }
  }

  void _send(Map<String, dynamic> m) {
    final ws = _ws;
    if (ws == null || ws.readyState != WebSocket.open) return;
    try {
      ws.add(jsonEncode(m));
    } catch (_) {}
  }

  void _key(TerminalKey key, {bool ctrl = false}) {
    _terminal.keyInput(key, ctrl: ctrl);
    _focus.requestFocus();
  }

  void _fallback() {
    _disconnect();
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => AgentConsolePage(
            agentUid: widget.agentUid, host: widget.host, windows: widget.windows, nas: widget.nas)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final connected = _state == _State.connected;
    final who = widget.windows
        ? 'PowerShell als SYSTEM'
        : widget.nas
            ? 'Shell als Paketbenutzer des NAS'
            : 'Shell als Dienstkonto „rimperio“';
    return Scaffold(
      appBar: AppBar(title: Text(widget.host), actions: [
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Tooltip(
            message: switch (_state) {
              _State.connected => 'Live verbunden',
              _State.connecting => 'Verbinde …',
              _State.closed => 'Getrennt',
            },
            child: Icon(Icons.circle,
                size: 12,
                color: switch (_state) {
                  _State.connected => const Color(0xFF30A46C),
                  _State.connecting => const Color(0xFFF5A524),
                  _State.closed => cs.outline,
                }),
          ),
        ),
        if (_state == _State.closed)
          IconButton(tooltip: 'Neu verbinden', onPressed: _connect, icon: const Icon(Icons.refresh)),
        PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'copy':
                Clipboard.setData(ClipboardData(text: _terminal.buffer.getText().trimRight()));
                showInfo(context, 'Kopiert.');
              case 'paste':
                Clipboard.getData(Clipboard.kTextPlain).then((d) {
                  final t = d?.text;
                  if (t != null && t.isNotEmpty) _terminal.paste(t);
                });
              case 'single':
                _fallback();
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'copy', child: Text('Alles kopieren')),
            PopupMenuItem(value: 'paste', enabled: connected, child: const Text('Einfügen')),
            const PopupMenuItem(value: 'single', child: Text('Einzelbefehle statt Live-Shell')),
          ],
        ),
      ]),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: cs.surfaceContainerHigh,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text('$who – live über den verschlüsselten Tunnel des Agents. Jede Sitzung wird protokolliert.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ),
        if (_error != null && _state == _State.closed)
          Container(
            width: double.infinity,
            color: const Color(0xFF5A1E1E),
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(children: [
              Expanded(child: Text(_error!, style: const TextStyle(color: Colors.white, fontSize: 13))),
              TextButton(
                onPressed: _fallback,
                child: const Text('Einzelbefehle', style: TextStyle(color: Colors.white)),
              ),
            ]),
          ),
        Expanded(
          child: Container(
            color: const Color(0xFF0B0F17),
            padding: const EdgeInsets.all(4),
            child: TerminalView(
              _terminal,
              focusNode: _focus,
              autofocus: true,
              deleteDetection: true,
              readOnly: !connected,
              textStyle: const TerminalStyle(fontSize: 13),
              theme: const TerminalTheme(
                cursor: Color(0xFFE5E7EB),
                selection: Color(0x8060A5FA),
                foreground: Color(0xFFE5E7EB),
                background: Color(0xFF0B0F17),
                black: Color(0xFF000000),
                red: Color(0xFFEF4444),
                green: Color(0xFF4ADE80),
                yellow: Color(0xFFFBBF24),
                blue: Color(0xFF60A5FA),
                magenta: Color(0xFFC084FC),
                cyan: Color(0xFF22D3EE),
                white: Color(0xFFE5E7EB),
                brightBlack: Color(0xFF6B7280),
                brightRed: Color(0xFFF87171),
                brightGreen: Color(0xFF86EFAC),
                brightYellow: Color(0xFFFDE68A),
                brightBlue: Color(0xFF93C5FD),
                brightMagenta: Color(0xFFD8B4FE),
                brightCyan: Color(0xFF67E8F9),
                brightWhite: Color(0xFFFFFFFF),
                searchHitBackground: Color(0xFFFBBF24),
                searchHitBackgroundCurrent: Color(0xFFF97316),
                searchHitForeground: Color(0xFF000000),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final (label, key, ctrl) in [
                  ('Tab', TerminalKey.tab, false),
                  ('Strg+C', TerminalKey.keyC, true),
                  ('Strg+D', TerminalKey.keyD, true),
                  ('Strg+L', TerminalKey.keyL, true),
                  ('Esc', TerminalKey.escape, false),
                  ('↑', TerminalKey.arrowUp, false),
                  ('↓', TerminalKey.arrowDown, false),
                  ('←', TerminalKey.arrowLeft, false),
                  ('→', TerminalKey.arrowRight, false),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                    child: ActionChip(label: Text(label), onPressed: connected ? () => _key(key, ctrl: ctrl) : null),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}
