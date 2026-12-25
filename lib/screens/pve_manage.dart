// ---------------------------------------------------------------------------
// Datei:        lib/screens/pve_manage.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.25.13.55.07
//
// Beschreibung: Proxmox komplett verwalten (ab Server 0.26.0, Fähigkeit
//               „pve-manage“): Übersicht aller Hosts mit Knoten, Gästen und
//               Speicher; je Gast Starten/Herunterfahren/Neustart/Stopp/
//               Pause/Reset, Snapshots (anlegen, zurückrollen, löschen,
//               ab Server 0.32.0 mehrere auf einmal),
//               Sicherung jetzt, Wiederherstellen und Löschen von
//               Sicherungen, „Cloud“: Sicherung an einen Ort wie STRATO
//               HiDrive (ab Server 0.34.0, pve_offsite_page), Hardware (Name, CPU, RAM, Autostart, Schutz,
//               Tags, Notiz), Platte vergrößern, Migrieren, Klonen, Löschen;
//               je Knoten Zustand, Speicher, Dienste, alle Gäste starten/
//               stoppen, Neustart, Herunterfahren; Tasks mit Protokoll;
//               Proxmox-Hosts verbinden, ändern, prüfen und entfernen;
//               „Zugang“: Login im Tresor ändern oder Vaultwarden-Eintrag
//               zuordnen (ab Server 0.37.0, system_access.dart).
//               Quellen: /api/pve/manage/*, /api/patching/pve/hosts*.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/api.dart';
import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'console_page.dart';
import 'device_page.dart';
import 'pve_offsite_page.dart';
import 'system_access.dart';

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

String _bytes(Object? v) {
  final n = (v is num) ? v.toDouble() : double.tryParse('$v');
  if (n == null || n <= 0) return '–';
  const u = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var x = n;
  var i = 0;
  while (x >= 1024 && i < u.length - 1) {
    x /= 1024;
    i++;
  }
  return '${i >= 3 ? x.toStringAsFixed(1) : x.round()} ${u[i]}';
}

String _uptime(Object? v) {
  final s = (v is num) ? v.toInt() : 0;
  if (s <= 0) return '–';
  final d = s ~/ 86400, h = (s % 86400) ~/ 3600;
  return d > 0 ? '$d T $h h' : '$h h ${(s % 3600) ~/ 60} min';
}

String _epoch(Object? v) {
  final s = (v is num) ? v.toInt() : int.tryParse('$v') ?? 0;
  if (s <= 0) return '–';
  return DateFormat('dd.MM.yy HH:mm').format(DateTime.fromMillisecondsSinceEpoch(s * 1000));
}

double _ratio(Object? a, Object? b) {
  final x = (a is num) ? a.toDouble() : 0.0, y = (b is num) ? b.toDouble() : 0.0;
  return y <= 0 ? 0 : (x / y).clamp(0, 1).toDouble();
}

String _pct(Object? v) => '${(((v is num) ? v.toDouble() : 0.0) * 100).toStringAsFixed(0)} %';

String _statusLabel(String? s) => switch (s) {
      'running' => 'läuft',
      'stopped' => 'aus',
      'paused' => 'pausiert',
      'suspended' => 'angehalten',
      'online' => 'online',
      'offline' => 'offline',
      _ => s ?? '–',
    };

Color _statusColor(BuildContext c, String? s) => switch (s) {
      'running' || 'online' => _green,
      'paused' || 'suspended' => _amber,
      'offline' => _red,
      _ => c.cs.outline,
    };

const _taskLabels = {
  'qmstart': 'VM starten',
  'qmshutdown': 'VM herunterfahren',
  'qmstop': 'VM stoppen',
  'qmreboot': 'VM neu starten',
  'qmreset': 'VM zurücksetzen',
  'qmsuspend': 'VM pausieren',
  'qmresume': 'VM fortsetzen',
  'vzstart': 'Container starten',
  'vzshutdown': 'Container herunterfahren',
  'vzstop': 'Container stoppen',
  'vzreboot': 'Container neu starten',
  'vzsuspend': 'Container anhalten',
  'vzresume': 'Container fortsetzen',
  'vzdump': 'Sicherung',
  'qmsnapshot': 'Snapshot anlegen',
  'vzsnapshot': 'Snapshot anlegen',
  'qmrollback': 'Snapshot zurückrollen',
  'vzrollback': 'Snapshot zurückrollen',
  'qmdelsnapshot': 'Snapshot löschen',
  'vzdelsnapshot': 'Snapshot löschen',
  'qmigrate': 'Migration',
  'vzmigrate': 'Migration',
  'qmclone': 'Klonen',
  'vzclone': 'Klonen',
  'qmrestore': 'Wiederherstellen',
  'vzrestore': 'Wiederherstellen',
  'vzcreate': 'Container anlegen',
  'qmcreate': 'VM anlegen',
  'qmdestroy': 'VM löschen',
  'vzdestroy': 'Container löschen',
  'qmconfig': 'Konfiguration',
  'resize': 'Platte vergrößern',
  'aptupdate': 'Paketlisten auffrischen',
  'startall': 'Alle Gäste starten',
  'stopall': 'Alle Gäste stoppen',
  'imgdel': 'Datei löschen',
  'vncshell': 'Shell',
  'termproxy': 'Konsole',
  'vncproxy': 'Konsole',
};

String taskLabel(Map t) {
  final type = '${t['type'] ?? ''}';
  final id = '${t['id'] ?? ''}';
  return '${_taskLabels[type] ?? type}${id.isNotEmpty ? ' · $id' : ''}';
}

/// Kleiner Balken mit Beschriftung (CPU, RAM, Platte).
class _Meter extends StatelessWidget {
  final String label;
  final double value;
  final String text;
  const _Meter(this.label, this.value, this.text);

  @override
  Widget build(BuildContext context) {
    final color = value > .9 ? _red : (value > .75 ? _amber : context.cs.primary);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 44, child: Text(label, style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant))),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
                value: value, minHeight: 6, color: color, backgroundColor: context.cs.surfaceContainerHighest),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
            width: 128,
            child: Text(text,
                textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant))),
      ]),
    );
  }
}

Widget _kv(BuildContext context, String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 120, child: Text(k, style: TextStyle(color: context.cs.onSurfaceVariant))),
        Expanded(child: SelectableText(v)),
      ]),
    );

// ===========================================================================
// Tasks: starten, verfolgen, Protokoll
// ===========================================================================

/// Führt eine Aktion aus, die einen Proxmox-Task liefert ({"upid": …}), und
/// verfolgt ihn in einem Dialog. Liefert true, wenn er erfolgreich war (oder
/// im Hintergrund weiterläuft) – dann lädt der Aufrufer neu.
Future<bool> runPveTask(BuildContext context,
    {required int hostId, required String title, required Future<Map<String, dynamic>> Function() start}) async {
  Map<String, dynamic> r;
  try {
    r = await start();
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
  final upid = '${r['upid'] ?? ''}';
  if (!context.mounted) return true;
  if (upid.isEmpty || !upid.startsWith('UPID:')) {
    showInfo(context, '$title: erledigt.');
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TaskDialog(hostId: hostId, upid: upid, title: title),
  );
  return ok != false;
}

class _TaskDialog extends StatefulWidget {
  final int hostId;
  final String upid;
  final String title;
  const _TaskDialog({required this.hostId, required this.upid, required this.title});
  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  Map<String, dynamic>? _task;
  Timer? _timer;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = pollWhileVisible(const Duration(seconds: 2), () => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    try {
      final t = await context.session.api!.getJson('/api/pve/manage/${widget.hostId}/task', {'upid': widget.upid});
      if (!mounted) return;
      setState(() => _task = t);
      if (t['running'] != true) _timer?.cancel();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _task;
    final running = t == null || t['running'] == true;
    final ok = t?['ok'] == true;
    final log = ((t?['log'] as List?) ?? const []).cast<Object?>();
    return AlertDialog(
      title: Row(children: [
        if (running)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
        else
          Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, color: ok ? _green : _red),
        const SizedBox(width: 10),
        Expanded(child: Text(widget.title)),
      ]),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(running ? 'Läuft auf Proxmox …' : (ok ? 'Fertig.' : 'Fehlgeschlagen: ${t['status']}'),
              style: TextStyle(color: running ? null : (ok ? _green : _red))),
          if (_error != null && t == null) Text('$_error', style: TextStyle(color: context.cs.error, fontSize: 12)),
          if (log.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              width: double.infinity,
              color: const Color(0xFF0B0F17),
              padding: const EdgeInsets.all(8),
              child: SingleChildScrollView(
                reverse: true,
                child: Text(log.skip(log.length > 40 ? log.length - 40 : 0).join('\n'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFFE5E7EB))),
              ),
            ),
          ],
        ]),
      ),
      actions: [
        if (running)
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Im Hintergrund weiter'))
        else
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => Navigator.pop(context, ok),
              child: const Text('Schließen')),
      ],
    );
  }
}

/// Verfolgt einen Löschauftrag für mehrere Snapshots eines Gasts
/// (GET /api/pve/manage/{id}/snapshot-jobs/{job}).
class _SnapshotJobDialog extends StatefulWidget {
  final int hostId;
  final Map<String, dynamic> job;
  const _SnapshotJobDialog({required this.hostId, required this.job});
  @override
  State<_SnapshotJobDialog> createState() => _SnapshotJobDialogState();
}

class _SnapshotJobDialogState extends State<_SnapshotJobDialog> {
  late Map<String, dynamic> _job = widget.job;
  Timer? _timer;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _timer = pollWhileVisible(const Duration(seconds: 2), () => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    try {
      final r = await context.session.api!.getJson('/api/pve/manage/${widget.hostId}/snapshot-jobs/${_job['id']}');
      if (!mounted) return;
      setState(() {
        _job = (r['job'] as Map).cast<String, dynamic>();
        _error = null;
      });
      if (_job['status'] != 'running') _timer?.cancel();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = _job['status'] == 'running';
    final items = ((_job['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final failed = (_job['failed'] as num?)?.toInt() ?? 0;
    return AlertDialog(
      title: Row(children: [
        if (running)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
        else
          Icon(failed == 0 ? Icons.check_circle_rounded : Icons.error_rounded, color: failed == 0 ? _green : _red),
        const SizedBox(width: 10),
        Expanded(child: Text('Snapshots löschen · ${_job['done'] ?? 0}/${_job['total'] ?? items.length}')),
      ]),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final i in items)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: switch (i['status']) {
                  'deleted' => const Icon(Icons.check_circle_rounded, color: _green),
                  'failed' => const Icon(Icons.cancel_rounded, color: _red),
                  'running' => const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  _ => const Icon(Icons.schedule_rounded),
                },
                title: Text('${i['name']}'),
                subtitle: i['error'] == null ? null : Text('${i['error']}', style: const TextStyle(color: _red)),
              ),
            if (_error != null) Text('$_error', style: TextStyle(color: context.cs.error, fontSize: 12)),
          ]),
        ),
      ),
      actions: [
        if (running)
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Im Hintergrund weiter'))
        else
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => Navigator.pop(context),
              child: const Text('Schließen')),
      ],
    );
  }
}

class PveTaskPage extends StatefulWidget {
  final int hostId;
  final String upid;
  const PveTaskPage({super.key, required this.hostId, required this.upid});

  static Future<void> open(BuildContext context, int hostId, String upid) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PveTaskPage(hostId: hostId, upid: upid)));

  @override
  State<PveTaskPage> createState() => _PveTaskPageState();
}

class _PveTaskPageState extends State<PveTaskPage> {
  Map<String, dynamic>? _task;
  Object? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = pollWhileVisible(const Duration(seconds: 3), () {
      if (_task == null || _task!['running'] == true) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = await context.session.api!.getJson('/api/pve/manage/${widget.hostId}/task', {'upid': widget.upid});
      if (mounted) setState(() => _task = t);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _stop() async {
    final ok = await confirmDialog(context, 'Task abbrechen?', 'Proxmox bricht den laufenden Vorgang ab.',
        action: 'Abbrechen', danger: true);
    if (!ok || !mounted) return;
    try {
      await context.session.api!.postJson('/api/pve/manage/${widget.hostId}/task/stop', {'upid': widget.upid});
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _task;
    return Scaffold(
      appBar: AppBar(
        title: Text(t == null ? 'Task' : taskLabel(t)),
        actions: [
          if (t?['running'] == true && context.session.isAdmin)
            IconButton(tooltip: 'Abbrechen', onPressed: _stop, icon: const Icon(Icons.stop_circle_outlined)),
        ],
      ),
      body: t == null
          ? (_error != null ? ErrorState(error: _error, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(children: [
                  _kv(context, 'Status',
                      t['running'] == true ? 'läuft' : (t['ok'] == true ? 'erfolgreich' : 'fehlgeschlagen: ${t['status']}')),
                  _kv(context, 'Knoten', '${t['node'] ?? '–'}'),
                  _kv(context, 'Benutzer', '${t['user'] ?? '–'}'),
                  _kv(context, 'Start', _epoch(t['starttime'])),
                  if (t['endtime'] != null) _kv(context, 'Ende', _epoch(t['endtime'])),
                ]),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: const Color(0xFF0B0F17),
                  child: SingleChildScrollView(
                    reverse: true,
                    padding: const EdgeInsets.all(10),
                    child: SelectableText(((t['log'] as List?) ?? const []).join('\n'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFFE5E7EB))),
                  ),
                ),
              ),
            ]),
    );
  }
}

Widget _taskTile(BuildContext context, int hostId, Map<String, dynamic> t) {
  final running = t['running'] == true;
  final ok = t['ok'] == true;
  return ListTile(
    dense: true,
    leading: Icon(running ? Icons.autorenew_rounded : (ok ? Icons.check_circle_rounded : Icons.cancel_rounded),
        color: running ? context.cs.primary : (ok ? _green : _red)),
    title: Text(taskLabel(t)),
    subtitle: Text('${t['node'] ?? ''} · ${_epoch(t['starttime'])} · ${t['user'] ?? ''}'
        '${!running && !ok && '${t['status']}'.isNotEmpty ? ' · ${t['status']}' : ''}'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => PveTaskPage.open(context, hostId, '${t['upid']}'),
  );
}

/// Letzte Tasks aller Hosts.
class PveTasksTab extends StatelessWidget {
  const PveTasksTab({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    return AsyncView<List<Map<String, dynamic>>>(
      load: () async {
        final raw = await s.api!.getRaw('/api/patching/pve/hosts');
        final hosts = (raw is List ? raw : const []).cast<Map<String, dynamic>>().where((h) => h['enabled'] != false);
        return Future.wait(hosts.map((h) async {
          try {
            final r = await s.api!.getJson('/api/pve/manage/${h['id']}/tasks', {'limit': 40});
            return {'host': h, 'items': r['items'] ?? const []};
          } catch (e) {
            return {'host': h, 'items': const [], 'error': '$e'};
          }
        }));
      },
      builder: (context, rows, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (rows.isEmpty) const EmptyState(icon: Icons.dns_outlined, title: 'Kein Proxmox verbunden'),
          for (final r in rows) ...[
            SectionHeader('${(r['host'] as Map)['name']}'),
            if (r['error'] != null)
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('${r['error']}', style: TextStyle(color: context.cs.error))),
            if ((r['items'] as List).isEmpty && r['error'] == null)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('Keine Tasks.')),
            for (final t in (r['items'] as List).cast<Map<String, dynamic>>())
              _taskTile(context, (r['host'] as Map)['id'] as int, t),
          ],
        ]),
      ),
    );
  }
}

// ===========================================================================
// Übersicht
// ===========================================================================
class PveOverviewTab extends StatefulWidget {
  const PveOverviewTab({super.key});
  @override
  State<PveOverviewTab> createState() => _PveOverviewTabState();
}

class _PveOverviewTabState extends State<PveOverviewTab> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  String _filter = 'all'; // all | running | stopped
  String _query = '';

  bool _match(Map g) {
    if (_filter == 'running' && g['status'] != 'running') return false;
    if (_filter == 'stopped' && g['status'] == 'running') return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '${g['vmid']} ${g['name']} ${g['node']} ${((g['tags'] as List?) ?? const []).join(' ')}'
        .toLowerCase()
        .contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    return AsyncView<Map<String, dynamic>>(
      key: _key,
      load: () => s.api!.getJson('/api/pve/manage'),
      builder: (context, d, reload) {
        final hosts = ((d['hosts'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final totals = (d['totals'] as Map?) ?? const {};
        final cs = context.cs;
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            if (hosts.isEmpty)
              EmptyState(
                  icon: Icons.dns_outlined,
                  title: 'Kein Proxmox verbunden',
                  text: s.isAdmin ? 'Unter „Hosts“ einen Proxmox-Server verbinden.' : null),
            if (hosts.isNotEmpty) ...[
              Row(children: [
                Expanded(child: StatTile(label: 'Knoten', value: '${totals['nodes'] ?? 0}', icon: Icons.dns_rounded)),
                const SizedBox(width: 8),
                Expanded(
                    child: StatTile(
                        label: 'Gäste', value: '${totals['running'] ?? 0}/${totals['guests'] ?? 0}', icon: Icons.computer)),
              ]),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search), hintText: 'VM-ID, Name, Knoten, Tag', isDense: true),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 6),
              Wrap(spacing: 6, children: [
                for (final e in const {'all': 'Alle', 'running': 'Laufend', 'stopped': 'Aus'}.entries)
                  ChoiceChip(
                      label: Text(e.value), selected: _filter == e.key, onSelected: (_) => setState(() => _filter = e.key)),
              ]),
            ],
            for (final h in hosts) ...[
              SectionHeader(
                '${h['host']}${h['cluster'] != null ? ' · Cluster ${h['cluster']}' : ''}',
                trailing: h['quorate'] == false ? const Pill('kein Quorum', color: _red) : null,
              ),
              if (h['disabled'] == true) Text('ausgeschaltet', style: TextStyle(color: cs.outline)),
              if (h['error'] != null) Text('${h['error']}', style: TextStyle(color: cs.error)),
              for (final n in ((h['nodes'] as List?) ?? const []).cast<Map<String, dynamic>>())
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      await PveNodePage.open(context, h['host_id'] as int, '${n['node']}');
                      _key.currentState?.reload();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(children: [
                        Row(children: [
                          Icon(Icons.dns_rounded, color: _statusColor(context, '${n['status']}')),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${n['node']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          Text(n['status'] == 'online' ? 'seit ${_uptime(n['uptime'])}' : _statusLabel('${n['status']}'),
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                          const Icon(Icons.chevron_right),
                        ]),
                        if (n['status'] == 'online') ...[
                          const SizedBox(height: 6),
                          _Meter('CPU', _ratio(n['cpu'], 1), '${_pct(n['cpu'])} von ${n['maxcpu']}'),
                          _Meter('RAM', _ratio(n['mem'], n['maxmem']), '${_bytes(n['mem'])} / ${_bytes(n['maxmem'])}'),
                          _Meter('Platte', _ratio(n['disk'], n['maxdisk']),
                              '${_bytes(n['disk'])} / ${_bytes(n['maxdisk'])}'),
                        ],
                      ]),
                    ),
                  ),
                ),
              for (final g in ((h['guests'] as List?) ?? const []).cast<Map<String, dynamic>>().where(_match))
                _GuestTile(host: h, guest: g, onChanged: () => _key.currentState?.reload()),
              if (((h['templates'] as List?) ?? const []).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text('${(h['templates'] as List).length} Vorlage(n)', style: TextStyle(color: cs.outline)),
                ),
              if (((h['storages'] as List?) ?? const []).isNotEmpty)
                ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                  title: Text('Speicher (${(h['storages'] as List).length})'),
                  children: [
                    for (final st in (h['storages'] as List).cast<Map<String, dynamic>>())
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${st['storage']} · ${st['node']}${st['shared'] == true ? ' · gemeinsam' : ''}',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          _Meter('', _ratio(st['disk'], st['maxdisk']), '${_bytes(st['disk'])} / ${_bytes(st['maxdisk'])}'),
                        ]),
                      ),
                  ],
                ),
            ],
          ]),
        );
      },
    );
  }
}

class _GuestTile extends StatelessWidget {
  final Map<String, dynamic> host;
  final Map<String, dynamic> guest;
  final VoidCallback onChanged;
  const _GuestTile({required this.host, required this.guest, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final g = guest;
    final running = g['status'] == 'running';
    final agent = g['agent'] as Map?;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(g['type'] == 'lxc' ? Icons.view_in_ar_rounded : Icons.computer_rounded,
          color: _statusColor(context, '${g['status']}')),
      title: Text('${g['vmid']} · ${g['name']}'),
      subtitle: Text([
        g['type'] == 'lxc' ? 'Container' : 'VM',
        '${g['node']}',
        if (running) 'CPU ${_pct(g['cpu'])} · RAM ${_bytes(g['mem'])}' else _statusLabel('${g['status']}'),
        if (g['lock'] != null) 'gesperrt (${g['lock']})',
        if (agent != null) 'Rechner ${agent['hostname']}',
      ].join(' · ')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await PveGuestPage.open(context,
            hostId: host['host_id'] as int, node: '${g['node']}', type: '${g['type']}', vmid: g['vmid'] as int);
        onChanged();
      },
    );
  }
}

// ===========================================================================
// Ein Gast
// ===========================================================================
class PveGuestPage extends StatefulWidget {
  final int hostId;
  final String node;
  final String type;
  final int vmid;
  const PveGuestPage({super.key, required this.hostId, required this.node, required this.type, required this.vmid});

  static Future<void> open(BuildContext context,
          {required int hostId, required String node, required String type, required int vmid}) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PveGuestPage(hostId: hostId, node: node, type: type, vmid: vmid)));

  @override
  State<PveGuestPage> createState() => _PveGuestPageState();
}

class _PveGuestPageState extends State<PveGuestPage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  late String _node = widget.node;

  /// Mehrere Snapshots auswählen (ab Server 0.32.0, „snapshot-bulk-delete“).
  bool _snapSelect = false;
  final Set<String> _snapSel = {};

  String get _base => '/api/pve/manage/${widget.hostId}/guests/$_node/${widget.type}/${widget.vmid}';
  bool get _isVm => widget.type == 'qemu';

  Future<void> _task(String title, Future<Map<String, dynamic>> Function() start) async {
    await runPveTask(context, hostId: widget.hostId, title: title, start: start);
    _key.currentState?.reload();
  }

  Future<void> _power(String action, String title, {String word = ''}) async {
    if (word.isNotEmpty) {
      final text = switch (action) {
        'stop' => 'Hart ausschalten wie Stecker ziehen – ungespeicherte Daten im Gast gehen verloren.',
        'reset' => 'Hart zurücksetzen wie die Reset-Taste – ungespeicherte Daten gehen verloren.',
        _ => '',
      };
      if (!await confirmWord(context, '$title?', text, word) || !mounted) return;
    }
    await _task(title, () => context.session.api!.postJson('$_base/power', {'action': action, 'confirm': word}));
  }

  // ---- Snapshots ------------------------------------------------------------
  Future<void> _snapshotCreate(Map d) async {
    final name = TextEditingController(text: 'app_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}');
    final desc = TextEditingController();
    var vmstate = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Snapshot anlegen'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(controller: desc, decoration: const InputDecoration(labelText: 'Beschreibung (optional)')),
            if (_isVm && d['status'] == 'running')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mit Arbeitsspeicher'),
                subtitle: const Text('Zurückrollen setzt die laufende VM fort'),
                value: vmstate,
                onChanged: (v) => set(() => vmstate = v),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Anlegen')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _task('Snapshot „${name.text.trim()}“',
        () => context.session.api!.postJson('$_base/snapshots',
            {'name': name.text.trim(), 'description': desc.text.trim(), 'vmstate': vmstate}));
  }

  Future<void> _snapshotRollback(Map s) async {
    var start = false;
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Auf „${s['name']}“ zurückrollen?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Alles seit ${_epoch(s['snaptime'])} geht im Gast verloren.'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Danach starten'),
              value: start,
              onChanged: (v) => set(() => start = v),
            ),
            TextField(
              controller: ctrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Zur Bestätigung ROLLBACK eingeben', isDense: true),
              onChanged: (_) => set(() {}),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _red),
              onPressed: ctrl.text.trim().toUpperCase() == 'ROLLBACK' ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Zurückrollen'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _task('Zurückrollen auf „${s['name']}“',
        () => context.session.api!
            .postJson('$_base/snapshots/${s['name']}/rollback', {'confirm': 'ROLLBACK', 'start': start}));
  }

  Future<void> _snapshotDelete(Map s) async {
    if (!await confirmDialog(context, 'Snapshot „${s['name']}“ löschen?', 'Der Snapshot wird auf Proxmox entfernt.',
            action: 'Löschen', danger: true) ||
        !mounted) {
      return;
    }
    await _task('Snapshot „${s['name']}“ löschen', () => context.session.api!.delete('$_base/snapshots/${s['name']}'));
  }

  Future<void> _snapshotsDelete() async {
    final names = _snapSel.toList();
    if (names.isEmpty) return;
    if (!await confirmDialog(
            context,
            '${names.length} Snapshot${names.length == 1 ? '' : 's'} löschen?',
            'Die Snapshots werden auf Proxmox entfernt – einer nach dem anderen, '
                'denn Proxmox sperrt den Gast während jedes Löschens.\n\n${names.join('\n')}',
            action: 'Löschen',
            danger: true) ||
        !mounted) {
      return;
    }
    Map<String, dynamic> r;
    try {
      r = await context.session.api!.postJson('$_base/snapshots/delete', {'names': names});
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    setState(() {
      _snapSel.clear();
      _snapSelect = false;
    });
    final job = (r['job'] as Map).cast<String, dynamic>();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SnapshotJobDialog(hostId: widget.hostId, job: job),
    );
    _key.currentState?.reload();
  }

  // ---- Sicherungen ----------------------------------------------------------
  Future<void> _backupNow(Map d) async {
    final storages = ((d['backup_storages'] as List?) ?? const []).map((e) => '$e').toList();
    var storage = storages.contains(d['default_storage']) ? '${d['default_storage']}' : (storages.isEmpty ? '' : storages.first);
    var mode = 'snapshot';
    var compress = 'zstd';
    var protect = false;
    final notes = TextEditingController(text: '{{guestname}} – aus der App');
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Jetzt sichern (vzdump)', style: ctx.tt.titleMedium),
              const SizedBox(height: 12),
              if (storages.isEmpty)
                Text('Auf ${d['node']} ist kein Speicher für Sicherungen eingerichtet.', style: TextStyle(color: ctx.cs.error))
              else
                DropdownButtonFormField<String>(
                  initialValue: storage,
                  decoration: const InputDecoration(labelText: 'Speicher'),
                  items: [for (final s in storages) DropdownMenuItem(value: s, child: Text(s))],
                  onChanged: (v) => set(() => storage = v ?? storage),
                ),
              const SizedBox(height: 12),
              const Text('Modus'),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'snapshot', label: Text('Snapshot')),
                  ButtonSegment(value: 'suspend', label: Text('Pause')),
                  ButtonSegment(value: 'stop', label: Text('Stopp')),
                ],
                selected: {mode},
                onSelectionChanged: (v) => set(() => mode = v.first),
              ),
              const SizedBox(height: 4),
              Text(
                  switch (mode) {
                    'snapshot' => 'Gast läuft weiter (empfohlen).',
                    'suspend' => 'Gast wird kurz angehalten.',
                    _ => 'Gast wird heruntergefahren und danach wieder gestartet – am sichersten.',
                  },
                  style: TextStyle(fontSize: 12, color: ctx.cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: compress,
                decoration: const InputDecoration(labelText: 'Kompression'),
                items: const [
                  DropdownMenuItem(value: 'zstd', child: Text('ZSTD (schnell und gut)')),
                  DropdownMenuItem(value: 'lzo', child: Text('LZO (am schnellsten)')),
                  DropdownMenuItem(value: 'gzip', child: Text('GZIP (gut)')),
                  DropdownMenuItem(value: '0', child: Text('keine')),
                ],
                onChanged: (v) => set(() => compress = v ?? compress),
              ),
              TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notiz')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Geschützt'),
                subtitle: const Text('Wird von der Aufbewahrung nicht gelöscht'),
                value: protect,
                onChanged: (v) => set(() => protect = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: storages.isEmpty ? null : () => Navigator.pop(ctx, true), child: const Text('Sichern')),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _task(
        'Sicherung ${widget.vmid}',
        () => context.session.api!.postJson('$_base/backup',
            {'storage': storage, 'mode': mode, 'compress': compress, 'notes': notes.text, 'protected': protect}));
  }

  Future<void> _restore(Map d, Map b) async {
    var overwrite = false;
    var start = false;
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final ready = !overwrite || ctrl.text.trim().toUpperCase() == 'RESTORE';
        return AlertDialog(
          title: const Text('Sicherung wiederherstellen'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${b['volid']}\nvom ${_epoch(b['ctime'])}', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              RadioGroup<bool>(
                groupValue: overwrite,
                onChanged: (v) => set(() => overwrite = v ?? false),
                child: const Column(children: [
                  RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: false,
                      title: Text('Als neuen Gast'),
                      subtitle: Text('Nächste freie VM-ID, neue MAC-Adressen')),
                  RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: true,
                      title: Text('Diesen Gast ersetzen'),
                      subtitle: Text('Überschreibt den Gast samt Platten – er muss aus sein')),
                ]),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Danach starten'),
                value: start,
                onChanged: (v) => set(() => start = v),
              ),
              if (overwrite)
                TextField(
                  controller: ctrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Zur Bestätigung RESTORE eingeben', isDense: true),
                  onChanged: (_) => set(() {}),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(
              style: overwrite ? FilledButton.styleFrom(backgroundColor: _red) : null,
              onPressed: ready ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Wiederherstellen'),
            ),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    final body = {
      'node': _node,
      'type': widget.type,
      'volid': b['volid'],
      'start': start,
      'unique': !overwrite,
      if (overwrite) ...{'vmid': widget.vmid, 'overwrite': true, 'confirm': 'RESTORE'},
    };
    await _task('Wiederherstellen',
        () => context.session.api!.postJson('/api/pve/manage/${widget.hostId}/restore', body));
  }

  Future<void> _backupDelete(Map b) async {
    if (!await confirmWord(context, 'Sicherung löschen?', '${b['volid']}\nvom ${_epoch(b['ctime'])}', 'DELETE') ||
        !mounted) {
      return;
    }
    await _task(
        'Sicherung löschen',
        () => context.session.api!.postJson('/api/pve/manage/${widget.hostId}/backups/delete',
            {'node': _node, 'volid': b['volid'], 'confirm': 'DELETE'}));
  }

  // ---- Hardware -------------------------------------------------------------
  Future<void> _editConfig(Map d) async {
    final cfg = ((d['config'] as Map?) ?? const {}).cast<String, dynamic>();
    final nameKey = _isVm ? 'name' : 'hostname';
    final fields = <String, TextEditingController>{
      nameKey: TextEditingController(text: '${cfg[nameKey] ?? d['name'] ?? ''}'),
      'cores': TextEditingController(text: '${cfg['cores'] ?? 1}'),
      if (_isVm) 'sockets': TextEditingController(text: '${cfg['sockets'] ?? 1}'),
      'memory': TextEditingController(text: '${cfg['memory'] ?? 512}'),
      if (_isVm) 'balloon': TextEditingController(text: '${cfg['balloon'] ?? ''}'),
      if (!_isVm) 'swap': TextEditingController(text: '${cfg['swap'] ?? 0}'),
      'tags': TextEditingController(text: ((cfg['tags'] as List?) ?? const []).join(', ')),
      'startup': TextEditingController(text: '${cfg['startup'] ?? ''}'),
      'description': TextEditingController(text: '${cfg['description'] ?? ''}'),
    };
    final initial = {for (final e in fields.entries) e.key: e.value.text};
    var onboot = cfg['onboot'] == true, protection = cfg['protection'] == true, agent = cfg['agent'] == true;
    const labels = {
      'name': 'Name',
      'hostname': 'Hostname',
      'cores': 'CPU-Kerne',
      'sockets': 'Sockel',
      'memory': 'Arbeitsspeicher (MiB)',
      'balloon': 'Ballooning-Minimum (MiB, 0 = aus, leer = wie RAM)',
      'swap': 'Swap (MiB)',
      'tags': 'Tags (mit Komma getrennt)',
      'startup': 'Start-Reihenfolge (z. B. order=1,up=30)',
      'description': 'Notiz',
    };
    const numeric = {'cores', 'sockets', 'memory', 'balloon', 'swap'};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Hardware & Optionen', style: ctx.tt.titleMedium),
                if (d['status'] == 'running')
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Manches greift erst nach einem Neustart des Gastes.',
                        style: TextStyle(fontSize: 12, color: ctx.cs.onSurfaceVariant)),
                  ),
                for (final e in fields.entries)
                  TextField(
                    controller: e.value,
                    keyboardType: numeric.contains(e.key) ? TextInputType.number : TextInputType.text,
                    maxLines: e.key == 'description' ? 4 : 1,
                    minLines: 1,
                    decoration: InputDecoration(labelText: labels[e.key]),
                  ),
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Beim Booten des Knotens starten'),
                    value: onboot,
                    onChanged: (v) => set(() => onboot = v)),
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Schutz'),
                    subtitle: const Text('Verhindert Löschen und Ändern der Platten'),
                    value: protection,
                    onChanged: (v) => set(() => protection = v)),
                if (_isVm)
                  SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('QEMU-Gastagent'),
                      value: agent,
                      onChanged: (v) => set(() => agent = v)),
                const SizedBox(height: 8),
                SizedBox(
                    width: double.infinity,
                    child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Speichern'))),
              ]),
            ),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final changes = <String, Object?>{};
    for (final e in fields.entries) {
      final v = e.value.text.trim();
      if (v == initial[e.key]!.trim()) continue;
      if (e.key == 'tags') {
        changes['tags'] = v.split(RegExp(r'[,;\s]+')).where((t) => t.isNotEmpty).toList();
      } else if (numeric.contains(e.key)) {
        if (v.isEmpty && e.key == 'balloon') continue;
        changes[e.key] = int.tryParse(v) ?? v;
      } else {
        changes[e.key] = v;
      }
    }
    if (onboot != (cfg['onboot'] == true)) changes['onboot'] = onboot;
    if (protection != (cfg['protection'] == true)) changes['protection'] = protection;
    if (_isVm && agent != (cfg['agent'] == true)) changes['agent'] = agent;
    if (changes.isEmpty) {
      showInfo(context, 'Nichts geändert.');
      return;
    }
    await _task('Hardware ändern', () => context.session.api!.putJson('$_base/config', {'changes': changes}));
  }

  Future<void> _resize(Map disk) async {
    final ctrl = TextEditingController(text: '10');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${disk['key']} vergrößern'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Jetzt ${disk['size']}. Verkleinern geht nicht. Das Dateisystem im Gast muss danach '
              '${_isVm ? 'meist selbst erweitert werden' : 'nicht angepasst werden'}.'),
          TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Um so viel vergrößern', suffixText: 'GiB'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Vergrößern')),
        ],
      ),
    );
    final n = int.tryParse(ctrl.text.trim());
    if (ok != true || !mounted) return;
    if (n == null || n <= 0) {
      showInfo(context, 'Bitte eine Zahl größer 0 angeben.');
      return;
    }
    await _task('${disk['key']} um $n GiB vergrößern',
        () => context.session.api!.postJson('$_base/resize', {'disk': disk['key'], 'size': '+${n}G'}));
  }

  // ---- Migrieren, Klonen, Löschen -----------------------------------------
  Future<void> _migrate(Map d) async {
    final targets = ((d['nodes'] as List?) ?? const []).map((e) => '$e').where((n) => n != _node).toList();
    if (targets.isEmpty) {
      showInfo(context, 'Kein anderer Knoten online.');
      return;
    }
    var target = targets.first;
    var online = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('${widget.vmid} migrieren'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              initialValue: target,
              decoration: const InputDecoration(labelText: 'Ziel-Knoten'),
              items: [for (final n in targets) DropdownMenuItem(value: n, child: Text(n))],
              onChanged: (v) => set(() => target = v ?? target),
            ),
            if (d['status'] == 'running')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_isVm ? 'Online (Live-Migration)' : 'Mit Neustart'),
                subtitle: Text(_isVm ? 'VM läuft während der Migration weiter' : 'Container wird gestoppt und am Ziel gestartet'),
                value: online,
                onChanged: (v) => set(() => online = v),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Migrieren')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final moved = await runPveTask(context,
        hostId: widget.hostId,
        title: 'Migration nach $target',
        start: () => context.session.api!.postJson('$_base/migrate', {'target': target, 'online': online}));
    if (moved && mounted) setState(() => _node = target);
    _key.currentState?.reload();
  }

  Future<void> _clone(Map d) async {
    final name = TextEditingController(text: '${d['name']}-kopie');
    var full = true;
    final targets = ((d['nodes'] as List?) ?? const []).map((e) => '$e').toList();
    var target = _node;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('${widget.vmid} klonen'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name des Klons')),
            if (targets.length > 1)
              DropdownButtonFormField<String>(
                initialValue: targets.contains(target) ? target : targets.first,
                decoration: const InputDecoration(labelText: 'Ziel-Knoten'),
                items: [for (final n in targets) DropdownMenuItem(value: n, child: Text(n))],
                onChanged: (v) => set(() => target = v ?? target),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Vollständige Kopie'),
              subtitle: const Text('Aus = verknüpfter Klon (nur von Vorlagen)'),
              value: full,
              onChanged: (v) => set(() => full = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Klonen')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _task(
        'Klonen',
        () => context.session.api!.postJson('$_base/clone',
            {'name': name.text.trim(), 'full': full, if (target != _node) 'target': target}));
  }

  Future<void> _destroy(Map d) async {
    if (d['status'] == 'running') {
      showInfo(context, 'Erst stoppen, dann löschen.');
      return;
    }
    final ok = await confirmWord(
        context,
        '${widget.vmid} ${d['name']} löschen?',
        'Der Gast wird samt Platten auf Proxmox gelöscht und aus Sicherungsaufträgen, Replikation und HA entfernt. '
            'Sicherungen bleiben erhalten.',
        '${widget.vmid}');
    if (!ok || !mounted) return;
    final done = await runPveTask(context,
        hostId: widget.hostId,
        title: '${widget.vmid} löschen',
        start: () => context.session.api!.postJson('$_base/destroy', {'confirm': '${widget.vmid}', 'purge': true}));
    if (done && mounted) Navigator.of(context).pop();
  }

  Future<void> _installAgent(Map d) => installAgentInLxc(context,
      hostId: widget.hostId, node: _node, vmid: widget.vmid, name: '${d['name']}');

  // ---- Aufbau ---------------------------------------------------------------
  List<Widget> _powerButtons(Map d) {
    final st = '${d['status']}';
    final paused = d['qmpstatus'] == 'paused' || d['qmpstatus'] == 'suspended';
    Widget b(String label, IconData icon, VoidCallback onTap, {bool danger = false}) => ActionChip(
          avatar: Icon(icon, size: 18, color: danger ? _red : null),
          label: Text(label),
          onPressed: onTap,
        );
    if (st != 'running') {
      return [b('Starten', Icons.play_arrow_rounded, () => _power('start', 'Starten'))];
    }
    return [
      if (paused) b('Fortsetzen', Icons.play_arrow_rounded, () => _power('resume', 'Fortsetzen')),
      b('Herunterfahren', Icons.power_settings_new_rounded, () => _power('shutdown', 'Herunterfahren')),
      b('Neustart', Icons.restart_alt_rounded, () => _power('reboot', 'Neustart')),
      if (!paused) b('Pausieren', Icons.pause_rounded, () => _power('suspend', 'Pausieren')),
      b('Stopp', Icons.stop_rounded, () => _power('stop', 'Hart stoppen', word: 'STOP'), danger: true),
      if (_isVm) b('Reset', Icons.bolt_rounded, () => _power('reset', 'Reset', word: 'RESET'), danger: true),
      b(_isVm ? 'Serielle Konsole' : 'Konsole', Icons.terminal_rounded,
          () => PveConsolePage.open(context,
              hostId: widget.hostId, node: _node, kind: widget.type, vmid: widget.vmid, title: '${widget.vmid} ${d['name']}')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    final bulk = context.session.hasCapability('snapshot-bulk-delete');
    return AsyncView<Map<String, dynamic>>(
      key: _key,
      load: () => context.session.api!.getJson(_base),
      builder: (context, d, reload) {
        final cs = context.cs;
        final cfg = ((d['config'] as Map?) ?? const {}).cast<String, dynamic>();
        final snaps = ((d['snapshots'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final backups = ((d['backups'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final tasks = ((d['tasks'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final disks = ((cfg['disks'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final nets = ((cfg['nets'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final agent = d['agent'] as Map?;
        final running = d['status'] == 'running';
        return Scaffold(
          appBar: AppBar(
            title: Text('${widget.vmid} · ${d['name']}'),
            actions: [
              if (admin)
                PopupMenuButton<String>(
                  onSelected: (v) => switch (v) {
                    'edit' => _editConfig(d),
                    'migrate' => _migrate(d),
                    'clone' => _clone(d),
                    'agent' => _installAgent(d),
                    'destroy' => _destroy(d),
                    _ => null,
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Hardware & Optionen')),
                    if (((d['nodes'] as List?) ?? const []).length > 1)
                      const PopupMenuItem(value: 'migrate', child: Text('Migrieren')),
                    const PopupMenuItem(value: 'clone', child: Text('Klonen')),
                    if (!_isVm && running && agent == null)
                      const PopupMenuItem(value: 'agent', child: Text('RIMPERIO-Agent installieren')),
                    const PopupMenuItem(value: 'destroy', child: Text('Löschen', style: TextStyle(color: _red))),
                  ],
                ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(_isVm ? Icons.computer_rounded : Icons.view_in_ar_rounded,
                          color: _statusColor(context, '${d['status']}')),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${_isVm ? 'VM' : 'Container'} auf ${d['node']} · ${d['host']}',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      Pill(d['qmpstatus'] == 'paused' ? 'pausiert' : _statusLabel('${d['status']}'),
                          color: _statusColor(context, d['qmpstatus'] == 'paused' ? 'paused' : '${d['status']}')),
                    ]),
                    if (d['lock'] != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Pill('gesperrt: ${d['lock']}', color: _amber, icon: Icons.lock_outline)),
                    if (running) ...[
                      const SizedBox(height: 8),
                      _Meter('CPU', _ratio(d['cpu'], 1), '${_pct(d['cpu'])} von ${(d['cpus'] as num?)?.toInt() ?? '–'}'),
                      _Meter('RAM', _ratio(d['mem'], d['maxmem']), '${_bytes(d['mem'])} / ${_bytes(d['maxmem'])}'),
                      if (!_isVm)
                        _Meter('Platte', _ratio(d['disk'], d['maxdisk']), '${_bytes(d['disk'])} / ${_bytes(d['maxdisk'])}'),
                      const SizedBox(height: 4),
                      Text('läuft seit ${_uptime(d['uptime'])} · Netz ↓ ${_bytes(d['netin'])} ↑ ${_bytes(d['netout'])}',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ],
                    if (((d['ips'] as List?) ?? const []).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: SelectableText('IP: ${(d['ips'] as List).join(', ')}', style: const TextStyle(fontSize: 13)),
                      ),
                    if (agent != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: Text('Rechner ${agent['hostname']} öffnen'),
                          onPressed: () => DevicePage.open(context, '${agent['agent_uid']}', host: '${agent['hostname']}'),
                        ),
                      ),
                    if (admin) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: _powerButtons(d)),
                    ],
                  ]),
                ),
              ),

              // ---- Hardware
              SectionHeader('Hardware',
                  trailing: admin ? TextButton(onPressed: () => _editConfig(d), child: const Text('Ändern')) : null),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    _kv(context, 'CPU', '${cfg['cores'] ?? 1} Kern(e)${_isVm ? ' × ${cfg['sockets'] ?? 1} Sockel' : ''}'
                        '${cfg['cpu'] != null ? ' · ${cfg['cpu']}' : ''}'),
                    _kv(context, 'RAM', '${cfg['memory'] ?? '–'} MiB'
                        '${_isVm && cfg['balloon'] != null ? ' (Ballooning ab ${cfg['balloon']} MiB)' : ''}'
                        '${!_isVm ? ' · Swap ${cfg['swap'] ?? 0} MiB' : ''}'),
                    if (cfg['ostype'] != null) _kv(context, 'Betriebssystem', '${cfg['ostype']}'),
                    _kv(context, 'Autostart', cfg['onboot'] == true ? 'ja${cfg['startup'] != null ? ' (${cfg['startup']})' : ''}' : 'nein'),
                    _kv(context, 'Schutz', cfg['protection'] == true ? 'an' : 'aus'),
                    if (_isVm) _kv(context, 'Gastagent', cfg['agent'] == true ? 'an' : 'aus'),
                    if (((cfg['tags'] as List?) ?? const []).isNotEmpty)
                      _kv(context, 'Tags', (cfg['tags'] as List).join(', ')),
                    if ('${cfg['description'] ?? ''}'.trim().isNotEmpty) _kv(context, 'Notiz', '${cfg['description']}'.trim()),
                  ]),
                ),
              ),
              if (disks.isNotEmpty) ...[
                const SectionHeader('Laufwerke'),
                for (final disk in disks)
                  ListTile(
                    dense: true,
                    leading: Icon(disk['cdrom'] == true ? Icons.album_outlined : Icons.storage_rounded),
                    title: Text('${disk['key']}${'${disk['size']}'.isNotEmpty ? ' · ${disk['size']}' : ''}'),
                    subtitle: Text('${disk['value']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: admin && disk['resizable'] == true
                        ? IconButton(
                            tooltip: 'Vergrößern', icon: const Icon(Icons.open_in_full_rounded), onPressed: () => _resize(disk))
                        : null,
                  ),
              ],
              if (nets.isNotEmpty) ...[
                const SectionHeader('Netzwerk'),
                for (final n in nets)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.lan_outlined),
                    title: Text('${n['key']} · ${n['bridge']}${'${n['ip']}'.isNotEmpty ? ' · ${n['ip']}' : ''}'),
                    subtitle: Text('${n['mac']}'),
                  ),
              ],

              // ---- Snapshots
              SectionHeader('Snapshots',
                  trailing: !admin
                      ? null
                      : _snapSelect
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              TextButton(
                                  onPressed: () => setState(() {
                                        _snapSelect = false;
                                        _snapSel.clear();
                                      }),
                                  child: const Text('Abbrechen')),
                              TextButton.icon(
                                style: TextButton.styleFrom(foregroundColor: _red),
                                onPressed: _snapSel.isEmpty ? null : _snapshotsDelete,
                                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                                label: Text('${_snapSel.length} löschen'),
                              ),
                            ])
                          : Row(mainAxisSize: MainAxisSize.min, children: [
                              if (snaps.length > 1 && bulk)
                                TextButton.icon(
                                    onPressed: () => setState(() => _snapSelect = true),
                                    icon: const Icon(Icons.checklist_rounded, size: 18),
                                    label: const Text('Auswählen')),
                              TextButton.icon(
                                  onPressed: () => _snapshotCreate(d),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Anlegen')),
                            ])),
              if (snaps.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Keine Snapshots.')),
              if (_snapSelect && snaps.isNotEmpty)
                CheckboxListTile(
                  dense: true,
                  title: const Text('Alle auswählen'),
                  value: snaps.every((s) => _snapSel.contains('${s['name']}')),
                  onChanged: (v) => setState(() =>
                      v == true ? _snapSel.addAll(snaps.map((s) => '${s['name']}')) : _snapSel.clear()),
                ),
              for (final s in snaps)
                ListTile(
                  dense: true,
                  onTap: _snapSelect
                      ? () => setState(() => _snapSel.contains('${s['name']}')
                          ? _snapSel.remove('${s['name']}')
                          : _snapSel.add('${s['name']}'))
                      : null,
                  onLongPress: admin && bulk && !_snapSelect
                      ? () => setState(() {
                            _snapSelect = true;
                            _snapSel.add('${s['name']}');
                          })
                      : null,
                  leading: _snapSelect
                      ? Checkbox(
                          value: _snapSel.contains('${s['name']}'),
                          onChanged: (v) => setState(() =>
                              v == true ? _snapSel.add('${s['name']}') : _snapSel.remove('${s['name']}')))
                      : Icon(Icons.photo_camera_outlined, color: s['vmstate'] == true ? cs.primary : null),
                  title: Text('${s['name']}'),
                  subtitle: Text([
                    _epoch(s['snaptime']),
                    if (s['vmstate'] == true) 'mit RAM',
                    if ('${s['description']}'.isNotEmpty) '${s['description']}',
                  ].join(' · ')),
                  trailing: admin && !_snapSelect
                      ? PopupMenuButton<String>(
                          onSelected: (v) => v == 'rollback' ? _snapshotRollback(s) : _snapshotDelete(s),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rollback', child: Text('Zurückrollen')),
                            PopupMenuItem(value: 'delete', child: Text('Löschen')),
                          ],
                        )
                      : null,
                ),

              // ---- Sicherungen
              SectionHeader('Sicherungen',
                  trailing: admin
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          if (context.session.hasCapability('pve-offsite-backup'))
                            TextButton.icon(
                                onPressed: () => PveOffsitePage.open(context,
                                    hostId: widget.hostId,
                                    node: _node,
                                    type: widget.type,
                                    vmid: widget.vmid,
                                    name: '${d['name'] ?? ''}'),
                                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                                label: const Text('Cloud')),
                          TextButton.icon(
                              onPressed: () => _backupNow(d),
                              icon: const Icon(Icons.backup_outlined, size: 18),
                              label: const Text('Jetzt')),
                        ])
                      : null),
              if (backups.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Keine Sicherungen gefunden.')),
              for (final b in backups)
                ListTile(
                  dense: true,
                  leading: Icon(b['protected'] == true ? Icons.verified_user_outlined : Icons.inventory_2_outlined),
                  title: Text('${_epoch(b['ctime'])} · ${_bytes(b['size'])}'),
                  subtitle: Text([
                    '${b['storage']}',
                    if ('${b['notes']}'.isNotEmpty) '${b['notes']}',
                  ].join(' · ')),
                  trailing: admin
                      ? PopupMenuButton<String>(
                          onSelected: (v) => v == 'restore' ? _restore(d, b) : _backupDelete(b),
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'restore', child: Text('Wiederherstellen')),
                            if (b['protected'] != true) const PopupMenuItem(value: 'delete', child: Text('Löschen')),
                          ],
                        )
                      : null,
                ),

              // ---- Tasks
              if (tasks.isNotEmpty) ...[
                const SectionHeader('Letzte Tasks'),
                for (final t in tasks.take(10)) _taskTile(context, widget.hostId, t),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// RIMPERIO-Agent per `pct exec` in einen Container bringen – ohne SSH.
Future<void> installAgentInLxc(BuildContext context,
    {required int hostId, required String node, required int vmid, required String name}) async {
  final ok = await confirmDialog(context, 'Agent in $vmid $name installieren?',
      'RIMPERIO öffnet die Shell von $node und installiert den Agent per pct exec im Container – ohne SSH. '
          'Braucht einen Proxmox-Zugang mit Shell-Recht (root@pam).',
      action: 'Installieren');
  if (!ok || !context.mounted) return;
  final api = context.session.api!;
  showInfo(context, 'Installation läuft (bis zu einigen Minuten) …');
  try {
    final token = await api.postJson('/api/agent-tokens', {
      'name': 'App: $name',
      'kind': 'enroll',
      'expires_in_hours': 24,
      'max_uses': 1,
      'note': 'Aus der App beim Einbinden eines Containers erzeugt.',
    });
    final r = await api.postJson('/api/pve/hosts/$hostId/lxc/$vmid/install-agent',
        {'node': node, 'secret': token['token'], 'site': 'Standard'},
        timeout: const Duration(minutes: 16));
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(r['ok'] == true ? 'Agent installiert' : 'Installation fehlgeschlagen'),
        content: SingleChildScrollView(
            child: SelectableText('${r['output'] ?? ''}'.split('\n').reversed.take(20).toList().reversed.join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// ===========================================================================
// Ein Knoten
// ===========================================================================
class PveNodePage extends StatefulWidget {
  final int hostId;
  final String node;
  const PveNodePage({super.key, required this.hostId, required this.node});

  static Future<void> open(BuildContext context, int hostId, String node) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PveNodePage(hostId: hostId, node: node)));

  @override
  State<PveNodePage> createState() => _PveNodePageState();
}

class _PveNodePageState extends State<PveNodePage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();

  String get _base => '/api/pve/manage/${widget.hostId}/nodes/${widget.node}';

  Future<void> _action(String action, String title, String text, {String word = ''}) async {
    final ok = word.isEmpty
        ? await confirmDialog(context, '$title?', text, action: title)
        : await confirmWord(context, '$title?', text, word);
    if (!ok || !mounted) return;
    await runPveTask(context,
        hostId: widget.hostId,
        title: '${widget.node}: $title',
        start: () => context.session.api!.postJson('$_base/action', {'action': action, 'confirm': word}));
    _key.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.node),
        actions: [
          if (admin)
            IconButton(
              tooltip: 'Shell',
              icon: const Icon(Icons.terminal_rounded),
              onPressed: () => PveConsolePage.open(context,
                  hostId: widget.hostId, node: widget.node, kind: 'node', title: 'Shell ${widget.node}'),
            ),
          if (admin)
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'startall' => _action('startall', 'Alle Gäste starten',
                    'Startet alle Gäste auf ${widget.node}, die beim Booten starten sollen (Autostart).'),
                'stopall' => _action('stopall', 'Alle Gäste stoppen',
                    'Fährt alle Gäste auf ${widget.node} herunter.', word: 'STOPALL'),
                'reboot' => _action('reboot', 'Knoten neu starten',
                    'Gäste werden je nach ihrer Einstellung heruntergefahren bzw. migriert.', word: 'REBOOT'),
                'shutdown' => _action('shutdown', 'Knoten herunterfahren',
                    'Der Knoten geht aus und lässt sich danach nur am Gerät selbst (oder per IPMI/Wake-on-LAN) wieder einschalten.',
                    word: 'SHUTDOWN'),
                _ => null,
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'startall', child: Text('Alle Gäste starten')),
                PopupMenuItem(value: 'stopall', child: Text('Alle Gäste stoppen')),
                PopupMenuItem(value: 'reboot', child: Text('Neu starten')),
                PopupMenuItem(value: 'shutdown', child: Text('Herunterfahren', style: TextStyle(color: _red))),
              ],
            ),
        ],
      ),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: () => context.session.api!.getJson(_base),
        builder: (context, d, reload) {
          final storages = ((d['storages'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final services = ((d['services'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final tasks = ((d['tasks'] as List?) ?? const []).cast<Map<String, dynamic>>();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _Meter('CPU', _ratio(d['cpu'], 1), '${_pct(d['cpu'])} · IO ${_pct(d['wait'])}'),
                    _Meter('RAM', _ratio(d['mem'], d['maxmem']), '${_bytes(d['mem'])} / ${_bytes(d['maxmem'])}'),
                    _Meter('Swap', _ratio(d['swap'], d['maxswap']), '${_bytes(d['swap'])} / ${_bytes(d['maxswap'])}'),
                    _Meter('Root', _ratio(d['rootfs'], d['maxrootfs']), '${_bytes(d['rootfs'])} / ${_bytes(d['maxrootfs'])}'),
                    const SizedBox(height: 8),
                    _kv(context, 'Prozessor', '${d['cpu_model']} (${d['cpus']} Threads, ${d['sockets']} Sockel)'),
                    _kv(context, 'Last', ((d['loadavg'] as List?) ?? const []).join(' · ')),
                    _kv(context, 'Laufzeit', _uptime(d['uptime'])),
                    _kv(context, 'Proxmox', '${d['pveversion']}'),
                    _kv(context, 'Kernel', '${d['kernel']}'),
                  ]),
                ),
              ),
              if (storages.isNotEmpty) ...[
                const SectionHeader('Speicher'),
                for (final s in storages)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(
                          child: Text('${s['storage']} · ${s['type']}${s['shared'] == true ? ' · gemeinsam' : ''}',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        if (s['active'] != true) const Pill('inaktiv', color: _amber),
                      ]),
                      _Meter('', _ratio(s['used'], s['total']), '${_bytes(s['used'])} / ${_bytes(s['total'])}'),
                      Text(((s['content'] as List?) ?? const []).join(', '),
                          style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant)),
                    ]),
                  ),
              ],
              if (services.isNotEmpty) ...[
                const SectionHeader('Dienste'),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final s in services)
                    Pill('${s['name']}',
                        color: s['state'] == 'running' ? _green : (s['state'] == 'stopped' ? context.cs.outline : _amber)),
                ]),
              ],
              if (tasks.isNotEmpty) ...[
                const SectionHeader('Letzte Tasks'),
                for (final t in tasks.take(15)) _taskTile(context, widget.hostId, t),
              ],
            ]),
          );
        },
      ),
    );
  }
}

// ===========================================================================
// Proxmox-Hosts: verbinden, ändern, prüfen, entfernen
// ===========================================================================
class PveHostsTab extends StatefulWidget {
  const PveHostsTab({super.key});
  @override
  State<PveHostsTab> createState() => _PveHostsTabState();
}

class _PveHostsTabState extends State<PveHostsTab> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();

  Future<void> _connect([Map<String, dynamic>? h]) async {
    final name = TextEditingController(text: '${h?['name'] ?? ''}');
    final url = TextEditingController(text: '${h?['url'] ?? ''}');
    final user = TextEditingController(text: 'root@pam');
    final pass = TextEditingController();
    final storage = TextEditingController(text: '${h?['default_storage'] ?? ''}');
    var verify = h?['verify_tls'] == true;
    var busy = false;
    String? error;
    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(h == null ? 'Proxmox verbinden' : '${h['name']} neu verbinden', style: ctx.tt.titleMedium),
                const SizedBox(height: 4),
                Text(
                    'Einmal mit Benutzer und Passwort anmelden: RIMPERIO legt sich einen API-Token an und speichert nur '
                    'diesen, nie das Passwort. Bei aktivem Zwei-Faktor den Token in der Weboberfläche von Hand eintragen.',
                    style: TextStyle(fontSize: 12, color: ctx.cs.onSurfaceVariant)),
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (optional)')),
                TextField(
                    controller: url,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Adresse', hintText: '10.0.0.5 oder pve.firma.local')),
                TextField(controller: user, decoration: const InputDecoration(labelText: 'Benutzer', hintText: 'root@pam')),
                TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Passwort')),
                TextField(
                    controller: storage,
                    decoration: const InputDecoration(labelText: 'Speicher für Sicherungen (optional)', hintText: 'local')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Zertifikat prüfen'),
                  subtitle: const Text('Aus bei selbst signiertem Zertifikat (Standard bei Proxmox)'),
                  value: verify,
                  onChanged: (v) => set(() => verify = v),
                ),
                if (error != null) Text(error!, style: TextStyle(color: ctx.cs.error)),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy
                        ? null
                        : () async {
                            set(() {
                              busy = true;
                              error = null;
                            });
                            try {
                              final r = await context.session.api!.postJson(
                                  '/api/patching/pve/hosts/connect',
                                  {
                                    if (h != null) 'host_id': h['id'],
                                    'name': name.text.trim(),
                                    'url': url.text.trim(),
                                    'username': user.text.trim(),
                                    'password': pass.text,
                                    'verify_tls': verify,
                                    'enabled': true,
                                    'default_storage': storage.text.trim(),
                                  },
                                  timeout: const Duration(seconds: 90));
                              if (ctx.mounted) Navigator.pop(ctx, r);
                            } catch (e) {
                              set(() {
                                busy = false;
                                error = e is ApiException ? e.message : '$e';
                              });
                            }
                          },
                    child: Text(busy ? 'Verbinde …' : 'Verbinden'),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    if (saved == null || !mounted) return;
    showInfo(context, '${saved['message'] ?? 'Verbunden.'}');
    _key.currentState?.reload();
  }

  Future<void> _edit(Map<String, dynamic> h) async {
    final name = TextEditingController(text: '${h['name']}');
    final storage = TextEditingController(text: '${h['default_storage'] ?? ''}');
    var enabled = h['enabled'] != false;
    var verify = h['verify_tls'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('${h['name']} ändern'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(controller: storage, decoration: const InputDecoration(labelText: 'Speicher für Sicherungen')),
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Eingeschaltet'),
                value: enabled,
                onChanged: (v) => set(() => enabled = v)),
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Zertifikat prüfen'),
                value: verify,
                onChanged: (v) => set(() => verify = v)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Speichern')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.session.api!.putJson('/api/patching/pve/hosts/${h['id']}', {
        'name': name.text.trim(),
        'url': h['url'],
        'auth_type': h['auth_type'] ?? 'token',
        'token_id': h['token_id'] ?? '',
        'username': h['username'] ?? '',
        'secret': '',
        'verify_tls': verify,
        'enabled': enabled,
        'default_storage': storage.text.trim(),
      });
      if (mounted) showInfo(context, 'Gespeichert.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
    _key.currentState?.reload();
  }

  Future<void> _call(String what, Future<Map<String, dynamic>> Function() run, String Function(Map) msg) async {
    try {
      final r = await run();
      if (mounted) showInfo(context, msg(r));
    } catch (e) {
      if (mounted) showError(context, e);
    }
    _key.currentState?.reload();
  }

  Future<void> _delete(Map<String, dynamic> h) async {
    final ok = await confirmDialog(context, '${h['name']} entfernen?',
        'RIMPERIO vergisst den Host samt Zuordnungen. Auf Proxmox selbst ändert sich nichts.',
        action: 'Entfernen', danger: true);
    if (!ok || !mounted) return;
    await _call('delete', () => context.session.api!.delete('/api/patching/pve/hosts/${h['id']}'), (_) => 'Entfernt.');
  }

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    final accessPve = systemAccessPve(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _connect(),
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Proxmox verbinden'),
      ),
      body: AsyncView<List<Map<String, dynamic>>>(
        key: _key,
        load: () async {
          final r = await api.getRaw('/api/patching/pve/hosts');
          return (r is List ? r : const []).cast<Map<String, dynamic>>();
        },
        builder: (context, hosts, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
            if (hosts.isEmpty)
              const EmptyState(
                  icon: Icons.dns_outlined,
                  title: 'Noch kein Proxmox verbunden',
                  text: 'Adresse, root@pam und Passwort genügen – RIMPERIO legt sich den API-Token selbst an.'),
            for (final h in hosts)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(Icons.dns_rounded,
                          color: h['enabled'] == false
                              ? context.cs.outline
                              : (h['last_error'] != null ? _red : _green)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${h['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${h['url']}', style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant)),
                        ]),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (v) => switch (v) {
                          'test' => _call('test', () => api.postJson('/api/patching/pve/hosts/${h['id']}/test', const {}),
                              (r) => '${r['message']}'),
                          'refresh' => _call(
                              'refresh',
                              () => api.postJson('/api/patching/pve/hosts/${h['id']}/refresh', const {}),
                              (r) => '${(r['guests'] as List?)?.length ?? 0} Gäste gelesen, ${r['matched'] ?? 0} neu zugeordnet.'),
                          'edit' => _edit(h),
                          'access' => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => SystemAccessPage(kind: 'pve', id: h['id'] as int, name: '${h['name']}'))),
                          'reconnect' => _connect(h),
                          'delete' => _delete(h),
                          _ => null,
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'test', child: Text('Verbindung prüfen')),
                          const PopupMenuItem(value: 'refresh', child: Text('Gäste einlesen & zuordnen')),
                          const PopupMenuItem(value: 'edit', child: Text('Ändern')),
                          if (accessPve) const PopupMenuItem(value: 'access', child: Text('Zugang (Tresor)')),
                          const PopupMenuItem(value: 'reconnect', child: Text('Neu anmelden')),
                          const PopupMenuItem(value: 'delete', child: Text('Entfernen', style: TextStyle(color: _red))),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      if (h['enabled'] == false) Pill('ausgeschaltet', color: context.cs.outline),
                      Pill(h['auth_type'] == 'token' ? 'Token ${h['token_id']}' : 'Benutzer ${h['username']}',
                          color: context.cs.primary),
                      if (h['secret_in_vault'] == true) const Pill('Login im Tresor', color: _green),
                      Pill('${((h['guests'] as List?) ?? const []).length} Gäste', color: context.cs.outline),
                      if ('${h['default_storage'] ?? ''}'.isNotEmpty)
                        Pill('Sicherung → ${h['default_storage']}', color: context.cs.outline),
                      if (h['last_ok_at'] != null) Pill('ok ${relativeTime(h['last_ok_at'] as String?)}', color: _green),
                    ]),
                    if (h['last_error'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Text('${h['last_error']}', style: TextStyle(color: context.cs.error, fontSize: 12)),
                      ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
