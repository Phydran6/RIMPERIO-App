// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.27.20.00.00
//
// Beschreibung: Mobilgeräte (MDM) — Liste mit Suche und Verstößen, Gerät mit
//               Zustand, Regeln, Richtlinien, Apps, Verlauf und Fernbefehlen
//               (sperren, Verloren-Modus, zurücksetzen …), Freigaben und
//               Einladungen mit QR-Code. Family: Familiengeräte und Kindersicherung
//               getrennt, dazu App-Sicherungen (ab Server 0.70.0). Quelle: /api/mdm
//               (ab Server 0.65.0, Fähigkeit „mdm“). Richtlinien und Einrichtung stehen in der
//               Weboberfläche.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Im Thema sind Knöpfe so breit wie die Seite – hier stehen sie neben anderen.
final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40));

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

(String, Color?) _compliance(String? v) => switch (v) {
      'ok' => ('in Ordnung', _green),
      'grace' => ('Frist läuft', _amber),
      'violation' => ('Verstoß', _red),
      _ => ('ungeprüft', null),
    };

String _system(Map d) {
  final name = switch (d['platform']) { 'ios' => 'iOS', 'ipados' => 'iPadOS', 'android' => 'Android', _ => '' };
  return '$name ${d['os_version'] ?? ''}'.trim();
}

IconData _icon(Map d) => d['platform'] == 'ipados' ? Icons.tablet_mac_rounded : d['platform'] == 'android' ? Icons.phone_android_rounded : Icons.phone_iphone_rounded;

String _size(num? v) => v == null || v < 1e6 ? '< 1 MB' : v < 1e9 ? '${(v / 1e6).round()} MB' : '${(v / 1e9).toStringAsFixed(1)} GB';

typedef _Rows = List<Map<String, dynamic>>;

class MdmPage extends StatefulWidget {
  const MdmPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MdmPage()));

  @override
  State<MdmPage> createState() => _MdmPageState();
}

class _MdmPageState extends State<MdmPage> {
  final _view = GlobalKey<AsyncViewState<(_Rows, _Rows, String)>>();
  String _query = '';
  bool _onlyBad = false;

  /// null = alle, false = Familiengeräte, true = Kindersicherung (nur Family)
  bool? _child;

  @override
  Widget build(BuildContext context) {
    final s = context.session, api = s.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Mobilgeräte')),
      floatingActionButton: s.isAdmin
          ? FloatingActionButton.extended(
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MdmInvitePage()));
                _view.currentState?.reload();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Gerät hinzufügen'))
          : null,
      body: AsyncView<(_Rows, _Rows, String)>(
        key: _view,
        load: () async {
          final got = await Future.wait([
            api.getRaw('/api/mdm/devices', {'status': 'enrolled'}),
            if (s.isAdmin) api.getRaw('/api/mdm/approvals'),
          ]);
          final org = s.hasCapability('mdm-areas') ? await api.getJson('/api/mdm/org') : const <String, dynamic>{};
          return ((got[0] as List).cast<Map<String, dynamic>>(), s.isAdmin ? (got[1] as List).cast<Map<String, dynamic>>() : <Map<String, dynamic>>[],
              '${(org['settings'] as Map?)?['mode'] ?? ''}');
        },
        builder: (context, data, reload) {
          final bad = data.$1.where((d) => d['compliance'] == 'violation').length;
          final q = _query.toLowerCase();
          final shown = data.$1
              .where((d) => !_onlyBad || d['compliance'] == 'violation')
              .where((d) => _child == null || (d['child'] != null) == _child)
              .where((d) => '${d['display_name']} ${d['user_name']} ${d['serial']} ${d['model']}'.toLowerCase().contains(q))
              .toList();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
              for (final c in data.$2) _Approval(c, onDone: reload),
              if (data.$1.isEmpty)
                const EmptyState(
                    icon: Icons.phonelink_setup_rounded,
                    title: 'Noch kein Mobilgerät',
                    text: 'Zuerst in der Weboberfläche einrichten: Mobilgeräte → Einrichtung.')
              else ...[
                TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Name, Person oder Seriennummer'),
                    onChanged: (v) => setState(() => _query = v.trim())),
                if (bad > 0)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                          alignment: Alignment.centerLeft,
                          child: FilterChip(
                              label: Text(bad == 1 ? 'Ein Verstoß' : '$bad Verstöße'),
                              selected: _onlyBad,
                              onSelected: (v) => setState(() => _onlyBad = v)))),
                if (data.$3 == 'home')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 8, children: [
                      for (final (value, label) in const [(null, 'Alle'), (false, 'Familiengeräte'), (true, 'Kindersicherung')])
                        ChoiceChip(label: Text(label), selected: _child == value, onSelected: (_) => setState(() => _child = value)),
                    ]),
                  )
                else if (data.$3 == 'company')
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text('Betriebsart: Enterprise', style: Theme.of(context).textTheme.bodySmall)),
                const SizedBox(height: 8),
              ],
              for (final d in shown)
                ListTile(
                  leading: Icon(_icon(d)),
                  title: Text('${d['display_name']}'),
                  subtitle: Text([d['user_name'], if (d['child'] is Map) 'Kindersicherung: ${(d['child'] as Map)['name']}', _system(d), 'gesehen ${relativeTime(d['last_seen_at'] as String?)}']
                      .where((v) => '${v ?? ''}'.isNotEmpty)
                      .join(' · ')),
                  trailing: d['lost_mode'] == true
                      ? const Pill('Verloren', color: _red)
                      : d['compliance'] == 'ok'
                          ? null
                          : Pill(_compliance(d['compliance'] as String?).$1, color: _compliance(d['compliance'] as String?).$2 ?? context.cs.outline),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmDevicePage(id: d['id'] as int)));
                    await reload();
                  },
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// Ein Befehl wartet auf die zweite Person.
class _Approval extends StatelessWidget {
  final Map<String, dynamic> c;
  final Future<void> Function() onDone;
  const _Approval(this.c, {required this.onDone});

  Future<void> _decide(BuildContext context, String decision) async {
    final name = '${(c['device'] as Map)['display_name']}';
    if (decision == 'approve' && !await confirmDialog(context, '${c['label']}?', 'Gerät: $name', action: 'Freigeben', danger: true)) return;
    if (!context.mounted) return;
    try {
      await context.session.api!.postJson('/api/mdm/approvals/${c['id']}/$decision', {});
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    await onDone();
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c['label']}: ${(c['device'] as Map)['display_name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(c['own'] == true ? 'Ihr Auftrag – freigeben muss jemand anderes.' : 'Beauftragt von ${c['created_by']}, wartet auf Freigabe.'),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(onPressed: () => _decide(context, 'reject'), child: Text(c['own'] == true ? 'Zurückziehen' : 'Ablehnen')),
              if (c['own'] != true) ...[
                const SizedBox(width: 8),
                FilledButton(style: _small, onPressed: () => _decide(context, 'approve'), child: const Text('Freigeben')),
              ],
            ]),
          ]),
        ),
      );
}

class MdmDevicePage extends StatelessWidget {
  final int id;
  const MdmDevicePage({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Mobilgerät')),
      body: AsyncView<Map<String, dynamic>>(
        load: () => api.getJson('/api/mdm/devices/$id'),
        builder: (context, d, reload) {
          final compliance = _compliance(d['compliance'] as String?);
          final failed = ((d['compliance_detail'] as List?) ?? const []).whereType<Map>().where((r) => r['state'] == 'violation').toList();
          final policies = ((d['policies'] as List?) ?? const []).cast<Map>();
          final commands = ((d['commands'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final total = d['storage_total'] as num?, free = d['storage_free'] as num?;
          final facts = {
            'Person': d['user_name'],
            'System': _system(d),
            'Sicherheitsstand': d['security_patch'],
            'Modell': d['model'],
            'Seriennummer': d['serial'],
            'Verwaltung': [d['channel_label'], if (d['supervised'] == true) 'betreut'].join(', '),
            'Akku': d['battery'] == null ? '' : '${d['battery']} %',
            'Speicher frei': total == null || free == null ? '' : '${free.round()} von ${total.round()} GB',
            'Zuletzt gesehen': relativeTime(d['last_seen_at'] as String?),
          };
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              ListTile(
                  leading: Icon(_icon(d), size: 32),
                  title: Text('${d['display_name']}', style: Theme.of(context).textTheme.titleLarge),
                  subtitle: Text('${d['status_label']}')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  Pill('Regeln: ${compliance.$1}', color: compliance.$2 ?? context.cs.outline),
                  if (d['child'] is Map) Pill('Kindersicherung: ${(d['child'] as Map)['name']}', color: context.cs.primary),
                  if (d['lost_mode'] == true) const Pill('Verloren-Modus', color: _red),
                  if (d['quarantine'] == true) const Pill('in Quarantäne', color: _amber),
                ]),
              ),
              if ('${d['push_error'] ?? ''}'.isNotEmpty)
                ListTile(leading: const Icon(Icons.warning_amber_rounded), title: const Text('Lässt sich nicht wecken'), subtitle: Text('${d['push_error']}')),
              for (final r in failed)
                ListTile(leading: const Icon(Icons.gpp_bad_outlined, color: _red), title: Text('${r['label'] ?? r['rule'] ?? 'Regel'}'), subtitle: Text('${r['text'] ?? r['message'] ?? ''}')),
              for (final f in facts.entries)
                if ('${f.value ?? ''}'.isNotEmpty) ListTile(dense: true, title: Text(f.key), trailing: Text('${f.value}')),
              if (context.session.isAdmin && commands.isNotEmpty) ...[
                const SectionHeader('Befehle'),
                for (final c in commands)
                  ListTile(
                    dense: true,
                    enabled: '${c['blocked'] ?? ''}'.isEmpty,
                    title: Text('${c['label']}', style: c['danger'] == true && '${c['blocked'] ?? ''}'.isEmpty ? const TextStyle(color: _red) : null),
                    subtitle: '${c['blocked'] ?? ''}'.isNotEmpty ? Text('${c['blocked']}') : null,
                    onTap: () => _command(context, d, c, reload),
                  ),
              ],
              if (policies.isNotEmpty) const SectionHeader('Richtlinien'),
              for (final p in policies)
                ListTile(
                    dense: true,
                    title: Text('${p['name']}'),
                    subtitle: ((p['errors'] as List?) ?? const []).isEmpty ? null : Text((p['errors'] as List).join('\n')),
                    trailing: Text(_state('${p['status']}'))),
              const SectionHeader('Mehr'),
              if (context.session.isAdmin && context.session.hasCapability('mdm-app-backup') && d['app_backup'] == true)
                ListTile(
                    leading: const Icon(Icons.settings_backup_restore_rounded),
                    title: const Text('App-Sicherungen'),
                    subtitle: const Text('Apps sichern und wiederherstellen'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmBackupsPage(id: id, name: '${d['display_name']}')))),
              ListTile(
                  leading: const Icon(Icons.apps_rounded),
                  title: const Text('Apps'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, 'Apps', '/api/mdm/devices/$id/apps', _apps)),
              ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('Verlauf'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, 'Verlauf', '/api/mdm/devices/$id/history', _history)),
            ]),
          );
        },
      ),
    );
  }

  static Future<void> _push(BuildContext context, String title, String path, List<Widget> Function(Object?) rows) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => Scaffold(
              appBar: AppBar(title: Text(title)),
              body: AsyncView<Object?>(
                  load: () => context.session.api!.getRaw(path),
                  builder: (context, data, reload) {
                    final list = rows(data);
                    return RefreshIndicator(
                        onRefresh: reload,
                        child: ListView(children: list.isEmpty ? const [EmptyState(icon: Icons.inbox_outlined, title: 'Noch nichts da')] : list));
                  }))));

  static List<Widget> _apps(Object? data) => [
        for (final a in (data as List).cast<Map>().where((a) => a['system'] != true))
          ListTile(
              title: Text('${a['name']}'),
              subtitle: Text([a['version'], if (a['managed'] == true) 'verwaltet' else 'privat', a['error']].where((v) => '${v ?? ''}'.isNotEmpty).join(' · ')),
              trailing: a['update_available'] == true ? const Pill('Update', color: _amber) : null),
      ];

  static List<Widget> _history(Object? data) => [
        for (final c in ((data as Map)['commands'] as List).cast<Map>())
          ListTile(
              title: Text('${c['label']}'),
              subtitle: Text([_state('${c['status']}'), c['error'], c['created_by'], relativeTime(c['created_at'] as String?)]
                  .where((v) => '${v ?? ''}'.isNotEmpty)
                  .join(' · '))),
      ];

  Future<void> _command(BuildContext context, Map<String, dynamic> d, Map<String, dynamic> c, Future<void> Function() reload) async {
    final values = await showDialog<Map<String, Object?>>(context: context, builder: (_) => _CommandDialog(c, '${d['display_name']}'));
    if (values == null || !context.mounted) return;
    final name = '${d['display_name']}'.trim();
    var confirm = '';
    if (const ['wipe', 'unenroll'].contains(c['key'])) {
      if (!await confirmWord(context, '${c['label']}?', '${c['hint'] ?? ''}', name.toUpperCase()) || !context.mounted) return;
      confirm = name;
    }
    try {
      final out = await context.session.api!.postJson('/api/mdm/devices/$id/commands', {'kind': c['key'], 'values': values, 'confirm': confirm});
      if (!context.mounted) return;
      if (out['status'] == 'error') {
        showError(context, '${out['error'] ?? 'Das hat nicht geklappt.'}');
      } else {
        showInfo(context, out['status'] == 'approval' ? '${c['label']}: wartet auf die Freigabe durch eine zweite Person.' : '${c['label']}: beauftragt.');
      }
      await reload();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

String _state(String v) => switch (v) {
      'installed' => 'aktiv',
      'pending' || 'installing' => 'unterwegs',
      'partial' => 'teilweise',
      'failed' || 'error' => 'fehlgeschlagen',
      'skipped' => 'passt nicht',
      'removing' => 'wird entfernt',
      'queued' => 'wartet',
      'sent' => 'zugestellt',
      'notnow' => 'Gerät gesperrt, später',
      'approval' => 'wartet auf Freigabe',
      'done' => 'erledigt',
      'canceled' => 'abgebrochen',
      _ => v,
    };

/// Fragt die Angaben eines Befehls ab – die Felder nennt der Server.
class _CommandDialog extends StatefulWidget {
  final Map<String, dynamic> command;
  final String device;
  const _CommandDialog(this.command, this.device);
  @override
  State<_CommandDialog> createState() => _CommandDialogState();
}

class _CommandDialogState extends State<_CommandDialog> {
  late final List<Map> _fields = ((widget.command['fields'] as List?) ?? const []).cast<Map>().where((f) => f['type'] != 'profile').toList();
  late final Map<String, Object?> _values = {
    for (final f in _fields) '${f['name']}': f['default'] ?? (f['type'] == 'boolean' ? false : ''),
  };
  final _form = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('${widget.command['label']}'),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.device, style: const TextStyle(fontWeight: FontWeight.w600)),
              if ('${widget.command['hint'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${widget.command['hint']}')),
              for (final f in _fields)
                if (f['type'] == 'boolean')
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${f['label']}'),
                      subtitle: '${f['hint'] ?? ''}'.isEmpty ? null : Text('${f['hint']}'),
                      value: _values[f['name']] == true,
                      onChanged: (v) => setState(() => _values['${f['name']}'] = v == true))
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextFormField(
                        initialValue: '${_values[f['name']] ?? ''}',
                        obscureText: f['type'] == 'secret',
                        autocorrect: f['type'] == 'text',
                        enableSuggestions: f['type'] == 'text',
                        minLines: 1,
                        maxLines: f['type'] == 'text' ? 3 : 1,
                        decoration: InputDecoration(labelText: '${f['label']}', helperText: '${f['hint'] ?? ''}'.isEmpty ? null : '${f['hint']}', helperMaxLines: 4),
                        validator: (v) => f['required'] == true && (v ?? '').trim().isEmpty ? 'Bitte ausfüllen' : null,
                        onChanged: (v) => _values['${f['name']}'] = v),
                  ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
              style: _small, onPressed: () {
                if (_form.currentState!.validate()) Navigator.pop(context, _values);
              },
              child: const Text('Senden')),
        ],
      );
}

/// Gesicherte Apps eines Android-Geräts (nur Family): sichern lassen, zurückspielen.
class MdmBackupsPage extends StatelessWidget {
  final int id;
  final String name;
  const MdmBackupsPage({super.key, required this.id, required this.name});

  Future<void> _run(BuildContext context) async {
    try {
      await context.session.api!.postJson('/api/mdm/devices/$id/backups/run', {});
      if (context.mounted) showInfo(context, 'Das Gerät sichert jetzt – nur im WLAN.');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _restore(BuildContext context, Map<String, dynamic> b) async {
    final parts = await showDialog<Map<String, bool>>(context: context, builder: (_) => _RestoreDialog(b));
    if (parts == null || !context.mounted) return;
    try {
      await context.session.api!.postJson('/api/mdm/backups/${b['id']}/restore', parts);
      if (context.mounted) showInfo(context, '„${b['name']}“ wird wiederhergestellt. Das Ergebnis steht im Verlauf.');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('App-Sicherungen')),
        body: AsyncView<Map<String, dynamic>>(
          load: () => context.session.api!.getJson('/api/mdm/devices/$id/backups'),
          builder: (context, data, reload) {
            final rows = (data['rows'] as List).cast<Map<String, dynamic>>();
            final last = (data['last'] as Map?) ?? const {};
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(12), children: [
                ListTile(
                    title: Text(name),
                    subtitle: Text(last['at'] == null ? 'Noch nie gesichert' : 'Zuletzt ${relativeTime(last['at'] as String?)} · ${_size(data['used'] as num?)}'),
                    trailing: data['active'] == true && data['ready'] == true && data['enrolled'] == true
                        ? FilledButton(style: _small, onPressed: () => _run(context), child: const Text('Jetzt sichern'))
                        : null),
                if ('${data['problem'] ?? ''}'.isNotEmpty) ListTile(leading: const Icon(Icons.info_outline, color: _amber), title: Text('${data['problem']}')),
                if ('${last['error'] ?? ''}'.isNotEmpty) ListTile(leading: const Icon(Icons.error_outline, color: _red), title: Text('${last['error']}')),
                if (rows.isEmpty)
                  const EmptyState(icon: Icons.inbox_outlined, title: 'Noch keine Sicherung', text: 'Das Gerät sichert einmal am Tag im WLAN am Ladekabel.'),
                for (final b in rows)
                  ListTile(
                      leading: const Icon(Icons.apps_rounded),
                      title: Text('${b['name']} ${b['version']}'),
                      subtitle: Text([
                        relativeTime(b['created_at'] as String?),
                        _size(b['size'] as num?),
                        if ((b['files'] as int? ?? 0) > 0) b['files'] == 1 ? 'eine Datei' : '${b['files']} Dateien',
                        if (b['complete'] != true) 'unvollständig',
                        b['note'],
                      ].where((v) => '${v ?? ''}'.isNotEmpty).join(' · ')),
                      trailing: const Icon(Icons.restore_rounded),
                      enabled: b['complete'] == true,
                      onTap: () => _restore(context, b)),
              ]),
            );
          },
        ),
      );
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

/// Einladung anlegen; das neue Gerät liest den QR-Code vom Bildschirm ab.
class MdmInvitePage extends StatefulWidget {
  const MdmInvitePage({super.key});
  @override
  State<MdmInvitePage> createState() => _MdmInvitePageState();
}

class _MdmInvitePageState extends State<MdmInvitePage> {
  static const _kinds = {
    'apple': ('iPhone oder iPad', 'apple', 'device', 'company'),
    'apple-own': ('Privates iPhone oder iPad', 'apple', 'device', 'personal'),
    'android': ('Android, neu oder zurückgesetzt', 'android', 'owner', 'company'),
    'android-own': ('Privates Android, Daten getrennt', 'android', 'work', 'personal'),
    'android-app': ('Android, in Benutzung (ohne Arbeitsprofil)', 'android', 'app', 'personal'),
  };
  bool _home = false;

  /// Ohne Arbeitsprofil erst ab Server 0.82.0. In der Familie ersetzt es das Arbeitsprofil:
  /// Dort soll das eigene Handy so bleiben, wie es ist.
  Iterable<MapEntry<String, (String, String, String, String)>> get _offered {
    final plain = context.session.hasCapability('mdm-android-app');
    return _kinds.entries.where((k) => switch (k.key) {
          'android-app' => plain,
          'android-own' => !(plain && _home),
          _ => true,
        });
  }

  String _kind = 'apple';
  _Rows _children = const [];
  int? _child;
  final _name = TextEditingController();
  bool _busy = false;
  Map<String, dynamic>? _done;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadChildren());
  }

  /// Family: Das Gerät lässt sich gleich einem Kind zuordnen.
  Future<void> _loadChildren() async {
    final s = context.session;
    if (!s.hasCapability('mdm-areas') || !s.hasCapability('family')) return;
    try {
      final got = await s.api!.getJson('/api/family');
      if (!mounted || got['mode'] != 'home') return;
      setState(() {
        _home = true;
        _children = (got['children'] as List).cast<Map<String, dynamic>>();
        if (!_offered.any((k) => k.key == _kind)) _kind = 'android-app';
      });
    } catch (_) {
      // Ohne Auswahl geht es auch: Das Gerät lässt sich später verbinden.
    }
  }

  bool get _forChild => _children.isNotEmpty && const ['apple', 'android'].contains(_kind);

  Future<void> _create() async {
    setState(() => _busy = true);
    final (_, platform, channel, owner) = _kinds[_kind]!;
    final ownership = channel == 'app' && _home ? 'company' : owner;
    try {
      final got = await context.session.api!.postJson('/api/mdm/enrollments',
          {'platform': platform, 'channel': channel, 'ownership': ownership, 'user_name': _name.text.trim(), if (_forChild && _child != null) 'child_id': _child});
      if (mounted) setState(() => _done = got);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final d = _done;
    final provisioning = d?['provisioning_qr'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('Gerät hinzufügen')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (d == null) ...[
          RadioGroup<String>(
            groupValue: _kind,
            onChanged: (v) => setState(() => _kind = v!),
            child: Column(children: [for (final k in _offered) RadioListTile(value: k.key, title: Text(k.value.$1))]),
          ),
          const SizedBox(height: 8),
          if (_forChild) ...[
            DropdownButtonFormField<int?>(
                initialValue: _child,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Für wen?'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Familiengerät, ohne Kindersicherung')),
                  for (final c in _children) DropdownMenuItem(value: c['id'] as int, child: Text('${c['name']} – mit Kindersicherung')),
                ],
                onChanged: (v) => setState(() => _child = v)),
            const SizedBox(height: 12),
          ],
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name der Person (freiwillig)')),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _create, child: const Text('Einladung anlegen')),
        ] else ...[
          Text(
              provisioning != null
                  ? 'Am neuen oder zurückgesetzten Gerät sechsmal auf „Willkommen“ tippen und diesen Code lesen.'
                  : _kinds[_kind]!.$3 == 'app'
                  ? 'Diesen Code mit der Kamera des Handys lesen, die App RIMPERIO MDM installieren und dort auf „Jetzt anmelden“ tippen. '
                        'Es entsteht kein Arbeitsprofil, das Handy bleibt, wie es ist.'
                  : 'Diesen Code mit der Kamera des Geräts lesen – oder den Link dort öffnen.',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          Center(
            child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: Image.memory(base64Decode((provisioning ?? '${d['qr']}').split(',').last),
                    width: 300, height: 300, filterQuality: FilterQuality.none, semanticLabel: 'QR-Code zum Anmelden')),
          ),
          const SizedBox(height: 16),
          SelectableText('${d['url']}'),
          TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '${d['url']}'));
                showInfo(context, 'Link kopiert.');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Link kopieren')),
          Text('Der Code gilt sieben Tage und für ein Gerät.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: () => setState(() => _done = null), child: const Text('Weiteres Gerät')),
        ],
      ]),
    );
  }
}
