// ---------------------------------------------------------------------------
// Datei:        lib/screens/pve_offsite_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.20.15.49.19
//
// Beschreibung: Proxmox-VM/-Container in die Cloud sichern (ab Server 0.34.0,
//               Fähigkeit „pve-offsite-backup“): zeigt die Backup-Aufträge
//               dieses Gasts (Ort, Zeitplan, letzter Lauf, „Jetzt sichern“,
//               Bearbeiten) und legt neue an – ein oder mehrere Orte (z. B.
//               STRATO HiDrive, S3, NAS), Zeitplan, Verschlüsselung,
//               Aufbewahrung, „Kopie zusätzlich in Proxmox behalten“.
//               Proxmox sichert mit vzdump, der Knoten schickt die Datei an
//               RIMPERIO, RIMPERIO bringt sie verschlüsselt an den Ort. Ab
//               Server 0.48.0 ein Auftrag mit allen gewählten Orten (Stand je
//               Ort), sonst je Ort einer.
//               Quelle: /api/backups/targets, /api/backups/jobs.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'backup_job_edit_page.dart';

class PveOffsitePage extends StatefulWidget {
  final int hostId;
  final String node;
  final String type;
  final int vmid;
  final String name;
  const PveOffsitePage(
      {super.key, required this.hostId, required this.node, required this.type, required this.vmid, this.name = ''});

  static Future<void> open(BuildContext context,
          {required int hostId, required String node, required String type, required int vmid, String name = ''}) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PveOffsitePage(hostId: hostId, node: node, type: type, vmid: vmid, name: name)));

  @override
  State<PveOffsitePage> createState() => _PveOffsitePageState();
}

/// Gehört der Auftrag zu diesem Gast?
bool isJobForGuest(Map j, int hostId, int vmid) {
  if (j['kind'] != 'pve') return false;
  final s = (j['source'] as Map?) ?? const {};
  return '${s['host_id']}' == '$hostId' && '${s['vmid']}' == '$vmid';
}

class _PveOffsitePageState extends State<PveOffsitePage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();

  Future<Map<String, dynamic>> _load() async {
    final api = context.session.api!;
    final targets = ((await api.getRaw('/api/backups/targets')) as List).cast<Map<String, dynamic>>();
    final jobs = ((await api.getRaw('/api/backups/jobs')) as List)
        .cast<Map<String, dynamic>>()
        .where((j) => isJobForGuest(j, widget.hostId, widget.vmid))
        .toList();
    return {
      'targets': targets.where((t) => t['enabled'] != false && t['kind'] != 'local').toList(),
      'jobs': jobs,
    };
  }

  Future<void> _run(Map<String, dynamic> j) async {
    try {
      await context.session.api!.postJson('/api/backups/jobs/${j['id']}/run', {});
      if (mounted) showInfo(context, '„${j['name']}“ gestartet – Fortschritt unter Backup → Verlauf.');
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _create(List<Map<String, dynamic>> targets, List<Map<String, dynamic>> jobs) async {
    final used = {for (final j in jobs) ...BackupJobEditPage.targetIds(j)};
    final res = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _NewJobSheet(targets: targets, used: used),
    );
    if (res == null || !mounted) return;
    final label = widget.name.isNotEmpty ? widget.name : '${widget.vmid}';
    final body = <String, dynamic>{
      'name': 'Proxmox $label',
      'kind': 'pve',
      'source': {
        'host_id': widget.hostId,
        'node': widget.node,
        'vmid': widget.vmid,
        'guest_type': widget.type,
        'storage': '',
        'keep_on_pve': res['keep_on_pve'] == true,
      },
      'target_ids': res['target_ids'],
      'target_id': (res['target_ids'] as List).first,
      'encrypt': res['encrypt'] == true,
      'own_key': false,
      'schedule': res['schedule'],
      'keep_last': res['keep_last'],
      'keep_days': 0,
      'max_age_hours': 0,
      'enabled': true,
      'note': 'aus der App',
    };
    final api = context.session.api!;
    try {
      final out = await api.postJson('/api/backups/jobs', body);
      // Ältere Server (bis 0.47): je Ort ein Auftrag, Antwort als Liste.
      final created = out['result'] is List ? (out['result'] as List).cast<Map<String, dynamic>>() : [out];
      if (res['run_now'] == true) {
        for (final j in created) {
          await api.postJson('/api/backups/jobs/${j['id']}/run', {});
        }
      }
      if (!mounted) return;
      showInfo(
          context,
          '${created.length == 1 ? 'Auftrag' : '${created.length} Aufträge'} angelegt'
          '${res['run_now'] == true ? ' und gestartet' : ''}.');
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String _schedule(Map? s) {
    if (s == null || s['type'] == 'manual') return 'nur von Hand';
    if (s['type'] == 'hourly') return 'alle ${s['every_hours'] ?? 6} h';
    if (s['type'] == 'weekly') {
      const days = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
      return '${((s['days'] as List?) ?? const []).map((d) => d is int && d >= 0 && d < 7 ? days[d] : '$d').join(', ')} ${s['time'] ?? ''}';
    }
    return 'täglich ${s['time'] ?? '02:30'}';
  }

  @override
  Widget build(BuildContext context) {
    final editable = canEditBackupJobs(context);
    return Scaffold(
      appBar: AppBar(title: Text('In die Cloud sichern · ${widget.vmid}')),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: _load,
        builder: (context, d, reload) {
          final cs = context.cs;
          final targets = (d['targets'] as List).cast<Map<String, dynamic>>();
          final jobs = (d['jobs'] as List).cast<Map<String, dynamic>>();
          final muted = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Text(
                  'Proxmox sichert ${widget.name.isNotEmpty ? '„${widget.name}“' : 'den Gast'} mit vzdump, der Knoten '
                  'schickt die Datei an RIMPERIO, RIMPERIO bringt sie verschlüsselt an den Ort – z. B. STRATO HiDrive. '
                  'Dafür braucht der Proxmox-Zugang Shell-Rechte (root@pam) und einen Datei-Speicher (nicht PBS).',
                  style: muted),
              SectionHeader('Aufträge für diesen Gast',
                  trailing: editable && targets.isNotEmpty
                      ? TextButton.icon(
                          onPressed: () => _create(targets, jobs),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Neu'))
                      : null),
              if (jobs.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('Noch keine.', style: muted)),
              for (final j in jobs)
                Card(
                  child: ListTile(
                    leading: Icon(BackupJobEditPage.targetIds(j).isNotEmpty
                        ? Icons.cloud_upload_outlined
                        : Icons.storage_rounded),
                    title: Text(BackupJobEditPage.targetNames(j, none: 'nur Proxmox-Speicher')),
                    subtitle: Text([
                      _schedule(j['schedule'] as Map?),
                      if (j['encrypt'] == true) 'verschlüsselt',
                      if ((j['last_run'] as Map?)?['status'] != null) 'zuletzt: ${(j['last_run'] as Map)['status']}',
                      if ('${(j['last_run'] as Map?)?['error'] ?? ''}'.isNotEmpty) '${(j['last_run'] as Map)['error']}',
                    ].join(' · ')),
                    trailing: context.session.isAdmin
                        ? IconButton(
                            tooltip: 'Jetzt sichern',
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: j['running'] == true ? null : () => _run(j),
                          )
                        : null,
                    onTap: editable
                        ? () async {
                            if (await BackupJobEditPage.open(context, j)) _key.currentState?.reload();
                          }
                        : null,
                  ),
                ),
              if (targets.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                      'Noch kein Ort vorhanden. In der Weboberfläche unter Backup → Orte einen anlegen '
                      '(STRATO HiDrive: Benutzer und Passwort genügen).',
                      style: TextStyle(color: cs.error, fontSize: 13)),
                ),
              if (!editable && targets.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('Aufträge anlegen dürfen nur Administratoren des Betreibers.', style: muted),
                ),
            ]),
          );
        },
      ),
    );
  }
}

class _NewJobSheet extends StatefulWidget {
  final List<Map<String, dynamic>> targets;
  final Set<Object?> used;
  const _NewJobSheet({required this.targets, required this.used});
  @override
  State<_NewJobSheet> createState() => _NewJobSheetState();
}

class _NewJobSheetState extends State<_NewJobSheet> {
  late final Set<int> _picked = {
    for (final t in widget.targets)
      if (!widget.used.contains(t['id']) && (t['kind'] == 'hidrive' || widget.targets.length == 1)) t['id'] as int,
  };
  String _type = 'daily';
  String _time = '02:30';
  bool _encrypt = true;
  bool _keepOnPve = false;
  bool _runNow = false;
  final _keep = TextEditingController(text: '7');

  @override
  void dispose() {
    _keep.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final p = _time.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(p.first) ?? 2, minute: int.tryParse(p.length > 1 ? p[1] : '') ?? 30),
    );
    if (t != null) {
      setState(() => _time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant);
    final keep = int.tryParse(_keep.text.trim()) ?? 0;
    final ready = _picked.isNotEmpty && keep > 0;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Neuer Auftrag', style: context.tt.titleMedium),
            const SizedBox(height: 8),
            const Text('Wohin – ein oder mehrere Orte'),
            for (final t in widget.targets)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _picked.contains(t['id']),
                title: Text('${t['name']}'),
                subtitle: Text([
                  '${t['kind_label'] ?? t['kind']}',
                  if (widget.used.contains(t['id'])) 'schon vorhanden',
                ].join(' · ')),
                onChanged: (v) => setState(() => v == true ? _picked.add(t['id'] as int) : _picked.remove(t['id'])),
              ),
            Text('Mehrere Orte = ein Auftrag je Ort.', style: muted),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'daily', label: Text('täglich')),
                ButtonSegment(value: 'weekly', label: Text('sonntags')),
                ButtonSegment(value: 'manual', label: Text('von Hand')),
              ],
              selected: {_type},
              onSelectionChanged: (v) => setState(() => _type = v.first),
            ),
            if (_type != 'manual')
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule_rounded),
                title: const Text('Uhrzeit'),
                trailing: Text(_time, style: context.tt.titleMedium),
                onTap: _pickTime,
              ),
            TextField(
              controller: _keep,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Behalten: letzte n Sicherungen'),
              onChanged: (_) => setState(() {}),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Verschlüsseln (empfohlen)'),
              value: _encrypt,
              onChanged: (v) => setState(() => _encrypt = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Kopie zusätzlich in Proxmox behalten'),
              subtitle: const Text('Sonst dort gelöscht, sobald sie am Ort ist'),
              value: _keepOnPve,
              onChanged: (v) => setState(() => _keepOnPve = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Gleich jetzt sichern'),
              value: _runNow,
              onChanged: (v) => setState(() => _runNow = v),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: ready
                    ? () => Navigator.pop(context, {
                          'target_ids': _picked.toList(),
                          'encrypt': _encrypt,
                          'keep_on_pve': _keepOnPve,
                          'run_now': _runNow,
                          'keep_last': keep.clamp(1, 1000),
                          'schedule': {
                            'type': _type,
                            'tz': 'Europe/Berlin',
                            if (_type != 'manual') 'time': _time,
                            if (_type == 'weekly') 'days': [6],
                          },
                        })
                    : null,
                child: const Text('Anlegen'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
