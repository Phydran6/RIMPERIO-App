// ---------------------------------------------------------------------------
// Datei:        lib/screens/rdp_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.5.0
//
// Beschreibung: Remotedesktop mit der RDP-App des Handys (Microsoft
//               „Windows App“ / Remote Desktop).
//                 * Durch den Agent-Tunnel (Android, Server mit „rdp-tunnel“):
//                   kein VPN nötig. Die App öffnet einen zufälligen Port auf
//                   127.0.0.1 und startet die RDP-App dorthin; neue
//                   Verbindungen nur kurz danach (lib/core/rdp_tunnel.dart).
//                 * Direkt: rdp:// zur Adresse des Rechners – das Handy muss
//                   ihn erreichen (gleiches Netz oder VPN).
// ---------------------------------------------------------------------------
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/rdp_tunnel.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Play-Store-Seite der Microsoft-RDP-App („Windows App“).
final _rdpAppStore = Uri.parse('https://play.google.com/store/apps/details?id=com.microsoft.rdc.androidx');

/// Einstieg aus der Geräteliste.
Future<void> openRdp(BuildContext context, String uid, String host) async {
  final s = context.session;
  if (Platform.isAndroid && s.hasCapability('rdp-tunnel')) {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RdpTunnelPage(uid: uid, host: host)));
    return;
  }
  await openRdpDirect(context, uid, host,
      note: s.hasCapability('rdp-tunnel')
          ? 'Ohne VPN geht RDP durch den Agent-Tunnel bisher nur mit der Android-App '
              '(iOS beendet Apps im Hintergrund nach kurzer Zeit).'
          : 'Ohne VPN: RIMPERIO-Server aktualisieren (ab 0.10.0 geht RDP durch den Agent-Tunnel).');
}

/// rdp:// direkt zur Adresse des Rechners (gleiches Netz oder VPN).
Future<void> openRdpDirect(BuildContext context, String uid, String host, {String? note}) async {
  final s = context.session;
  final user = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final ctrl = TextEditingController();
      return AlertDialog(
        title: Text('RDP direkt zu $host'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Öffnet die RDP-App des Handys (z. B. „Windows App“ / „Remote Desktop“). '
              'Das Handy muss den Rechner erreichen – im gleichen Netz oder per VPN.'),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(note, style: TextStyle(color: Theme.of(ctx).colorScheme.outline, fontSize: 13)),
          ],
          const SizedBox(height: 12),
          TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Benutzer (optional)', isDense: true)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Verbinden')),
        ],
      );
    },
  );
  if (user == null || !context.mounted) return;
  try {
    final d = await s.api!.getJson('/api/app/remote/$uid/rdp', {'username': user});
    final address = '${d['address']}';
    final port = (d['port'] as num?)?.toInt() ?? 3389;
    // Adresse hier bauen (Format der Microsoft-Apps) – ältere Server lieferten
    // rdp://full address:s:… ohne „=“, das die Apps nicht verstehen.
    final ok = await _launchRdp(rdpUri(address, port, username: user));
    if (!ok && context.mounted) await _noRdpApp(context, '$address:$port');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<bool> _launchRdp(String uri) => launchRdpApp(uri);

Future<void> _noRdpApp(BuildContext context, String address) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('RDP-App nicht geöffnet'),
        content: SelectableText('Bitte die „Windows App“ von Microsoft installieren und dort einen PC '
            'hinzufügen mit:\n\n$address'),
        actions: [
          if (Platform.isAndroid)
            TextButton(
                onPressed: () => launchUrl(_rdpAppStore, mode: LaunchMode.externalApplication),
                child: const Text('Windows App holen')),
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: address));
                Navigator.pop(ctx);
              },
              child: const Text('Adresse kopieren')),
        ],
      ),
    );

// ===========================================================================
// RDP durch den Agent-Tunnel
// ===========================================================================
class RdpTunnelPage extends StatefulWidget {
  final String uid;
  final String host;
  const RdpTunnelPage({super.key, required this.uid, required this.host});

  @override
  State<RdpTunnelPage> createState() => _RdpTunnelPageState();
}

String _hms(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

class _RdpTunnelPageState extends State<RdpTunnelPage> {
  RdpTunnel? _tunnel;
  Object? _error;
  bool _starting = false;
  final _user = TextEditingController();

  @override
  void initState() {
    super.initState();
    final cur = RdpTunnel.current;
    if (cur != null && cur.running && cur.uid == widget.uid) {
      _tunnel = cur;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start(launch: false));
    }
  }

  @override
  void dispose() {
    _user.dispose();
    super.dispose();
  }

  Future<void> _start({required bool launch}) async {
    final s = context.session;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final t = await RdpTunnel.open(s.api!, uid: widget.uid, host: widget.host);
      if (!mounted) return;
      setState(() => _tunnel = t);
      if (launch) await _launch();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _launch() async {
    final t = _tunnel;
    if (t == null || !t.running) return _start(launch: true);
    t.allowConnections();
    final ok = await _launchRdp(t.uri(username: _user.text.trim()));
    if (!ok && mounted) await _noRdpApp(context, t.address);
  }

  Future<void> _stop() async {
    await _tunnel?.stop();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = _tunnel;
    return Scaffold(
      appBar: AppBar(title: Text('RDP · ${widget.host}')),
      body: ListenableBuilder(
        listenable: t ?? ValueNotifier(0),
        builder: (context, _) {
          final running = t?.running == true;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(running ? Icons.lock_rounded : Icons.lock_open_rounded,
                        color: running ? const Color(0xFF30A46C) : cs.outline),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _starting
                            ? 'Tunnel wird geöffnet …'
                            : running
                                ? 'Tunnel bereit'
                                : 'Tunnel geschlossen',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                    ),
                    if (running)
                      Pill(t!.active == 1 ? '1 Verbindung' : '${t.active} Verbindungen',
                          color: t.active > 0 ? const Color(0xFF30A46C) : cs.outline),
                  ]),
                  const SizedBox(height: 12),
                  const Text('Die RDP-App des Handys verbindet sich mit RIMPERIO auf diesem Handy, '
                      'von dort geht es verschlüsselt durch den Agent-Tunnel zum Rechner. '
                      'Kein VPN, kein offener Port am Rechner.'),
                  if (running) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      const Text('Adresse in der RDP-App: '),
                      SelectableText(t!.address,
                          style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700)),
                      IconButton(
                        tooltip: 'Kopieren',
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: t.address));
                          showInfo(context, 'Adresse kopiert.');
                        },
                      ),
                    ]),
                    Row(children: [
                      Icon(t.accepting ? Icons.login_rounded : Icons.block_rounded,
                          size: 18, color: t.accepting ? const Color(0xFF30A46C) : cs.outline),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          t.accepting
                              ? 'Neue Verbindungen bis ${_hms(t.acceptUntil!)}'
                              : 'Neue Verbindungen gesperrt',
                          style: TextStyle(color: cs.outline),
                        ),
                      ),
                      if (!t.accepting)
                        TextButton(
                          onPressed: t.allowConnections,
                          child: Text('${t.acceptWindow.inSeconds} s erlauben'),
                        ),
                    ]),
                  ],
                  if (t?.lastError != null || _error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error != null ? (_error is Exception ? '$_error' : 'Fehler: $_error') : t!.lastError!,
                        style: const TextStyle(color: Color(0xFFE5484D))),
                  ],
                ]),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _user,
              decoration: const InputDecoration(
                  labelText: 'Benutzer (optional, z. B. FIRMA\\max)',
                  helperText: 'Das Kennwort fragt die RDP-App – RIMPERIO sieht es nie.'),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _starting ? null : _launch,
              icon: const Icon(Icons.desktop_windows_outlined),
              label: Text(running ? 'RDP-App öffnen' : 'Tunnel öffnen und verbinden'),
            ),
            const SizedBox(height: 8),
            if (running)
              OutlinedButton.icon(
                onPressed: _stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Tunnel beenden'),
              ),
            const SizedBox(height: 24),
            Text('Gut zu wissen', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              '• Gebraucht wird die „Windows App“ (Microsoft Remote Desktop) aus dem Play Store.\n'
              '• Beim ersten Mal meldet die RDP-App, dass das Zertifikat nicht zu 127.0.0.1 passt – '
              'das ist hier erwartet (es gehört zu ${widget.host}). „Verbinden“ wählen.\n'
              '• Der Tunnel läuft weiter, während die RDP-App vorne ist (Benachrichtigung „RDP-Tunnel“). '
              'Er endet mit „Tunnel beenden“, beim Abmelden oder nach 15 Minuten ohne Verbindung.\n'
              '• Der Port ist bei jedem Tunnel ein anderer, und neue Verbindungen nimmt der Tunnel nur kurz '
              'nach „RDP-App öffnen“ an – damit keine andere App auf dem Handy hindurch kann. Darum die '
              'RDP-App immer von hier aus öffnen; eine laufende Verbindung bleibt bestehen.\n'
              '• RDP muss am Rechner an sein („RDP auf dem Rechner einschalten“).',
              style: TextStyle(color: cs.outline, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => openRdpDirect(context, widget.uid, widget.host),
              child: const Text('Stattdessen direkt verbinden (gleiches Netz / VPN)'),
            ),
          ]);
        },
      ),
    );
  }
}
