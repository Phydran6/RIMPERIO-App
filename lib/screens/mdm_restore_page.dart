// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_restore_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.20.19.00
//
// Beschreibung: Gesichertes eines Android-Handys zurückholen: Kontakte,
//               Kalender, Anrufliste, SMS, Hintergrundbild und Einstellungen
//               nach Stand, einzelne Apps, und alles zusammen auf ein anderes
//               Handy (neu, zurückgesetzt oder das alte ist kaputt). Quelle:
//               /api/mdm/devices/{id}/{data,backups,transfer} (ab Server 0.86.0,
//               Fähigkeit „mdm-data-backup“; Apps schon ab 0.70.0).
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'nas_page.dart' show fmtBytes;

/// Im Thema sind Knöpfe so breit wie die Seite – hier stehen sie neben anderen.
final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40));

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

/// Steht überall dort, wo ein älterer Server nicht mitkommt.
const backupNeedsServer = 'Dafür braucht der Server RIMPERIO 0.86.0 oder neuer – bitte zuerst unter „RIMPERIO-Server“ aktualisieren.';

typedef _Row = Map<String, dynamic>;

String _on(String? iso) {
  final t = parseServerTime(iso);
  return t == null ? '–' : DateFormat('dd.MM.yyyy, HH:mm').format(t);
}

String _files(int n) => n == 1 ? 'eine Datei' : '${fmtInt(n)} Dateien';

/// Der Server hat alles bereitgestellt, das letzte Wort hat die Person am Handy.
Future<void> _goOnAtThePhone(BuildContext context, String text) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
          title: const Text('Es geht am Handy weiter'),
          content: SingleChildScrollView(child: Text(text)),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Verstanden'))],
        ));

// ---------------------------------------------------------------------------
// Kontakte, Kalender, Anrufliste, SMS, Hintergrundbild, Einstellungen
// ---------------------------------------------------------------------------
/// Alle Stände einer Art. Was darin steht, zeigt der Server niemandem – nur, wie viel es ist.
class MdmDataPage extends StatelessWidget {
  final int id;
  final String name, kind, title;
  const MdmDataPage({super.key, required this.id, required this.name, required this.kind, required this.title});

  String get _how => switch (kind) {
        'wallpaper' => 'Das Hintergrundbild von damals ersetzt das jetzige.',
        'settings' => 'Das Handy wird so eingestellt wie damals. Was schon so ist, bleibt.',
        'sms' => 'Dazu kommt nur, was am Handy fehlt. Eintragen lässt Android SMS nur, wenn die Person am Handy zustimmt. Dort geht es danach weiter.',
        _ => 'Dazu kommt nur, was am Handy fehlt. Was schon da ist, bleibt, wie es ist.',
      };

  /// [attended]: Die Person am Handy muss mitmachen.
  Future<void> _restore(BuildContext context, Map v, Future<void> Function() reload, {required bool attended}) async {
    if (!await confirmDialog(context, '$title zurückholen?', '${v['text']}, Stand vom ${_on(v['created_at'] as String?)}.\n\n$_how', action: 'Zurückholen') || !context.mounted) return;
    try {
      final out = await context.session.api!.postJson('/api/mdm/data/${v['id']}/restore', {});
      if (!context.mounted) return;
      if (attended) {
        await _goOnAtThePhone(context, '${out['text']}');
      } else {
        showInfo(context, '${out['text']}');
      }
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    await reload();
  }

  Future<void> _delete(BuildContext context, String title, String path, Future<void> Function() reload) async {
    if (!await confirmDialog(context, title, 'Am Handy ändert sich nichts.', action: 'Löschen', danger: true) || !context.mounted) return;
    try {
      await context.session.api!.delete(path);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    await reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title),
          Text(name, style: context.tt.bodySmall),
        ])),
        body: AsyncView<_Row>(
          load: () => context.session.api!.getJson('/api/mdm/devices/$id/data'),
          builder: (context, data, reload) {
            final k = (data['kinds'] as List).cast<Map>().firstWhere((k) => k['key'] == kind), versions = (k['versions'] as List).cast<Map>();
            final open = '${k['error'] ?? ''}';
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
                if (k['state'] == 'disabled')
                  const NoteCard(Icons.pause_circle_outline_rounded, _amber, 'Ausgeschaltet', 'Neue Stände kommen erst wieder, wenn es unter „Was gesichert wird“ eingeschaltet ist.')
                else if (open.isNotEmpty)
                  NoteCard(Icons.info_outline_rounded, k['state'] == 'waiting' || k['state'] == 'empty' ? context.cs.primary : _amber, 'Stand am Handy', open),
                if (versions.isEmpty)
                  const EmptyState(icon: Icons.inbox_outlined, title: 'Noch kein Stand')
                else ...[
                  SectionHeader(versions.length == 1 ? 'Ein Stand' : '${versions.length} Stände'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (final (n, v) in versions.indexed) ...[
                        if (n > 0) const Divider(height: 1, indent: 16),
                        ListTile(
                          title: Text('${v['text']}'),
                          subtitle: Text([
                            '${_on(v['created_at'] as String?)}${v['seen_at'] == v['created_at'] ? '' : ', unverändert bis ${_on(v['seen_at'] as String?)}'}',
                            if ('${v['note'] ?? ''}'.isNotEmpty) '${v['note']}',
                          ].join('\n')),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Mehr',
                            onSelected: (what) => what == 'restore'
                                ? _restore(context, v, reload, attended: k['attended'] == true)
                                : _delete(context, 'Diesen Stand löschen?', '/api/mdm/data/${v['id']}', reload),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'restore', child: Text('Zurückholen')),
                              PopupMenuItem(value: 'delete', child: Text('Vom Server löschen')),
                            ],
                          ),
                          onTap: () => _restore(context, v, reload, attended: k['attended'] == true),
                        ),
                      ],
                    ]),
                  ),
                  Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(_how, style: context.tt.bodySmall)),
                  if (kind != 'settings')
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text('Der Inhalt liegt verschlüsselt auf dem Server. Hier ist nur zu sehen, wie viel es ist.', style: context.tt.bodySmall)),
                  if (versions.length > 1)
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                            onPressed: () => _delete(context, 'Alle Stände löschen?', '/api/mdm/devices/$id/data?kind=$kind', reload),
                            child: const Text('Alle Stände löschen', style: TextStyle(color: _red)))),
                ],
              ]),
            );
          },
        ),
      );
}

// ---------------------------------------------------------------------------
// Apps
// ---------------------------------------------------------------------------
/// Gesicherte Apps eines Handys. [only]: Der Server kennt noch keine anderen Sicherungen, darum stehen Stand und „Jetzt sichern“ hier.
class MdmAppBackupsPage extends StatefulWidget {
  final int id;
  final String name;
  final bool only;
  const MdmAppBackupsPage({super.key, required this.id, required this.name, this.only = false});

  @override
  State<MdmAppBackupsPage> createState() => _MdmAppBackupsPageState();
}

class _MdmAppBackupsPageState extends State<MdmAppBackupsPage> {
  String _query = '';

  Future<void> _run() async {
    try {
      await context.session.api!.postJson('/api/mdm/devices/${widget.id}/backups/run', {});
      if (mounted) showInfo(context, 'Das Handy sichert jetzt – nur im WLAN.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _open(List<_Row> versions, Future<void> Function() reload) async {
    final out = await showModalBottomSheet<(String, _Row)>(
        context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true, builder: (_) => _AppSheet(versions));
    if (out == null || !mounted) return;
    final (what, b) = out;
    final api = context.session.api!;
    try {
      if (what == 'delete') {
        if (!await confirmDialog(context, 'Diesen Stand löschen?', '${b['name']} ${b['version']}, ${_on(b['created_at'] as String?)}. Am Handy ändert sich nichts.', action: 'Löschen', danger: true)) return;
        await api.delete('/api/mdm/backups/${b['id']}');
        await reload();
      } else {
        final parts = await showDialog<Map<String, bool>>(context: context, builder: (_) => _RestoreDialog(b));
        if (parts == null) return;
        await api.postJson('/api/mdm/backups/${b['id']}/restore', parts);
        if (mounted) showInfo(context, '„${b['name']}“ wird wiederhergestellt. Das Ergebnis steht im Verlauf.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.only ? 'Sicherungen' : 'Gesicherte Apps'),
          Text(widget.name, style: context.tt.bodySmall),
        ])),
        body: AsyncView<_Row>(
          load: () => context.session.api!.getJson('/api/mdm/devices/${widget.id}/backups'),
          builder: (context, data, reload) {
            final last = (data['last'] as Map?) ?? const {}, failed = ((last['failed'] as List?) ?? const []).cast<Map>();
            final apps = <String, List<_Row>>{};
            for (final b in (data['rows'] as List).cast<_Row>()) {
              if ('${b['name']} ${b['package']}'.toLowerCase().contains(_query)) (apps['${b['package']}'] ??= []).add(b);
            }
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
                if (widget.only) ...[
                  ListTile(
                      title: Text(last['at'] == null ? 'Noch nie gesichert' : 'Gesichert ${relativeTime(last['at'] as String?)}'),
                      subtitle: Text('${fmtBytes(data['used'] as num?)} auf dem Server'),
                      trailing: data['active'] == true && data['ready'] == true && data['enrolled'] == true
                          ? FilledButton.tonal(style: _small, onPressed: _run, child: const Text('Jetzt sichern'))
                          : null),
                  NoteCard(Icons.system_update_rounded, context.cs.primary, 'Es geht noch mehr', 'Kontakte, Kalender, alle Bilder und Dateien, der Umzug auf ein neues Handy: $backupNeedsServer'),
                  for (final text in [data['problem'], last['error']])
                    if ('${text ?? ''}'.isNotEmpty) NoteCard(Icons.info_outline_rounded, _amber, 'Das ist noch offen', '$text'),
                ],
                if (failed.isNotEmpty)
                  Card(
                    margin: const EdgeInsets.only(top: 8),
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                        leading: const Icon(Icons.error_outline_rounded, color: _amber),
                        title: Text(failed.length == 1 ? 'Eine App nicht vollständig gesichert' : '${failed.length} Apps nicht vollständig gesichert'),
                        children: [for (final f in failed) ListTile(dense: true, title: Text('${'${f['name'] ?? ''}'.isEmpty ? f['package'] : f['name']}'), subtitle: Text('${f['text']}'))]),
                  ),
                if (apps.length > 8 || _query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'App suchen', isDense: true),
                        onChanged: (v) => setState(() => _query = v.trim().toLowerCase())),
                  ),
                if (apps.isEmpty)
                  EmptyState(
                      icon: Icons.inbox_outlined,
                      title: _query.isEmpty ? 'Noch keine Sicherung' : 'Nichts gefunden',
                      text: _query.isEmpty ? 'Das Handy sichert einmal am Tag im WLAN am Ladekabel.' : null)
                else
                  Card(
                    margin: const EdgeInsets.only(top: 12),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (final (n, versions) in apps.values.indexed) ...[
                        if (n > 0) const Divider(height: 1, indent: 16),
                        ListTile(
                            title: Text('${versions.first['name']} ${versions.first['version']}'),
                            subtitle: Text([
                              relativeTime(versions.first['created_at'] as String?),
                              fmtBytes(versions.first['size'] as num?),
                              if (versions.length > 1) '${versions.length} Stände',
                              if (versions.first['complete'] != true) 'unvollständig',
                              '${versions.first['note'] ?? ''}',
                            ].where((v) => v.isNotEmpty).join(' · ')),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _open(versions, reload)),
                      ],
                    ]),
                  ),
              ]),
            );
          },
        ),
      );
}

/// Die Stände einer App: zurückspielen oder löschen.
class _AppSheet extends StatelessWidget {
  final List<_Row> versions;
  const _AppSheet(this.versions);

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 24), children: [
        ListTile(title: Text('${versions.first['name']}', style: context.tt.titleLarge), subtitle: Text('${versions.first['package']}')),
        for (final b in versions)
          ListTile(
            title: Text('Version ${b['version']}'),
            subtitle: Text([
              _on(b['created_at'] as String?),
              [
                fmtBytes(b['size'] as num?),
                if ((b['permissions'] as int? ?? 0) > 0) b['permissions'] == 1 ? 'ein Recht' : '${b['permissions']} Rechte',
                if ((b['files'] as int? ?? 0) > 0) _files(b['files'] as int),
              ].join(' · '),
              if (b['complete'] != true) 'Unvollständig: Dateien fehlen auf dem Server.',
              if ('${b['note'] ?? ''}'.isNotEmpty) '${b['note']}',
            ].join('\n')),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Vom Server löschen', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => Navigator.pop(context, ('delete', b))),
              FilledButton.tonal(style: _small, onPressed: b['complete'] == true ? () => Navigator.pop(context, ('restore', b)) : null, child: const Text('Zurückholen')),
            ]),
          ),
      ]);
}

/// Was soll zurück? Liefert die Angaben für den Server.
class _RestoreDialog extends StatefulWidget {
  final Map<String, dynamic> backup;
  const _RestoreDialog(this.backup);
  @override
  State<_RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<_RestoreDialog> {
  late final Map<String, bool> _parts = {'app': true, 'permissions': (widget.backup['permissions'] as int? ?? 0) > 0, 'files': false, 'replace': false};

  Widget _check(String key, String title, [String? below]) => CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: below == null ? null : Text(below),
      value: _parts[key],
      onChanged: (v) => setState(() {
            _parts[key] = v == true;
            if (key == 'app' && v != true) _parts['replace'] = false;
          }));

  @override
  Widget build(BuildContext context) {
    final b = widget.backup;
    return AlertDialog(
      title: Text('${b['name']} wiederherstellen'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Version ${b['version']}, gesichert ${relativeTime(b['created_at'] as String?)}'),
          _check('app', 'App installieren'),
          if ((b['permissions'] as int? ?? 0) > 0) _check('permissions', 'Rechte wieder setzen'),
          if ((b['files'] as int? ?? 0) > 0) _check('files', 'Dateien zurücklegen', 'Überschreibt gleichnamige Dateien am Gerät.'),
          if (_parts['app']!)
            _check('replace', 'Neuere Fassung vorher entfernen', 'Dabei gehen die Daten in der App verloren – Anmeldungen, Chats, Spielstände.'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
            style: _small,
            onPressed: _parts['app']! || _parts['permissions']! || _parts['files']! ? () => Navigator.pop(context, _parts) : null,
            child: const Text('Wiederherstellen')),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Auf ein anderes Handy
// ---------------------------------------------------------------------------
/// Auf dieses Handy wird gerade etwas geholt.
class TransferCard extends StatelessWidget {
  final Map order;
  final String to;
  final Future<void> Function() onDone;
  const TransferCard(this.order, {super.key, required this.to, required this.onDone});

  Future<void> _cancel(BuildContext context) async {
    if (!await confirmDialog(context, 'Abbrechen?', 'Was schon auf dem Handy ist, bleibt dort. Der Rest kommt nicht mehr.', action: 'Nicht weiter übertragen', danger: true) ||
        !context.mounted) {
      return;
    }
    try {
      await context.session.api!.delete('/api/mdm/commands/${order['id']}');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    await onDone();
  }

  @override
  Widget build(BuildContext context) {
    final said = '${(order['result'] as Map?)?['text'] ?? ''}', from = '${(order['payload'] as Map?)?['name'] ?? ''}';
    return NoteCard(
        Icons.phonelink_ring_rounded,
        context.cs.primary,
        'Übertragung auf „$to“',
        said.isEmpty
            ? 'Der Stand von „$from“ steht bereit. Am Handy erscheint ein Hinweis: antippen und auf „Jetzt zurückholen“ gehen.'
            : 'Vom Handy „$from“. Stand: $said',
        actions: [TextButton(onPressed: () => _cancel(context), child: const Text('Abbrechen'))]);
  }
}

/// Alles Gesicherte eines Handys auf ein anderes holen, auch von einem, das es nicht mehr gibt.
class MdmTransferPage extends StatefulWidget {
  final int? from, to;
  const MdmTransferPage({super.key, this.from, this.to});

  static Future<void> open(BuildContext context, {int? from, int? to}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmTransferPage(from: from, to: to)));

  @override
  State<MdmTransferPage> createState() => _MdmTransferPageState();
}

class _MdmTransferPageState extends State<MdmTransferPage> {
  List<_Row>? _devices;
  Object? _error;
  late int? _from = widget.from, _to = widget.to;

  /// Was der Server für dieses Paar anbietet; [_offerError], falls er nicht will.
  _Row? _offer;
  Object? _offerError;
  final _picked = <String>{};
  int _round = 0;
  bool _busy = false;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    _timer = pollWhileVisible(const Duration(seconds: 5), () {
      if (_offer?['running'] != null) _ask(quiet: true);
    });
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool _full(Map d) => (d['backups'] as int? ?? 0) > 0 || ((d['media'] as Map?)?['present'] as int? ?? 0) > 0 || ((d['data'] as List?) ?? const []).any((k) => '${(k as Map)['text'] ?? ''}'.isNotEmpty);
  List<_Row> get _sources => _devices!.where((d) => _full(d)).toList();
  List<_Row> get _targets => _devices!.where((d) => d['enrolled'] == true && d['supported'] == true).toList();

  Future<void> _load() async {
    try {
      final got = await context.session.api!.getJson('/api/mdm/backups');
      if (!mounted) return;
      setState(() {
        _devices = (got['devices'] as List).cast<_Row>();
        _error = null;
        // Gibt es nur eine Möglichkeit, steht sie gleich da.
        final targets = _targets.where((d) => d['device_id'] != _from).toList(), sources = _sources.where((d) => d['device_id'] != _to).toList();
        if (_to == null && targets.length == 1) _to = targets.first['device_id'] as int;
        if (_from == null && sources.length == 1) _from = sources.first['device_id'] as int;
      });
      await _ask();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// [quiet]: nur der Fortschritt – was ausgewählt ist, bleibt.
  Future<void> _ask({bool quiet = false}) async {
    if (_from == null || _to == null) return;
    final mine = ++_round;
    if (!quiet) {
      setState(() {
        _offer = null;
        _offerError = null;
      });
    }
    try {
      final got = await context.session.api!.getJson('/api/mdm/devices/$_from/transfer', {'to': _to});
      if (!mounted || mine != _round) return;
      setState(() {
        _offer = got;
        if (quiet) return;
        _picked
          ..clear()
          ..addAll([
            if ((got['apps'] as Map)['count'] != 0) 'apps',
            if ((got['files'] as Map)['count'] != 0) 'files',
            for (final d in (got['data'] as List).cast<Map>())
              if (d['possible'] == true) '${d['kind']}',
          ]);
      });
    } catch (e) {
      if (mounted && mine == _round && !quiet) setState(() => _offerError = e);
    }
  }

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      final out = await context.session.api!.postJson('/api/mdm/devices/$_from/transfer', {
        'device_id': _to,
        'apps': _picked.contains('apps'),
        'files': _picked.contains('files'),
        'data': [for (final k in _picked) if (k != 'apps' && k != 'files') k],
      });
      if (!mounted) return;
      await _goOnAtThePhone(context, (out['text'] as List).join('\n\n'));
      await _ask();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(Map d) => ['${d['name']}', if ('${d['user_name'] ?? ''}'.isNotEmpty && !'${d['name']}'.contains('${d['user_name']}')) '(${d['user_name']})', if (d['enrolled'] != true) '– nicht mehr verbunden'].join(' ');

  Widget _choice(String label, List<_Row> rows, int? value, ValueChanged<int?> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: DropdownButtonFormField<int>(
            initialValue: rows.any((d) => d['device_id'] == value) ? value : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [for (final d in rows) DropdownMenuItem(value: d['device_id'] as int, child: Text(_name(d), overflow: TextOverflow.ellipsis))],
            onChanged: _busy ? null : onChanged),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Auf ein anderes Handy')),
        body: _devices == null
            ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorState(error: _error, onRetry: _load))
            : ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
                const Padding(
                    padding: EdgeInsets.fromLTRB(4, 8, 4, 4),
                    child: Text('Für ein neues Handy, oder wenn das alte kaputt oder zurückgesetzt ist. Das neue Handy zuerst ganz normal mit RIMPERIO verbinden.')),
                _choice('Von', _sources, _from, (v) {
                  setState(() => _from = v);
                  _ask();
                }),
                _choice('Auf', _targets, _to, (v) {
                  setState(() => _to = v);
                  _ask();
                }),
                if (_from == null || _to == null)
                  const Padding(padding: EdgeInsets.fromLTRB(4, 16, 4, 0), child: Text('Bitte beide Handys auswählen.'))
                else if (_offerError != null)
                  ErrorState(error: _offerError, onRetry: _ask)
                else if (_offer == null)
                  const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                else
                  ..._plan(_offer!),
              ]),
      );

  List<Widget> _plan(_Row offer) {
    final reason = '${offer['reason'] ?? ''}', running = offer['running'], apps = offer['apps'] as Map, files = offer['files'] as Map;
    final data = (offer['data'] as List).cast<Map>(), to = '${_devices!.firstWhere((d) => d['device_id'] == _to)['name']}';
    if (reason.isNotEmpty) return [NoteCard(Icons.info_outline_rounded, _amber, 'Das geht noch nicht', reason)];
    if (running is Map) return [const SizedBox(height: 8), TransferCard(running, to: to, onDone: _ask)];
    final count = apps['count'] as int, many = files['count'] as int;
    Widget row(String key, String title, String below, {bool possible = true}) => CheckboxListTile(
        title: Text(title),
        subtitle: Text(below),
        value: _picked.contains(key),
        onChanged: possible && !_busy ? (v) => setState(() => v == true ? _picked.add(key) : _picked.remove(key)) : null);
    final rows = [
      if (count > 0) row('apps', 'Apps', '${count == 1 ? 'Eine App' : '$count Apps'} · ${fmtBytes(apps['size'] as num?)}${offer['manual'] == true ? '\nAndroid fragt am neuen Handy bei jeder App einmal nach.' : ''}'),
      for (final d in data)
        row('${d['kind']}', '${d['label']}',
            d['possible'] == true ? '${d['text']} · ${relativeTime(d['seen_at'] as String?)}' : '${d['reason'] ?? 'Nur auf ein Handy derselben Person. Tragen Sie dort zuerst dieselbe Person ein.'}',
            possible: d['possible'] == true),
      if (many > 0) row('files', 'Bilder und Dateien', '${many == 1 ? 'Eine Datei' : '${fmtInt(many)} Dateien'} · ${fmtBytes(files['size'] as num?)}\nWas schon da ist, wird übersprungen.'),
    ];
    if (rows.isEmpty) return const [EmptyState(icon: Icons.inbox_outlined, title: 'Von diesem Handy ist noch nichts gesichert')];
    return [
      SectionHeader(_from == _to ? 'Zurück auf dasselbe Handy' : 'Was mitkommt'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (n, r) in rows.indexed) ...[if (n > 0) const Divider(height: 1, indent: 16), r],
        ]),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: FilledButton(onPressed: _picked.isEmpty || _busy ? null : _start, child: Text(_from == _to ? 'Zurückholen' : 'Auf „$to“ übertragen')),
      ),
    ];
  }
}
