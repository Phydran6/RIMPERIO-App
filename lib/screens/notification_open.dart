// ---------------------------------------------------------------------------
// Datei:        lib/screens/notification_open.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.08.12.00.00
//
// Beschreibung: Eine Meldung öffnen – aus der Benachrichtigung oder dem
//               Eingang. Zeigt die ganze Meldung und führt zum System, um das
//               es geht (Server ab 0.18.0 schickt dazu „target“ mit):
//                 agent → Rechner (Live-Shell, RDP, Updates, Agent-Update)
//                 nas → NAS · fritzbox → FRITZ!Box · snmp → SNMP
//                 patch_run → Patch-Lauf · db_update → DB-Update
//                 backup → Sicherungen · server → RIMPERIO-Server
//                 proxmox → Proxmox · logs → Logs des Geräts
//               Ältere Server ohne „target“: aus agent_uid/hostname in den
//               Daten der Meldung, sonst nur die Meldung.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'backups_page.dart';
import 'db_updates_page.dart';
import 'device_page.dart';
import 'family_page.dart';
import 'fritzbox_page.dart';
import 'logs_page.dart';
import 'mdm_page.dart';
import 'nas_page.dart';
import 'patches_page.dart';
import 'pve_page.dart';
import 'server_page.dart';
import 'snmp_page.dart';
import 'systems_page.dart';

/// Worum geht es? `target` vom Server, sonst aus den Daten der Meldung geraten.
Map<String, dynamic>? targetOf(Map<String, dynamic> n) {
  final t = n['target'];
  if (t is Map) return t.cast<String, dynamic>();
  final data = (n['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  final uid = data['agent_uid'];
  final host = data['hostname'] ?? data['host'];
  if (data['nas_id'] is int) return {'kind': 'nas', 'id': data['nas_id'], 'name': data['nas_name']};
  if (data['run_id'] is int && n['category'] == 'patch') {
    return {'kind': 'patch_run', 'id': data['run_id'], 'agent_uid': uid, 'name': host};
  }
  if (uid != null) return {'kind': 'agent', 'id': '$uid', 'agent_uid': '$uid', 'name': host};
  if (n['action'] == 'rimperio_update') return {'kind': 'server'};
  if (host != null) return {'kind': 'logs', 'id': '$host', 'name': '$host'};
  return null;
}

/// Beschriftung für den Knopf „Zum System“.
String targetLabel(Map<String, dynamic> t) {
  final name = t['name'] != null && '${t['name']}'.isNotEmpty ? ' ${t['name']}' : '';
  switch (t['kind']) {
    case 'agent':
      return 'Rechner$name öffnen';
    case 'nas':
      return 'NAS$name öffnen';
    case 'fritzbox':
      return 'FRITZ!Box öffnen';
    case 'mdm':
      return 'Mobilgerät$name öffnen';
    case 'family':
      return 'Familie öffnen';
    case 'snmp':
      return 'SNMP-Gerät$name öffnen';
    case 'patch_run':
      return 'Patch-Lauf öffnen';
    case 'db_update':
      return 'Datenbank-Update öffnen';
    case 'backup':
      return 'Sicherungen öffnen';
    case 'server':
      return 'RIMPERIO-Server öffnen';
    case 'proxmox':
      return 'Proxmox öffnen';
    case 'logs':
      return 'Logs$name öffnen';
  }
  return 'Öffnen';
}

int? _int(Object? v) => v is int ? v : int.tryParse('${v ?? ''}');

/// Öffnet die Seite des Systems. Gibt false zurück, wenn es keine gibt.
Future<bool> openTarget(BuildContext context, Map<String, dynamic> t) async {
  final s = context.session;
  final nav = Navigator.of(context);
  Future<void> push(Widget page) => nav.push(MaterialPageRoute(builder: (_) => page));
  switch (t['kind']) {
    case 'agent':
      final uid = '${t['agent_uid'] ?? t['id'] ?? ''}';
      if (uid.isEmpty) return false;
      await DevicePage.open(context, uid, host: t['name'] as String?);
      return true;
    case 'nas':
      final id = _int(t['id']);
      if (id == null || !s.hasCapability('nas')) return false;
      await push(NasDetailPage(id: id));
      return true;
    case 'fritzbox':
      final id = _int(t['id']);
      if (id == null || !s.hasCapability('fritzbox')) return false;
      await push(FritzBoxDetailPage(id: id));
      return true;
    case 'mdm':
      final id = _int(t['id']);
      if (id == null || !s.hasCapability('mdm')) return false;
      await push(MdmDevicePage(id: id));
      return true;
    case 'family':
      final id = _int(t['id']);
      if (id == null || !s.hasCapability('family')) return false;
      await push(FamilyChildPage(id: id));
      return true;
    case 'snmp':
      await SnmpPage.open(context);
      return true;
    case 'patch_run':
      final id = _int(t['id']);
      if (id == null) return false;
      await push(PatchRunPage(id: id));
      return true;
    case 'db_update':
      final id = _int(t['id']);
      if (id == null || !s.hasCapability('db-updates')) return false;
      await push(DbUpdateDetailPage(id: id));
      return true;
    case 'backup':
      if (!s.hasCapability('backup-jobs')) return false;
      await BackupsPage.open(context);
      return true;
    case 'server':
      await ServerPage.open(context);
      return true;
    case 'proxmox':
      await PvePage.open(context);
      return true;
    case 'logs':
      final host = '${t['id'] ?? t['name'] ?? ''}';
      if (host.isEmpty) return false;
      await LogsPage.openForHost(context, host);
      return true;
  }
  return false;
}

/// Die ganze Meldung mit Knöpfen: zum System, und – wo es passt – gleich handeln.
class NotificationDetailPage extends StatefulWidget {
  final Map<String, dynamic> notification;

  /// Gleich nach dem Öffnen das System darüberlegen (aus der Benachrichtigung).
  final bool openTargetOnStart;
  const NotificationDetailPage({super.key, required this.notification, this.openTargetOnStart = false});

  static Future<void> open(BuildContext context, Map<String, dynamic> n) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => NotificationDetailPage(notification: n)));

  /// Aus einer angetippten Benachrichtigung: erst die Meldung, darüber gleich
  /// das System – „Zurück“ führt zur Meldung.
  static Future<void> openWithTarget(BuildContext context, Map<String, dynamic> n) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => NotificationDetailPage(notification: n, openTargetOnStart: true)));

  @override
  State<NotificationDetailPage> createState() => _NotificationDetailPageState();
}

class _NotificationDetailPageState extends State<NotificationDetailPage> {
  Map<String, dynamic> get n => widget.notification;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markRead();
      final t = targetOf(n);
      if (widget.openTargetOnStart && t != null) openTarget(context, t);
    });
  }

  Future<void> _markRead() async {
    final id = n['id'];
    if (id is! int || n['read'] == true) return;
    try {
      await context.session.api?.postJson('/api/app/notifications/read', {
        'ids': [id]
      });
    } catch (_) {
      // nicht schlimm – bleibt ungelesen
    }
  }

  Future<void> _decideUpdate() async {
    final data = (n['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    final t = (n['target'] as Map?)?.cast<String, dynamic>() ?? const {};
    final version = '${data['version'] ?? t['id'] ?? ''}';
    if (version.isEmpty) {
      await ServerPage.open(context);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('RIMPERIO $version freigeben?'),
        content: const Text('Nach der Freigabe startet das Update sofort – mit Datenbank-Sicherung vorher und '
            'automatischem Rückfall, falls der Server danach nicht antwortet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'skip'), child: const Text('Überspringen')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Später')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'approve'), child: const Text('Freigeben')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    try {
      await context.session.api!.postJson('/api/app/server/autopilot', {'version': version, 'decision': choice});
      if (mounted) showInfo(context, choice == 'approve' ? 'Freigegeben – das Update startet jetzt.' : 'Version übersprungen.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    final t = targetOf(n);
    final data = (n['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    final uid = data['agent_uid'] ?? t?['agent_uid'];
    final action = '${n['action'] ?? ''}';
    final open = n['resolved'] != true;
    final buttons = <Widget>[
      if (t != null)
        FilledButton.icon(
          onPressed: () async {
            if (!await openTarget(context, t) && context.mounted) {
              showInfo(context, 'Dazu gibt es in der App keine eigene Seite – bitte im Browser öffnen.');
            }
          },
          icon: const Icon(Icons.open_in_new_rounded),
          label: Text(targetLabel(t)),
        ),
      if (action == 'rimperio_update' && open && s.isAdmin)
        OutlinedButton.icon(
            onPressed: _decideUpdate, icon: const Icon(Icons.verified_user_outlined), label: const Text('Freigeben …')),
      if (action == 'confirm_systems' && uid != null)
        OutlinedButton.icon(
          onPressed: () => SystemDetailPage.open(context, '$uid', host: data['hostname'] as String?),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Systemliste bestätigen'),
        ),
      if (n['category'] == 'patch' || action == 'approve')
        OutlinedButton.icon(
          onPressed: () => PatchesPage.open(context, agentUid: uid as String?, host: data['hostname'] as String?),
          icon: const Icon(Icons.rule_rounded),
          label: const Text('Freigaben ansehen'),
        ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Meldung')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SeverityDot(n['level'] as String?),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${n['title'] ?? 'RIMPERIO'}', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(relativeTime(n['created_at'] as String?), style: TextStyle(color: context.cs.outline, fontSize: 12)),
            ]),
          ),
        ]),
        if ((n['body'] as String?)?.isNotEmpty ?? false) ...[
          const SizedBox(height: 16),
          SelectableText('${n['body']}'),
        ],
        if (n['resolved'] == true) ...[
          const SizedBox(height: 12),
          Pill('erledigt', color: context.cs.primary, icon: Icons.check_rounded),
        ],
        const SizedBox(height: 20),
        Wrap(spacing: 8, runSpacing: 8, children: buttons),
      ]),
    );
  }
}
