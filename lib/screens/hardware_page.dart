// ---------------------------------------------------------------------------
// Datei:        lib/screens/hardware_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.12.15.00.00
//
// Beschreibung: Hardware eines Rechners: Zustand (SMART, RAM-, Treiber- und
//               Plattenfehler, Bluescreens), Platten und alle Specs (System,
//               BIOS, CPU, RAM-Riegel, Netzwerk, Betriebssystem, Sicherheit).
//               Server ab 0.26.0 (Fähigkeit "rmm-hardware"):
//                 GET /api/rmm/agents/{uid}/hardware
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

const hwHealthLabel = <String, String>{'ok': 'in Ordnung', 'warning': 'Warnung', 'critical': 'kritisch'};
const diskHealthLabel = <String, String>{
  'ok': 'gesund',
  'warning': 'Warnung',
  'failed': 'Ausfall droht',
  'unknown': 'ohne SMART',
};

Color hwColor(BuildContext context, String? state) => switch (state) {
      'ok' => Colors.green,
      'warning' => Colors.orange,
      'critical' || 'failed' => context.cs.error,
      _ => context.cs.outline,
    };

/// Größe lesbar: 480.1 → "480 GB", 4000.8 → "4.0 TB".
String fmtGB(num? gb) {
  if (gb == null || gb == 0) return '–';
  if (gb >= 1000) return '${(gb / 1000).toStringAsFixed(gb >= 10000 ? 0 : 1)} TB';
  return '${gb.round()} GB';
}

/// Zeilen ohne leere Werte.
List<MapEntry<String, String>> specRows(List<MapEntry<String, Object?>> rows) => [
      for (final r in rows)
        if (r.value != null && '${r.value}'.trim().isNotEmpty) MapEntry(r.key, '${r.value}'.trim()),
    ];

class HardwarePage extends StatelessWidget {
  final String agentUid;
  final String? host;
  const HardwarePage({super.key, required this.agentUid, this.host});

  static Future<void> open(BuildContext context, {required String agentUid, String? host}) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => HardwarePage(agentUid: agentUid, host: host)));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: Text(host != null ? 'Hardware · $host' : 'Hardware')),
      body: AsyncView<Map<String, dynamic>>(
        load: () => api.getJson('/api/rmm/agents/${Uri.encodeComponent(agentUid)}/hardware'),
        builder: (context, d, reload) {
          final specs = (d['specs'] as Map?)?.cast<String, dynamic>();
          if (specs == null && d['health_at'] == null) {
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: const [
                EmptyState(
                  icon: Icons.memory_rounded,
                  title: 'Noch keine Hardware-Angaben',
                  text: 'Der Agent schickt sie ab Version 0.26.0 mit.',
                ),
              ]),
            );
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              ..._health(context, d),
              ..._disks(context, d, specs),
              if (specs != null) ..._specs(context, specs),
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }

  List<Widget> _health(BuildContext context, Map<String, dynamic> d) {
    final summary = ((d['summary'] as Map?) ?? const {}).cast<String, dynamic>();
    final events = ((d['events'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final labels = ((d['kind_labels'] as Map?) ?? const {}).cast<String, dynamic>();
    final specGaps = (((d['specs'] as Map?)?['gaps'] as List?) ?? const []);
    final gaps = {...((d['gaps'] as List?) ?? const []), ...specGaps}.map((g) => '$g').toList();
    final state = summary['state'] as String?;
    return [
      SectionHeader('Zustand',
          trailing: Pill(hwHealthLabel[state] ?? 'unbekannt', color: hwColor(context, state))),
      if (d['health_at'] != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('Stand ${relativeTime(d['health_at'] as String?)}', style: TextStyle(color: context.cs.outline)),
        ),
      for (final g in gaps)
        ListTile(
          dense: true,
          leading: Icon(Icons.info_outline_rounded, color: context.cs.outline),
          title: Text(g),
        ),
      if (d['health_at'] != null && events.isEmpty)
        const ListTile(
          leading: Icon(Icons.check_circle_outline_rounded, color: Colors.green),
          title: Text('Keine Hardware-Fehler gefunden'),
        ),
      for (final e in events)
        ListTile(
          leading: Icon(
            e['severity'] == 'critical' ? Icons.error_rounded : Icons.warning_amber_rounded,
            color: e['severity'] == 'critical' ? context.cs.error : Colors.orange,
          ),
          title: Text('${e['title'] ?? ''}'),
          subtitle: Text([
            labels['${e['kind']}'] ?? e['kind'],
            if ('${e['detail'] ?? ''}'.isNotEmpty) e['detail'],
            if (e['last'] != null && '${e['last']}'.isNotEmpty) relativeTime(e['last'] as String?),
          ].join(' · ')),
        ),
    ];
  }

  List<Widget> _disks(BuildContext context, Map<String, dynamic> d, Map<String, dynamic>? specs) {
    var disks = ((d['disks'] as List?) ?? const []).cast<Map<String, dynamic>>();
    if (disks.isEmpty) disks = ((specs?['disks'] as List?) ?? const []).cast<Map<String, dynamic>>();
    if (disks.isEmpty) return const [];
    return [
      const SectionHeader('Platten'),
      for (final p in disks)
        ListTile(
          leading: Icon(Icons.storage_rounded, color: hwColor(context, p['health'] as String?)),
          title: Text([p['model'] ?? p['name'], fmtGB(p['size_gb'] as num?)].join(' · ')),
          subtitle: Text([
            diskHealthLabel[p['health']] ?? '${p['health'] ?? ''}',
            if (p['media'] != null) p['media'],
            if (p['temp_c'] != null) '${(p['temp_c'] as num).round()} °C',
            if (p['wear_percent'] != null) 'Verschleiß ${p['wear_percent']} %',
            if (p['serial'] != null && '${p['serial']}'.isNotEmpty) 'S/N ${p['serial']}',
            ...((p['notes'] as List?) ?? const []),
          ].join(' · ')),
        ),
    ];
  }

  List<Widget> _specs(BuildContext context, Map<String, dynamic> s) {
    final bios = ((s['bios'] as Map?) ?? const {}).cast<String, dynamic>();
    final board = ((s['board'] as Map?) ?? const {}).cast<String, dynamic>();
    final os = ((s['os'] as Map?) ?? const {}).cast<String, dynamic>();
    final sec = ((s['security'] as Map?) ?? const {}).cast<String, dynamic>();
    final cpus = ((s['cpus'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final mem = ((s['memory'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final nics = ((s['nics'] as List?) ?? const []).cast<Map<String, dynamic>>();
    String join(Object? list) => ((list as List?) ?? const []).join(', ');
    final memMb = (s['memory_mb'] as num?) ?? 0;
    return [
      const SectionHeader('System'),
      ..._kv(context, specRows([
        MapEntry('Hersteller', s['manufacturer']),
        MapEntry('Modell', s['model']),
        MapEntry('Seriennummer', s['serial']),
        MapEntry('Bauform', s['chassis']),
        MapEntry('Virtuell', s['virtual']),
        MapEntry('BIOS', [bios['vendor'], bios['version'], bios['date']].where((v) => v != null && '$v'.isNotEmpty).join(' · ')),
        MapEntry('Firmware', bios['mode']),
        MapEntry('Mainboard', [board['manufacturer'], board['product']].where((v) => v != null && '$v'.isNotEmpty).join(' ')),
      ])),
      const SectionHeader('Prozessor und Speicher'),
      for (final c in cpus)
        ListTile(
          dense: true,
          leading: const Icon(Icons.memory_rounded),
          title: Text('${c['name'] ?? ''}'),
          subtitle: Text([
            if (c['socket'] != null) c['socket'],
            if ((c['cores'] ?? 0) != 0) '${c['cores']} Kerne',
            if ((c['threads'] ?? 0) != 0) '${c['threads']} Threads',
          ].join(' · ')),
        ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.developer_board_rounded),
        title: Text('RAM ${fmtGB(memMb / 1024)}'),
        subtitle: Text([
          if ((s['memory_slots'] ?? 0) != 0) '${mem.length} von ${s['memory_slots']} Steckplätzen belegt',
          if ((s['memory_max_gb'] ?? 0) != 0) 'max. ${s['memory_max_gb']} GB',
        ].join(' · ')),
      ),
      for (final m in mem)
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.only(left: 72, right: 16),
          title: Text('${m['slot'] ?? ''}: ${fmtGB(((m['size_mb'] as num?) ?? 0) / 1024)} '
              '${[m['type'], if (m['ecc'] == true) 'ECC'].where((v) => v != null && '$v'.isNotEmpty).join(' ')}'),
          subtitle: Text([
            if ((m['speed_mhz'] ?? 0) != 0) '${m['speed_mhz']} MT/s',
            if (m['manufacturer'] != null) m['manufacturer'],
            if (m['part_number'] != null) m['part_number'],
          ].join(' · ')),
        ),
      if (nics.isNotEmpty) ...[
        const SectionHeader('Netzwerk'),
        for (final n in nics)
          ListTile(
            dense: true,
            leading: Icon(Icons.lan_rounded, color: n['up'] == true ? Colors.green : context.cs.outline),
            title: Text('${n['name'] ?? ''}${n['description'] != null ? ' · ${n['description']}' : ''}'),
            subtitle: Text([
              if ((n['speed_mbps'] ?? 0) != 0) '${n['speed_mbps']} Mbit/s',
              if (n['mac'] != null) n['mac'],
              join(n['ips']),
            ].where((v) => '$v'.isNotEmpty).join(' · ')),
          ),
      ],
      const SectionHeader('Betriebssystem und Sicherheit'),
      ..._kv(context, specRows([
        MapEntry('System', [os['name'], os['version']].where((v) => v != null && '$v'.isNotEmpty).join(' ')),
        MapEntry('Build', os['build']),
        MapEntry('Aktivierung', os['activation']),
        MapEntry('Domäne', s['domain']),
        MapEntry('Angemeldet', join(s['users'])),
        MapEntry('Virenschutz', join(sec['antivirus'])),
        MapEntry('Firewall', sec['firewall']),
        MapEntry('TPM', sec['tpm']),
        MapEntry('Secure Boot', sec['secure_boot'] == null ? null : (sec['secure_boot'] == true ? 'an' : 'aus')),
        MapEntry('Verschlüsselung', join(sec['encryption'])),
      ])),
    ];
  }

  List<Widget> _kv(BuildContext context, List<MapEntry<String, String>> rows) => [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(r.key, style: TextStyle(color: context.cs.outline))),
              Expanded(child: SelectableText(r.value)),
            ]),
          ),
      ];
}
