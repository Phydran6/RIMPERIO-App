// ---------------------------------------------------------------------------
// Datei:        lib/screens/patch_snapshots_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.15.14.00.00
//
// Beschreibung: Offene Sicherungen der Patch-Läufe (Proxmox-Snapshot oder
//               vzdump) mit Löschtermin und Stand; mehrere auswählen und auf
//               einmal löschen – mit Prüfung aller Systeme des Rechners oder
//               ausdrücklich ohne. Der Server löscht je VM eine nach der
//               anderen und zählt eine Sicherung erst als gelöscht, wenn sie
//               in Proxmox wirklich weg ist (ab Server 0.32.0, Fähigkeit
//               „snapshot-bulk-delete“). Quellen: /api/app/patching/snapshots,
//               /api/app/patching/snapshots/delete.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

class PatchSnapshotsPage extends StatefulWidget {
  const PatchSnapshotsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PatchSnapshotsPage()));

  @override
  State<PatchSnapshotsPage> createState() => _PatchSnapshotsPageState();
}

class _PatchSnapshotsPageState extends State<PatchSnapshotsPage> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();
  final Set<int> _selected = {};
  bool _busy = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final items = ((await context.session.api!.getJson('/api/app/patching/snapshots'))['items'] as List)
        .cast<Map<String, dynamic>>();
    // Auswahl auf das beschränken, was noch löschbar ist.
    final open = {for (final s in items) if (_selectable(s)) s['run_id'] as int};
    _selected.retainAll(open);
    // Solange gelöscht oder geprüft wird, von selbst nachladen.
    _timer?.cancel();
    if (items.any((s) => s['state'] == 'deleting' || s['state'] == 'checking')) {
      _timer = Timer(const Duration(seconds: 15), () => _key.currentState?.reload());
    }
    return items;
  }

  static bool _selectable(Map<String, dynamic> s) => s['state'] != 'deleting';

  Future<void> _delete({required bool force}) async {
    final n = _selected.length;
    final ok = await confirmDialog(
      context,
      '$n Sicherung${n == 1 ? '' : 'en'} löschen?',
      force
          ? 'OHNE Prüfung: die Sicherungen werden gelöscht, auch wenn nicht alle Systeme laufen. '
              'Danach gibt es keinen Rückweg mehr.'
          : 'Vorher werden jeweils alle Systeme des Rechners geprüft – gelöscht wird nur, wenn alle laufen. '
              'Je VM wird eine Sicherung nach der anderen gelöscht.',
      action: 'Löschen',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await context.session.api!
          .postJson('/api/app/patching/snapshots/delete', {'run_ids': _selected.toList(), 'force': force});
      final failed = ((r['items'] as List?) ?? const []).cast<Map<String, dynamic>>().where((i) => i['ok'] != true);
      if (mounted) {
        showInfo(
            context,
            '${r['queued']} zum Löschen vorgemerkt.'
            '${failed.isEmpty ? '' : ' Nicht möglich: ${failed.map((i) => '#${i['run_id']} (${i['error']})').join(', ')}'}');
      }
      _selected.clear();
      await _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    return Scaffold(
      appBar: AppBar(title: Text(_selected.isEmpty ? 'Sicherungen' : '${_selected.length} ausgewählt'), actions: [
        if (_selected.isNotEmpty)
          IconButton(
            tooltip: 'Auswahl aufheben',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => setState(_selected.clear),
          ),
      ]),
      body: AsyncView<List<Map<String, dynamic>>>(
        key: _key,
        load: _load,
        builder: (context, items, reload) {
          final selectable = items.where(_selectable).map((s) => s['run_id'] as int).toList();
          return RefreshIndicator(
            onRefresh: reload,
            child: items.isEmpty
                ? ListView(children: const [
                    EmptyState(
                        icon: Icons.photo_camera_outlined,
                        title: 'Keine offenen Sicherungen',
                        text: 'Snapshots vor Patch-Läufen werden nach der Frist von selbst gelöscht.'),
                  ])
                : ListView(children: [
                    if (admin)
                      CheckboxListTile(
                        title: const Text('Alle auswählen'),
                        value: selectable.isNotEmpty && selectable.every(_selected.contains),
                        onChanged: selectable.isEmpty
                            ? null
                            : (v) => setState(() => v == true ? _selected.addAll(selectable) : _selected.clear()),
                      ),
                    const Divider(height: 1),
                    for (final s in items) _tile(context, s, admin),
                    const SizedBox(height: 96),
                  ]),
          );
        },
      ),
      bottomNavigationBar: admin && _selected.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: _red),
                      onPressed: _busy ? null : () => _delete(force: false),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: Text('${_selected.length} löschen'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    enabled: !_busy,
                    tooltip: 'Mehr',
                    onSelected: (_) => _delete(force: true),
                    itemBuilder: (_) => const [PopupMenuItem(value: 'force', child: Text('Ohne Prüfung löschen'))],
                  ),
                ]),
              ),
            )
          : null,
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> s, bool admin) {
    final id = s['run_id'] as int;
    final can = admin && _selectable(s);
    final (String text, Color? color) = switch (s['state']) {
      'deleting' => ('wird gerade gelöscht …', context.cs.primary),
      'checking' => ('Systeme werden geprüft …', context.cs.primary),
      'kept' => ('wird behalten', _amber),
      _ => (s['delete_after'] == null ? 'nach erfolgreicher Prüfung' : 'löscht ${fullTime(s['delete_after'] as String?)}', null),
    };
    return ListTile(
      onTap: can ? () => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id)) : null,
      leading: admin
          ? Checkbox(
              value: _selected.contains(id),
              onChanged: can ? (v) => setState(() => v == true ? _selected.add(id) : _selected.remove(id)) : null)
          : const Icon(Icons.photo_camera_outlined),
      title: Text('${s['host']} · ${s['mode'] == 'backup' ? 'vzdump' : 'Snapshot'}'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${s['name']} · VM ${s['vmid']} auf ${s['node']} · Lauf #$id · ${relativeTime(s['created_at'] as String?)}',
            maxLines: 2, overflow: TextOverflow.ellipsis),
        Text(text, style: TextStyle(color: color)),
        if (s['error'] != null) Text('${s['error']}', style: const TextStyle(color: _red, fontSize: 12)),
      ]),
      isThreeLine: true,
    );
  }
}
