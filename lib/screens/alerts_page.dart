// ---------------------------------------------------------------------------
// Datei:        lib/screens/alerts_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.12.12.00.00
//
// Beschreibung: Alarme (RAID, Offline, Schwellen, Checks, SNMP) mit Quittieren
//               – einzeln mit Notiz oder alle offenen auf einmal – und die
//               RAID-Ansicht je Rechner bzw. für alle Rechner. Server ab
//               0.25.0 (Fähigkeit "rmm-alerts"):
//                 GET  /api/rmm/alerts?state=open|unacknowledged|acknowledged|resolved|all
//                 POST /api/rmm/alerts/{id}/ack {note}, /unack, /resolve (Admin)
//                 POST /api/rmm/alerts/ack {all_open, agent_uid, note}
//                 GET  /api/rmm/agents/{uid}/raid, GET /api/rmm/raid
//               Quittieren heißt „gesehen, wird erledigt“: Der Alarm bleibt
//               sichtbar, bis der Zustand behoben ist, erinnert aber nicht mehr.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'device_page.dart';

const _states = <String, String>{
  'open': 'Offen',
  'unacknowledged': 'Nicht quittiert',
  'acknowledged': 'Quittiert',
  'resolved': 'Erledigt',
  'all': 'Alle',
};

const _categories = <String, String>{
  'raid': 'RAID',
  'offline': 'Offline',
  'threshold': 'Schwelle',
  'check': 'Check',
  'snmp': 'SNMP',
  'hardware': 'Hardware',
  'security': 'Sicherheit',
  'other': 'Sonstiges',
};

const raidLabel = <String, String>{
  'ok': 'in Ordnung',
  'checking': 'Prüflauf',
  'rebuilding': 'Wiederaufbau',
  'degraded': 'eingeschränkt',
  'failed': 'ausgefallen',
  'unknown': 'unbekannt',
  'missing': 'verschwunden',
};

Color raidColor(BuildContext context, String? state) => switch (state) {
      'ok' || 'checking' => Colors.green,
      'rebuilding' || 'unknown' => Colors.orange,
      'degraded' || 'failed' || 'missing' => context.cs.error,
      _ => context.cs.outline,
    };

class AlertsPage extends StatefulWidget {
  final String? agentUid;
  final String? host;
  const AlertsPage({super.key, this.agentUid, this.host});

  static Future<void> open(BuildContext context, {String? agentUid, String? host}) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => AlertsPage(agentUid: agentUid, host: host)));

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();
  String _state = 'open';
  bool _busy = false;

  Future<String?> _askNote(String title) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          maxLength: 512,
          decoration: const InputDecoration(labelText: 'Notiz (optional)', hintText: 'z. B. Platte bestellt'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Quittieren')),
        ],
      ),
    );
    return ok == true ? ctrl.text.trim() : null;
  }

  Future<void> _run(Future<void> Function() fn, String done) async {
    setState(() => _busy = true);
    try {
      await fn();
      if (!mounted) return;
      showInfo(context, done);
      await _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ack(Map<String, dynamic> a) async {
    final note = await _askNote('Alarm quittieren?');
    if (note == null) return;
    await _run(
        () => context.session.api!.postJson('/api/rmm/alerts/${a['id']}/ack', {'note': note.isEmpty ? null : note}),
        'Quittiert.');
  }

  Future<void> _ackAll() async {
    final note = await _askNote('Alle offenen quittieren?');
    if (note == null) return;
    await _run(
        () => context.session.api!.postJson('/api/rmm/alerts/ack',
            {'all_open': true, 'agent_uid': widget.agentUid, 'note': note.isEmpty ? null : note}),
        'Alle offenen quittiert.');
  }

  Future<void> _unack(Map<String, dynamic> a) =>
      _run(() => context.session.api!.postJson('/api/rmm/alerts/${a['id']}/unack', {}), 'Quittung zurückgenommen.');

  Future<void> _close(Map<String, dynamic> a) async {
    final ok = await confirmDialog(context, 'Alarm schließen?',
        'Der Zustand gilt dann als erledigt. Ein RAID-Verbund, der „nicht mehr gefunden“ war, wird vergessen.',
        action: 'Schließen');
    if (!ok || !mounted) return;
    await _run(() => context.session.api!.postJson('/api/rmm/alerts/${a['id']}/resolve', {}), 'Geschlossen.');
  }

  Color _sevColor(String? s) => switch (s) {
        'critical' => context.cs.error,
        'warning' => Colors.orange,
        _ => context.cs.primary,
      };

  void _details(Map<String, dynamic> a) {
    final s = context.session;
    final acked = a['acknowledged'] == true;
    final active = a['active'] == true;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              Pill(a['severity'] == 'critical' ? 'kritisch' : (a['severity'] == 'warning' ? 'Warnung' : 'Info'),
                  color: _sevColor(a['severity'] as String?)),
              Pill(_categories[a['category']] ?? '${a['category']}', color: context.cs.secondary),
              Pill(active ? (acked ? 'quittiert' : 'offen') : 'erledigt',
                  color: active ? (acked ? context.cs.primary : context.cs.error) : Colors.green),
            ]),
            const SizedBox(height: 12),
            Text('${a['message']}', style: Theme.of(ctx).textTheme.bodyLarge),
            const SizedBox(height: 8),
            Text('Seit ${relativeTime(a['created_at'] as String?)}', style: TextStyle(color: context.cs.outline)),
            if (acked)
              Text('Quittiert von ${a['acknowledged_by']} · ${relativeTime(a['acknowledged_at'] as String?)}',
                  style: TextStyle(color: context.cs.outline)),
            if ('${a['ack_note'] ?? ''}'.isNotEmpty) Text('Notiz: ${a['ack_note']}'),
            if (!active)
              Text(a['resolved_by'] != null ? 'Geschlossen von ${a['resolved_by']}' : 'Von selbst behoben',
                  style: TextStyle(color: context.cs.outline)),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (!acked)
                FilledButton.icon(
                  icon: const Icon(Icons.done_rounded),
                  label: const Text('Quittieren'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _ack(a);
                  },
                ),
              if (acked && active)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _unack(a);
                  },
                  child: const Text('Zurücknehmen'),
                ),
              if (active && s.isAdmin)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _close(a);
                  },
                  child: const Text('Schließen'),
                ),
              if (a['agent_uid'] != null && widget.agentUid == null)
                OutlinedButton.icon(
                  icon: const Icon(Icons.computer_rounded),
                  label: const Text('Zum Rechner'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    DevicePage.open(context, '${a['agent_uid']}', host: '${a['hostname'] ?? ''}');
                  },
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.host != null ? 'Meldungen · ${widget.host}' : 'Alarme'),
        actions: [
          if (widget.agentUid == null)
            IconButton(
              tooltip: 'RAID-Übersicht',
              icon: const Icon(Icons.storage_rounded),
              onPressed: () => RaidPage.open(context),
            ),
          IconButton(
            tooltip: 'Alle offenen quittieren',
            icon: const Icon(Icons.done_all_rounded),
            onPressed: _busy ? null : _ackAll,
          ),
        ],
      ),
      body: Column(children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(children: [
            for (final e in _states.entries)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: _state == e.key,
                  onSelected: (_) {
                    setState(() => _state = e.key);
                    _key.currentState?.reload();
                  },
                ),
              ),
          ]),
        ),
        Expanded(
          child: AsyncView<List<Map<String, dynamic>>>(
            key: _key,
            load: () async {
              final raw = await api.getRaw('/api/rmm/alerts',
                  {'state': _state, 'agent_uid': widget.agentUid, 'limit': 300});
              return ((raw as List?) ?? const []).cast<Map<String, dynamic>>();
            },
            builder: (context, items, reload) {
              if (items.isEmpty) {
                return RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(children: const [
                    EmptyState(
                        icon: Icons.verified_rounded,
                        title: 'Nichts offen',
                        text: 'Alles in Ordnung oder quittiert.'),
                  ]),
                );
              }
              return RefreshIndicator(
                onRefresh: reload,
                child: ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final a = items[i];
                    final acked = a['acknowledged'] == true;
                    final active = a['active'] == true;
                    final sev = '${a['severity'] ?? ''}';
                    return ListTile(
                      leading: SeverityDot(sev == 'warning' ? 'warning' : (sev == 'critical' ? 'critical' : 'info')),
                      title: Text('${a['message']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        if (widget.agentUid == null && '${a['hostname'] ?? ''}'.isNotEmpty) a['hostname'],
                        _categories[a['category']] ?? a['category'],
                        relativeTime(a['created_at'] as String?),
                        if (!active) 'erledigt' else if (acked) 'quittiert von ${a['acknowledged_by']}' else 'offen',
                      ].join(' · ')),
                      trailing: acked
                          ? Icon(Icons.check_circle_outline_rounded, color: context.cs.outline)
                          : IconButton(
                              tooltip: 'Quittieren',
                              icon: const Icon(Icons.done_rounded),
                              onPressed: _busy ? null : () => _ack(a),
                            ),
                      onTap: () => _details(a),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

/// RAID eines Rechners (agentUid) oder aller Rechner.
class RaidPage extends StatelessWidget {
  final String? agentUid;
  final String? host;
  const RaidPage({super.key, this.agentUid, this.host});

  static Future<void> open(BuildContext context, {String? agentUid, String? host}) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => RaidPage(agentUid: agentUid, host: host)));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: Text(host != null ? 'RAID · $host' : 'RAID')),
      body: AsyncView<List<Map<String, dynamic>>>(
        load: () async {
          if (agentUid != null) {
            final d = await api.getJson('/api/rmm/agents/${Uri.encodeComponent(agentUid!)}/raid');
            return [
              {...d, 'hostname': host ?? ''}
            ];
          }
          final raw = await api.getRaw('/api/rmm/raid');
          return ((raw as List?) ?? const []).cast<Map<String, dynamic>>();
        },
        builder: (context, hosts, reload) {
          final any = hosts.any((h) =>
              ((h['arrays'] as List?) ?? const []).isNotEmpty ||
              ((h['unmonitored'] as List?) ?? const []).isNotEmpty ||
              ((h['missing'] as List?) ?? const []).isNotEmpty);
          if (!any) {
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: [
                EmptyState(
                  icon: Icons.storage_rounded,
                  title: 'Kein RAID gemeldet',
                  text: hosts.isNotEmpty && hosts.first['collected_at'] == null
                      ? 'Noch kein RAID-Bericht – der Agent schickt ihn ab Version 0.25.0 alle 5 Minuten.'
                      : 'Auf diesem Rechner wurde kein RAID-Verbund gefunden.',
                ),
              ]),
            );
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              for (final h in hosts) ..._hostSection(context, h),
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }

  List<Widget> _hostSection(BuildContext context, Map<String, dynamic> h) {
    final arrays = ((h['arrays'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final gaps = ((h['unmonitored'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final missing = ((h['missing'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final labels = ((h['source_labels'] as Map?) ?? const {}).cast<String, dynamic>();
    return [
      if (agentUid == null)
        SectionHeader('${h['hostname'] ?? ''}',
            trailing: TextButton(
              onPressed: () => DevicePage.open(context, '${h['agent_uid']}', host: '${h['hostname'] ?? ''}'),
              child: const Text('Rechner'),
            )),
      if (agentUid != null && h['collected_at'] != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text('Stand ${relativeTime(h['collected_at'] as String?)}',
              style: TextStyle(color: context.cs.outline)),
        ),
      for (final g in gaps)
        ListTile(
          leading: Icon(Icons.visibility_off_rounded, color: context.cs.error),
          title: Text('Nicht überwacht: ${g['controller']}'),
          subtitle: Text('${g['hint'] ?? ''}'),
        ),
      for (final m in missing)
        ListTile(
          leading: Icon(Icons.help_outline_rounded, color: context.cs.error),
          title: Text('Nicht mehr gefunden: ${m['name']}'),
          subtitle: Text('${labels[m['source']] ?? m['source']} – war vorher da'),
        ),
      for (final a in arrays)
        ExpansionTile(
          leading: Icon(Icons.storage_rounded, color: raidColor(context, a['state'] as String?)),
          title: Text('${a['name']}'),
          subtitle: Text([
            raidLabel[a['state']] ?? '${a['state']}',
            if (a['progress'] is num) '${(a['progress'] as num).toStringAsFixed(1)} %',
            if ('${a['level'] ?? ''}'.isNotEmpty) a['level'],
            if ('${a['size'] ?? ''}'.isNotEmpty) a['size'],
            a['controller'] ?? labels[a['source']] ?? a['source'],
          ].join(' · ')),
          children: [
            if ('${a['note'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(alignment: Alignment.centerLeft, child: Text('${a['note']}')),
              ),
            for (final m in ((a['members'] as List?) ?? const []).cast<Map<String, dynamic>>())
              ListTile(
                dense: true,
                leading: Icon(Icons.album_outlined, color: raidColor(context, switch (m['state']) {
                  'failed' || 'missing' => 'failed',
                  'rebuilding' => 'rebuilding',
                  'ok' || 'spare' => 'ok',
                  _ => 'unknown',
                })),
                title: Text('${m['name']}'),
                subtitle: Text([
                  {'ok': 'ok', 'failed': 'defekt', 'missing': 'fehlt', 'rebuilding': 'wird aufgebaut', 'spare': 'Ersatz'}[
                          m['state']] ??
                      '${m['state']}',
                  if ('${m['model'] ?? ''}'.isNotEmpty) m['model'],
                  if ('${m['size'] ?? ''}'.isNotEmpty) m['size'],
                  if ('${m['note'] ?? ''}'.isNotEmpty) m['note'],
                ].join(' · ')),
              ),
          ],
        ),
    ];
  }
}
