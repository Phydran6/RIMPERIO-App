// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.19.00.00
//
// Beschreibung: Mobilgeräte (MDM) — Liste mit Suche und Verstößen, Gerät mit
//               Zustand, Regeln, Richtlinien, Apps, Verlauf und Fernbefehlen
//               (sperren, Verloren-Modus, zurücksetzen …), Freigaben; Name und
//               Person ändern. Family: Familiengeräte und Kindersicherung
//               getrennt, dazu App-Sicherungen (ab Server 0.70.0). Quelle: /api/mdm
//               (ab Server 0.65.0, Fähigkeit „mdm“). Einladen: mdm_invite_page.dart,
//               Einstellungen eines Handys: mdm_controls_page.dart.
//               Richtlinien und Einrichtung stehen in der Weboberfläche.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'mdm_controls_page.dart';
import 'mdm_invite_page.dart';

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
typedef _Overview = ({_Rows devices, _Rows approvals, _Rows invites, String mode});

class MdmPage extends StatefulWidget {
  const MdmPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MdmPage()));

  @override
  State<MdmPage> createState() => _MdmPageState();
}

class _MdmPageState extends State<MdmPage> {
  final _view = GlobalKey<AsyncViewState<_Overview>>();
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
                await MdmInvitePage.open(context);
                _view.currentState?.reload();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Gerät hinzufügen'))
          : null,
      body: AsyncView<_Overview>(
        key: _view,
        load: () async {
          Future<_Rows> list(bool wanted, String path, [Map<String, String>? query]) async =>
              wanted ? ((await api.getRaw(path, query)) as List).cast<Map<String, dynamic>>() : <Map<String, dynamic>>[];
          final got = await Future.wait([
            list(true, '/api/mdm/devices', {'status': 'enrolled'}),
            list(s.isAdmin, '/api/mdm/approvals'),
            list(s.isAdmin && s.hasCapability('mdm-invite'), '/api/mdm/enrollments'),
          ]);
          final org = s.hasCapability('mdm-areas') ? await api.getJson('/api/mdm/org') : const <String, dynamic>{};
          return (devices: got[0], approvals: got[1], invites: got[2].where(inviteOpen).toList(), mode: '${(org['settings'] as Map?)?['mode'] ?? ''}');
        },
        builder: (context, data, reload) {
          final bad = data.devices.where((d) => d['compliance'] == 'violation').length;
          final q = _query.toLowerCase();
          final shown = data.devices
              .where((d) => !_onlyBad || d['compliance'] == 'violation')
              .where((d) => _child == null || (d['child'] != null) == _child)
              .where((d) => '${d['display_name']} ${d['user_name']} ${d['serial']} ${d['model']}'.toLowerCase().contains(q))
              .toList();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
              for (final c in data.approvals) _Approval(c, onDone: reload),
              if (data.invites.isNotEmpty)
                ListTile(
                    leading: const Icon(Icons.outgoing_mail),
                    title: Text(data.invites.length == 1 ? 'Eine offene Einladung' : '${data.invites.length} offene Einladungen'),
                    subtitle: Text('${data.invites.first['user_name'] ?? ''}: ${(data.invites.first['progress'] as Map?)?['label'] ?? ''}'.replaceFirst(RegExp('^: '), '')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await MdmInvitePage.open(context);
                      await reload();
                    }),
              if (data.devices.isEmpty)
                const EmptyState(
                    icon: Icons.phonelink_setup_rounded,
                    title: 'Noch kein Mobilgerät',
                    text: 'Mit „Gerät hinzufügen“ das erste Handy oder Tablet einladen.')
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
                if (data.mode == 'home')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 8, children: [
                      for (final (value, label) in const [(null, 'Alle'), (false, 'Familiengeräte'), (true, 'Kindersicherung')])
                        ChoiceChip(label: Text(label), selected: _child == value, onSelected: (_) => setState(() => _child = value)),
                    ]),
                  )
                else if (data.mode == 'company')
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
            'E-Mail': d['user_email'],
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
                  subtitle: Text('${d['status_label']}'),
                  trailing: context.session.isAdmin
                      ? IconButton(tooltip: 'Name und Person ändern', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(context, d, reload))
                      : null),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  Pill('Regeln: ${compliance.$1}', color: compliance.$2 ?? context.cs.outline),
                  if (d['child'] is Map) Pill('Kindersicherung: ${(d['child'] as Map)['name']}', color: context.cs.primary),
                  if (d['lost_mode'] == true) const Pill('Verloren-Modus', color: _red),
                  if (d['quarantine'] == true) const Pill('in Quarantäne', color: _amber),
                ]),
              ),
              if ('${d['convert'] ?? ''}'.isNotEmpty)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Altes Arbeitsprofil', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text('${d['convert']}'),
                      if (context.session.isAdmin) ...[
                        const SizedBox(height: 12),
                        FilledButton(
                            style: _small,
                            onPressed: () async {
                              await MdmInvitePage.open(context, replaces: d);
                              await reload();
                            },
                            child: const Text('Jetzt umstellen')),
                      ],
                    ]),
                  ),
                ),
              const SizedBox(height: 12),
              StatGrid(children: [
                if (d['platform'] == 'android' && const ['app', 'owner'].contains(d['channel']))
                  _Door(Icons.tune_rounded, 'Einstellungen', 'Anzeige, Töne, Internet, Akku', () => MdmControlsPage.open(context, id, '${d['display_name']}')),
                if (context.session.isAdmin && context.session.hasCapability('mdm-app-backup') && d['app_backup'] == true)
                  _Door(Icons.settings_backup_restore_rounded, 'App-Sicherungen', 'Sichern, wiederherstellen',
                      () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmBackupsPage(id: id, name: '${d['display_name']}')))),
                _Door(Icons.apps_rounded, 'Apps', 'Was installiert ist', () => _push(context, 'Apps', '/api/mdm/devices/$id/apps', _apps)),
                _Door(Icons.history_rounded, 'Verlauf', 'Was passiert ist', () => _push(context, 'Verlauf', '/api/mdm/devices/$id/history', _history)),
              ]),
              const SizedBox(height: 8),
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
            ]),
          );
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, Map<String, dynamic> d, Future<void> Function() reload) async {
    final api = context.session.api!;
    final values = await showDialog<Map<String, String>>(
        context: context, builder: (_) => _EditDialog(d, name: d['platform'] == 'android' && context.session.hasCapability('mdm-invite')));
    if (values == null) return;
    try {
      await api.putJson('/api/mdm/devices/$id', values);
      await reload();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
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

/// Große Kachel zu einer Unterseite des Geräts.
class _Door extends StatelessWidget {
  final IconData icon;
  final String title, text;
  final VoidCallback onTap;
  const _Door(this.icon, this.title, this.text, this.onTap);

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: context.cs.primary),
              const SizedBox(height: 10),
              Text(title, style: context.tt.titleSmall),
              const SizedBox(height: 2),
              Text(text, style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 12)),
            ]),
          ),
        ),
      );
}

/// Name des Geräts (nur Android – ein iPhone heißt, wie es am Gerät steht), Person, E-Mail, Notiz.
class _EditDialog extends StatefulWidget {
  final Map<String, dynamic> device;
  final bool name;
  const _EditDialog(this.device, {required this.name});
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _fields = {
    for (final (key, label) in [if (widget.name) ('name', 'Name des Geräts'), ('user_name', 'Person'), ('user_email', 'E-Mail'), ('note', 'Notiz')])
      key: (label, TextEditingController(text: '${widget.device[key] ?? ''}')),
  };

  @override
  void dispose() {
    for (final f in _fields.values) {
      f.$2.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Gerät bearbeiten'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final f in _fields.entries)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextField(
                      controller: f.value.$2,
                      keyboardType: f.key == 'user_email' ? TextInputType.emailAddress : null,
                      minLines: 1,
                      maxLines: f.key == 'note' ? 4 : 1,
                      decoration: InputDecoration(labelText: f.value.$1))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
              style: _small,
              onPressed: () => Navigator.pop(context, {for (final f in _fields.entries) f.key: f.value.$2.text.trim()}),
              child: const Text('Speichern')),
        ],
      );
}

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
