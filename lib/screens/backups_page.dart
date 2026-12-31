// ---------------------------------------------------------------------------
// Datei:        lib/screens/backups_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Backup-Bereich — Aufträge (was, wohin, wann, letzter Lauf,
//               überfällig), „Jetzt sichern“, Verlauf mit Ort, Größe und
//               Protokoll, Probe-Wiederherstellung („Prüfen“), Sicherung eines
//               Handys zurück auf den Server holen. Wartet ein
//               Lauf auf eine Bestätigung an der FRITZ!Box, steht der Hinweis
//               (Taste drücken / Code wählen) direkt am Auftrag.
//               Administratoren (nicht im Mandanten-Konto) bearbeiten einen
//               Auftrag durch Antippen oder im Menü (backup_job_edit_page),
//               legen neue an („Auftrag anlegen“, backup_job_new_page) und
//               löschen sie, auf Wunsch samt Dateien an den Orten.
//               Ab Server 0.48.0 („backup-multi-target“): ein Auftrag je
//               System mit mehreren Orten – je Ort Name und Stand des letzten
//               Laufs; mehrere Aufträge desselben Systems lassen sich
//               zusammenführen (POST /api/backups/jobs/{id}/merge); im Verlauf
//               steht der Ort je Lauf. Ältere Server: „Weiteres Ziel“
//               (im Menü) legt je weiterem Ort einen Auftrag an.
//               Quelle: /api/backups.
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
import 'backup_job_new_page.dart';
import 'live_page.dart';
import 'nas_page.dart' show fmtBytes;

Color _runColor(String? s, ColorScheme cs) => switch (s) {
      'done' => const Color(0xFF30A46C),
      'error' => const Color(0xFFE5484D),
      'running' || 'waiting' => cs.primary,
      'paused' || 'partial' => const Color(0xFFF5A524),
      _ => cs.outline,
    };

String _runText(String? s) => switch (s) {
      'done' => 'ok',
      'error' => 'Fehler',
      'partial' => 'teilweise',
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

  /// Zuletzt geladene Aufträge (null = noch nicht geladen, dann kein „Auftrag anlegen“).
  List<Map<String, dynamic>>? _jobs;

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
    if (mounted) setState(() => _jobs = jobs);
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

  Future<void> _new(List<Map<String, dynamic>> jobs) async {
    if (await BackupJobNewPage.open(context, jobs)) _key.currentState?.reload();
  }

  Future<void> _delete(Map<String, dynamic> j) async {
    if (await deleteBackupJob(context, j)) _key.currentState?.reload();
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
      floatingActionButton: editable && _jobs != null
          ? FloatingActionButton.extended(
              onPressed: () => _new(_jobs!),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Auftrag anlegen'),
            )
          : null,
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
            child: ListView(padding: EdgeInsets.only(bottom: editable ? 96 : 24), children: [
              const LiveStrip(area: 'backup,phone', margin: EdgeInsets.fromLTRB(16, 4, 16, 8)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: StatGrid(children: [
                  _Stat(icon: Icons.backup_outlined, label: 'Aufträge', value: '${ov['jobs'] ?? 0}'),
                  _Stat(
                      icon: Icons.error_outline,
                      label: 'Fehlgeschlagen',
                      value: '${ov['failed'] ?? 0}',
                      color: (ov['failed'] ?? 0) as int > 0 ? const Color(0xFFE5484D) : cs.outline),
                  _Stat(
                      icon: Icons.schedule_rounded,
                      label: 'Überfällig',
                      value: '${ov['overdue'] ?? 0}',
                      color: (ov['overdue'] ?? 0) as int > 0 ? RimTheme.gold : cs.outline),
                  _Stat(icon: Icons.storage_rounded, label: 'Belegt', value: fmtBytes(ov['stored_bytes'])),
                ]),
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
                EmptyState(
                    icon: Icons.backup_outlined,
                    title: 'Noch keine Aufträge',
                    text: editable ? 'Unten auf „Auftrag anlegen“ tippen.' : null),
              for (final j in jobs)
                Padding(
                  key: ValueKey(j['id']),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: _JobCard(
                    job: j,
                    onEdit: editable ? () => _edit(j) : null,
                    onCopy: editable &&
                            j['kind'] != 'nas_task' &&
                            j['kind'] != 'pve' &&
                            !context.session.hasCapability('backup-multi-target')
                        ? () => _copy(j)
                        : null,
                    onDelete: editable ? () => _delete(j) : null,
                    onRun: admin ? () => _run(j) : null,
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// Flache Kennzahl: Symbol links, Wert und Bezeichnung daneben.
class _Stat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? color;
  const _Stat({required this.icon, required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final c = color ?? cs.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: c.withValues(alpha: .15), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: c, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(label, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                ]),
          ),
        ]),
      ),
    );
  }
}

/// Ein Auftrag: Name und Quelle, Stand, Zeitplan, darunter die Orte.
class _JobCard extends StatelessWidget {
  final Map<String, dynamic> job;
  final VoidCallback? onEdit, onCopy, onDelete, onRun;
  const _JobCard({required this.job, this.onEdit, this.onCopy, this.onDelete, this.onRun});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final j = job;
    final last = j['last_run'] as Map?;
    final running = j['running'] == true;
    final source = '${j['source_label'] ?? ''}';
    final targets = BackupJobEditPage.targets(j);
    final detail = last?['detail'] as Map?;
    final confirm = last?['status'] == 'running' && detail != null ? detail['confirm'] : null;
    final status = _status(j);
    const red = Color(0xFFE5484D);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(backupKindIcon(j['kind'] as String?), color: cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${j['name']}', style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  Text(
                      // Heißt der Auftrag wie das Gerät, steht der Name nicht zweimal da.
                      ['${j['kind_label'] ?? ''}', if (source.isNotEmpty && source != '${j['name']}') source].join(' · '),
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ]),
              ),
              if (onRun != null)
                IconButton.filledTonal(
                  tooltip: 'Jetzt sichern',
                  icon: running
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.play_arrow_rounded),
                  onPressed: running ? null : onRun,
                ),
              if (onEdit != null)
                PopupMenuButton<VoidCallback>(
                  tooltip: 'Weitere Aktionen',
                  onSelected: (f) => f(),
                  itemBuilder: (_) => [
                    _item(onEdit!, Icons.edit_outlined, 'Bearbeiten'),
                    if (onCopy != null) _item(onCopy!, Icons.add_to_drive_rounded, 'Weiteres Ziel'),
                    if (onDelete != null) _item(onDelete!, Icons.delete_outline_rounded, 'Löschen', color: red),
                  ],
                ),
            ]),
            const SizedBox(height: 10),
            _line(
                last == null ? Icons.remove_circle_outline : _statusIcon(status),
                last == null
                    ? 'noch nie gesichert'
                    : 'Letzter Lauf: ${_runText(status)} · ${relativeTime(last['started_at'] as String?)}',
                last == null ? cs.outline : _runColor(status, cs)),
            if (j['overdue'] == true) _line(Icons.warning_amber_rounded, 'überfällig', RimTheme.gold),
            if (j['enabled'] == false)
              _line(Icons.pause_rounded, 'pausiert', cs.outline)
            else
              _line(
                  Icons.schedule_rounded,
                  [
                    _schedule(j['schedule']),
                    if (j['next_run_at'] != null) 'nächster ${_when(j['next_run_at'] as String?)}',
                  ].join(' · '),
                  cs.onSurfaceVariant),
            if (j['encrypt'] == true) _line(Icons.lock_outline, 'verschlüsselt', cs.onSurfaceVariant),
            if (targets.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in targets)
                  Pill('${t['name']}${_targetState(t)}',
                      icon: t['last_run'] is Map
                          ? _statusIcon((t['last_run'] as Map)['status'] as String?)
                          : Icons.place_outlined,
                      color: t['last_run'] is Map
                          ? _runColor((t['last_run'] as Map)['status'] as String?, cs)
                          : cs.onSurfaceVariant),
              ]),
            ],
            if (confirm != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _line(Icons.touch_app_outlined, '$confirm', RimTheme.gold, bold: true),
              ),
            for (final e in _errors(j))
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 8),
                child: Text(e, style: const TextStyle(color: red, fontSize: 12)),
              ),
          ]),
        ),
      ),
    );
  }

  static PopupMenuItem<VoidCallback> _item(VoidCallback f, IconData icon, String text, {Color? color}) => PopupMenuItem(
        value: f,
        child: Row(children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Text(text, style: TextStyle(color: color)),
        ]),
      );

  static Widget _line(IconData icon, String text, Color color, {bool bold = false}) => Padding(
        padding: const EdgeInsets.only(top: 4, right: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: 13, fontWeight: bold ? FontWeight.w600 : null)),
          ),
        ]),
      );

  static IconData _statusIcon(String? s) => switch (s) {
        'done' => Icons.check_circle_outline,
        'error' => Icons.error_outline,
        'partial' => Icons.warning_amber_rounded,
        'running' || 'waiting' => Icons.sync_rounded,
        'paused' => Icons.pause_circle_outline,
        _ => Icons.remove_circle_outline,
      };

  /// Stand der letzten Ausführung über alle Orte („teilweise“, wenn nur manche fertig sind).
  static String? _status(Map j) {
    final last = j['last_run'] as Map?;
    final batch = last?['batch_id'] ?? last?['id'];
    final st = {
      for (final t in BackupJobEditPage.targets(j))
        if (t['last_run'] is Map)
          // Nur Läufe dieser Ausführung – ein Ort kann seit Längerem keinen mehr haben.
          if (batch is! int || (t['last_run'] as Map)['id'] is! int || ((t['last_run'] as Map)['id'] as int) >= batch)
            (t['last_run'] as Map)['status'],
    };
    for (final s in const ['running', 'waiting', 'paused']) {
      if (st.contains(s)) return s;
    }
    if (st.contains('error')) return st.contains('done') ? 'partial' : 'error';
    return last?['status'] as String?;
  }

  static String _schedule(Object? s) {
    if (s is! Map) return 'nur von Hand';
    const days = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    return switch (s['type']) {
      'manual' => 'nur von Hand',
      'hourly' => 'alle ${s['every_hours'] ?? 6} h',
      'weekly' => '${[
          for (final d in (s['days'] as List?) ?? const [6])
            if (d is int && d >= 0 && d < 7) days[d],
        ].join(', ')} ${s['time'] ?? '02:30'}',
      _ => 'täglich ${s['time'] ?? '02:30'}',
    };
  }

  /// Stand eines Orts hinter dem Namen: „ · Fehler“, „ · 2/4 Teile“ (nur Server ab 0.48.0).
  static String _targetState(Map t) {
    final r = t['last_run'];
    if (r is! Map) return '';
    return switch (r['status']) {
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

  /// Sicherung eines Handys vom Ort zurück auf den Server. Am Handy ändert das noch nichts.
  Future<void> _bringBack(Map<String, dynamic> r) async {
    final api = context.session.api!, from = (r['detail'] as Map?)?['device_id'];
    try {
      final phones = ((await api.getRaw('/api/mdm/devices', {'status': 'enrolled', 'platform': 'android'})) as List)
          .cast<Map<String, dynamic>>()
          .where((d) => const ['owner', 'app'].contains(d['channel']))
          .toList()
        ..sort((a, b) => a['id'] == from ? -1 : b['id'] == from ? 1 : 0);
      if (!mounted) return;
      if (phones.isEmpty) {
        showError(context, 'Kein passendes Handy angemeldet. Das geht nur mit Android-Handys der Familie.');
        return;
      }
      final id = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(title: const Text('Für welches Handy?'), children: [
          for (final d in phones)
            ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text('${d['display_name']}'),
                subtitle: Text(d['id'] == from ? 'Von hier stammt die Sicherung' : '${d['user_name'] ?? ''}'),
                onTap: () => Navigator.pop(ctx, d['id'] as int)),
          const Padding(
              padding: EdgeInsets.fromLTRB(24, 12, 24, 4),
              child: Text('Der Server holt die Sicherung vom Ort. Danach steht alles beim Handy unter „Sicherungen“ zur Auswahl. '
                  'Am Handy selbst ändert sich dadurch noch nichts.')),
        ]),
      );
      if (id == null) return;
      await api.postJson('/api/backups/runs/${r['id']}/to-device', {'device_id': id});
      if (mounted) showInfo(context, 'Wird geholt. Das kann bei vielen Bildern dauern.');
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
                              if (canVerify && (r['detail'] as Map?)?['content'] == 'rimperio-mobile')
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: OutlinedButton.icon(
                                    onPressed: () => _bringBack(r),
                                    icon: const Icon(Icons.settings_backup_restore_rounded),
                                    label: const Text('Auf den Server zurückholen'),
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
