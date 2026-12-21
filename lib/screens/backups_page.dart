// ---------------------------------------------------------------------------
// Datei:        lib/screens/backups_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.20.15.48.58
//
// Beschreibung: Backup-Bereich — Aufträge (was, wohin, wann, letzter Lauf,
//               überfällig), „Jetzt sichern“, Verlauf mit Ort, Größe und
//               Protokoll, Probe-Wiederherstellung („Prüfen“). Wartet ein
//               Lauf auf eine Bestätigung an der FRITZ!Box, steht der Hinweis
//               (Taste drücken / Code wählen) direkt am Auftrag.
//               Administratoren (nicht im Mandanten-Konto) bearbeiten einen
//               Auftrag über den Stift bzw. Antippen (backup_job_edit_page).
//               Ab Server 0.48.0 („backup-multi-target“): ein Auftrag je
//               System mit mehreren Orten – je Ort Name und Stand des letzten
//               Laufs; mehrere Aufträge desselben Systems lassen sich
//               zusammenführen (POST /api/backups/jobs/{id}/merge); im Verlauf
//               steht der Ort je Lauf. Ältere Server: „Weiteres Ziel“
//               (Kopier-Knopf) legt je weiterem Ort einen Auftrag an.
//               Quelle: /api/backups. Neue Quellen legt die Weboberfläche an.
//               Status „pausiert“ (ab Server 0.30.0): Teil-Übertragung, z. B. zu
//               STRATO HiDrive, wartet auf das nächste Zeitfenster – mit
//               Fortschritt „x / y Teile“.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'backup_job_edit_page.dart';
import 'nas_page.dart' show fmtBytes;

Color _runColor(String? s, ColorScheme cs) => switch (s) {
      'done' => const Color(0xFF30A46C),
      'error' => const Color(0xFFE5484D),
      'running' || 'waiting' => cs.primary,
      'paused' => const Color(0xFFF5A524),
      _ => cs.outline,
    };

String _runText(String? s) => switch (s) {
      'done' => 'ok',
      'error' => 'Fehler',
      'running' => 'läuft',
      'waiting' => 'wartet auf Rechner',
      'paused' => 'pausiert – nächstes Fenster',
      'deleted' => 'entfernt',
      _ => s ?? '–',
    };

// Teil-Uebertragung (Server 0.30.0): " · 12 / 45 Teile", solange nicht fertig.
String _partsText(Map r) {
  final d = r['detail'];
  if (d is! Map || r['status'] == 'done') return '';
  final total = d['parts_total'];
  if (total is! int || total <= 1) return '';
  final done = (d['parts_done'] as List?)?.length ?? 0;
  return ' · $done / $total Teile';
}

class BackupsPage extends StatefulWidget {
  const BackupsPage({super.key});
  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupsPage()));
  @override
  State<BackupsPage> createState() => _BackupsPageState();
}

class _BackupsPageState extends State<BackupsPage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    final api = context.session.api!;
    final ov = await api.getJson('/api/backups/overview');
    final jobs = ((await api.getRaw('/api/backups/jobs')) as List).cast<Map<String, dynamic>>();
    _timer?.cancel();
    if (jobs.any((j) => j['running'] == true || ['running', 'waiting'].contains((j['last_run'] as Map?)?['status']))) {
      _timer = Timer(const Duration(seconds: 5), () => _key.currentState?.reload());
    }
    return {'overview': ov, 'jobs': jobs};
  }

  Future<void> _run(Map<String, dynamic> j) async {
    final ok = await confirmDialog(context, '„${j['name']}“ jetzt sichern?', '${j['source_label'] ?? ''}', action: 'Sichern');
    if (!ok || !mounted) return;
    try {
      await context.session.api!.postJson('/api/backups/jobs/${j['id']}/run', {});
      if (mounted) showInfo(context, 'Gestartet.');
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _edit(Map<String, dynamic> j) async {
    if (await BackupJobEditPage.open(context, j)) _key.currentState?.reload();
  }

  Future<void> _copy(Map<String, dynamic> j) async {
    if (await BackupJobEditPage.copy(context, j)) _key.currentState?.reload();
  }

  /// Mehrere Aufträge desselben Systems (aus der Zeit „je Ort ein Auftrag“), älteste zuerst.
  static List<List<Map<String, dynamic>>> _duplicates(List<Map<String, dynamic>> jobs) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final j in jobs) {
      final key = j['system_key'];
      if (key is! String || BackupJobEditPage.targetIds(j).isEmpty) continue;
      groups.putIfAbsent(key, () => []).add(j);
    }
    return [
      for (final g in groups.values)
        if (g.length > 1) (g..sort((a, b) => ((a['id'] as int?) ?? 0).compareTo((b['id'] as int?) ?? 0))),
    ];
  }

  Future<void> _merge(List<Map<String, dynamic>> group) async {
    final keep = group.first;
    final rest = group.skip(1).toList();
    final ok = await confirmDialog(
        context,
        'Zu „${keep['name']}“ zusammenführen?',
        '${rest.map((j) => '„${j['name']}“').join(', ')} gehen darin auf. Der Auftrag sichert dann an alle Orte; '
            'Zeitplan, Aufbewahrung und Schlüssel bleiben die von „${keep['name']}“. Verlauf und Dateien bleiben erhalten.',
        action: 'Zusammenführen');
    if (!ok || !mounted) return;
    try {
      final out = await context.session.api!
          .postJson('/api/backups/jobs/${keep['id']}/merge', {'job_ids': [for (final j in rest) j['id']]});
      if (mounted) {
        showInfo(context, '„${out['name']}“ sichert jetzt an ${BackupJobEditPage.targetIds(out).length} Orte.');
      }
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    final editable = canEditBackupJobs(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Backup'), actions: [
        IconButton(
          tooltip: 'Verlauf',
          icon: const Icon(Icons.history_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupRunsPage())),
        ),
      ]),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: _load,
        builder: (context, d, reload) {
          final cs = context.cs;
          final ov = d['overview'] as Map<String, dynamic>;
          final jobs = (d['jobs'] as List).cast<Map<String, dynamic>>();
          final key = ov['key'] as Map?;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.6,
                  children: [
                    StatTile(icon: Icons.backup_outlined, label: 'Aufträge', value: '${ov['jobs'] ?? 0}'),
                    StatTile(
                        icon: Icons.error_outline,
                        label: 'Fehlgeschlagen',
                        value: '${ov['failed'] ?? 0}',
                        color: (ov['failed'] ?? 0) as int > 0 ? const Color(0xFFE5484D) : cs.outline),
                    StatTile(
                        icon: Icons.schedule_rounded,
                        label: 'Überfällig',
                        value: '${ov['overdue'] ?? 0}',
                        color: (ov['overdue'] ?? 0) as int > 0 ? RimTheme.gold : cs.outline),
                    StatTile(icon: Icons.storage_rounded, label: 'Belegt', value: fmtBytes(ov['stored_bytes'])),
                  ],
                ),
              ),
              if (key != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                      'Verschlüsselt mit „${key['name']}“ – liegt ${key['backend'] == 'vaultwarden' ? 'in Vaultwarden' : 'lokal verschlüsselt'}.',
                      style: TextStyle(color: cs.outline, fontSize: 12)),
                ),
              const SectionHeader('Aufträge'),
              if (context.session.hasCapability('backup-multi-target'))
                for (final g in _duplicates(jobs))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Card(
                      color: cs.primaryContainer.withValues(alpha: 0.35),
                      child: ListTile(
                        leading: const Icon(Icons.merge_type_rounded),
                        title: Text('${g.first['source_label'] ?? g.first['name']}: ${g.length} Aufträge'),
                        subtitle: Text('${g.map((j) => '„${j['name']}“').join(', ')} – ein Auftrag mit mehreren Orten reicht.'),
                        trailing: editable
                            ? TextButton(onPressed: () => _merge(g), child: const Text('Zusammenführen'))
                            : null,
                      ),
                    ),
                  ),
              if (jobs.isEmpty)
                const EmptyState(
                    icon: Icons.backup_outlined,
                    title: 'Noch keine Aufträge',
                    text: 'Anlegen in der Weboberfläche: Backup → Aufträge.'),
              for (final j in jobs)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ListTile(
                        title: Text('${j['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('${j['kind_label']}\n${j['source_label'] ?? ''}'),
                        isThreeLine: true,
                        onTap: editable ? () => _edit(j) : null,
                        trailing: admin
                            ? Row(mainAxisSize: MainAxisSize.min, children: [
                                if (editable)
                                  IconButton(
                                    tooltip: 'Bearbeiten',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () => _edit(j),
                                  ),
                                if (editable &&
                                    j['kind'] != 'nas_task' &&
                                    j['kind'] != 'pve' &&
                                    !context.session.hasCapability('backup-multi-target'))
                                  IconButton(
                                    tooltip: 'Weiteres Ziel',
                                    icon: const Icon(Icons.add_to_drive_rounded),
                                    onPressed: () => _copy(j),
                                  ),
                                IconButton.filledTonal(
                                  tooltip: 'Jetzt sichern',
                                  icon: j['running'] == true
                                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.play_arrow_rounded),
                                  onPressed: j['running'] == true ? null : () => _run(j),
                                ),
                              ])
                            : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final t in BackupJobEditPage.targets(j))
                            Pill(
                                '→ ${t['name']}${_targetState(t)}',
                                color: t['last_run'] is Map
                                    ? _runColor((t['last_run'] as Map)['status'] as String?, cs)
                                    : cs.primary),
                          if (j['encrypt'] == true) const Pill('verschlüsselt', color: Color(0xFF30A46C), icon: Icons.lock_outline),
                          if (j['overdue'] == true) const Pill('überfällig', color: RimTheme.gold),
                          if (j['last_run'] != null)
                            Pill(
                                '${_runText((j['last_run'] as Map)['status'] as String?)} · ${relativeTime((j['last_run'] as Map)['started_at'] as String?)}',
                                color: _runColor((j['last_run'] as Map)['status'] as String?, cs))
                          else
                            Pill('noch nie', color: cs.outline),
                          if (j['enabled'] == false) Pill('pausiert', color: cs.outline, icon: Icons.pause_rounded),
                          if (j['next_run_at'] != null) Pill('nächster ${_when(j['next_run_at'] as String?)}', color: cs.outline),
                        ]),
                      ),
                      if ((j['last_run'] as Map?)?['status'] == 'running' &&
                          ((j['last_run'] as Map)['detail'] as Map?)?['confirm'] != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Icon(Icons.touch_app_outlined, size: 18, color: RimTheme.gold),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text('${((j['last_run'] as Map)['detail'] as Map)['confirm']}',
                                  style: const TextStyle(color: RimTheme.gold, fontWeight: FontWeight.w600, fontSize: 13)),
                            ),
                          ]),
                        ),
                      for (final e in _errors(j))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(e, style: const TextStyle(color: Color(0xFFE5484D), fontSize: 12)),
                        ),
                    ]),
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }

  /// Stand eines Orts hinter dem Namen: „ ✓“, „ · Fehler“, „ · 2/4 Teile“ (nur Server ab 0.48.0).
  static String _targetState(Map t) {
    final r = t['last_run'];
    if (r is! Map) return '';
    return switch (r['status']) {
      'done' => ' ✓',
      'error' => ' · Fehler',
      'paused' => _partsText(r).isEmpty ? ' · wartet' : _partsText(r),
      'running' || 'waiting' => ' · läuft',
      _ => '',
    };
  }

  /// Fehler des letzten Laufs – bei mehreren Orten je Ort mit Namen.
  static List<String> _errors(Map j) {
    final ts = BackupJobEditPage.targets(j);
    final bad = [
      for (final t in ts)
        if (t['last_run'] is Map && (t['last_run'] as Map)['status'] == 'error' && (t['last_run'] as Map)['error'] != null)
          '${ts.length > 1 ? '${t['name']}: ' : ''}${(t['last_run'] as Map)['error']}',
    ];
    if (bad.isNotEmpty) return bad;
    final e = (j['last_run'] as Map?)?['error'];
    return e == null ? const [] : ['$e'];
  }

  static String _when(String? iso) {
    final t = parseServerTime(iso);
    if (t == null) return '–';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)}. ${two(t.hour)}:${two(t.minute)}';
  }
}

class BackupRunsPage extends StatefulWidget {
  const BackupRunsPage({super.key});
  @override
  State<BackupRunsPage> createState() => _BackupRunsPageState();
}

class _BackupRunsPageState extends State<BackupRunsPage> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();

  Future<void> _verify(Map<String, dynamic> r) async {
    showInfo(context, 'Prüfe – Datei wird geholt und entschlüsselt …');
    try {
      final res = await context.session.api!.postJson('/api/backups/runs/${r['id']}/verify', {});
      if (!mounted) return;
      if (res['ok'] == true) {
        showInfo(context, 'In Ordnung: ${res['name']} lässt sich vollständig zurückholen.');
      } else {
        showError(context, '${res['message']}');
      }
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup-Verlauf')),
      body: AsyncView<List<Map<String, dynamic>>>(
        key: _key,
        load: () async => ((await context.session.api!.getRaw('/api/backups/runs', {'limit': 100})) as List)
            .cast<Map<String, dynamic>>(),
        builder: (context, runs, reload) {
          final cs = context.cs;
          return RefreshIndicator(
            onRefresh: reload,
            child: runs.isEmpty
                ? ListView(children: const [EmptyState(icon: Icons.history_rounded, title: 'Noch keine Läufe')])
                : ListView.builder(
                    itemCount: runs.length,
                    itemBuilder: (context, i) {
                      final r = runs[i];
                      final canVerify = admin && r['status'] == 'done' && (r['file_name'] ?? '') != '' &&
                          (r['target_id'] ?? (r['detail'] as Map?)?['target_id']) != null;
                      return ExpansionTile(
                        leading: Icon(
                            r['status'] == 'done'
                                ? Icons.check_circle_outline
                                : r['status'] == 'error'
                                    ? Icons.error_outline
                                    : Icons.hourglass_top_rounded,
                            color: _runColor(r['status'] as String?, cs)),
                        title: Text('${r['job_name']}${(r['target_name'] ?? '') != '' ? ' → ${r['target_name']}' : ''}'),
                        subtitle: Text(
                            '${relativeTime(r['started_at'] as String?)} · ${_runText(r['status'] as String?)} · ${fmtBytes(r['size_bytes'])}${_partsText(r)}'),
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              if ((r['location'] ?? '') != '')
                                SelectableText('${r['location']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                              if (r['error'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text('${r['error']}', style: const TextStyle(color: Color(0xFFE5484D))),
                                ),
                              const SizedBox(height: 6),
                              Text(((r['log'] as List?) ?? const []).map((l) => '${(l as Map)['text']}').join('\n'),
                                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                              if (canVerify)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: OutlinedButton.icon(
                                    onPressed: () => _verify(r),
                                    icon: const Icon(Icons.verified_outlined),
                                    label: const Text('Prüfen (Probe-Wiederherstellung)'),
                                  ),
                                ),
                            ]),
                          ),
                        ],
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}
