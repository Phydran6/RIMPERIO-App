// ---------------------------------------------------------------------------
// Datei:        lib/screens/systems_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.26.15.53.25
//
// Beschreibung: Systemliste je Rechner (ab Server 0.9.0) — was der Agent auf
//               einem Rechner erkannt hat (Dienste, Container, Proxmox-Gäste),
//               einmal bestätigen (einzelne Einträge herausnehmen), neu
//               erkennen, Bestätigung zurücknehmen. Erst nach der Bestätigung
//               bekommt der Rechner Updates; vor dem Löschen der Sicherung
//               eines Patch-Laufs prüft der Server jedes bestätigte System.
//               Das Schild in der Liste sagt, was seine Farbe meint: „alle
//               laufen“, „Problem“, „noch nicht geprüft“ oder den offenen
//               Schritt; der Punkt links ist mit online/offline beschriftet.
//               Ab Server 0.73.0 ist nur Wichtiges vorausgewählt (Regel, KI oder
//               von Hand, mit Begründung je Dienst).
//               Quelle: /api/patching/systems, /api/patching/agents/{uid}/systems.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _ok = Color(0xFF30A46C);
const _bad = Color(0xFFE5484D);

/// Status der Systemliste → (Text, Farbe).
(String, Color) systemStatus(String? status, ColorScheme cs) => switch (status) {
      'confirmed' => ('Liste bestätigt', _ok),
      'pending' => ('wartet auf Bestätigung', RimTheme.gold),
      'detecting' => ('wird erkannt', cs.primary),
      _ => ('noch nicht erkannt', cs.outline),
    };

/// Schild in der Übersicht → (Text, Farbe): solange die Liste nicht bestätigt
/// ist der offene Schritt, danach das Ergebnis der letzten Prüfung.
(String, Color) systemOverview(Map<String, dynamic> r, ColorScheme cs) {
  if (r['status'] != 'confirmed') return systemStatus(r['status'] as String?, cs);
  final check = r['last_check'] as Map?;
  if (check == null) return ('noch nicht geprüft', cs.outline);
  return check['ok'] == true ? ('alle laufen', _ok) : ('Problem', _bad);
}

const _kindTitle = {'guest': 'Proxmox-Gäste', 'container': 'Container', 'service': 'Dienste'};
const _kindIcon = {
  'guest': Icons.dns_rounded,
  'container': Icons.view_in_ar_rounded,
  'service': Icons.settings_suggest_outlined,
};

String _key(Map e) => '${e['kind']}|${e['name']}';

class SystemsPage extends StatefulWidget {
  const SystemsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SystemsPage()));

  @override
  State<SystemsPage> createState() => _SystemsPageState();
}

class _SystemsPageState extends State<SystemsPage> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();

  Future<List<Map<String, dynamic>>> _load() async {
    final raw = await context.session.api!.getRaw('/api/patching/systems');
    return ((raw as List?) ?? const []).cast<Map<String, dynamic>>();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      appBar: AppBar(title: const Text('Systemliste')),
      body: AsyncView<List<Map<String, dynamic>>>(
        key: _key,
        load: _load,
        builder: (context, rows, reload) {
          final open = rows.where((r) => r['required'] == true && r['status'] != 'confirmed').length;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Text(
                    'Der Agent erkennt, was auf einem Rechner läuft. Die Liste wird einmal bestätigt – erst dann '
                    'bekommt der Rechner Updates. Nach jedem Update und bevor die Sicherung gelöscht wird, muss '
                    'jedes wichtige System laufen.',
                    style: TextStyle(color: cs.onSurfaceVariant)),
              ),
              if (open > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Card(
                    color: RimTheme.gold.withValues(alpha: .12),
                    child: ListTile(
                      leading: const Icon(Icons.pending_actions_rounded, color: RimTheme.gold),
                      title: Text('$open Rechner warten auf Bestätigung'),
                      subtitle: const Text('Bis dahin keine Updates auf diesen Rechnern.'),
                    ),
                  ),
                ),
              if (rows.isEmpty) const EmptyState(icon: Icons.computer_outlined, title: 'Noch keine Rechner mit Agent'),
              for (final r in rows) _row(context, r),
            ]),
          );
        },
      ),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> r) {
    final cs = context.cs;
    final (label, color) = systemOverview(r, cs);
    final confirmed = r['status'] == 'confirmed';
    final online = r['online'] == true;
    final count = confirmed ? r['confirmed_count'] : r['detected_count'];
    final check = (r['last_check'] as Map?)?.cast<String, dynamic>();
    final problems = check != null && check['ok'] != true ? ((check['problems'] as List?) ?? const []) : const [];
    return ListTile(
      leading: SizedBox(
        width: 44,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 12, color: online ? _ok : cs.outline),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(online ? 'online' : 'offline', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ),
        ]),
      ),
      title: Text('${r['hostname']}'),
      subtitle: Text([
        '$count System${count == 1 ? '' : 'e'}${confirmed ? ' bestätigt' : ' erkannt'}',
        if ((r['new_count'] ?? 0) > 0) '+${r['new_count']} neu',
        if (r['detecting'] == true) 'wird erkannt …',
        if (r['required'] != true) 'Bestätigung nicht nötig',
        if (check != null) 'geprüft ${relativeTime(check['at'] as String?)}',
      ].join(' · ') +
          (problems.isEmpty ? '' : '\n${problems.join('\n')}')),
      trailing: Pill(label, color: color),
      onTap: () async {
        await SystemDetailPage.open(context, '${r['agent_uid']}', host: '${r['hostname']}');
        _key.currentState?.reload();
      },
    );
  }
}

class SystemDetailPage extends StatefulWidget {
  final String agentUid;
  final String? host;
  const SystemDetailPage({super.key, required this.agentUid, this.host});

  static Future<void> open(BuildContext context, String agentUid, {String? host}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => SystemDetailPage(agentUid: agentUid, host: host)));

  @override
  State<SystemDetailPage> createState() => _SystemDetailPageState();
}

class _SystemDetailPageState extends State<SystemDetailPage> {
  Map<String, dynamic>? _d;
  Object? _error;
  Set<String> _checked = {};
  String? _selectionFor; // detected_at und rated_at, zu denen die Auswahl gehört
  bool _busy = false;
  Timer? _timer;

  String get _base => '/api/patching/agents/${Uri.encodeComponent(widget.agentUid)}/systems';

  @override
  void initState() {
    super.initState();
    // Die Sitzung kommt aus dem Widget-Baum – erst nach dem ersten Aufbau laden.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<Map<String, dynamic>> _list(String key) => ((_d?[key] as List?) ?? const []).cast<Map<String, dynamic>>();

  /// Stuft der Server die Einträge ein (ab 0.73.0)?
  bool get _rated => _list('detected').any((e) => e.containsKey('important'));

  Future<void> _load() async {
    try {
      final d = await context.session.api!.getJson(_base);
      if (!mounted) return;
      setState(() {
        _d = d;
        _error = null;
        // Auswahl nur neu setzen, wenn eine neue Erkennung vorliegt.
        final stand = '${d['detected_at']}|${d['rated_at']}';
        if (_selectionFor != stand) {
          _selectionFor = stand;
          final src = d['status'] == 'confirmed' ? 'confirmed' : 'detected';
          _checked = _rated
              ? _list('detected').where((e) => e['important'] == true).map(_key).toSet()
              : _list(src).map(_key).toSet();
        }
      });
      // Während der Erkennung nachfragen, bis der Agent geliefert hat.
      _timer?.cancel();
      if (d['detecting'] == true) _timer = Timer(const Duration(seconds: 5), _load);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _post(String path, Object body, String done) async {
    setState(() => _busy = true);
    try {
      await context.session.api!.postJson('$_base/$path', body);
      if (!mounted) return;
      showInfo(context, done);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final detected = _list('detected');
    List<Map<String, dynamic>> pick(bool on) => detected
        .where((e) => _checked.contains(_key(e)) == on)
        .map((e) => <String, dynamic>{'kind': e['kind'], 'name': e['name']})
        .toList();
    final exclude = pick(false);
    final n = detected.length - exclude.length;
    final ok = await confirmDialog(
        context,
        '$n System${n == 1 ? '' : 'e'} bestätigen?',
        '${exclude.isNotEmpty ? '${exclude.length} werden nicht geprüft. ' : ''}'
            'Danach sind Updates auf ${_d?['hostname'] ?? widget.host} erlaubt. Die Sicherung eines Patch-Laufs '
            'wird nur gelöscht, wenn alle wichtigen Systeme laufen.',
        action: 'Bestätigen');
    if (!ok || !mounted) return;
    await _post('confirm', {'exclude': exclude, if (_rated) 'include': pick(true)}, 'Systemliste bestätigt – Updates sind jetzt erlaubt.');
  }

  Future<void> _revoke() async {
    final ok = await confirmDialog(context, 'Bestätigung zurücknehmen?',
        'Bis zur neuen Bestätigung bekommt ${_d?['hostname'] ?? widget.host} keine Updates.',
        action: 'Zurücknehmen', danger: true);
    if (!ok || !mounted) return;
    await _post('revoke', const {}, 'Bestätigung zurückgenommen.');
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final d = _d;
    final admin = context.session.isAdmin;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?['hostname'] as String? ?? widget.host ?? 'Systeme'),
        actions: [
          if (admin && d != null)
            IconButton(
              tooltip: 'Neu erkennen',
              onPressed: _busy || d['detecting'] == true
                  ? null
                  : () => _post('detect', const {}, 'Erkennung eingereiht – der Agent meldet sich gleich.'),
              icon: const Icon(Icons.radar_rounded),
            ),
        ],
      ),
      bottomNavigationBar: admin && d != null && _list('detected').isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(children: [
                  if (d['status'] == 'confirmed')
                    Expanded(
                      child: OutlinedButton(onPressed: _busy ? null : _revoke, child: const Text('Zurücknehmen')),
                    ),
                  if (d['status'] == 'confirmed') const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _busy ? null : _confirm,
                      child: Text('${d['status'] == 'confirmed' ? 'Erneut bestätigen' : 'Bestätigen'} '
                          '(${_list('detected').where((e) => _checked.contains(_key(e))).length})'),
                    ),
                  ),
                ]),
              ),
            )
          : null,
      body: d == null
          ? (_error != null
              ? ErrorState(error: _error, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(onRefresh: _load, child: _body(context, d, cs, admin)),
    );
  }

  /// Unter dem Namen: neu seit der Bestätigung, und warum (nicht) wichtig.
  Widget? _note(Map<String, dynamic> e, bool confirmed) {
    final fresh = _rated ? _list('new').any((n) => _key(n) == _key(e)) : confirmed && e['confirmed'] != true;
    final source = switch (e['source']) {
      'ai' => 'KI: ${e['reason'] ?? ''}',
      'manual' || 'default' || 'rule' when e['kind'] == 'service' => '${e['reason'] ?? ''}',
      _ => '',
    };
    final parts = [if (fresh) 'neu seit der Bestätigung', if (source.isNotEmpty) source];
    return parts.isEmpty ? null : Text(parts.join(' · '));
  }

  Widget _body(BuildContext context, Map<String, dynamic> d, ColorScheme cs, bool admin) {
    final (label, color) = systemStatus(d['status'] as String?, cs);
    final detected = _list('detected');
    final gone = _list('gone');
    final check = (d['last_check'] as Map?)?.cast<String, dynamic>();
    final confirmed = d['status'] == 'confirmed';
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      ListTile(
        title: Row(children: [Pill(label, color: color)]),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text([
            d['detected_at'] != null ? 'Erkannt ${relativeTime(d['detected_at'] as String?)}' : 'Noch nicht erkannt',
            if (d['confirmed_at'] != null)
              'bestätigt ${relativeTime(d['confirmed_at'] as String?)} von ${d['confirmed_by']}',
            if (d['required'] == false) 'Bestätigung laut Richtlinie nicht nötig',
            if (d['required'] != false && !confirmed) 'keine Updates bis zur Bestätigung',
          ].join(' · ')),
        ),
      ),
      if (d['detecting'] == true)
        const ListTile(
          leading: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          title: Text('Der Agent erkennt gerade die Systeme …'),
        ),
      if (d['error'] != null)
        ListTile(
          leading: const Icon(Icons.error_outline, color: _bad),
          title: Text('${d['error']}'),
        ),
      if (check != null)
        ListTile(
          leading: Icon(check['ok'] == true ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              color: check['ok'] == true ? _ok : _bad),
          title: Text(check['ok'] == true
              ? 'Letzte Prüfung: alle ${check['total'] ?? ''} laufen'
              : 'Letzte Prüfung: nicht alle laufen'),
          subtitle: Text([
            '${check['context'] ?? ''} · ${relativeTime(check['at'] as String?)}',
            ...((check['problems'] as List?) ?? const []).map((p) => '$p'),
          ].join('\n')),
        ),
      if (gone.isNotEmpty)
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('Bestätigt, zuletzt aber nicht gefunden'),
          subtitle: Text('${gone.map((e) => e['label'] ?? e['name']).join(', ')}\n'
              'Läuft es absichtlich nicht mehr: erneut bestätigen.'),
        ),
      if (detected.isEmpty && d['detecting'] != true)
        const EmptyState(
            icon: Icons.radar_rounded,
            title: 'Noch nichts erkannt',
            text: 'Oben rechts „Neu erkennen“ fragt den Agent.'),
      if (detected.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(
              'Häkchen = wichtig: wird nach jedem Update und vor dem Löschen der Sicherung geprüft. '
              '${_rated ? 'Deine Einstellung geht vor und gilt nach dem Bestätigen.' : 'Was nicht immer laufen muss, herausnehmen.'}',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
        ),
      for (final kind in const ['guest', 'container', 'service']) ...[
        if (detected.any((e) => e['kind'] == kind))
          SectionHeader('${_kindTitle[kind]} (${detected.where((e) => e['kind'] == kind).length})'),
        for (final e in detected.where((e) => e['kind'] == kind))
          CheckboxListTile(
            dense: true,
            value: _checked.contains(_key(e)),
            onChanged: admin && !_busy
                ? (v) => setState(() => v == true ? _checked.add(_key(e)) : _checked.remove(_key(e)))
                : null,
            secondary: Icon(_kindIcon[kind], size: 20),
            title: Text('${e['label'] ?? e['name']}'),
            subtitle: _note(e, confirmed),
          ),
      ],
    ]);
  }
}
