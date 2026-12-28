// ---------------------------------------------------------------------------
// Datei:        lib/screens/backup_job_edit_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.06.48.00
//
// Beschreibung: Backup-Auftrag bearbeiten oder anlegen (Administratoren,
//               nicht im Mandanten-Konto): Name, Quelle (RIMPERIO-Bereiche
//               bzw. Ordner und Ausnahmen eines Rechners; NAS, FRITZ!Box,
//               Proxmox und Handys bleiben wie angelegt), Ort, Verschlüsselung und
//               eigener Schlüssel, Zeitplan (täglich, wöchentlich, alle n
//               Stunden, nur von Hand), Aufbewahrung, „überfällig ab“, aktiv,
//               Notiz. Bearbeiten: PUT /api/backups/jobs/{id}.
//               Ab Server 0.48.0 („backup-multi-target“): ein Auftrag je
//               System mit beliebig vielen Orten – beim Anlegen und Bearbeiten
//               ankreuzen (target_ids); gibt es für die Quelle schon einen
//               Auftrag, öffnet „Weiteres Ziel“ diesen. Ältere Server:
//               Anlegen mit mehreren Orten = je Ort ein Auftrag (POST
//               /api/backups/jobs), Orte mit derselben Quelle markiert.
//               Proxmox-Aufträge (ab Server 0.34.0, „pve-offsite-backup“):
//               Ort wählbar – keiner = nur Proxmox-Speicher, sonst weiter an
//               HiDrive, S3, NAS … mit Verschlüsselung, Aufbewahrung und
//               „Kopie zusätzlich in Proxmox behalten“.
//               Entfernen (deleteBackupJob, auch aus der Übersicht): DELETE
//               /api/backups/jobs/{id}, auf Wunsch samt Dateien an den Orten.
//               Neue Quellen wählt backup_job_new_page.
//               Dieselben Regeln wie die Weboberfläche (Backup → Aufträge).
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

const _days = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
const _types = {'daily': 'täglich', 'weekly': 'wöchentl.', 'hourly': 'stündl.', 'manual': 'von Hand'};

/// Darf der angemeldete Benutzer Aufträge ändern? Mandanten sehen sie nur.
bool canEditBackupJobs(BuildContext context) => context.session.isAdmin && context.session.isProvider;

/// Auftrag nach Rückfrage entfernen; Dateien an den Orten nur, wenn angekreuzt.
/// [onStart]: nach der Rückfrage, bevor gelöscht wird. Liefert true, wenn der Auftrag weg ist.
Future<bool> deleteBackupJob(BuildContext context, Map<String, dynamic> job, {VoidCallback? onStart}) async {
  final hasFiles = BackupJobEditPage.targetIds(job).isNotEmpty;
  var files = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text('„${job['name']}“ löschen?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Der Auftrag läuft dann nicht mehr.'),
            if (hasFiles) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: files,
                title: const Text('Auch die gespeicherten Sicherungen löschen'),
                subtitle: Text(files
                    ? 'Nicht umkehrbar: ${BackupJobEditPage.targetNames(job)}'
                    : 'Sonst bleiben die Dateien an den Orten'),
                onChanged: (v) => setLocal(() => files = v == true),
              ),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(
            style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40), backgroundColor: const Color(0xFFE5484D), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  onStart?.call();
  try {
    // Mit Dateien fragt der Server jeden Ort – das dauert länger als üblich.
    await context.session.api!.delete('/api/backups/jobs/${job['id']}?delete_files=$files',
        timeout: files ? const Duration(minutes: 5) : null);
    if (context.mounted) showInfo(context, '„${job['name']}“ gelöscht.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

class BackupJobEditPage extends StatefulWidget {
  final Map<String, dynamic> job;

  /// true = neu anlegen (Kopie bzw. Vorlage), mit beliebig vielen Orten.
  final bool create;
  const BackupJobEditPage({super.key, required this.job, this.create = false});

  /// Liefert true, wenn gespeichert wurde.
  static Future<bool> open(BuildContext context, Map<String, dynamic> job) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => BackupJobEditPage(job: job))) == true;

  /// Weiteres Ziel: gleiche Quelle und gleicher Zeitplan wie [job], andere Orte.
  /// Liefert true, wenn mindestens ein Auftrag angelegt wurde.
  static Future<bool> copy(BuildContext context, Map<String, dynamic> job) {
    // Ab Server 0.48.0 hat ein Auftrag mehrere Orte: weitere im Auftrag selbst ankreuzen.
    if (context.session.hasCapability('backup-multi-target')) return open(context, job);
    final template = Map<String, dynamic>.from(job)
      ..remove('id')
      ..remove('target_id')
      ..remove('target')
      ..remove('last_run')
      ..['name'] = baseName('${job['name'] ?? ''}');
    return createNew(context, template);
  }

  /// Neuer Auftrag aus einer Vorlage (kind, source, name, schedule …).
  static Future<bool> createNew(BuildContext context, Map<String, dynamic> template) async =>
      await Navigator.of(context)
          .push<bool>(MaterialPageRoute(builder: (_) => BackupJobEditPage(job: template, create: true))) ==
      true;

  /// Vorlage für einen FRITZ!Box-Konfigurationsauftrag (wie in der Weboberfläche:
  /// sonntags 02:00, die letzten 14 behalten, verschlüsselt).
  static Map<String, dynamic> fritzTemplate(int fritzId, String boxName) => {
        'kind': 'fritz_config',
        'kind_label': 'FRITZ!Box-Konfiguration',
        'source': {'fritz_id': fritzId},
        'source_label': boxName,
        'name': '$boxName – Konfiguration',
        'encrypt': true,
        'schedule': {'type': 'weekly', 'days': [6], 'time': '02:00', 'tz': 'Europe/Berlin'},
        'keep_last': 14,
        'keep_days': 0,
        'max_age_hours': 0,
        'enabled': true,
        'note': '',
      };

  /// Vorlage für ein Handy oder Tablet (wie in der Weboberfläche: sonntags 03:00, die letzten zwei behalten –
  /// jede Sicherung enthält alles).
  static Map<String, dynamic> phoneTemplate(int deviceId, String name) => {
        'kind': 'mdm_device',
        'kind_label': 'Handy oder Tablet',
        'source': {'device_id': deviceId, 'media': true},
        'source_label': name,
        'name': name,
        'encrypt': true,
        'schedule': {'type': 'weekly', 'days': [6], 'time': '03:00', 'tz': 'Europe/Berlin'},
        'keep_last': 2,
        'keep_days': 0,
        'max_age_hours': 0,
        'enabled': true,
        'note': '',
      };

  /// Ids der Orte eines Auftrags (ab Server 0.48.0 „target_ids“, sonst „target_id“).
  static List<int> targetIds(Map j) {
    final ids = [for (final t in (j['target_ids'] as List?) ?? const []) if (t is int) t];
    if (ids.isEmpty && j['target_id'] is int) ids.add(j['target_id'] as int);
    return ids;
  }

  /// Orte eines Auftrags mit Name und letztem Lauf dort (ältere Server: nur „target“).
  static List<Map<String, dynamic>> targets(Map j) {
    final list = [for (final t in (j['targets'] as List?) ?? const []) if (t is Map) t.cast<String, dynamic>()];
    if (list.isEmpty && j['target'] is Map) list.add((j['target'] as Map).cast<String, dynamic>());
    return list;
  }

  /// Namen der Orte, kommagetrennt ([none], wenn keiner).
  static String targetNames(Map j, {String none = '–'}) {
    final names = targets(j).map((t) => '${t['name']}').toList();
    return names.isEmpty ? none : names.join(', ');
  }

  /// Name ohne angehängten Ort („Box – Konfiguration → NAS“ → „Box – Konfiguration“).
  static String baseName(String name) => name.replaceFirst(RegExp(r'\s+→\s+[^→]+$'), '').trim();

  /// Sichert [a] dieselbe Quelle wie [b]? (für „schon vorhanden“)
  static bool sameSource(Map a, Map b) {
    if (a['kind'] != b['kind']) return false;
    final x = (a['source'] as Map?) ?? const {};
    final y = (b['source'] as Map?) ?? const {};
    switch ('${b['kind']}') {
      case 'fritz_config':
        return x['fritz_id'] == y['fritz_id'];
      case 'nas_config':
        return x['nas_id'] == y['nas_id'];
      case 'mdm_device':
        return x['device_id'] == y['device_id'];
      case 'files':
        return x['agent_uid'] == y['agent_uid'] &&
            ((x['paths'] as List?) ?? const []).join('|') == ((y['paths'] as List?) ?? const []).join('|');
      case 'nas_task':
        return x['nas_id'] == y['nas_id'] && '${x['task_id']}' == '${y['task_id']}';
      case 'pve':
        return x['host_id'] == y['host_id'] && '${x['vmid']}' == '${y['vmid']}';
      case 'rimperio':
        return true;
    }
    return false;
  }

  @override
  State<BackupJobEditPage> createState() => _BackupJobEditPageState();
}

class _BackupJobEditPageState extends State<BackupJobEditPage> {
  late final Map<String, dynamic> _j = widget.job;
  late final String _kind = '${_j['kind']}';
  late final Map<String, dynamic> _source = Map<String, dynamic>.from((_j['source'] as Map?) ?? const {});
  late final Map<String, dynamic> _schedule = Map<String, dynamic>.from((_j['schedule'] as Map?) ?? const {});

  late final _name = TextEditingController(text: '${_j['name'] ?? ''}');
  late final _note = TextEditingController(text: '${_j['note'] ?? ''}');
  late final _paths = TextEditingController(text: _lines(_source['paths']));
  late final _excludes = TextEditingController(text: _lines(_source['excludes']));
  late final _keepLast = TextEditingController(text: '${_j['keep_last'] ?? 14}');
  late final _keepDays = TextEditingController(text: '${_j['keep_days'] ?? 0}');
  late final _maxAge = TextEditingController(text: '${_j['max_age_hours'] ?? 0}');
  late final _everyHours = TextEditingController(text: '${_schedule['every_hours'] ?? 6}');

  late String _type = _types.containsKey(_schedule['type']) ? '${_schedule['type']}' : 'daily';
  late String _time = '${_schedule['time'] ?? '02:30'}';
  late final Set<int> _weekdays = {
    for (final d in (_schedule['days'] as List?) ?? const [6])
      if (d is int && d >= 0 && d <= 6) d,
  };
  late int? _targetId = _j['target_id'] as int?;
  late final Set<int> _targetIds = widget.create ? <int>{} : BackupJobEditPage.targetIds(_j).toSet();
  List<Map<String, dynamic>> _jobs = const [];
  late bool _encrypt = _j['encrypt'] != false;
  late bool _ownKey = _j['key_secret_id'] != null;
  late bool _enabled = _j['enabled'] != false;
  late bool _keepOnPve = _source['keep_on_pve'] == true;
  late final Set<String> _scopes = {for (final s in (_source['scopes'] as List?) ?? const []) '$s'};

  List<Map<String, dynamic>> _targets = const [];
  List<Map<String, dynamic>> _scopeCatalog = const [];
  bool _loading = true;
  bool _busy = false;
  String? _loadError;

  /// Kann der Server Proxmox-Sicherungen an einen Ort bringen (ab 0.34.0)?
  bool get _pveOffsite => _kind == 'pve' && context.session.hasCapability('pve-offsite-backup');

  /// Ort frei wählbar? NAS-Aufgabe nie, Proxmox erst ab Server 0.34.0.
  bool get _canPickTarget => _kind != 'nas_task' && (_kind != 'pve' || _pveOffsite);

  /// Server ab 0.48.0: ein Auftrag mit mehreren Orten (auch beim Bearbeiten).
  bool get _multi => context.session.hasCapability('backup-multi-target');

  /// Orte ankreuzen (statt eines Orts in der Auswahl)?
  bool get _checkboxes => widget.create || _multi;

  /// NAS-Aufgabe und Proxmox ohne Ort sichern auf ihr eigenes Ziel – ohne Ort, ohne Aufbewahrung hier.
  bool get _ownStorage =>
      _kind == 'nas_task' || (_kind == 'pve' && (_multi ? _targetIds.isEmpty : _targetId == null));

  /// Ort im Formular: nutzbar oder schon gewählt (dann zum Abwählen sichtbar).
  List<Map<String, dynamic>> get _shown =>
      _targets.where((t) => (t['enabled'] != false && t['kind'] != 'local') || _targetIds.contains(t['id'])).toList();

  static String _lines(Object? v) => ((v as List?) ?? const []).map((e) => '$e').join('\n');
  static List<String> _split(String text) =>
      text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  static int _int(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  /// Orte außerhalb des Servers – RIMPERIO speichert selbst keine Sicherungen.
  List<Map<String, dynamic>> get _usable =>
      _targets.where((t) => t['enabled'] != false && t['kind'] != 'local').toList();

  /// Handys und sensible RIMPERIO-Bereiche gehen nur verschlüsselt (leer = Standardumfang).
  bool get _needsEncrypt {
    if (_kind == 'mdm_device') return true;
    if (_kind != 'rimperio') return false;
    final list = _scopes.isEmpty
        ? _scopeCatalog.where((s) => s['default'] == true)
        : _scopeCatalog.where((s) => _scopes.contains(s['id']));
    return list.any((s) => s['sensitive'] == true);
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Sitzung erst hier erreichbar (nicht in initState); nur einmal laden.
    if (!_started) {
      _started = true;
      _loadRefs();
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _note, _paths, _excludes, _keepLast, _keepDays, _maxAge, _everyHours]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadRefs() async {
    final api = context.session.api!;
    try {
      final targets = !_canPickTarget
          ? const <Map<String, dynamic>>[]
          : ((await api.getRaw('/api/backups/targets')) as List).cast<Map<String, dynamic>>();
      final jobs = widget.create
          ? ((await api.getRaw('/api/backups/jobs')) as List).cast<Map<String, dynamic>>()
          : const <Map<String, dynamic>>[];
      var catalog = const <Map<String, dynamic>>[];
      if (_kind == 'rimperio') {
        final ov = await api.getJson('/api/backup/overview');
        catalog = ((ov['scopes'] as List?) ?? const []).cast<Map<String, dynamic>>();
      }
      if (!mounted) return;
      setState(() {
        _targets = targets;
        _jobs = jobs;
        _scopeCatalog = catalog;
        if (widget.create && !(_kind == 'pve' && _multi)) {
          // Vorschlag: der erste Ort, auf den diese Quelle noch nicht gesichert wird
          for (final t in _usable) {
            if (!_used(t['id'] as int)) {
              _targetIds.add(t['id'] as int);
              break;
            }
          }
        }
        if (_needsEncrypt) _encrypt = true;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Orte bzw. Bereiche nicht geladen: $e';
          _loading = false;
        });
      }
    }
  }

  /// Gibt es schon einen Auftrag dieser Quelle auf Ort [targetId]?
  bool _used(int targetId) => _jobs.any(
      (j) => BackupJobEditPage.targetIds(j).contains(targetId) && BackupJobEditPage.sameSource(j, _j));

  Future<void> _pickTime() async {
    final p = _time.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(p.first) ?? 2, minute: int.tryParse(p.length > 1 ? p[1] : '') ?? 30),
    );
    if (t != null) {
      setState(() => _time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
    }
  }

  String? _check() {
    if (_name.text.trim().isEmpty) return 'Bitte einen Namen angeben.';
    if (_kind == 'files' && _split(_paths.text).isEmpty) return 'Bitte mindestens einen Ordner angeben.';
    if (_kind == 'pve' && !_multi && _targetId != null && !_usable.any((t) => t['id'] == _targetId)) {
      return 'Bitte einen Ort wählen oder „nur Proxmox-Speicher“.';
    }
    if (_checkboxes && !_ownStorage) {
      if (_usable.isEmpty) {
        return 'Es gibt keinen Ort außerhalb des Servers – bitte in der Weboberfläche unter Backup → Orte einen anlegen.';
      }
      if (!_usable.any((t) => _targetIds.contains(t['id']))) return 'Bitte mindestens einen Ort ankreuzen.';
    } else if (!_ownStorage && !_usable.any((t) => t['id'] == _targetId)) {
      return _usable.isEmpty
          ? 'Es gibt keinen Ort außerhalb des Servers – bitte in der Weboberfläche unter Backup → Orte einen anlegen.'
          : 'Bitte einen Ort wählen, wohin gesichert wird.';
    }
    if (_type == 'weekly' && _weekdays.isEmpty) return 'Für „wöchentlich“ mindestens einen Wochentag wählen.';
    if (_type == 'hourly' && (_int(_everyHours) < 1 || _int(_everyHours) > 168)) {
      return '„Alle … Stunden“: 1 bis 168.';
    }
    if (!_ownStorage && _int(_keepLast) <= 0 && _int(_keepDays) <= 0) {
      return 'Bitte angeben, wie viele Sicherungen (oder wie viele Tage) behalten werden.';
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _check();
    if (problem != null) {
      showError(context, problem);
      return;
    }
    final source = Map<String, dynamic>.from(_source);
    if (_kind == 'files') {
      source['paths'] = _split(_paths.text);
      source['excludes'] = _split(_excludes.text);
    }
    if (_kind == 'rimperio') source['scopes'] = _scopes.toList();
    if (_kind == 'pve' && _pveOffsite) source['keep_on_pve'] = !_ownStorage && _keepOnPve;
    final ids = _ownStorage ? <int>[] : [for (final t in _usable) if (_targetIds.contains(t['id'])) t['id'] as int];
    // Wochentage nur bei „wöchentlich“ – der Server wertet „days“ sonst
    // auch bei „täglich“ aus.
    final schedule = <String, dynamic>{
      'tz': _schedule['tz'] ?? 'Europe/Berlin',
      'type': _type,
      if (_type == 'daily' || _type == 'weekly') 'time': _time,
      if (_type == 'weekly') 'days': (_weekdays.toList()..sort()),
      if (_type == 'hourly') 'every_hours': _int(_everyHours),
    };
    final encrypt = !_ownStorage && (_encrypt || _needsEncrypt);
    final body = <String, dynamic>{
      'name': _name.text.trim(),
      'kind': _kind,
      'source': source,
      if (_multi) 'target_ids': ids,
      'target_id': _ownStorage ? null : (_multi ? (ids.isEmpty ? null : ids.first) : _targetId),
      'encrypt': encrypt,
      'own_key': encrypt && _ownKey,
      'schedule': schedule,
      'keep_last': _ownStorage ? (_j['keep_last'] ?? 0) : _int(_keepLast).clamp(0, 1000),
      'keep_days': _ownStorage ? (_j['keep_days'] ?? 0) : _int(_keepDays).clamp(0, 3650),
      'max_age_hours': _int(_maxAge).clamp(0, 24 * 90),
      'enabled': _enabled,
      'note': _note.text.trim(),
    };
    setState(() => _busy = true);
    if (widget.create && _multi) {
      await _createOne(body);
      return;
    }
    if (widget.create) {
      await _create(body);
      return;
    }
    try {
      await context.session.api!.putJson('/api/backups/jobs/${_j['id']}', body);
      if (!mounted) return;
      showInfo(context, '„${body['name']}“ gespeichert.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final gone = await deleteBackupJob(context, _j, onStart: () => setState(() => _busy = true));
    if (!mounted) return;
    setState(() => _busy = false);
    if (gone) Navigator.of(context).pop(true);
  }

  /// Server ab 0.48.0: ein Auftrag mit allen angekreuzten Orten. Gibt es denselben schon,
  /// ergänzt der Server dort die Orte („merged“).
  Future<void> _createOne(Map<String, dynamic> body) async {
    try {
      final out = await context.session.api!
          .postJson('/api/backups/jobs', {...body, 'name': BackupJobEditPage.baseName('${body['name']}')});
      if (!mounted) return;
      showInfo(
          context,
          out['merged'] == true
              ? '„${out['name']}“ gab es schon – die Orte sind dort ergänzt.'
              : '„${out['name'] ?? body['name']}“ angelegt.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Älterer Server: je angekreuztem Ort ein Auftrag (ein POST je Ort).
  Future<void> _create(Map<String, dynamic> body) async {
    final api = context.session.api!;
    final chosen = [for (final t in _usable) if (_targetIds.contains(t['id'])) t];
    final base = BackupJobEditPage.baseName('${body['name']}');
    // Gibt es die Quelle schon auf einem Ort, bekommt jeder neue Auftrag den Ort im Namen.
    final suffix = chosen.length > 1 || _jobs.any((j) => BackupJobEditPage.sameSource(j, _j));
    final made = <String>[];
    try {
      for (final t in chosen) {
        final name = suffix ? '$base → ${t['name']}' : base;
        await api.postJson('/api/backups/jobs', {...body, 'name': name, 'target_id': t['id']});
        made.add(name);
      }
      if (!mounted) return;
      showInfo(context, made.length == 1 ? '„${made.first}“ angelegt.' : '${made.length} Aufträge angelegt – je Ort einer.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      showError(context, made.isEmpty ? e : 'Angelegt: ${made.join(', ')}. Danach Fehler: $e');
      if (made.isNotEmpty) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Orte zum Ankreuzen (Server ab 0.48.0).
  Widget _targetList(TextStyle muted) => Column(children: [
        for (final t in _shown)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _targetIds.contains(t['id']),
            title: Text('${t['name']}'),
            subtitle: Text([
              '${t['kind_label'] ?? t['kind']}',
              if (t['transfer'] is Map) 'in Teilen',
              if (t['enabled'] == false) 'abgeschaltet',
              if (t['kind'] == 'local') 'nicht mehr erlaubt',
            ].join(' · ')),
            onChanged: (v) => setState(() {
              final id = t['id'] as int;
              if (v == true && (t['enabled'] == false || t['kind'] == 'local')) return;
              if (v == true && _ownStorage && _kind == 'pve') _encrypt = true;
              v == true ? _targetIds.add(id) : _targetIds.remove(id);
            }),
          ),
      ]);

  Widget _number(TextEditingController c, String label, {String? helper}) => TextField(
        controller: c,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 2),
      );

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final muted = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);
    final saveButton = IconButton(
      tooltip: 'Speichern',
      onPressed: _busy || _loading ? null : _save,
      icon: _busy
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.save_rounded),
    );
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.create
              ? (!_multi && _jobs.any((j) => BackupJobEditPage.sameSource(j, _j)) ? 'Weiteres Ziel' : 'Auftrag anlegen')
              : 'Auftrag bearbeiten'),
          actions: [saveButton]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              if (_loadError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_loadError!, style: const TextStyle(color: Color(0xFFE5484D), fontSize: 13)),
                ),
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Aktiv'),
                subtitle: const Text('Aus = läuft nicht nach Zeitplan, „Jetzt sichern“ geht weiter'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),

              // ---- Quelle -------------------------------------------------
              SectionHeader('Quelle · ${_j['kind_label'] ?? _kind}'),
              if (_kind == 'rimperio') ...[
                Text('Keine Auswahl = Standardumfang.', style: muted),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final s in _scopeCatalog)
                    Tooltip(
                      message: '${s['hint'] ?? ''}',
                      child: FilterChip(
                        label: Text('${s['label']}'),
                        avatar: s['sensitive'] == true ? const Icon(Icons.lock_outline, size: 16) : null,
                        selected: _scopes.contains(s['id']),
                        onSelected: (v) => setState(() {
                          v ? _scopes.add('${s['id']}') : _scopes.remove('${s['id']}');
                          if (_needsEncrypt) _encrypt = true;
                        }),
                      ),
                    ),
                ]),
              ] else if (_kind == 'files') ...[
                Text('${_j['source_label'] ?? ''}'.split(':').first, style: muted),
                const SizedBox(height: 6),
                TextField(
                  controller: _paths,
                  minLines: 2,
                  maxLines: 6,
                  decoration: const InputDecoration(labelText: 'Ordner (je Zeile einer)', hintText: '/etc\n/home'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _excludes,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Ausnahmen (je Zeile eine)', hintText: '*.tmp\nnode_modules'),
                ),
              ] else ...[
                Text('${_j['source_label'] ?? ''}'),
                if (!widget.create) ...[
                  const SizedBox(height: 4),
                  Text('Die Quelle steht fest – für eine andere einen neuen Auftrag anlegen.', style: muted),
                ],
                if (_kind == 'mdm_device')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Bilder und Dateien mitnehmen'),
                    subtitle: const Text('Jede Sicherung enthält alle. Das können viele GB je Stand sein.'),
                    value: _source['media'] != false,
                    onChanged: (v) => setState(() => _source['media'] = v),
                  ),
              ],

              // ---- Ort und Verschlüsselung -------------------------------
              if (_kind == 'pve' && _pveOffsite && _multi) ...[
                const SectionHeader('Wohin – keiner, ein oder mehrere Orte'),
                _targetList(muted),
                Text(
                    _ownStorage
                        ? 'Kein Ort angekreuzt: die Sicherung bleibt auf dem Proxmox-Speicher.'
                        : 'Proxmox sichert, der Knoten schickt die Datei einmal an RIMPERIO, RIMPERIO bringt sie an '
                            'jeden Ort. Die Kopie in Proxmox geht erst, wenn alle Orte sie haben.',
                    style: muted),
                if (!_ownStorage)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Kopie zusätzlich in Proxmox behalten'),
                    subtitle: const Text('Sonst dort gelöscht, sobald sie an allen Orten ist'),
                    value: _keepOnPve,
                    onChanged: (v) => setState(() => _keepOnPve = v),
                  ),
              ] else if (_kind == 'pve' && _pveOffsite) ...[
                const SectionHeader('Wohin'),
                DropdownButton<int?>(
                  isExpanded: true,
                  value: _usable.any((t) => t['id'] == _targetId) ? _targetId : null,
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('nur Proxmox-Speicher')),
                    for (final t in _usable)
                      DropdownMenuItem<int?>(value: t['id'] as int, child: Text('${t['name']} (${t['kind']})')),
                  ],
                  // Bisher nur in Proxmox (unverschlüsselt) → mit Ort verschlüsselt vorschlagen.
                  onChanged: (v) => setState(() {
                    if (_targetId == null && v != null) _encrypt = true;
                    _targetId = v;
                  }),
                ),
                Text(
                    _targetId == null
                        ? 'Die Sicherung bleibt auf dem Proxmox-Speicher.'
                        : 'Proxmox sichert, der Knoten schickt die Datei an RIMPERIO, RIMPERIO bringt sie an den Ort.',
                    style: muted),
                if (_targetId != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Kopie zusätzlich in Proxmox behalten'),
                    subtitle: const Text('Sonst dort gelöscht, sobald sie am Ort ist'),
                    value: _keepOnPve,
                    onChanged: (v) => setState(() => _keepOnPve = v),
                  ),
              ],
              if (!_ownStorage) ...[
                if (_kind != 'pve' && _multi) ...[
                  const SectionHeader('Wohin – ein oder mehrere Orte'),
                  if (_shown.isEmpty)
                    const Text('Kein Ort außerhalb des Servers vorhanden – anlegen in der Weboberfläche: Backup → Orte.',
                        style: TextStyle(color: Color(0xFFE5484D), fontSize: 13))
                  else ...[
                    _targetList(muted),
                    Text(
                        'RIMPERIO holt die Daten einmal und legt sie an jedem angekreuzten Ort ab – je Ort mit eigenem '
                        'Verlauf, die Aufbewahrung gilt je Ort. Fällt ein Ort aus, sind die anderen trotzdem fertig.'
                        '${widget.create ? '' : ' Abgewählte Orte: die Dateien dort bleiben.'}',
                        style: muted),
                  ],
                ] else if (_kind != 'pve') ...[
                  SectionHeader(widget.create ? 'Wohin – ein oder mehrere Orte' : 'Ort'),
                  if (widget.create && _usable.isNotEmpty) ...[
                    for (final t in _usable)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _targetIds.contains(t['id']),
                        title: Text('${t['name']}'),
                        subtitle: Text('${t['kind_label'] ?? t['kind']}${_used(t['id'] as int) ? ' · schon vorhanden' : ''}'),
                        onChanged: (v) => setState(() => v == true ? _targetIds.add(t['id'] as int) : _targetIds.remove(t['id'])),
                      ),
                    Text('Je Ort ein eigener Auftrag – gleiche Quelle, gleicher Zeitplan, eigener Verlauf. '
                        'Ab Server 0.33.0 fragt RIMPERIO FRITZ!Box und NAS zur selben Uhrzeit nur einmal ab.',
                        style: muted),
                  ] else if (_usable.isEmpty)
                    const Text('Kein Ort außerhalb des Servers vorhanden – anlegen in der Weboberfläche: Backup → Orte.',
                        style: TextStyle(color: Color(0xFFE5484D), fontSize: 13))
                  else
                    DropdownButton<int>(
                      isExpanded: true,
                      value: _usable.any((t) => t['id'] == _targetId) ? _targetId : null,
                      hint: const Text('Ort wählen'),
                      items: [
                        for (final t in _usable)
                          DropdownMenuItem(value: t['id'] as int, child: Text('${t['name']} (${t['kind']})')),
                      ],
                      onChanged: (v) => setState(() => _targetId = v),
                    ),
                ],
                if (BackupJobEditPage.targets(_j).any((t) => t['kind'] == 'local'))
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('Bisher ein Ordner auf dem RIMPERIO-Server – bitte einen Ort außerhalb wählen.',
                        style: TextStyle(color: Color(0xFFE5484D), fontSize: 13)),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Verschlüsseln (empfohlen)'),
                  subtitle: _needsEncrypt
                      ? Text(_kind == 'mdm_device'
                          ? 'Was von einem Handy kommt, geht nur verschlüsselt an andere Orte.'
                          : 'Sensible Bereiche (Benutzer, Token, Zugangsdaten) nur verschlüsselt')
                      : null,
                  value: _encrypt || _needsEncrypt,
                  onChanged: _needsEncrypt ? null : (v) => setState(() => _encrypt = v),
                ),
                if (_encrypt || _needsEncrypt)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Eigener Schlüssel für diesen Auftrag'),
                    subtitle: const Text('Sonst der Standard-Backup-Schlüssel'),
                    value: _ownKey,
                    onChanged: (v) => setState(() => _ownKey = v),
                  ),
              ],

              // ---- Zeitplan -----------------------------------------------
              const SectionHeader('Zeitplan'),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [for (final e in _types.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {_type},
                onSelectionChanged: (v) => setState(() {
                  _type = v.first;
                  if (_type == 'weekly' && _weekdays.isEmpty) _weekdays.add(6);
                }),
              ),
              if (_type == 'daily' || _type == 'weekly')
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('Uhrzeit'),
                  trailing: Text(_time, style: context.tt.titleMedium),
                  onTap: _pickTime,
                ),
              if (_type == 'weekly')
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (var i = 0; i < 7; i++)
                    FilterChip(
                      label: Text(_days[i]),
                      selected: _weekdays.contains(i),
                      onSelected: (v) => setState(() => v ? _weekdays.add(i) : _weekdays.remove(i)),
                    ),
                ]),
              if (_type == 'hourly') _number(_everyHours, 'Alle … Stunden (1–168)'),
              if (_type == 'manual')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Läuft nur über „Jetzt sichern“.', style: muted),
                ),

              // ---- Aufbewahrung -------------------------------------------
              const SectionHeader('Aufbewahrung und Überwachung'),
              if (!_ownStorage) ...[
                _number(_keepLast, 'Behalten: letzte n Sicherungen', helper: '0 = nur nach Tagen'),
                const SizedBox(height: 8),
                _number(_keepDays, '… aber mindestens (Tage)'),
                const SizedBox(height: 8),
              ],
              _number(_maxAge, 'Melden, wenn älter als (Stunden)', helper: '0 = aus dem Zeitplan ableiten'),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: const InputDecoration(labelText: 'Notiz')),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _busy ? null : _save,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_rounded),
                label: Text(widget.create
                    ? (_targetIds.length > 1 && !_multi ? '${_targetIds.length} Aufträge anlegen' : 'Anlegen')
                    : 'Speichern'),
              ),
              if (!widget.create) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFFE5484D)),
                  onPressed: _busy ? null : _delete,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Auftrag löschen'),
                ),
              ],
            ]),
    );
  }
}
