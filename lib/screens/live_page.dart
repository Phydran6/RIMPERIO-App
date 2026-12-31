// ---------------------------------------------------------------------------
// Datei:        lib/screens/live_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Live zusehen (/api/live, nur Admins): alles, was gerade läuft,
//               dazu ein Vorgang mit Fortschritt, Tempo und mitlaufendem
//               Protokoll. LiveStrip zeigt auf anderen Seiten, was zu ihnen
//               gerade läuft – läuft nichts oder kennt der Server das noch
//               nicht (Fähigkeit „live“, ab 0.98.0), ist nichts zu sehen.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

typedef LiveRun = Map<String, dynamic>;

const _green = Color(0xFF22C55E), _amber = Color(0xFFF59E0B);

/// Mehr Zeilen hält die App nicht vor.
const _maxLines = 4000;

(String, Color) _state(BuildContext c, LiveRun r) => switch (r['state']) {
      'waiting' => ('wartet', _amber),
      'running' => ('läuft', c.cs.primary),
      'done' => ('fertig', _green),
      'error' => ('Fehler', c.cs.error),
      'canceled' => ('abgebrochen', c.cs.outline),
      final other => ('$other', c.cs.outline),
    };

String liveSize(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var x = bytes.toDouble(), i = 0;
  while (x >= 1000 && i < units.length - 1) {
    x /= 1000;
    i++;
  }
  return '${x.toStringAsFixed(i >= 1 && x < 100 ? 1 : 0).replaceAll('.', ',')} ${units[i]}';
}

/// „34 von 80 · 1,2 GB · 4,5 MB/s“ – nur, was bekannt ist.
String liveFacts(LiveRun r) => [
      if ((r['total'] as num? ?? 0) > 0) '${r['done'] ?? 0} von ${r['total']}',
      if ((r['bytes'] as num? ?? 0) > 0) liveSize(r['bytes'] as num),
      if (r['open'] == true && (r['rate'] as num? ?? 0) > 0) '${liveSize(r['rate'] as num)}/s',
    ].join(' · ');

/// Darf und kann dieses Konto live zusehen?
bool canWatchLive(BuildContext context) => context.session.isAdmin && context.session.hasCapability('live');

List<LiveRun> _runs(Map<String, dynamic> answer) => ((answer['runs'] as List?) ?? const []).cast<LiveRun>();

class _Bar extends StatelessWidget {
  final LiveRun run;
  const _Bar(this.run);
  @override
  Widget build(BuildContext context) => run['open'] == true && run['percent'] is num
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: (run['percent'] as num) / 100, minHeight: 6)))
      : const SizedBox.shrink();
}

/// Ein Vorgang als Zeile; Antippen öffnet das Protokoll.
class _RunTile extends StatelessWidget {
  final LiveRun run;
  const _RunTile(this.run);

  @override
  Widget build(BuildContext context) {
    final (label, color) = _state(context, run);
    final open = run['open'] == true;
    final facts = liveFacts(run);
    final text = '${run['step'] ?? ''}'.isNotEmpty ? '${run['step']}' : '${run['last'] ?? ''}';
    return InkWell(
      onTap: () => LiveRunPage.open(context, run),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${run['title']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                const SizedBox(width: 8),
                Pill(label, color: color),
              ]),
              if ('${run['target'] ?? ''}'.isNotEmpty) Text('${run['target']}'),
              if (text.isNotEmpty) Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.cs.outline, fontSize: 13)),
              _Bar(run),
              if (open && facts.isNotEmpty || !open)
                Text(open ? facts : relativeTime(run['finished_at'] as String?), style: TextStyle(color: context.cs.outline, fontSize: 12)),
            ]),
          ),
          const Icon(Icons.chevron_right),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Zum Einbetten
// ---------------------------------------------------------------------------
class LiveStrip extends StatefulWidget {
  /// „mdm:12“, „nas:3“, „agent:…“ – leer: alles.
  final String about;

  /// Bereiche, mit Komma getrennt – leer: alle.
  final String area;
  final Duration every;
  final EdgeInsets margin;
  const LiveStrip({super.key, this.about = '', this.area = '', this.every = const Duration(seconds: 4), this.margin = const EdgeInsets.fromLTRB(4, 4, 4, 12)});
  @override
  State<LiveStrip> createState() => _LiveStripState();
}

class _LiveStripState extends State<LiveStrip> {
  List<LiveRun> _open = const [];
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !canWatchLive(context)) return;
      _load();
      _timer = pollWhileVisible(widget.every, _load);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // Liegt eine andere Seite darüber, ruht die Abfrage.
    if (_busy || !mounted || ModalRoute.of(context)?.isCurrent == false) return;
    _busy = true;
    try {
      final runs = _runs(await context.session.api!.getJson('/api/live', {'about': widget.about, 'area': widget.area}));
      if (mounted) setState(() => _open = [for (final r in runs) if (r['open'] == true) r]);
    } catch (_) {
      // Beiwerk: Die Seite selbst sagt, wenn der Server fehlt.
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_open.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: widget.margin,
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Row(children: [
            const Icon(Icons.sensors_rounded, color: _green, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text('Läuft gerade', style: context.tt.titleSmall)),
            TextButton(onPressed: () => LivePage.open(context), child: const Text('Alles live')),
          ]),
        ),
        for (final r in _open.take(4)) _RunTile(r),
        if (_open.length > 4)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Text('und ${_open.length - 4} weitere', style: TextStyle(color: context.cs.outline))),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Alles, was läuft
// ---------------------------------------------------------------------------
class LivePage extends StatefulWidget {
  const LivePage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LivePage()));

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  final _view = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  late final Timer _timer;
  String _area = '';

  @override
  void initState() {
    super.initState();
    _timer = pollWhileVisible(const Duration(seconds: 3), () {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) _view.currentState?.reload();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Live')),
      body: AsyncView<Map<String, dynamic>>(
        key: _view,
        load: () => api.getJson('/api/live'),
        builder: (context, data, reload) {
          final areas = ((data['areas'] as List?) ?? const []).cast<Map>();
          final runs = _runs(data).where((r) => _area.isEmpty || r['area'] == _area).toList();
          final used = {for (final r in _runs(data)) r['area']};
          final open = runs.where((r) => r['open'] == true).toList(), done = runs.where((r) => r['open'] != true).toList();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
              if (used.length > 1 || _area.isNotEmpty)
                Wrap(spacing: 6, children: [
                  ChoiceChip(label: const Text('Alles'), selected: _area.isEmpty, onSelected: (_) => setState(() => _area = '')),
                  for (final a in areas)
                    if (used.contains(a['key']) || a['key'] == _area)
                      ChoiceChip(label: Text('${a['label']}'), selected: _area == a['key'], onSelected: (_) => setState(() => _area = '${a['key']}')),
                ]),
              if (runs.isEmpty)
                const EmptyState(
                    icon: Icons.sensors_rounded,
                    title: 'Gerade läuft nichts',
                    text: 'Sobald etwas startet – eine Handy-Sicherung, ein Backup, ein Update –, erscheint es hier von selbst.'),
              if (open.isNotEmpty) ...[
                const SectionHeader('Läuft gerade'),
                Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: [for (final r in open) _RunTile(r)])),
              ],
              if (done.isNotEmpty) ...[
                const SectionHeader('Zuletzt'),
                Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: [for (final r in done) _RunTile(r)])),
              ],
            ]),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ein Vorgang mit Protokoll
// ---------------------------------------------------------------------------
class LiveRunPage extends StatefulWidget {
  final LiveRun run;
  const LiveRunPage({super.key, required this.run});

  static Future<void> open(BuildContext context, LiveRun run) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveRunPage(run: run)));

  @override
  State<LiveRunPage> createState() => _LiveRunPageState();
}

class _LiveRunPageState extends State<LiveRunPage> {
  late LiveRun _run = widget.run;
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _lines = [];
  Timer? _timer;
  int _after = 0, _skip = 0;
  String _mark = '';
  bool _stick = true, _busy = false, _gone = false, _lost = false, _loaded = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final stick = _scroll.position.maxScrollExtent - _scroll.offset < 60;
      if (stick != _stick) setState(() => _stick = stick);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = pollWhileVisible(const Duration(milliseconds: 1500), _load);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _busy || _gone) return;
    // Fertig: nur ab und zu nachsehen, ob es weitergeht (das Handy macht nach einer Pause weiter).
    if (_loaded && _run['open'] != true && _skip++ % 8 != 0) return;
    _busy = true;
    final api = context.session.api!;
    try {
      final d = await api.getJson('/api/live/${Uri.encodeComponent('${_run['id']}')}', {'after': _after, 'mark': _mark});
      if (!mounted) return;
      final fresh = ((d['lines'] as List?) ?? const []).cast<Map<String, dynamic>>();
      setState(() {
        _run = d['run'] as LiveRun;
        _after = (d['after'] as num?)?.toInt() ?? 0;
        _mark = '${d['mark'] ?? ''}';
        if (d['reset'] == true) _lines = [];
        _lines.addAll(fresh);
        if (_lines.length > _maxLines) _lines.removeRange(0, _lines.length - _maxLines);
        _lost = false;
        _loaded = true;
      });
      if (_stick && fresh.isNotEmpty) _down();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 404) {
        await _follow(api);
      } else {
        setState(() => _lost = true);
      }
    } catch (_) {
      if (mounted) setState(() => _lost = true);
    } finally {
      _busy = false;
    }
  }

  /// Aus „wartet auf das Handy“ wird ein neuer Vorgang, sobald das Handy
  /// loslegt: Dann geht es mit dem laufenden zum selben Gerät weiter.
  Future<void> _follow(Api api) async {
    LiveRun? next;
    try {
      final about = (_run['about'] as List?) ?? const [];
      next = _runs(await api.getJson('/api/live')).where((r) => r['open'] == true && ((r['about'] as List?) ?? const []).any(about.contains)).firstOrNull;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      if (next == null) {
        _gone = true;
      } else {
        _run = next;
        _lines = [];
        _after = 0;
        _mark = '';
      }
    });
  }

  void _down() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final (label, color) = _state(context, _run);
    final item = _run['item'] as Map?;
    final facts = liveFacts(_run);
    final target = '${_run['target'] ?? ''}';
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_run['title']}'),
          if (target.isNotEmpty) Text(target, style: context.tt.bodySmall),
        ]),
        actions: [Padding(padding: const EdgeInsets.only(right: 16), child: Pill(label, color: color))],
      ),
      floatingActionButton: _stick ? null : FloatingActionButton.small(tooltip: 'Zum Neuesten', onPressed: _down, child: const Icon(Icons.arrow_downward_rounded)),
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if ('${_run['step'] ?? ''}'.isNotEmpty) Text('${_run['step']}'),
              _Bar(_run),
              if (facts.isNotEmpty) Text(facts, style: TextStyle(color: cs.outline, fontSize: 13)),
              if (_run['open'] == true && item != null)
                Text([
                  '${item['name']}',
                  if (item['size'] is num) '${liveSize(item['done'] as num? ?? 0)} von ${liveSize(item['size'] as num)}',
                ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.outline, fontSize: 12)),
              if (_lost) Text('Verbindung unterbrochen. Es geht von selbst weiter …', style: TextStyle(color: cs.error, fontSize: 13)),
              if (_gone) const Text('Dieser Vorgang ist nicht mehr da. Fertige Vorgänge bleiben etwa eine Stunde stehen.'),
            ]),
          ),
          Expanded(
            child: Container(
              color: cs.surfaceContainerHighest.withValues(alpha: .4),
              child: _lines.isEmpty
                  ? Center(child: Text(!_loaded && !_gone ? 'wird geladen …' : _run['open'] == true ? 'Noch keine Meldungen …' : 'Kein Protokoll.', style: TextStyle(color: cs.outline)))
                  : SelectionArea(
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 72),
                        itemCount: _lines.length,
                        itemBuilder: (context, i) => _line(cs, _lines[i]),
                      ),
                    ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _line(ColorScheme cs, Map<String, dynamic> l) {
    final color = switch (l['level']) {
      'success' => _green,
      'warning' => _amber,
      'error' => cs.error,
      'output' => cs.onSurfaceVariant,
      _ => cs.onSurface,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Text.rich(TextSpan(children: [
        if (l['at'] != null) TextSpan(text: '${clockTime(l['at'] as String?)}  ', style: TextStyle(color: cs.outline)),
        TextSpan(text: '${l['text']}', style: TextStyle(color: color)),
      ]), style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.35)),
    );
  }
}
