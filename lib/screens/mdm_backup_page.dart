// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_backup_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Sicherungen der Android-Handys einer Familie: was gesichert ist
//               und was noch fehlt, jetzt sichern, „Alles sichern“ oder einzeln
//               einrichten, zweite Kopie an NAS, HiDrive, S3 … (Backup-Auftrag).
//               Quelle: /api/mdm/backups und /api/mdm/org (ab Server
//               0.86.0, Fähigkeit „mdm-data-backup“; ein älterer Server kennt
//               nur die Apps). Zurückholen und auf ein anderes Handy
//               übertragen: mdm_restore_page.dart, Bilder und Dateien:
//               mdm_files_page.dart.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'backup_job_edit_page.dart';
import 'live_page.dart';
import 'mdm_files_page.dart';
import 'mdm_restore_page.dart';
import 'nas_page.dart' show fmtBytes;

/// Im Thema sind Knöpfe so breit wie die Seite – hier stehen sie neben anderen.
final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40));

const _green = Color(0xFF30A46C);
const _amber = Color(0xFFF5A524);

const _icons = {
  'contacts': Icons.contacts_rounded,
  'calendar': Icons.calendar_month_rounded,
  'calls': Icons.call_rounded,
  'sms': Icons.sms_rounded,
  'wallpaper': Icons.wallpaper_rounded,
  'settings': Icons.tune_rounded,
};

typedef _Row = Map<String, dynamic>;

/// Alle Handys mit ihrem Stand, was sich überhaupt sichern lässt, und was davon eingeschaltet ist.
typedef _Saves = ({List<_Row> devices, List<_Row> kinds, _Row settings, bool home});

Future<_Saves> _fetch(Api api) async {
  final got = await Future.wait([api.getJson('/api/mdm/backups'), api.getJson('/api/mdm/org')]);
  return (
    devices: (got[0]['devices'] as List).cast<_Row>(),
    kinds: ((got[0]['kinds'] as List?) ?? const []).cast<_Row>(),
    settings: (got[1]['settings'] as Map).cast<String, dynamic>(),
    home: got[0]['mode'] == 'home',
  );
}

List _chosen(Map settings) => (settings['backup_data'] as List?) ?? const [];

/// Was „Alles sichern“ einschaltet. Leer = es ist schon alles an.
List<String> backupGaps(Map settings, List<Map> kinds) => [
      if (settings['app_backup'] != true) 'Apps',
      if (settings['backup_files'] != true) 'Dateien der Apps',
      if (settings['backup_media'] != true && settings['backup_all_files'] != true) 'Bilder und Videos',
      if (settings['backup_all_files'] != true) 'alle übrigen Dateien',
      for (final k in kinds)
        if (!_chosen(settings).contains(k['key'])) '${k['label']}',
    ];

/// Was bei einem Handy klemmt. [consent]: Dazu fehlt noch das Ja der Person am Handy. Was sie dort ausgeschaltet hat, zählt nicht –
/// das ist ihre Entscheidung.
({List<String> consent, List<String> other}) backupTrouble(Map row) {
  final media = (row['media'] as Map?) ?? const {}, data = ((row['data'] as List?) ?? const []).cast<Map>();
  final files = media['all'] == true ? 'Bilder und Dateien' : 'Bilder und Videos';
  return (
    consent: [
      for (final k in data)
        if (k['state'] == 'grant') '${k['label']}',
      if (media['active'] == true && media['state'] == 'grant') files,
    ],
    other: [
      for (final text in [row['problem'], (row['last'] as Map?)?['error'], if (media['active'] == true && !const ['grant', 'off', 'part'].contains(media['state'])) media['problem']])
        if ('${text ?? ''}'.isNotEmpty) '$text',
      for (final k in data)
        if (k['state'] == 'error') '${k['label']}: ${k['error']}',
    ],
  );
}

String _apps(int n) => n == 1 ? 'eine App' : '$n Apps';
String _files(int n) => n == 1 ? 'eine Datei' : '${fmtInt(n)} Dateien';

/// Einschalten, was sich nur einschalten lässt – für alle Handys der Familie. true = der Server hat es übernommen.
Future<bool> _saveEverything(BuildContext context, List<_Row> kinds) async {
  if (!await confirmDialog(
          context,
          'Alles sichern?',
          'Das gilt für alle Android-Handys der Familie. Sie sichern einmal am Tag auf Ihren Server, nur im WLAN und am Ladekabel.\n\n'
              'Auf jedem Handy fragt „MDM RIMPERIO“ zuerst, was davon erlaubt ist. Ohne dieses Ja bleibt es aus.',
          action: 'Einschalten') ||
      !context.mounted) {
    return false;
  }
  try {
    await context.session.api!.putJson('/api/mdm/org', {
      'settings': {
        'app_backup': true, 'backup_files': true, 'backup_media': true, 'backup_all_files': true, //
        'backup_data': [for (final k in kinds) k['key']],
      }
    });
    if (context.mounted) showInfo(context, 'Eingeschaltet. Auf den Handys erscheint gleich eine Nachfrage.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}


/// Es ist noch nicht alles eingeschaltet, was geht.
class _GapsCard extends StatelessWidget {
  final _Saves saves;
  final Future<void> Function() onDone;
  const _GapsCard(this.saves, {required this.onDone});

  @override
  Widget build(BuildContext context) {
    final gaps = backupGaps(saves.settings, saves.kinds);
    if (gaps.isEmpty) return const SizedBox();
    final off = saves.settings['app_backup'] != true;
    return NoteCard(off ? Icons.cloud_off_rounded : Icons.add_circle_outline_rounded, off ? _amber : context.cs.primary,
        off ? 'Sicherungen sind ausgeschaltet' : 'Es lässt sich noch mehr sichern', off ? 'Es wird gerade nichts gesichert.' : 'Noch nicht dabei: ${gaps.join(', ')}.',
        actions: [
          FilledButton(
              style: _small,
              onPressed: () async {
                if (await _saveEverything(context, saves.kinds)) await onDone();
              },
              child: const Text('Alles sichern')),
          TextButton(
              onPressed: () async {
                await MdmBackupSetupPage.open(context);
                await onDone();
              },
              child: const Text('Selbst auswählen')),
        ]);
  }
}

// ---------------------------------------------------------------------------
// Alle Handys
// ---------------------------------------------------------------------------
/// Übersicht: Welches Handy ist gesichert, wo fehlt etwas?
class MdmBackupsPage extends StatefulWidget {
  const MdmBackupsPage({super.key});

  static Future<void> open(BuildContext context) async {
    if (!context.session.hasCapability('mdm-data-backup')) {
      showInfo(context, backupNeedsServer);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MdmBackupsPage()));
  }

  @override
  State<MdmBackupsPage> createState() => _MdmBackupsPageState();
}

class _MdmBackupsPageState extends State<MdmBackupsPage> {
  final _view = GlobalKey<AsyncViewState<_Saves>>();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = pollWhileVisible(const Duration(seconds: 20), () => _view.currentState?.reload());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sicherungen'), actions: [
          IconButton(
              tooltip: 'Was gesichert wird',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () async {
                await MdmBackupSetupPage.open(context);
                await _view.currentState?.reload();
              }),
        ]),
        body: AsyncView<_Saves>(
          key: _view,
          load: () => _fetch(context.session.api!),
          builder: (context, saves, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
              const LiveStrip(area: 'phone'),
              if (!saves.home)
                const EmptyState(
                    icon: Icons.settings_backup_restore_rounded, title: 'Nur für Familien', text: 'Sicherungen der Handys gibt es im Family-Betrieb, nicht bei Enterprise.')
              else ...[
                _GapsCard(saves, onDone: reload),
                for (final d in saves.devices)
                  if (d['transfer'] is Map) TransferCard(d['transfer'] as Map, to: '${d['name']}', onDone: reload),
                if (saves.devices.isEmpty)
                  const EmptyState(icon: Icons.phone_android_rounded, title: 'Noch kein Android-Handy', text: 'Sobald eines verbunden ist, steht es hier.')
                else ...[
                  const SectionHeader('Handys'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (final (n, d) in saves.devices.indexed) ...[
                        if (n > 0) const Divider(height: 1, indent: 16),
                        _PhoneTile(d, on: saves.settings['app_backup'] == true, onTap: () async {
                          await MdmBackupPage.open(context, d['device_id'] as int, '${d['name']}');
                          await reload();
                        }),
                      ],
                    ]),
                  ),
                  if (saves.devices.length > 1)
                    Card(
                      margin: const EdgeInsets.only(top: 12),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                          leading: const Icon(Icons.phonelink_setup_rounded),
                          title: const Text('Auf ein anderes Handy übertragen'),
                          subtitle: const Text('Neues Handy, oder das alte ist kaputt'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            await MdmTransferPage.open(context);
                            await reload();
                          }),
                    ),
                ],
              ],
            ]),
          ),
        ),
      );
}

class _PhoneTile extends StatelessWidget {
  final _Row d;

  /// Sicherungen eingeschaltet? Sonst ist auch nichts offen.
  final bool on;
  final VoidCallback onTap;
  const _PhoneTile(this.d, {required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final media = (d['media'] as Map?) ?? const {}, data = ((d['data'] as List?) ?? const []).cast<Map>(), trouble = backupTrouble(d);
    final apps = d['apps'] as int? ?? 0, files = media['present'] as int? ?? 0, at = (d['last'] as Map?)?['at'] as String?;
    final has = [
      if (apps > 0) _apps(apps),
      if (files > 0) _files(files),
      for (final k in data)
        if ('${k['text'] ?? ''}'.isNotEmpty) '${k['key'] == 'wallpaper' ? k['label'] : k['text']}',
    ];
    final bad = on && d['enrolled'] == true && (trouble.consent.isNotEmpty || trouble.other.isNotEmpty);
    return ListTile(
      leading: Icon(Icons.phone_android_rounded, color: d['enrolled'] == true ? null : context.cs.outline),
      title: Text('${d['name']}'),
      subtitle: Text([
        if ('${d['user_name'] ?? ''}'.isNotEmpty) '${d['user_name']}',
        if (d['enrolled'] != true) 'nicht mehr verbunden',
        at == null ? 'noch nie gesichert' : 'gesichert ${relativeTime(at)}',
        if (has.isNotEmpty) has.join(', '),
        if (bad) trouble.consent.isNotEmpty ? 'Am Handy noch nicht erlaubt: ${trouble.consent.join(', ')}' : trouble.other.first,
      ].join('\n')),
      isThreeLine: true,
      trailing: Icon(bad ? Icons.error_outline_rounded : at == null ? Icons.schedule_rounded : Icons.check_circle_outline_rounded,
          color: bad ? _amber : at == null ? context.cs.outline : _green),
      onTap: onTap,
    );
  }
}

// ---------------------------------------------------------------------------
// Ein Handy
// ---------------------------------------------------------------------------
class MdmBackupPage extends StatefulWidget {
  final int id;
  final String name;
  const MdmBackupPage({super.key, required this.id, required this.name});

  /// Ein älterer Server sichert nur Apps – dann gleich dorthin.
  static Future<void> open(BuildContext context, int id, String name) => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => context.session.hasCapability('mdm-data-backup') ? MdmBackupPage(id: id, name: name) : MdmAppBackupsPage(id: id, name: name, only: true)));

  @override
  State<MdmBackupPage> createState() => _MdmBackupPageState();
}

class _MdmBackupPageState extends State<MdmBackupPage> {
  _Saves? _saves;
  Object? _error;
  Timer? _timer;
  int _ticks = 0;
  bool _busy = false;

  /// „Jetzt sichern“ ist beauftragt; [_before] ist der Stand davor. Kommt ein neuer, ist das Handy fertig.
  bool _asked = false;
  String? _before;

  _Row? get _row => _saves?.devices.where((d) => d['device_id'] == widget.id).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    _timer = pollWhileVisible(const Duration(seconds: 3), _tick);
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Solange etwas läuft, alle paar Sekunden, sonst einmal in der Minute.
  void _tick() {
    _ticks++;
    final moving = _asked || _row?['transfer'] != null;
    if ((moving && _ticks < 400) || _ticks % 20 == 0) _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final got = await _fetch(context.session.api!);
      if (!mounted) return;
      setState(() {
        _saves = got;
        _error = null;
        if ((_row?['last'] as Map?)?['at'] != _before) _asked = false;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _busy = false;
    }
  }

  Future<void> _run() async {
    try {
      await context.session.api!.postJson('/api/mdm/devices/${widget.id}/backups/run', {});
      if (!mounted) return;
      setState(() {
        _before = (_row?['last'] as Map?)?['at'] as String?;
        _asked = true;
        _ticks = 0;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _go(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final saves = _saves, row = _row;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Sicherungen'),
          Text(widget.name, style: context.tt.bodySmall),
        ]),
        actions: [
          IconButton(tooltip: 'Was gesichert wird', icon: const Icon(Icons.tune_rounded), onPressed: () => _go(const MdmBackupSetupPage())),
        ],
      ),
      body: saves == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorState(error: _error, onRetry: _load))
          : RefreshIndicator(
              onRefresh: _load,
              child: row == null
                  ? ListView(children: const [
                      EmptyState(
                          icon: Icons.settings_backup_restore_rounded, title: 'Hier gibt es keine Sicherungen', text: 'Das geht nur mit Android-Handys der Familie.')
                    ])
                  : _list(saves, row)),
    );
  }

  Widget _list(_Saves saves, _Row row) {
    final media = (row['media'] as Map?) ?? const {}, trouble = backupTrouble(row);
    final on = saves.settings['app_backup'] == true && row['enrolled'] == true;
    final data = {for (final k in ((row['data'] as List?) ?? const []).cast<Map>()) '${k['key']}': k};
    final apps = row['apps'] as int? ?? 0, present = media['present'] as int? ?? 0, deleted = media['deleted'] as int? ?? 0;
    final rest = (row['used'] as num? ?? 0) - (media['used'] as num? ?? 0);
    final files = present + deleted == 0
        ? ''
        : ['${fmtInt(present)} vom Handy', if (deleted > 0) '${fmtInt(deleted)} dort schon gelöscht', fmtBytes(media['used'])].join(' · ');
    final note = media['active'] != true
        ? 'Ausgeschaltet'
        : switch (media['state']) {
            'grant' => 'Am Handy noch nicht erlaubt',
            'off' => 'Am Handy ausgeschaltet',
            'part' => 'Am Handy sind nur Bilder und Videos erlaubt',
            _ => files.isEmpty ? 'Kommt mit der nächsten Sicherung.' : '',
          };
    final has = apps + present + deleted > 0 || data.values.any((k) => '${k['text'] ?? ''}'.isNotEmpty);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      LiveStrip(about: 'mdm:${widget.id}'),
      _head(row),
      if (on && trouble.consent.isNotEmpty)
        NoteCard(Icons.back_hand_outlined, _amber, 'Am Handy noch erlauben',
            '${trouble.consent.join(', ')}: Dazu fehlt das Ja der Person. Am Handy „MDM RIMPERIO“ öffnen, unter „Sicherung“ auf „Ansehen und entscheiden“ tippen.'),
      if (on)
        for (final text in trouble.other) NoteCard(Icons.info_outline_rounded, _amber, 'Das ist noch offen', text),
      if (row['transfer'] is Map) TransferCard(row['transfer'] as Map, to: widget.name, onDone: _load),
      _GapsCard(saves, onDone: _load),
      const SectionHeader('Was gesichert ist'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          _Line(Icons.apps_rounded, 'Apps', apps == 0 ? (row['active'] == true ? 'Kommt mit der nächsten Sicherung.' : 'Ausgeschaltet') : '${_apps(apps)[0].toUpperCase()}${_apps(apps).substring(1)} · ${fmtBytes(rest)}',
              ok: apps > 0, onTap: () => _go(MdmAppBackupsPage(id: widget.id, name: widget.name))),
          const Divider(height: 1, indent: 56),
          _Line(
              Icons.photo_library_rounded,
              media['all'] == true ? 'Bilder und Dateien' : 'Bilder und Videos',
              [files, note].where((v) => v.isNotEmpty).join('\n'),
              ok: files.isNotEmpty && note.isEmpty && media['problem'] == '',
              bad: media['active'] == true && media['problem'] != '' && !const ['off', 'part'].contains(media['state']),
              onTap: () => _go(MdmFilesPage(id: widget.id, name: widget.name))),
          for (final k in saves.kinds) ...[const Divider(height: 1, indent: 56), _kind(k, data['${k['key']}'])],
        ]),
      ),
      const SectionHeader('Neues Handy'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          ListTile(
              leading: const Icon(Icons.phonelink_setup_rounded),
              title: const Text('Auf ein anderes Handy übertragen'),
              subtitle: const Text('Alles Gesicherte von diesem Handy'),
              trailing: const Icon(Icons.chevron_right),
              enabled: has,
              onTap: () => _go(MdmTransferPage(from: widget.id))),
          if (row['enrolled'] == true) ...[
            const Divider(height: 1, indent: 56),
            ListTile(
                leading: const Icon(Icons.install_mobile_rounded),
                title: const Text('Von einem anderen Handy holen'),
                subtitle: const Text('Dieses Handy ist neu oder wurde zurückgesetzt'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _go(MdmTransferPage(to: widget.id))),
          ],
        ]),
      ),
      if (canEditBackupJobs(context) && context.session.hasCapability('backup-mobile')) _Copies(widget.id, widget.name, enrolled: row['enrolled'] == true),
      Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => showBackupLimits(context), icon: const Icon(Icons.help_outline_rounded, size: 18), label: const Text('Was sich nicht sichern lässt'))),
    ]);
  }

  Widget _head(_Row row) {
    final at = (row['last'] as Map?)?['at'] as String?, failed = ((row['last'] as Map?)?['failed'] as List?) ?? const [];
    final can = row['active'] == true && row['ready'] == true && row['enrolled'] == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(at == null ? 'Noch nie gesichert' : 'Gesichert ${relativeTime(at)}', style: context.tt.titleMedium),
            Text(
                [
                  if ((row['used'] as num? ?? 0) > 0) '${fmtBytes(row['used'] as num?)} auf dem Server',
                  if (failed.isNotEmpty) failed.length == 1 ? 'eine App nicht vollständig' : '${failed.length} Apps nicht vollständig',
                  if (row['enrolled'] != true) 'Das Handy ist nicht mehr verbunden.' else if (at == null) 'Einmal am Tag im WLAN am Ladekabel.',
                ].join(' · '),
                style: context.tt.bodySmall),
            if (_asked)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Beauftragt. Das Handy sichert, sobald es im WLAN ist.', style: context.tt.bodySmall)),
                ]),
              ),
          ]),
        ),
        if (can) ...[
          const SizedBox(width: 12),
          FilledButton.tonal(style: _small, onPressed: _asked ? null : _run, child: const Text('Jetzt sichern')),
        ],
      ]),
    );
  }

  Widget _kind(Map kind, Map? now) {
    final state = '${now?['state'] ?? 'disabled'}', text = '${now?['text'] ?? ''}', at = now?['at'] as String?;
    final stand = text.isEmpty ? '' : '$text · ${relativeTime(at)}';
    final below = switch (state) {
      'ok' => stand,
      'disabled' => ['Ausgeschaltet', if (stand.isNotEmpty) 'letzter Stand: $stand'].join(', '),
      'grant' => ['Am Handy noch nicht erlaubt', if (stand.isNotEmpty) 'letzter Stand: $stand'].join(', '),
      _ => ['${now?['error'] ?? ''}', if (stand.isNotEmpty) 'Letzter Stand: $stand'].join('\n'),
    };
    return _Line(_icons[kind['key']] ?? Icons.inventory_2_outlined, '${kind['label']}', below,
        ok: state == 'ok',
        bad: const ['grant', 'error'].contains(state),
        onTap: () => _go(state == 'disabled' && stand.isEmpty ? const MdmBackupSetupPage() : MdmDataPage(id: widget.id, name: widget.name, kind: '${kind['key']}', title: '${kind['label']}')));
  }
}

class _Line extends StatelessWidget {
  final IconData icon;
  final String title, below;
  final bool ok, bad;
  final VoidCallback onTap;
  const _Line(this.icon, this.title, this.below, {required this.ok, this.bad = false, required this.onTap});

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(icon, color: context.cs.primary),
        title: Text(title),
        subtitle: Text(below),
        trailing: ok
            ? const Icon(Icons.check_circle_rounded, color: _green, size: 20)
            : bad
                ? const Icon(Icons.error_outline_rounded, color: _amber, size: 20)
                : Icon(Icons.chevron_right, color: context.cs.outline),
        onTap: onTap,
      );
}

/// Zweite Kopie: Backup-Aufträge, die alles Gesicherte dieses Handys verschlüsselt an weitere Orte bringen.
class _Copies extends StatefulWidget {
  final int id;
  final String name;
  final bool enrolled;
  const _Copies(this.id, this.name, {required this.enrolled});

  @override
  State<_Copies> createState() => _CopiesState();
}

class _CopiesState extends State<_Copies> {
  List<_Row>? _jobs;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    try {
      final got = await context.session.api!.getJson('/api/mdm/devices/${widget.id}/jobs');
      if (!mounted) return;
      setState(() {
        _jobs = (got['jobs'] as List).cast<_Row>();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(_Row? job) async {
    final changed = job == null
        ? await BackupJobEditPage.createNew(context, BackupJobEditPage.phoneTemplate(widget.id, widget.name))
        : await BackupJobEditPage.open(context, job);
    if (changed) await _load();
  }

  Future<void> _run(_Row job) async {
    try {
      await context.session.api!.postJson('/api/backups/jobs/${job['id']}/run', {});
      if (mounted) showInfo(context, 'Gestartet. Das Handy schickt zuerst, was sich geändert hat. Das kann bis zu 30 Minuten dauern.');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String _state(_Row j) {
    final ok = j['last_ok_at'] as String?, last = ok == null ? 'noch nie geklappt' : 'zuletzt ${relativeTime(ok)}';
    if (j['running'] == true) return 'Läuft gerade';
    if (j['enabled'] == false) return 'Abgeschaltet · $last';
    if (j['last_status'] == 'error') return 'Letzter Versuch fehlgeschlagen · $last';
    return ok == null ? 'Noch nicht gelaufen' : 'Kopie ${relativeTime(ok)}';
  }

  @override
  Widget build(BuildContext context) {
    final jobs = _jobs;
    if (jobs == null && _error == null || jobs != null && jobs.isEmpty && !widget.enrolled) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Zweite Kopie'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          if (jobs == null)
            ListTile(
                leading: const Icon(Icons.cloud_off_rounded),
                title: const Text('Nicht geladen'),
                subtitle: Text('$_error'),
                trailing: const Icon(Icons.refresh_rounded),
                onTap: _load)
          else if (jobs.isEmpty)
            ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('An einen weiteren Ort sichern'),
                subtitle: const Text('NAS, HiDrive, S3 … Hilft, wenn der RIMPERIO-Server ausfällt.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(null))
          else
            for (final j in jobs)
              ListTile(
                  leading: Icon(j['last_status'] == 'error' ? Icons.error_outline_rounded : Icons.backup_outlined, color: j['last_status'] == 'error' ? _amber : null),
                  title: Text(BackupJobEditPage.targetNames(j, none: '${j['name']}')),
                  subtitle: Text(_state(j)),
                  trailing: IconButton(
                      tooltip: 'Jetzt sichern', icon: const Icon(Icons.play_arrow_rounded), onPressed: j['running'] == true || !widget.enrolled ? null : () => _run(j)),
                  onTap: () => _open(j)),
        ]),
      ),
    ]);
  }
}

/// Ehrlich sagen, wo Android die Grenze zieht.
Future<void> showBackupLimits(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
          title: const Text('Was sich nicht sichern lässt'),
          content: const SingleChildScrollView(
            child: Text('Android gibt keiner App heraus, was andere Apps in ihrem Inneren speichern: Chats, Spielstände, Anmeldungen. '
                'Auch WLAN-Kennwörter, Wecker und die Anordnung auf dem Startbildschirm bleiben außen vor.\n\n'
                'Von Nachrichten kommen nur SMS mit, keine Bilder darin (MMS) und keine Chats über RCS.\n\n'
                'WhatsApp legt jede Nacht eine eigene Sicherung auf dem Handy ab. Die ist dabei, wenn „Dateien der Apps“ eingeschaltet ist, '
                'und WhatsApp bietet sie nach dem Anmelden mit derselben Nummer an.\n\n'
                'Konten wie das von Google melden Sie auf einem neuen Handy selbst wieder an.'),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen'))],
        ));

// ---------------------------------------------------------------------------
// Was gesichert wird
// ---------------------------------------------------------------------------
/// Gilt für alle Android-Handys der Familie. Jeder Schalter wirkt sofort.
class MdmBackupSetupPage extends StatefulWidget {
  const MdmBackupSetupPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MdmBackupSetupPage()));

  @override
  State<MdmBackupSetupPage> createState() => _MdmBackupSetupPageState();
}

class _MdmBackupSetupPageState extends State<MdmBackupSetupPage> {
  _Saves? _saves;
  Object? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_saves == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final got = await _fetch(context.session.api!);
      if (!mounted) return;
      setState(() {
        _saves = got;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _put(Map<String, Object?> values) async {
    final before = _saves!;
    setState(() {
      _busy = true;
      _saves = (devices: before.devices, kinds: before.kinds, settings: {...before.settings, ...values}, home: before.home);
    });
    try {
      final got = await context.session.api!.putJson('/api/mdm/org', {'settings': values});
      if (mounted) setState(() => _saves = (devices: before.devices, kinds: before.kinds, settings: (got['settings'] as Map).cast<String, dynamic>(), home: before.home));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saves = before);
      showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _switch(String title, String below, bool on, Map<String, Object?> Function(bool) change, {bool enabled = true}) => SwitchListTile(
      title: Text(title), subtitle: Text(below), value: on, onChanged: enabled && !_busy ? (v) => _put(change(v)) : null);

  Widget _number(String title, String key, List<int> values, String Function(int) text) {
    final now = (_saves!.settings[key] as num? ?? values.first).toInt();
    return ListTile(
        title: Text(title),
        trailing: Text(text(now), style: TextStyle(color: context.cs.primary)),
        enabled: !_busy,
        onTap: () async {
          final picked = await showDialog<int>(
              context: context,
              builder: (context) => SimpleDialog(title: Text(title), children: [
                    for (final v in {...values, now}.toList()..sort())
                      ListTile(
                          leading: Icon(v == now ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: v == now ? context.cs.primary : null),
                          title: Text(text(v)),
                          onTap: () => Navigator.pop(context, v)),
                  ]));
          if (picked != null && picked != now) await _put({key: picked});
        });
  }

  Widget _card(List<Widget> rows) => Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (final (n, row) in rows.indexed) ...[if (n > 0) const Divider(height: 1, indent: 16), row],
      ]));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: const Text('Was gesichert wird'),
            bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null),
        body: _saves == null ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorState(error: _error, onRetry: _load)) : _list(_saves!),
      );

  Widget _list(_Saves saves) {
    final s = saves.settings, on = s['app_backup'] == true, all = s['backup_all_files'] == true;
    if (!saves.home) {
      return const EmptyState(icon: Icons.settings_backup_restore_rounded, title: 'Nur für Familien', text: 'Sicherungen der Handys gibt es im Family-Betrieb, nicht bei Enterprise.');
    }
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('Gilt für alle Android-Handys der Familie. Was hier neu dazukommt, muss die Person am Handy erst erlauben.', style: context.tt.bodyMedium)),
      if (backupGaps(s, saves.kinds).isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      if (await _saveEverything(context, saves.kinds)) await _load();
                    },
              icon: const Icon(Icons.done_all_rounded),
              label: const Text('Alles sichern')),
        ),
      const SectionHeader('Apps'),
      _card([
        _switch('Handys sichern', 'Einmal am Tag im WLAN am Ladekabel. Alle Apps mit ihren Rechten sind immer dabei.', on, (v) => {'app_backup': v}),
        _switch('Dateien der Apps', 'Was eine App offen ablegt, zum Beispiel die Sicherung von WhatsApp.', s['backup_files'] == true, (v) => {'backup_files': v}, enabled: on),
      ]),
      const SectionHeader('Bilder und Dateien'),
      _card([
        _switch('Bilder und Videos', all ? 'Ist bei „Alle Dateien“ schon dabei.' : 'Kamera, Bildschirmfotos und die anderen Bilderordner.', s['backup_media'] == true || all, (v) => {'backup_media': v}, enabled: on && !all),
        _switch('Alle Dateien', 'Der ganze freigegebene Speicher: Downloads, Dokumente, Musik, Medien aus Messengern.', all,
            (v) => {'backup_all_files': v, if (v) 'backup_media': true},
            enabled: on),
      ]),
      const SectionHeader('Persönliches'),
      _card([
        for (final k in saves.kinds)
          _switch('${k['label']}', '${k['text']}', _chosen(s).contains(k['key']),
              (v) => {'backup_data': [for (final other in saves.kinds) if (other['key'] == k['key'] ? v : _chosen(s).contains(other['key'])) other['key']]},
              enabled: on),
        if (!context.session.hasCapability('mdm-sms-backup'))
          const ListTile(enabled: false, title: Text('SMS'), subtitle: Text('Braucht den Server ab RIMPERIO 0.87.0 – bitte unter „RIMPERIO-Server“ aktualisieren.')),
      ]),
      const SectionHeader('Zurückholen'),
      _card([
        _switch('Auch am Handy selbst', 'Die Person holt Apps, Bilder und Daten selbst zurück. Auf Kindergeräten geht das nie.', s['backup_self'] == true, (v) => {'backup_self': v}, enabled: on),
      ]),
      const SectionHeader('Platz und Dauer'),
      _card([
        _number('Stände je App', 'backup_keep', const [1, 2, 3, 5, 10], (v) => '$v'),
        _number('Platz für Apps, je Handy', 'backup_quota_gb', const [10, 20, 50, 100, 200], (v) => '$v GB'),
        _number('Platz für Bilder und Dateien, je Handy', 'backup_media_gb', const [50, 100, 200, 500, 1000, 2000], (v) => v >= 1000 && v % 1000 == 0 ? '${v ~/ 1000} TB' : '$v GB'),
        _number('Am Handy Gelöschtes behalten', 'backup_media_days', const [30, 90, 180, 365, 1095],
            (v) => v == 365 ? '1 Jahr' : v == 1095 ? '3 Jahre' : v == 1 ? '1 Tag' : '$v Tage'),
      ]),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
              'Persönliches liegt verschlüsselt auf dem Server und ist auch hier nicht zu lesen. Apps, Bilder und Dateien liegen dort unverschlüsselt. '
              'Eine zweite Kopie auf NAS, HiDrive oder S3 richten Sie beim Handy unter „Zweite Kopie“ ein, sie ist immer verschlüsselt.',
              style: context.tt.bodySmall)),
      Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => showBackupLimits(context), child: const Text('Was sich nicht sichern lässt'))),
    ]);
  }
}
