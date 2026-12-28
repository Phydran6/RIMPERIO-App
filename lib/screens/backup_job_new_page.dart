// ---------------------------------------------------------------------------
// Datei:        lib/screens/backup_job_new_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.06.48.00
//
// Beschreibung: Neuer Backup-Auftrag, Schritt 1: was soll gesichert werden?
//               Art wählen (RIMPERIO-Server, Ordner auf einem Rechner,
//               FRITZ!Box, NAS-Konfiguration, Hyper Backup, Proxmox, Handy),
//               dann das Gerät bzw. die Aufgabe oder den Gast. Danach öffnet sich
//               backup_job_edit_page mit einer Vorlage (Orte, Zeitplan,
//               Aufbewahrung). Gibt es für die Quelle schon einen Auftrag,
//               bietet die App an, diesen zu öffnen.
//               Hyper Backup und Proxmox ab Server 0.48.0
//               („backup-multi-target“), Handys ab 0.80.0 („backup-mobile“),
//               sonst Hinweis auf ein Server-Update.
//               Quellen: /api/rmm/agents, /api/fritzbox, /api/nas,
//               /api/nas/{id}/backup-tasks, /api/patching/pve/hosts,
//               /api/mdm/devices.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'backup_job_edit_page.dart';

/// Symbol je Auftragsart.
IconData backupKindIcon(String? kind) => switch (kind) {
      'rimperio' => Icons.dns_outlined,
      'files' => Icons.folder_outlined,
      'fritz_config' => Icons.router_outlined,
      'nas_config' => Icons.storage_rounded,
      'nas_task' => Icons.cloud_sync_outlined,
      'pve' => Icons.view_in_ar_outlined,
      'mdm_device' => Icons.phone_android_rounded,
      _ => Icons.backup_outlined,
    };

/// Eine wählbare Quelle: Anzeige und Vorlage für den Auftrag.
class _Source {
  final String title;
  final String subtitle;
  final Map<String, dynamic>? template;

  /// Gesetzt = noch eine Ebene tiefer (Aufgaben eines NAS, Gäste eines Hosts).
  final Future<List<_Source>> Function()? children;
  const _Source(this.title, this.subtitle, {this.template, this.children});
}

class BackupJobNewPage extends StatelessWidget {
  /// Vorhandene Aufträge – für den Hinweis „gibt es schon“.
  final List<Map<String, dynamic>> jobs;
  const BackupJobNewPage({super.key, required this.jobs});

  /// Liefert true, wenn ein Auftrag angelegt oder geändert wurde.
  static Future<bool> open(BuildContext context, List<Map<String, dynamic>> jobs) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => BackupJobNewPage(jobs: jobs))) == true;

  static const _kinds = [
    ('rimperio', 'RIMPERIO-Server', 'Datenbank und Einstellungen'),
    ('files', 'Ordner auf einem Rechner', 'Linux, Windows, Raspberry Pi'),
    ('fritz_config', 'FRITZ!Box-Konfiguration', 'Internet, WLAN, Telefonie, Heimnetz'),
    ('nas_config', 'NAS-Konfiguration', 'Synology: Benutzer, Freigaben, Einstellungen'),
    ('nas_task', 'Hyper Backup', 'Aufgabe auf dem Synology-NAS anstoßen und überwachen'),
    ('pve', 'Proxmox-VM oder -Container', 'Sicherung mit vzdump, auf Wunsch weiter an einen Ort'),
    ('mdm_device', 'Handy oder Tablet', 'Alles, was RIMPERIO davon gesichert hat, an einen weiteren Ort'),
  ];

  static Map<String, dynamic> _template(String kind, String kindLabel, Map<String, dynamic> source, String sourceLabel,
          String name, {bool weekly = false}) =>
      {
        'kind': kind,
        'kind_label': kindLabel,
        'source': source,
        'source_label': sourceLabel,
        'name': name,
        'encrypt': true,
        'schedule': {
          'type': weekly ? 'weekly' : 'daily',
          'days': [6],
          'time': weekly ? '02:00' : '02:30',
          'tz': 'Europe/Berlin',
        },
        'keep_last': 14,
        'keep_days': 0,
        'max_age_hours': 0,
        'enabled': true,
        'note': '',
      };

  static Future<List<_Source>> _sources(BuildContext context, String kind, String label) async {
    final api = context.session.api!;
    Future<List<Map<String, dynamic>>> get(String path) async =>
        ((await api.getRaw(path)) as List? ?? const []).cast<Map<String, dynamic>>();

    switch (kind) {
      case 'files':
        return [
          for (final a in await get('/api/rmm/agents'))
            _Source('${a['hostname']}', '${a['platform'] ?? ''}${a['online'] == true ? '' : ' · offline'}',
                template: _template(kind, label, {'agent_uid': a['agent_uid'], 'paths': <String>[], 'excludes': <String>[]},
                    '${a['hostname']}', '${a['hostname']} – Ordner')),
        ];
      case 'fritz_config':
        return [
          for (final f in await get('/api/fritzbox'))
            _Source('${f['name']}', '${f['model'] ?? f['host'] ?? ''}',
                template: BackupJobEditPage.fritzTemplate(f['id'] as int, '${f['name']}')),
        ];
      case 'nas_config' || 'nas_task':
        return [
          for (final n in (await get('/api/nas')).where((n) => n['vendor'] == 'synology'))
            if (kind == 'nas_config')
              _Source('${n['name']}', '${n['host'] ?? ''}',
                  template: _template(kind, label, {'nas_id': n['id']}, '${n['name']}', '${n['name']} – Konfiguration',
                      weekly: true))
            else
              _Source('${n['name']}', '${n['host'] ?? ''}',
                  children: () async => [
                        for (final t in await get('/api/nas/${n['id']}/backup-tasks'))
                          _Source('${t['name']}', 'Aufgabe #${t['id']}',
                              template: _template(
                                  kind,
                                  label,
                                  {'nas_id': n['id'], 'task_id': t['id'], 'task_name': '${t['name'] ?? ''}'},
                                  '${n['name']}: ${t['name']}',
                                  '${n['name']} – ${t['name']}')),
                      ]),
        ];
      case 'pve':
        return [
          for (final h in await get('/api/patching/pve/hosts'))
            _Source('${h['name']}', '${((h['guests'] as List?) ?? const []).length} Gäste',
                children: () async => [
                      for (final g in ((h['guests'] as List?) ?? const []).cast<Map<String, dynamic>>())
                        _Source('${g['vmid']} · ${g['name'] ?? ''}',
                            '${g['type'] == 'lxc' ? 'Container' : 'VM'} · ${g['node']}',
                            template: _template(
                                kind,
                                label,
                                {
                                  'host_id': h['id'],
                                  'node': g['node'],
                                  'vmid': g['vmid'],
                                  'guest_type': g['type'] ?? 'qemu',
                                  'storage': '',
                                  'keep_on_pve': false,
                                },
                                '${h['name']}: ${g['vmid']} ${g['name'] ?? ''}',
                                'Proxmox ${g['name'] ?? g['vmid']}')),
                    ]),
        ];
      case 'mdm_device':
        return [
          for (final d in await get('/api/mdm/devices'))
            if (d['status'] == 'enrolled')
              _Source('${d['display_name']}', '${'${d['user_name'] ?? ''}'.isEmpty ? d['model'] ?? '' : d['user_name']}',
                  template: BackupJobEditPage.phoneTemplate(d['id'] as int, '${d['display_name']}')),
        ];
    }
    return const [];
  }

  static String _empty(String kind) => switch (kind) {
        'files' => 'Kein Rechner mit RIMPERIO-Agent vorhanden.',
        'fritz_config' => 'Keine FRITZ!Box eingerichtet.',
        'nas_config' => 'Kein Synology-NAS eingerichtet.',
        'nas_task' => 'Kein Synology-NAS bzw. keine Hyper-Backup-Aufgabe vorhanden.',
        'pve' => 'Kein Proxmox-Host bzw. keine Gäste vorhanden.',
        'mdm_device' => 'Kein Handy oder Tablet angemeldet.',
        _ => 'Nichts zum Sichern gefunden.',
      };

  Future<void> _pickKind(BuildContext context, String kind, String label) async {
    if (kind == 'rimperio') {
      await _finish(context, _template(kind, label, {'scopes': <String>[]}, label, label));
      return;
    }
    final template = await Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute(
        builder: (_) => _SourcePage(title: label, empty: _empty(kind), load: (c) => _sources(c, kind, label))));
    if (template != null && context.mounted) await _finish(context, template);
  }

  Future<void> _finish(BuildContext context, Map<String, dynamic> template) async {
    final existing = jobs.where((j) => BackupJobEditPage.sameSource(j, template)).firstOrNull;
    var edit = false;
    if (existing != null) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Auftrag gibt es schon'),
          content: Text('„${existing['name']}“ sichert diese Quelle bereits. Weitere Orte lassen sich dort ergänzen.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Trotzdem neu')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Vorhandenen öffnen')),
          ],
        ),
      );
      if (choice == null || !context.mounted) return;
      edit = choice;
    }
    final saved =
        edit ? await BackupJobEditPage.copy(context, existing!) : await BackupJobEditPage.createNew(context, template);
    if (saved && context.mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final multi = context.session.hasCapability('backup-multi-target'), mobile = context.session.hasCapability('backup-mobile');
    return Scaffold(
      appBar: AppBar(title: const Text('Was soll gesichert werden?')),
      body: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
        for (final (kind, label, hint) in _kinds)
          Builder(builder: (context) {
            final supported = kind == 'mdm_device' ? mobile : multi || (kind != 'nas_task' && kind != 'pve');
            return ListTile(
              enabled: supported,
              leading: Icon(backupKindIcon(kind)),
              title: Text(label),
              subtitle: Text(supported ? hint : 'Braucht ein Server-Update (ab ${kind == 'mdm_device' ? '0.80.0' : '0.48.0'})'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pickKind(context, kind, label),
            );
          }),
      ]),
    );
  }
}

/// Liste der Quellen einer Art; liefert die Vorlage der gewählten.
class _SourcePage extends StatelessWidget {
  final String title;
  final String empty;
  final Future<List<_Source>> Function(BuildContext context) load;
  const _SourcePage({required this.title, required this.empty, required this.load});

  Future<void> _tap(BuildContext context, _Source s) async {
    final nav = Navigator.of(context);
    if (s.template != null) {
      nav.pop(s.template);
      return;
    }
    final t = await nav.push<Map<String, dynamic>>(MaterialPageRoute(
        builder: (_) => _SourcePage(title: s.title, empty: empty, load: (_) => s.children!())));
    if (t != null) nav.pop(t);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: AsyncView<List<_Source>>(
          load: () => load(context),
          builder: (context, list, reload) => RefreshIndicator(
            onRefresh: reload,
            child: list.isEmpty
                ? ListView(children: [EmptyState(icon: Icons.search_off_rounded, title: 'Nichts gefunden', text: empty)])
                : ListView(children: [
                    for (final s in list)
                      ListTile(
                        title: Text(s.title),
                        subtitle: s.subtitle.isEmpty ? null : Text(s.subtitle),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _tap(context, s),
                      ),
                  ]),
          ),
        ),
      );
}
