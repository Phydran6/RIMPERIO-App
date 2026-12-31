// ---------------------------------------------------------------------------
// Datei:        lib/screens/hypervisors_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Hypervisor-Überwachung (Proxmox VE, VMware, Hyper-V): Liste aller
//               Hypervisoren mit Knoten, Gästen und offenen Problemen; je
//               Hypervisor Probleme, Knoten (CPU, RAM, Laufzeit), alle Gäste
//               (Zustand, Auslastung, Takt-Signal, Replikation, Snapshots),
//               Speicher, ZFS-Pools, Platten, Replikation und Sicherungen;
//               VMware (Server ab 0.40.0, Fähigkeit "hypervisors-vmware"):
//               Wartungsmodus, Hardware-Sensoren, VMware Tools, Cluster
//               (HA/DRS), vCenter-Alarme, Lizenzen, Appliance-Zustand.
//               Server ab 0.36.0 (Fähigkeit "hypervisors"):
//                 GET  /api/hypervisors
//                 GET  /api/hypervisors/{key}
//                 POST /api/hypervisors/{key}/refresh   (Proxmox/VMware, Admin)
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'live_page.dart';
import 'system_access.dart';

const guestStateLabel = <String, String>{
  'running': 'läuft',
  'stopped': 'aus',
  'saved': 'gespeichert',
  'paused': 'angehalten',
  'starting': 'startet',
  'stopping': 'fährt herunter',
  'critical': 'Speicher weg',
  'unknown': 'unbekannt',
};

const heartbeatLabel = <String, String>{
  'ok': 'antwortet',
  'degraded': 'antwortet verzögert',
  'lost': 'reagiert nicht',
  'error': 'Fehler im Gast',
  'none': 'kein Kontakt',
};

const nodeStateLabel = <String, String>{
  'online': 'online',
  'offline': 'offline',
  'maintenance': 'Wartungsmodus',
  'standby': 'Standby',
  'disconnected': 'getrennt',
  'unknown': 'unbekannt',
};

const applianceLabel = <String, String>{
  'system': 'Gesamtzustand',
  'storage': 'Speicherplatz',
  'mem': 'Arbeitsspeicher',
  'swap': 'Auslagerung',
  'load': 'Last',
  'database-storage': 'Datenbank-Speicher',
  'applmgmt': 'Dienste',
  'software-packages': 'Updates',
};

/// VMware-Farbe (green/yellow/orange/red) für Sensoren, Alarme, Appliance.
Color vmwColor(BuildContext context, String? c) => switch (c) {
      'red' || 'orange' => context.cs.error,
      'yellow' => Colors.orange,
      'green' => Colors.green,
      _ => context.cs.outline,
    };

/// Hinweis zu den VMware Tools eines laufenden Gasts oder null.
String? toolsHint(Map<String, dynamic> g) {
  final t = (g['tools'] as Map?)?.cast<String, dynamic>();
  if (t == null || g['state'] != 'running') return null;
  final st = '${t['status'] ?? ''}';
  if (st == 'guestToolsNotInstalled' || st == 'toolsNotInstalled') return 'ohne VMware Tools';
  if (t['running'] != true) return 'VMware Tools aus';
  if (st == 'guestToolsTooOld' || st == 'guestToolsBlacklisted') return 'VMware Tools veraltet';
  if (st == 'guestToolsNeedUpgrade') return 'Tools-Update verfügbar';
  return null;
}

/// Bytes lesbar: 1536 → "1,5 KB", 64e9 → "59,6 GB".
String fmtBytes(num? v) {
  if (v == null) return '–';
  const units = [('TB', 1099511627776.0), ('GB', 1073741824.0), ('MB', 1048576.0), ('KB', 1024.0)];
  for (final (u, f) in units) {
    if (v.abs() >= f) {
      final x = v / f;
      return '${x.toStringAsFixed(x >= 100 ? 0 : 1).replaceAll('.', ',')} $u';
    }
  }
  return '${v.round()} B';
}

/// Anteil in Prozent (0–100) oder null ohne Gesamtgröße.
double? pctOf(num? used, num? total) {
  if (total == null || total <= 0) return null;
  return ((used ?? 0) * 100 / total).clamp(0, 100).toDouble();
}

/// Laufzeit kurz: 90061 → "1 T 1 h".
String fmtUptime(num? seconds) {
  if (seconds == null || seconds <= 0) return '–';
  final s = seconds.toInt();
  final d = s ~/ 86400, h = (s % 86400) ~/ 3600, m = (s % 3600) ~/ 60;
  return d > 0 ? '$d T $h h' : '$h h $m min';
}

Color guestColor(BuildContext context, String? state) => switch (state) {
      'running' => Colors.green,
      'paused' => Colors.orange,
      'critical' => context.cs.error,
      _ => context.cs.outline,
    };

Color loadColor(BuildContext context, double? p, {double warn = 85, double crit = 95}) {
  if (p == null) return context.cs.outline;
  if (p >= crit) return context.cs.error;
  if (p >= warn) return Colors.orange;
  return context.cs.primary;
}

/// Gäste für die Anzeige: ohne Vorlagen, Probleme zuerst, dann nach Namen.
List<Map<String, dynamic>> sortedGuests(List<Map<String, dynamic>> guests) {
  int rank(Map<String, dynamic> g) => switch (g['state']) {
        'critical' => 0,
        'paused' => 1,
        'running' when g['heartbeat'] == 'lost' || g['heartbeat'] == 'error' => 1,
        'running' => 2,
        _ => 3,
      };
  final list = guests.where((g) => g['template'] != true).toList();
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase());
  });
  return list;
}

class _Bar extends StatelessWidget {
  final String label;
  final double? pct;
  final String text;
  final Color color;
  const _Bar(this.label, this.pct, this.text, this.color);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 44, child: Text(label, style: TextStyle(color: context.cs.outline, fontSize: 12))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: (pct ?? 0) / 100, minHeight: 6, color: color),
            ),
          ),
          const SizedBox(width: 8),
          Text(text, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

class HypervisorsPage extends StatelessWidget {
  const HypervisorsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HypervisorsPage()));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Hypervisoren')),
      body: AsyncView<List<Map<String, dynamic>>>(
        load: () async => ((await api.getRaw('/api/hypervisors')) as List? ?? const [])
            .cast<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList(),
        builder: (context, items, reload) {
          if (items.isEmpty) {
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: const [
                EmptyState(
                  icon: Icons.dns_rounded,
                  title: 'Noch kein Hypervisor',
                  text: 'Proxmox: Host in der Weboberfläche unter Geräte → Proxmox verbinden. '
                      'Hyper-V: RIMPERIO-Agent (ab 0.36.0) auf dem Hyper-V-Host installieren.',
                ),
              ]),
            );
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              for (final h in items) _card(context, h),
            ]),
          );
        },
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> h) {
    final problems = (h['problems'] as num?)?.toInt() ?? 0;
    final nodes = (h['nodes'] as num?)?.toInt() ?? 0, online = (h['nodes_online'] as num?)?.toInt() ?? 0;
    final cpu = (h['cpu'] as num?)?.toDouble();
    final mem = pctOf(h['mem'] as num?, h['maxmem'] as num?);
    final bad = problems > 0 || h['error'] != null || online < nodes;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: h['pending'] == true
            ? null
            : () => HypervisorDetailPage.open(context, keyId: '${h['key']}', title: '${h['name']}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.circle, size: 10, color: bad ? context.cs.error : (h['stale'] == true ? context.cs.outline : Colors.green)),
              const SizedBox(width: 8),
              Expanded(child: Text('${h['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              Pill('${h['platform_label'] ?? h['platform']}', color: context.cs.primary),
            ]),
            const SizedBox(height: 6),
            Text(
              [
                if (h['cluster'] != null) 'Cluster ${h['cluster']}',
                'Knoten $online/$nodes',
                '${h['running'] ?? 0}/${h['guests'] ?? 0} Gäste laufen',
              ].join(' · '),
              style: TextStyle(color: context.cs.onSurfaceVariant),
            ),
            if (h['pending'] == true)
              Text('Wird gleich zum ersten Mal abgefragt …', style: TextStyle(color: context.cs.outline))
            else if (h['error'] != null)
              Text('${h['error']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.cs.error))
            else if (h['stale'] == true)
              Text('Stand veraltet (${relativeTime(h['collected_at'] as String?)})', style: const TextStyle(color: Colors.orange)),
            if (cpu != null) ...[
              const SizedBox(height: 8),
              _Bar('CPU', cpu, '${cpu.round()} %', loadColor(context, cpu, warn: 80)),
              _Bar('RAM', mem, '${fmtBytes(h['mem'] as num?)} / ${fmtBytes(h['maxmem'] as num?)}', loadColor(context, mem)),
            ],
            if (problems > 0) ...[
              const SizedBox(height: 8),
              Pill('$problems offene${problems == 1 ? 's Problem' : ' Probleme'}',
                  color: context.cs.error, icon: Icons.warning_amber_rounded),
            ],
          ]),
        ),
      ),
    );
  }
}

class HypervisorDetailPage extends StatefulWidget {
  final String keyId;
  final String title;
  const HypervisorDetailPage({super.key, required this.keyId, required this.title});

  static Future<void> open(BuildContext context, {required String keyId, required String title}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => HypervisorDetailPage(keyId: keyId, title: title)));

  @override
  State<HypervisorDetailPage> createState() => _HypervisorDetailPageState();
}

class _HypervisorDetailPageState extends State<HypervisorDetailPage> {
  final _view = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  bool _busy = false;

  String get _path => '/api/hypervisors/${Uri.encodeComponent(widget.keyId)}';

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      await context.session.api!.postJson('$_path/refresh', const {}, timeout: const Duration(seconds: 90));
      await _view.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: [
        // VMware: Zugang (Lesekonto) ändern oder Vaultwarden-Eintrag zuordnen – Server ab 0.40.0
        if (s.isAdmin && widget.keyId.startsWith('vmw:') && s.hasCapability('hypervisors-vmware'))
          IconButton(
            tooltip: 'Zugang',
            icon: const Icon(Icons.key_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SystemAccessPage(
                    kind: 'vmware', id: int.parse(widget.keyId.substring(4)), name: widget.title))),
          ),
        if (s.isAdmin && (widget.keyId.startsWith('pve:') || widget.keyId.startsWith('vmw:')))
          IconButton(
            tooltip: 'Jetzt abfragen',
            onPressed: _busy ? null : _refresh,
            icon: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
          ),
      ]),
      body: AsyncView<Map<String, dynamic>>(
        key: _view,
        load: () => s.api!.getJson(_path),
        builder: (context, d, reload) {
          final sum = ((d['summary'] as Map?) ?? const {}).cast<String, dynamic>();
          final r = ((d['report'] as Map?) ?? const {}).cast<String, dynamic>();
          List<Map<String, dynamic>> list(String k) =>
              ((r[k] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
          final alerts = ((d['alerts'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>());
          final guests = sortedGuests(list('guests'));
          final snapWord = r['platform'] == 'hyperv' ? 'Prüfpunkt' : 'Snapshot';
          final vmw = r['platform'] == 'vmware';
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              const LiveStrip(area: 'proxmox', margin: EdgeInsets.fromLTRB(16, 8, 16, 8)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  [
                    sum['platform_label'] ?? '',
                    if (r['cluster'] != null) 'Cluster ${r['cluster']}',
                    if (r['quorate'] == false) 'KEIN QUORUM',
                    if ('${r['version'] ?? ''}'.isNotEmpty) '${r['version']}',
                    if (sum['collected_at'] != null) 'Stand ${relativeTime(sum['collected_at'] as String?)}',
                  ].where((x) => '$x'.isNotEmpty).join(' · '),
                  style: TextStyle(color: context.cs.onSurfaceVariant),
                ),
              ),
              if (sum['error'] != null)
                ListTile(
                  leading: Icon(Icons.error_outline_rounded, color: context.cs.error),
                  title: Text('${sum['error']}'),
                ),
              if (alerts.isNotEmpty) ...[
                SectionHeader('Offene Probleme', trailing: Pill('${alerts.length}', color: context.cs.error)),
                for (final a in alerts)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      a['severity'] == 'critical' ? Icons.error_rounded : Icons.warning_amber_rounded,
                      color: a['severity'] == 'critical' ? context.cs.error : Colors.orange,
                    ),
                    title: Text('${a['message']}'),
                    subtitle: Text('seit ${relativeTime(a['created_at'] as String?)}'
                        '${a['acknowledged_by'] != null ? ' · quittiert von ${a['acknowledged_by']}' : ''}'),
                  ),
              ],
              SectionHeader(vmw ? 'Hosts' : 'Knoten'),
              for (final n in list('nodes')) _node(context, n),
              if (list('clusters').isNotEmpty) const SectionHeader('Cluster'),
              for (final c in list('clusters'))
                ListTile(
                  dense: true,
                  leading: Icon(Icons.hub_outlined, color: vmwColor(context, c['status'] as String?)),
                  title: Text('${c['name']}'),
                  subtitle: Text([
                    '${c['effective_hosts'] ?? '?'}/${c['hosts'] ?? '?'} Hosts',
                    'HA ${c['ha'] == true ? 'an' : 'aus'}',
                    'DRS ${c['drs'] == true ? 'an${c['drs_mode'] != null ? ' (${c['drs_mode']})' : ''}' : 'aus'}',
                  ].join(' · ')),
                ),
              SectionHeader(vmw ? 'VMs' : 'Gäste', trailing: Text('${guests.where((g) => g['state'] == 'running').length}/${guests.length} laufen')),
              for (final g in guests) _guest(context, g, snapWord),
              if (list('storages').isNotEmpty) SectionHeader(vmw ? 'Datastores' : 'Speicher'),
              for (final st in list('storages')) _storage(context, st),
              if (list('pools').isNotEmpty) const SectionHeader('ZFS-Pools'),
              for (final p in list('pools'))
                ListTile(
                  dense: true,
                  leading: Icon(Icons.storage_rounded, color: p['health'] == 'ONLINE' ? Colors.green : context.cs.error),
                  title: Text('${p['name']} · ${p['node']}'),
                  subtitle: Text('${p['health']} · ${fmtBytes(p['alloc'] as num?)} von ${fmtBytes(p['size'] as num?)}'),
                ),
              ..._protect(context, r, list),
              ..._vcenter(context, r, list),
            ]),
          );
        },
      ),
    );
  }

  Widget _node(BuildContext context, Map<String, dynamic> n) {
    final online = n['state'] == 'online';
    final calm = n['state'] == 'maintenance' || n['state'] == 'standby' || n['state'] == 'disconnected';
    final sensors = ((n['sensors'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    final mem = pctOf(n['mem'] as num?, n['maxmem'] as num?);
    final cpu = (n['cpu'] as num?)?.toDouble();
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.circle, size: 10, color: online ? Colors.green : (calm ? Colors.orange : context.cs.error)),
            const SizedBox(width: 8),
            Expanded(child: Text('${n['name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
            Text(nodeStateLabel[n['state']] ?? '${n['state']}', style: TextStyle(color: context.cs.outline)),
          ]),
          for (final se in sensors)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Icon(Icons.sensors_rounded, size: 16, color: vmwColor(context, se['state'] as String?)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [
                      '${se['name']}',
                      if ('${se['label'] ?? ''}'.isNotEmpty) '${se['label']}',
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: vmwColor(context, se['state'] as String?)),
                  ),
                ),
              ]),
            ),
          if (n['maxmem'] != null && (n['maxmem'] as num) > 0) ...[
            const SizedBox(height: 6),
            _Bar('CPU', cpu, '${(cpu ?? 0).round()} %', loadColor(context, cpu, warn: 80)),
            _Bar('RAM', mem, '${fmtBytes(n['mem'] as num?)} / ${fmtBytes(n['maxmem'] as num?)}', loadColor(context, mem)),
            const SizedBox(height: 4),
            Text(
              [
                'Laufzeit ${fmtUptime(n['uptime'] as num?)}',
                if (n['iowait'] != null) 'IO-Wartezeit ${n['iowait']} %',
                if ('${n['hardware'] ?? ''}'.isNotEmpty) '${n['hardware']}',
                if (((n['issues'] as List?) ?? const []).isNotEmpty)
                  '${(n['issues'] as List).length} Konfigurationshinweis${(n['issues'] as List).length == 1 ? '' : 'e'}',
                if (n['cert_expires'] != null) 'Zertifikat bis ${fullTime(n['cert_expires'] as String?).split(' ').first}',
              ].join(' · '),
              style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _guest(BuildContext context, Map<String, dynamic> g, String snapWord) {
    final state = '${g['state']}';
    final running = state == 'running';
    final snaps = ((g['checkpoints'] as List?) ?? const []).length;
    final repl = (g['replication'] as Map?)?.cast<String, dynamic>();
    final beat = g['heartbeat'] as String?;
    final kind = g['type'] == 'lxc' ? 'CT' : 'VM';
    return ListTile(
      leading: Icon(g['type'] == 'lxc' ? Icons.inventory_2_outlined : Icons.computer_rounded,
          color: guestColor(context, state)),
      title: Text('${g['name'] ?? g['id']}'),
      subtitle: Text([
        '$kind${g['vmid'] != null ? ' ${g['vmid']}' : ''} · ${g['node']}',
        if (running) '${((g['cpu'] as num?) ?? 0).round()} % CPU · ${fmtBytes(g['mem'] as num?)} RAM',
        if (running && beat != null && heartbeatLabel.containsKey(beat) && beat != 'ok') heartbeatLabel[beat]!,
        if (running && '${g['ip'] ?? ''}'.isNotEmpty) '${g['ip']}',
        if (toolsHint(g) != null) toolsHint(g)!,
        if (g['consolidate'] == true) 'muss konsolidiert werden',
        if (repl != null) 'Replikation ${repl['state']}',
        if (snaps > 0) '$snaps $snapWord${snaps == 1 ? '' : (snapWord == 'Prüfpunkt' ? 'e' : 's')}',
        if (g['backup'] == false) 'ohne Sicherung',
      ].join(' · ')),
      trailing: Pill(guestStateLabel[state] ?? state, color: guestColor(context, state)),
    );
  }

  Widget _storage(BuildContext context, Map<String, dynamic> st) {
    final p = pctOf(st['used'] as num?, st['total'] as num?);
    final ok = st['state'] == 'ok';
    return ListTile(
      dense: true,
      leading: Icon(Icons.storage_rounded, color: ok ? loadColor(context, p) : context.cs.error),
      title: Text('${st['name']}${st['shared'] == true ? ' (gemeinsam)' : (st['node'] != null && '${st['node']}'.isNotEmpty ? ' · ${st['node']}' : '')}'),
      subtitle: ok && p != null
          ? Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _Bar('', p, '${p.round()} % · ${fmtBytes(st['used'] as num?)} / ${fmtBytes(st['total'] as num?)}',
                  loadColor(context, p)),
            )
          : Text(ok ? '–' : (st['state'] == 'offline' ? 'offline' : 'nicht erreichbar'),
              style: TextStyle(color: ok ? null : context.cs.error)),
    );
  }

  /// VMware: ausgelöste vCenter-Alarme, Lizenzen, Zustand der vCenter-Appliance.
  List<Widget> _vcenter(BuildContext context, Map<String, dynamic> r,
      List<Map<String, dynamic>> Function(String) list) {
    final alarms = list('alarms');
    final licenses = list('licenses');
    final health = (((r['appliance'] as Map?) ?? const {})['health'] as Map?)?.cast<String, dynamic>() ?? const {};
    return [
      if (alarms.isNotEmpty) SectionHeader('vCenter-Alarme', trailing: Text('${alarms.length}')),
      for (final a in alarms)
        ListTile(
          dense: true,
          leading: Icon(a['status'] == 'red' ? Icons.error_rounded : Icons.warning_amber_rounded,
              color: vmwColor(context, a['status'] as String?)),
          title: Text('${a['name']}'),
          subtitle: Text([
            '${a['entity_name'] ?? a['entity']}',
            if (a['time'] != null) 'seit ${relativeTime(a['time'] as String?)}',
            if (a['acknowledged'] == true) 'in vCenter quittiert',
          ].join(' · ')),
        ),
      if (licenses.isNotEmpty) const SectionHeader('Lizenzen'),
      for (final l in licenses)
        ListTile(
          dense: true,
          leading: const Icon(Icons.key_rounded),
          title: Text('${l['name'] ?? l['edition'] ?? 'Lizenz'}'),
          subtitle: Text([
            '${l['key'] ?? ''}',
            if (((l['total'] as num?) ?? 0) > 0) '${l['used'] ?? 0}/${l['total']} ${l['unit'] ?? ''}'.trim(),
            l['expires'] != null ? 'gültig bis ${fullTime(l['expires'] as String?).split(' ').first}' : 'unbefristet',
          ].where((x) => x.isNotEmpty).join(' · ')),
        ),
      if (health.isNotEmpty) const SectionHeader('vCenter-Appliance'),
      if (health.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in health.entries)
              Pill('${applianceLabel[e.key] ?? e.key}: ${e.value}', color: vmwColor(context, '${e.value}')),
          ]),
        ),
    ];
  }

  List<Widget> _protect(BuildContext context, Map<String, dynamic> r,
      List<Map<String, dynamic>> Function(String) list) {
    final repl = list('replication');
    final backups = ((r['backups'] as Map?) ?? const {}).cast<String, dynamic>();
    final unbacked = list('guests').where((g) => g['backup'] == false && g['template'] != true).toList();
    return [
      if (repl.isNotEmpty) const SectionHeader('Replikation'),
      for (final j in repl)
        ListTile(
          dense: true,
          leading: Icon(Icons.sync_rounded, color: j['state'] == 'ok' ? Colors.green : context.cs.error),
          title: Text('${j['id']} · ${j['source']} → ${j['target']}'),
          subtitle: Text([
            if (j['last_sync'] != null) 'zuletzt ${relativeTime(j['last_sync'] as String?)}',
            if (((j['fail_count'] as num?) ?? 0) > 0) '${j['fail_count']}× fehlgeschlagen',
            if ('${j['error'] ?? ''}'.isNotEmpty) '${j['error']}',
          ].join(' · ')),
        ),
      if (backups.isNotEmpty || unbacked.isNotEmpty) const SectionHeader('Sicherungen'),
      for (final e in backups.entries)
        if (e.value is Map)
          ListTile(
            dense: true,
            leading: Icon(Icons.backup_outlined, color: e.value['ok'] == true ? Colors.green : context.cs.error),
            title: Text('${e.key}: ${e.value['ok'] == true ? 'letzte Sicherung in Ordnung' : 'Sicherung fehlgeschlagen'}'),
            subtitle: Text('${relativeTime(e.value['end'] as String?)} · ${e.value['status'] ?? ''}'),
          ),
      if (unbacked.isNotEmpty)
        ListTile(
          dense: true,
          leading: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
          title: const Text('Ohne Sicherungsauftrag'),
          subtitle: Text(unbacked.map((g) => '${g['name']} (${g['vmid']})').join(', ')),
        ),
    ];
  }
}
