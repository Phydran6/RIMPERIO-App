// ---------------------------------------------------------------------------
// Datei:        lib/screens/device_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Ein Rechner mit RIMPERIO-Agent (GET /api/rmm/agents/{uid}):
//               Zustand, Last, Agent-Version – und alles, was man von Hand
//               damit macht:
//                 * Live-Shell (Linux als Dienstkonto) bzw. PowerShell (Windows)
//                 * Remotedesktop (RDP-App, ohne VPN durch den Agent-Tunnel)
//                   und RDP auf dem Rechner einschalten
//                 * Updates, Logs, Analyse-Chat
//                 * Meldungen (quittierbar) und RAID-Zustand (Server ab 0.25.0)
//                 * Hardware: Specs, SMART, RAM-/Treiberfehler (Server ab 0.27.0)
//                 * Sicherheit: Schwachstellen, Prüfungen (Server ab 0.28.0)
//                 * Agent aktualisieren (POST /api/agent-update/agents/{uid},
//                   Server ab 0.18.0)
//               Ziel der Benachrichtigungen, die einen Rechner betreffen.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'agent_shell_page.dart';
import 'alerts_page.dart';
import 'chat_page.dart';
import 'hardware_page.dart';
import 'security_page.dart';
import 'console_page.dart';
import 'live_page.dart';
import 'logs_page.dart';
import 'patches_page.dart';
import 'rdp_page.dart';

class DevicePage extends StatefulWidget {
  final String uid;
  final String? host;
  const DevicePage({super.key, required this.uid, this.host});

  static Future<void> open(BuildContext context, String uid, {String? host}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => DevicePage(uid: uid, host: host)));

  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  bool _busy = false;

  Future<void> _updateAgent(Map<String, dynamic> a, Map<String, dynamic> u) async {
    final ok = await confirmDialog(
        context,
        'Agent aktualisieren?',
        'Der Agent auf ${a['hostname']} wird auf ${u['target']} gebracht (Prüfsumme ist Pflicht) und startet '
            'danach neu. Fertig ist es, sobald er sich mit der neuen Version meldet.',
        action: 'Aktualisieren');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.session.api!.postJson('/api/agent-update/agents/${Uri.encodeComponent(widget.uid)}?app=true', {});
      if (!mounted) return;
      showInfo(context, 'Agent-Update angestoßen.');
      await _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _pct(Object? v) => v is num ? '${v.round()} %' : '–';

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    return Scaffold(
      appBar: AppBar(title: Text(widget.host ?? 'Rechner')),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: () => s.api!.getJson('/api/rmm/agents/${Uri.encodeComponent(widget.uid)}'),
        builder: (context, a, reload) {
          final host = '${a['hostname'] ?? widget.host ?? ''}';
          final windows = '${a['platform'] ?? ''}'.toLowerCase().startsWith('win');
          final online = a['online'] == true;
          final remote = s.isAdmin && s.hasCapability('remote-console');
          final u = (a['agent_update'] as Map?)?.cast<String, dynamic>();
          final raid = (a['raid'] as Map?)?.cast<String, dynamic>();
          final hw = (a['hardware'] as Map?)?.cast<String, dynamic>();
          final vu = (a['vulns'] as Map?)?.cast<String, dynamic>();
          final status = '${u?['status'] ?? ''}';
          final updColor = status == 'failed'
              ? context.cs.error
              : (status == 'outdated' ? Colors.orange : context.cs.primary);
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              LiveStrip(about: 'agent:${widget.uid}', margin: const EdgeInsets.fromLTRB(16, 8, 16, 8)),
              ListTile(
                leading: Icon(windows ? Icons.computer_rounded : Icons.dns_rounded,
                    color: online ? context.cs.primary : context.cs.outline),
                title: Text(host, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([
                  online ? 'online' : 'zuletzt ${relativeTime(a['last_seen'] as String?)}',
                  if ('${a['os'] ?? ''}'.isNotEmpty) a['os'],
                  if (a['local_ip'] != null) a['local_ip'],
                  if ('${a['site'] ?? ''}'.isNotEmpty) a['site'],
                ].join(' · ')),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  Pill('CPU ${_pct(a['last_cpu'])}', color: context.cs.primary),
                  Pill('RAM ${_pct(a['last_mem'])}', color: context.cs.primary),
                  Pill('Platte ${_pct(a['last_disk'])}', color: context.cs.primary),
                  Pill('Agent ${a['version'] ?? '–'}', color: context.cs.secondary),
                  if (u != null && status != 'current' && status != 'unknown')
                    Pill('${u['label']}', color: updColor, icon: Icons.system_update_alt_rounded),
                  if (raid != null && raid['state'] != null)
                    Pill('RAID ${raidLabel[raid['state']] ?? raid['state']}',
                        color: raidColor(context, raid['state'] as String?), icon: Icons.storage_rounded),
                  if (hw != null && (hw['state'] == 'warning' || hw['state'] == 'critical'))
                    Pill('Hardware ${hwHealthLabel[hw['state']]}',
                        color: hwColor(context, hw['state'] as String?), icon: Icons.memory_rounded),
                  if (raid != null && raid['state'] == null && (raid['unmonitored'] ?? 0) != 0)
                    Pill('RAID nicht überwacht', color: context.cs.error, icon: Icons.storage_rounded),
                ]),
              ),
              if (s.hasCapability('rmm-alerts')) ...[
                const SectionHeader('Überwachung'),
                ListTile(
                  leading: const Icon(Icons.notification_important_outlined),
                  title: const Text('Meldungen'),
                  subtitle: const Text('Offene Alarme dieses Rechners – quittieren'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => AlertsPage.open(context, agentUid: widget.uid, host: host),
                ),
                ListTile(
                  leading: Icon(Icons.storage_rounded, color: raidColor(context, raid?['state'] as String?)),
                  title: const Text('RAID'),
                  subtitle: Text(raid == null || raid['state'] == null
                      ? ((raid?['unmonitored'] ?? 0) != 0 ? 'Controller wird nicht überwacht' : 'Kein RAID gemeldet')
                      : '${raid['arrays']} Verbund/Verbünde · ${raidLabel[raid['state']] ?? raid['state']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => RaidPage.open(context, agentUid: widget.uid, host: host),
                ),
              ],
              if (s.hasCapability('rmm-hardware'))
                ListTile(
                  leading: Icon(Icons.memory_rounded, color: hwColor(context, hw?['state'] as String?)),
                  title: const Text('Hardware'),
                  subtitle: Text(hw == null || hw['state'] == null
                      ? 'Specs, SMART, RAM- und Treiberfehler'
                      : (hw['events'] ?? 0) == 0
                          ? 'Keine Hardware-Fehler · ${hw['disks'] ?? 0} Platte(n)'
                          : '${hw['events']} Problem(e) · ${hwHealthLabel[hw['state']] ?? hw['state']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => HardwarePage.open(context, agentUid: widget.uid, host: host),
                ),
              if (s.hasCapability('rmm-vulns'))
                ListTile(
                  leading: Icon(Icons.shield_rounded,
                      color: scoreColor(context, vu?['state'] == null ? null : vu?['score'] as num?)),
                  title: const Text('Sicherheit'),
                  subtitle: Text(vu == null || vu['state'] == null
                      ? 'Schwachstellen, Prüfungen, Support-Ende'
                      : 'Kennzahl ${vu['score']} · ${vulnCounts(vu)}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => SecurityPage.open(context, agentUid: widget.uid, host: host),
                ),
              if (remote) ...[
                const SectionHeader('Live-Verbindung'),
                ListTile(
                  leading: const Icon(Icons.terminal_rounded),
                  title: Text(windows ? 'PowerShell' : 'Shell (als Dienstkonto)'),
                  subtitle: Text(online
                      ? 'Live-Shell – in Echtzeit verbunden'
                      : 'Agent gerade offline – Verbindung klappt erst, wenn er sich meldet'),
                  onTap: () => AgentShellPage.open(context, uid: widget.uid, host: host, windows: windows),
                ),
                if (windows && s.hasCapability('rdp')) ...[
                  ListTile(
                    leading: const Icon(Icons.desktop_windows_outlined),
                    title: const Text('Remotedesktop (RDP)'),
                    subtitle: Text(s.hasCapability('rdp-tunnel')
                        ? 'Durch den Agent-Tunnel – ohne VPN (Android)'
                        : 'Direkt – im gleichen Netz oder per VPN'),
                    onTap: () => openRdp(context, widget.uid, host),
                  ),
                  ListTile(
                    leading: const Icon(Icons.power_settings_new_rounded),
                    title: const Text('RDP auf dem Rechner einschalten'),
                    onTap: () => enableRdp(context, widget.uid, host),
                  ),
                ],
              ],
              const SectionHeader('Wartung'),
              if (s.hasCapability('patch-installable'))
                ListTile(
                  leading: const Icon(Icons.system_update_alt_rounded),
                  title: const Text('Updates'),
                  onTap: () => PatchesPage.open(context, initialTab: 1, agentUid: widget.uid, host: host),
                ),
              if (u != null && s.isAdmin && u['can_update'] == true)
                ListTile(
                  leading: const Icon(Icons.upgrade_rounded),
                  title: Text('Agent auf ${u['target']} aktualisieren'),
                  subtitle: Text(status == 'unchanged'
                      ? 'Am Agent hat sich seit ${a['version']} nichts geändert – nur nötig, wenn gewünscht.'
                      : (status == 'failed' ? 'Letzter Versuch: ${u['error'] ?? 'fehlgeschlagen'}' : 'Neue Version verfügbar')),
                  trailing: _busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  onTap: _busy ? null : () => _updateAgent(a, u),
                ),
              if (u != null && u['reason'] != null)
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Agent-Update'),
                  subtitle: Text('${u['reason']}'),
                ),
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Logs'),
                onTap: () => LogsPage.openForHost(context, host),
              ),
              if (s.hasCapability('ai-chat'))
                ListTile(
                  leading: const Icon(Icons.psychology_alt_outlined),
                  title: const Text('Was ist los? (Analyse-Chat)'),
                  onTap: () => ChatPage.open(context, host: host),
                ),
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }
}
