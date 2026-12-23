// ---------------------------------------------------------------------------
// Datei:        lib/screens/security_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.23.13.23.16
//
// Beschreibung: Sicherheit eines Rechners bzw. aller Rechner: Kennzahl,
//               Lücken in installierten Paketen (mit Update), aktiv
//               ausgenutzte Lücken, fehlende Sicherheitsupdates,
//               Sicherheitsprüfungen, Support-Ende. Server ab 0.28.0
//               (Fähigkeit "rmm-vulns"):
//                 GET  /api/rmm/agents/{uid}/vulns, GET /api/rmm/vulns
//                 POST /api/rmm/vulns/scan[?agent_uid=…] (Admin)
//               Ab Server 0.38.0 ("rmm-vulns-autofix"): Stand der
//               automatischen Behebung je Prüfung und Lücke, "braucht
//               dich", Jetzt beheben:
//                 POST /api/rmm/agents/{uid}/vulns/fix {"key"} (Admin)
//               Lücken stehen getrennt nach fehlgeschlagen, braucht dich,
//               läuft automatisch und abgelehnt.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../core/api.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'device_page.dart';

const vulnSeverityLabel = <String, String>{
  'critical': 'kritisch',
  'high': 'hoch',
  'medium': 'mittel',
  'low': 'niedrig',
  'unknown': 'unbekannt',
};

Color vulnColor(BuildContext context, String? severity) => switch (severity) {
      'critical' => context.cs.error,
      'high' => Colors.orange,
      'medium' => Colors.amber.shade700,
      'ok' => Colors.green,
      _ => context.cs.outline,
    };

/// Farbe der Kennzahl 0–100 (100 = keine bekannten Mängel).
Color scoreColor(BuildContext context, num? score) {
  if (score == null) return context.cs.outline;
  if (score >= 80) return Colors.green;
  if (score >= 50) return Colors.orange;
  return context.cs.error;
}

/// Kurzfassung der Zählung: "1 ausgenutzt · 2 kritisch · 5 hoch".
String vulnCounts(Map<String, dynamic> s) => [
      if ((s['kev'] ?? 0) != 0) '${s['kev']} ausgenutzt',
      '${s['critical'] ?? 0} kritisch',
      '${s['high'] ?? 0} hoch',
      if ((s['config'] ?? 0) != 0) '${s['config']} Konfiguration',
      if (s['eol'] == true) 'ohne Support',
      if ((s['needs_you'] ?? 0) != 0) '${s['needs_you']} braucht dich',
      if ((s['fixing'] ?? 0) != 0) '${s['fixing']} wird behoben',
    ].join(' · ');

const fixLabel = <String, String>{
  'pending': 'automatisch',
  'running': 'läuft',
  'verify': 'wird nachgeprüft',
  'retry': 'neuer Versuch',
  'done': 'automatisch behoben',
  'failed': 'Behebung fehlgeschlagen',
  'manual': 'braucht dich',
  'off': 'automatisch aus',
};

/// Überschriften der Lücken, in der Reihenfolge der Anzeige.
const cveGroupLabel = <String, String>{
  'failed': 'Fehlgeschlagen',
  'you': 'Braucht dich',
  'auto': 'Läuft automatisch',
  'declined': 'Abgelehnt',
};

/// Wer ist bei dieser Lücke dran? (Schlüssel aus [cveGroupLabel])
String cveGroup(Map<String, dynamic> i) {
  final fix = (i['fix'] as Map?) ?? const {};
  final state = fix['state'];
  if (state == 'failed' || state == 'declined') return '$state';
  return state == 'approval' || fix['escalated'] == true ? 'you' : 'auto';
}

/// Lücken je Gruppe, leere fehlen. Ohne Stand der Behebung (älterer Server
/// oder Behebung abgeschaltet) gibt es keine Gruppen.
Map<String, List<Map<String, dynamic>>> groupCves(List<Map<String, dynamic>> items) {
  if (!items.any((i) => i['fix'] is Map)) return const {};
  return {
    for (final g in cveGroupLabel.keys)
      if (items.any((i) => cveGroup(i) == g)) g: items.where((i) => cveGroup(i) == g).toList(),
  };
}

/// Untertitel einer Prüfung: Angabe des Agents und Stand der Behebung.
String? checkSubtitle(Map<String, dynamic> c) {
  final fix = (c['fix'] as Map?)?.cast<String, dynamic>();
  final lines = <String>[
    if ('${c['detail'] ?? ''}'.isNotEmpty) '${c['detail']}',
    if (fix != null && (c['ok'] != true || fix['status'] == 'done'))
      [
        fixLabel[fix['status']] ?? '${fix['status']}',
        if ('${fix['note'] ?? ''}'.isNotEmpty) '${fix['note']}',
        if (fix['error'] != null && fix['status'] != 'done') '${fix['error']}',
      ].join(' – '),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

bool canFixNow(Map<String, dynamic> c) {
  final fix = (c['fix'] as Map?)?.cast<String, dynamic>();
  if (c['ok'] == true || fix == null) return false;
  final st = fix['status'];
  return (fix['mode'] == 'auto' || st == 'off') && st != 'running' && st != 'verify';
}

class SecurityPage extends StatelessWidget {
  final String agentUid;
  final String? host;
  const SecurityPage({super.key, required this.agentUid, this.host});

  static Future<void> open(BuildContext context, {required String agentUid, String? host}) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => SecurityPage(agentUid: agentUid, host: host)));

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    final api = s.api!;
    return Scaffold(
      appBar: AppBar(title: Text(host != null ? 'Sicherheit · $host' : 'Sicherheit')),
      body: AsyncView<Map<String, dynamic>>(
        load: () => api.getJson('/api/rmm/agents/${Uri.encodeComponent(agentUid)}/vulns'),
        builder: (context, d, reload) {
          final summary = ((d['summary'] as Map?) ?? const {}).cast<String, dynamic>();
          final cve = (d['cve'] as Map?)?.cast<String, dynamic>();
          final config = ((d['config'] as Map?) ?? const {}).cast<String, dynamic>();
          final checks = ((d['checks'] as List?) ?? const []).cast<Map<String, dynamic>>().toList()
            ..sort((a, b) => (a['ok'] == true ? 1 : 0) - (b['ok'] == true ? 1 : 0));
          final updates = ((config['updates'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final eol = (config['eol'] as Map?)?.cast<String, dynamic>();
          final items = ((cve?['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final groups = groupCves(items);
          final offline = ((d['fix'] as Map?)?['offline'] as Map?)?.cast<String, dynamic>();
          final canFix = s.isAdmin && s.hasCapability('rmm-vulns-autofix');
          if (d['cve'] == null && d['config'] == null) {
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: const [
                EmptyState(
                  icon: Icons.shield_outlined,
                  title: 'Noch keine Sicherheitsangaben',
                  text: 'Sie kommen mit der nächsten Inventur (Prüfungen ab Agent 0.28.0).',
                ),
              ]),
            );
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: scoreColor(context, summary['score'] as num?).withValues(alpha: 0.15),
                  child: Text('${summary['state'] == null ? '–' : summary['score']}',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, color: scoreColor(context, summary['score'] as num?))),
                ),
                title: const Text('Kennzahl (100 = keine bekannten Mängel)'),
                subtitle: Text(vulnCounts(summary)),
                trailing: s.isAdmin
                    ? IconButton(
                        tooltip: 'Jetzt prüfen',
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: () async {
                          await api.postJson('/api/rmm/vulns/scan?agent_uid=${Uri.encodeComponent(agentUid)}', {});
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Abgleich gestartet – gleich neu laden')));
                          }
                        })
                    : null,
              ),
              if (offline != null)
                ListTile(
                  leading: Icon(Icons.cloud_off_rounded, color: context.cs.error),
                  title: Text(offline['reboot'] == true
                      ? 'Nach dem automatischen Neustart nicht zurück'
                      : 'Nach der Behebung „${offline['title'] ?? ''}“ nicht zurück'),
                  subtitle: Text('Zuletzt gesehen ${relativeTime(offline['last_seen'] as String?)}'),
                ),
              if (eol != null)
                ListTile(
                  leading: Icon(Icons.event_busy_rounded,
                      color: eol['ended'] == true ? context.cs.error : context.cs.outline),
                  title: Text('${eol['name'] ?? ''}'),
                  subtitle: Text(eol['ended'] == true
                      ? 'Keine Sicherheitsupdates mehr seit ${eol['until']}'
                      : 'Support bis ${eol['until']}'),
                ),
              const SectionHeader('Sicherheitsprüfungen'),
              if (checks.isEmpty)
                const ListTile(dense: true, title: Text('Keine Prüfungen gemeldet (Agent ab 0.28.0)')),
              for (final c in checks)
                ListTile(
                  dense: true,
                  leading: Icon(
                    c['ok'] == true ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    color: c['ok'] == true
                        ? Colors.green
                        : (c['severity'] == 'high' ? context.cs.error : Colors.orange),
                  ),
                  title: Text('${c['title'] ?? ''}'),
                  subtitle: checkSubtitle(c) == null ? null : Text(checkSubtitle(c)!),
                  trailing: canFix && canFixNow(c)
                      ? IconButton(
                          tooltip: c['key'] == 'reboot' ? 'Jetzt neu starten' : 'Jetzt beheben',
                          icon: Icon(c['key'] == 'reboot' ? Icons.restart_alt_rounded : Icons.build_rounded),
                          onPressed: () => _fixNow(context, api, agentUid, c, reload),
                        )
                      : null,
                ),
              if (updates.isNotEmpty) ...[
                SectionHeader('Fehlende Sicherheitsupdates (${updates.length})'),
                for (final u in updates.take(30))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.system_update_alt_rounded),
                    title: Text('${u['title'] ?? ''}'),
                    subtitle: u['kb'] == null ? null : Text('${u['kb']}'),
                  ),
              ],
              SectionHeader('Lücken in Paketen (${items.length})'),
              if (cve == null)
                const ListTile(dense: true, title: Text('Noch nicht abgeglichen – läuft im Hintergrund.'))
              else if (cve['supported'] == false)
                ListTile(dense: true, title: Text('${cve['reason'] ?? ''}'))
              else ...[
                ListTile(
                  dense: true,
                  title: Text('${cve['packages'] ?? 0} Pakete geprüft (${cve['ecosystem'] ?? ''})'),
                  subtitle: Text([
                    if (cve['scanned_at'] != null) 'Stand ${relativeTime(cve['scanned_at'] as String?)}',
                    if ((cve['unfixed'] ?? 0) != 0) '${cve['unfixed']} weitere ohne Update vom Hersteller',
                  ].join(' · ')),
                ),
                if (groups.isEmpty)
                  for (final i in items.take(200)) _cveTile(context, i),
                for (final g in groups.entries)
                  ExpansionTile(
                    key: PageStorageKey('cve-${g.key}'),
                    initiallyExpanded: g.key == 'failed' || g.key == 'you',
                    title: Text('${cveGroupLabel[g.key]} (${g.value.length})'),
                    children: [for (final i in g.value.take(200)) _cveTile(context, i)],
                  ),
              ],
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }
}

Future<void> _fixNow(BuildContext context, Api api, String agentUid, Map<String, dynamic> c,
    Future<void> Function() reload) async {
  if (c['key'] == 'reboot' &&
      !await confirmDialog(context, 'Jetzt neu starten?', 'Der Rechner startet in etwa zwei Minuten neu.',
          action: 'Neu starten', danger: true)) {
    return;
  }
  try {
    await api.postJson('/api/rmm/agents/${Uri.encodeComponent(agentUid)}/vulns/fix', {'key': c['key']});
    if (!context.mounted) return;
    showInfo(context, 'Behebung gestartet – wird danach nachgeprüft.');
    await reload();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Widget _cveTile(BuildContext context, Map<String, dynamic> i) => ListTile(
      dense: true,
      leading: Icon(i['kev'] == true ? Icons.local_fire_department_rounded : Icons.bug_report_outlined,
          color: vulnColor(context, i['severity'] as String?)),
      title: Text('${i['id']} · ${i['package']}'),
      subtitle: Text([
        '${vulnSeverityLabel[i['severity']] ?? i['severity']}${i['score'] != null ? ' ${(i['score'] as num).toStringAsFixed(1)}' : ''}',
        if (i['kev'] == true) 'aktiv ausgenutzt',
        '${i['installed']} → ${i['fixed']}',
        if (i['fix'] is Map && '${(i['fix'] as Map)['note'] ?? ''}'.isNotEmpty) '${(i['fix'] as Map)['note']}',
      ].join(' · ')),
    );

/// Alle Rechner nach Kennzahl (schlechteste zuerst).
class SecurityOverviewPage extends StatelessWidget {
  const SecurityOverviewPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SecurityOverviewPage()));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Schwachstellen')),
      body: AsyncView<Map<String, dynamic>>(
        load: () => api.getJson('/api/rmm/vulns'),
        builder: (context, d, reload) {
          final hosts = ((d['hosts'] as List?) ?? const []).cast<Map<String, dynamic>>().toList();
          num rank(Map<String, dynamic> h) {
            final s = (h['summary'] as Map?) ?? const {};
            return s['state'] == null ? 101 : (s['score'] as num? ?? 100);
          }

          hosts.sort((a, b) => rank(a).compareTo(rank(b)));
          if (hosts.isEmpty) {
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(children: const [
                EmptyState(icon: Icons.shield_outlined, title: 'Keine Rechner', text: 'Noch kein Rechner mit Agent.'),
              ]),
            );
          }
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              for (final h in hosts)
                Builder(builder: (context) {
                  final s = ((h['summary'] as Map?) ?? const {}).cast<String, dynamic>();
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: scoreColor(context, s['state'] == null ? null : s['score'] as num?)
                          .withValues(alpha: 0.15),
                      child: Text(s['state'] == null ? '–' : '${s['score']}',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: scoreColor(context, s['state'] == null ? null : s['score'] as num?))),
                    ),
                    title: Text('${h['hostname'] ?? ''}'),
                    subtitle: Text(s['state'] == null ? 'noch nicht bewertet' : vulnCounts(s)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => SecurityPage.open(context, agentUid: '${h['agent_uid']}', host: '${h['hostname']}'),
                    onLongPress: () =>
                        DevicePage.open(context, '${h['agent_uid']}', host: '${h['hostname'] ?? ''}'),
                  );
                }),
              const SizedBox(height: 24),
            ]),
          );
        },
      ),
    );
  }
}
