// ---------------------------------------------------------------------------
// Datei:        lib/screens/agent_update_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.08.12.00.00
//
// Beschreibung: Agent-Update (Server ab 0.18.0, Fähigkeit „agent-update“):
//               Zielversion, Zustand je Rechner, Automatik an/aus (auch: nur
//               bei Änderungen am Agent, Gruppengröße), alle veralteten oder
//               einen einzelnen Agent jetzt aktualisieren, angehaltene
//               Automatik fortsetzen. GET/PUT/POST /api/agent-update…
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'device_page.dart';

class AgentUpdatePage extends StatefulWidget {
  const AgentUpdatePage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AgentUpdatePage()));

  @override
  State<AgentUpdatePage> createState() => _AgentUpdatePageState();
}

class _AgentUpdatePageState extends State<AgentUpdatePage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
      await _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setConfig(Map<String, Object?> change) =>
      _run(() => context.session.api!.putJson('/api/agent-update/config', change));

  Future<void> _updateAll(int count) async {
    final ok = await confirmDialog(context, 'Agents aktualisieren?',
        '$count Rechner werden jetzt auf die Version des Servers gebracht (nur, wer online ist).',
        action: 'Aktualisieren');
    if (!ok || !mounted) return;
    await _run(() async {
      final r = await context.session.api!.postJson('/api/agent-update/all?app=true', {});
      if (!mounted) return;
      final skipped = (r['skipped'] as List?) ?? const [];
      showInfo(context,
          'Angestoßen: ${(r['started'] as List?)?.length ?? 0}${skipped.isEmpty ? '' : ' · übersprungen: ${skipped.length}'}');
    });
  }

  Color _color(BuildContext context, String status) {
    switch (status) {
      case 'failed':
        return context.cs.error;
      case 'outdated':
        return Colors.orange;
      case 'current':
      case 'unchanged':
        return Colors.green;
    }
    return context.cs.primary;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    return Scaffold(
      appBar: AppBar(title: const Text('Agent-Update')),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: () => s.api!.getJson('/api/agent-update'),
        builder: (context, d, reload) {
          final cfg = (d['config'] as Map?)?.cast<String, dynamic>() ?? const {};
          final agents = ((d['agents'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final outdated = (d['outdated'] as int?) ?? 0;
          final admin = s.isAdmin;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              ListTile(
                leading: const Icon(Icons.upgrade_rounded),
                title: Text('Zielversion ${d['target'] ?? '–'}'),
                subtitle: Text(d['release_ready'] == false
                    ? 'Die Dateien dieser Version liegen noch nicht im Release – die Automatik wartet.'
                    : 'Erst ein Rechner als Vorreiter, danach in Gruppen. Fertig, sobald sich der Agent '
                        'mit der neuen Version meldet.'),
              ),
              if (d['paused'] != null)
                ListTile(
                  leading: Icon(Icons.pause_circle_outline_rounded, color: context.cs.error),
                  title: const Text('Automatik angehalten'),
                  subtitle: Text('${d['paused_reason'] ?? ''}'),
                  trailing: admin
                      ? TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() => s.api!.postJson('/api/agent-update/resume', {})),
                          child: const Text('Fortsetzen'))
                      : null,
                ),
              SwitchListTile(
                secondary: const Icon(Icons.autorenew_rounded),
                title: const Text('Automatisch aktualisieren'),
                subtitle: const Text('Veraltete Agents von selbst auf die neue Version bringen'),
                value: cfg['auto'] == true,
                onChanged: !admin || _busy ? null : (v) => _setConfig({'auto': v}),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.difference_outlined),
                title: const Text('Nur bei Änderungen am Agent'),
                subtitle: const Text('Ändert ein Release nur den Server, bleiben die Agents stehen'),
                value: cfg['only_changed'] != false,
                onChanged: !admin || _busy ? null : (v) => _setConfig({'only_changed': v}),
              ),
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: const Text('Gleichzeitig (nach dem Vorreiter)'),
                trailing: DropdownButton<int>(
                  value: const [1, 3, 5, 10, 20, 50].contains(cfg['batch']) ? cfg['batch'] as int : null,
                  hint: Text('${cfg['batch'] ?? 5}'),
                  items: [for (final n in const [1, 3, 5, 10, 20, 50]) DropdownMenuItem(value: n, child: Text('$n'))],
                  onChanged: !admin || _busy ? null : (v) => _setConfig({'batch': v}),
                ),
              ),
              if (admin)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: FilledButton.icon(
                    onPressed: _busy || outdated == 0 ? null : () => _updateAll(outdated),
                    icon: const Icon(Icons.system_update_alt_rounded),
                    label: Text(outdated == 0 ? 'Alle Agents aktuell' : '$outdated veraltete jetzt aktualisieren'),
                  ),
                ),
              SectionHeader('Rechner (${agents.length})'),
              for (final a in agents)
                ListTile(
                  dense: true,
                  leading: Icon(
                      '${a['platform'] ?? ''}'.toLowerCase().startsWith('win') ? Icons.computer_rounded : Icons.dns_rounded,
                      color: a['online'] == true ? context.cs.primary : context.cs.outline),
                  title: Text('${a['hostname']}'),
                  subtitle: Text([
                    'Agent ${a['version'] ?? '–'}',
                    if (a['error'] != null && a['status'] == 'failed') '${a['error']}',
                    if (a['reason'] != null) '${a['reason']}',
                  ].join(' · ')),
                  trailing: Pill('${a['label']}', color: _color(context, '${a['status']}')),
                  onTap: () => DevicePage.open(context, '${a['agent_uid']}', host: a['hostname'] as String?)
                      .then((_) => _key.currentState?.reload()),
                ),
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }
}
