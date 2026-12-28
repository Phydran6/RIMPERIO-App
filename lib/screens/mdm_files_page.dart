// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_files_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.06.48.00
//
// Beschreibung: Gesicherte Bilder, Videos und andere Dateien eines Handys:
//               ansehen, suchen, zurückholen (auch auf ein anderes Handy), vom
//               Server löschen. Was am Handy gelöscht wurde, bleibt hier noch
//               eine Zeit lang. Quelle: /api/mdm/devices/{id}/media (ab Server
//               0.86.0, Fähigkeit „mdm-data-backup“).
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/api.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';
import 'nas_page.dart' show fmtBytes;

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

/// Größere Bilder zeigt nur die Vorschau.
const _maxFull = 60 * 1024 * 1024;

typedef _Row = Map<String, dynamic>;

IconData _icon(Object? kind) => switch (kind) {
      'image' => Icons.image_outlined,
      'video' => Icons.movie_outlined,
      'audio' => Icons.audiotrack_outlined,
      _ => Icons.insert_drive_file_outlined,
    };

String _files(int n) => n == 1 ? 'Eine Datei' : '${fmtInt(n)} Dateien';

String _taken(Object? ms) => ms is num && ms > 0 ? DateFormat('dd.MM.yyyy, HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms.toInt())) : '';

/// Holt Vorschaubilder, wenige zugleich: Der Server rechnet sie aus dem Original. Zuletzt Gefragtes zuerst – das ist gerade zu sehen.
class _Previews {
  final Api api;
  _Previews(this.api);

  final _found = <int, Future<Uint8List?>>{};
  final _waiting = <Completer<void>>[];
  int _running = 0;

  Future<Uint8List?> of(int id) {
    if (_found.length > 800) _found.remove(_found.keys.first);
    return _found[id] ??= _load(id);
  }

  Future<Uint8List?> _load(int id) async {
    if (_running >= 4) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      return await api.getBytes('/api/mdm/media/$id/thumb');
    } catch (_) {
      return null; // dann eben ohne Bild
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeLast().complete();
    }
  }
}

class _Preview extends StatelessWidget {
  final _Row file;
  final _Previews previews;
  final BoxFit fit;
  const _Preview(this.file, this.previews, {this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    final none = Center(child: Icon(_icon(file['kind']), size: 32, color: context.cs.outline));
    return ColoredBox(
      color: context.cs.surfaceContainerHighest,
      child: file['preview'] != true
          ? none
          : FutureBuilder<Uint8List?>(
              future: previews.of(file['id'] as int),
              builder: (_, got) => got.data == null ? none : Image.memory(got.data!, fit: fit, gaplessPlayback: true, errorBuilder: (_, _, _) => none)),
    );
  }
}

/// Auf welches Handy? Gibt es nur dieses, ohne Frage. Null = abgebrochen.
Future<int?> _target(BuildContext context, int own, {required bool ask}) async {
  final got = await context.session.api!.getJson('/api/mdm/backups');
  final phones = (got['devices'] as List).cast<_Row>().where((d) => d['active'] == true && d['ready'] == true && d['enrolled'] == true).toList()
    ..sort((a, b) => (b['device_id'] == own ? 1 : 0) - (a['device_id'] == own ? 1 : 0));
  if (!context.mounted) return null;
  if (!ask && phones.length < 2) return own;
  return showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(title: const Text('Auf welches Handy?'), children: [
            for (final d in phones)
              ListTile(
                  leading: const Icon(Icons.phone_android_rounded),
                  title: Text('${d['name']}'),
                  subtitle: d['device_id'] == own ? const Text('dieses Handy') : null,
                  onTap: () => Navigator.pop(context, d['device_id'] as int)),
          ]));
}

/// Dateien auf ein Handy holen. [gone]: Sie sind dort gelöscht – sonst geht es wohl um ein anderes Handy.
Future<bool> _restore(BuildContext context, int device, List<int> ids, {required bool gone}) async {
  try {
    final to = await _target(context, device, ask: !gone);
    if (to == null || !context.mounted) return false;
    await context.session.api!.postJson('/api/mdm/devices/$device/media/restore', {'ids': ids, 'device_id': to});
    if (context.mounted) showInfo(context, '${_files(ids.length)} ${ids.length == 1 ? 'kommt' : 'kommen'} zurück in den alten Ordner. Überschrieben wird nichts; das Ergebnis steht im Verlauf.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

Future<bool> _delete(BuildContext context, int device, List<int> ids, {required bool gone}) async {
  if (!await confirmDialog(
          context,
          ids.length == 1 ? 'Datei vom Server löschen?' : '${ids.length} Dateien vom Server löschen?',
          gone ? 'Am Handy sind sie schon gelöscht. Danach gibt es sie nirgends mehr.' : 'Am Handy bleiben sie. Die nächste Sicherung lädt sie wieder hoch.',
          action: 'Löschen',
          danger: true) ||
      !context.mounted) {
    return false;
  }
  try {
    await context.session.api!.postJson('/api/mdm/devices/$device/media/delete', {'ids': ids});
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

class MdmFilesPage extends StatefulWidget {
  final int id;
  final String name;
  const MdmFilesPage({super.key, required this.id, required this.name});

  @override
  State<MdmFilesPage> createState() => _MdmFilesPageState();
}

class _MdmFilesPageState extends State<MdmFilesPage> {
  /// Mehr nimmt der Server je Auftrag nicht an.
  static const _page = 60, _most = 500;

  final _rows = <_Row>[], _chosen = <int>{};
  late final _Previews _previews = _Previews(context.session.api!);

  /// Letzte Antwort: Summen, Fristen, was fehlt.
  _Row? _data;
  Object? _error;
  bool _gone = false, _loading = false;
  String _what = 'media', _query = '';
  Timer? _wait;
  int _round = 0;

  bool get _more => _rows.length < (_data?['total'] as int? ?? 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_data == null && !_loading) _load();
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_loading || !_more)) return;
    final mine = ++_round;
    setState(() => _loading = true);
    try {
      final got = await context.session.api!.getJson('/api/mdm/devices/${widget.id}/media',
          {'deleted': _gone, 'what': _what, 'q': _query, 'limit': _page, 'offset': more ? _rows.length : 0});
      if (!mounted || mine != _round) return;
      setState(() {
        if (!more) {
          _rows.clear();
          _chosen.clear();
        }
        _rows.addAll((got['rows'] as List).cast<_Row>());
        _data = got;
        _error = null;
      });
    } catch (e) {
      if (!mounted || mine != _round) return;
      if (_data == null) {
        setState(() => _error = e);
      } else {
        showError(context, e);
      }
    } finally {
      if (mounted && mine == _round) setState(() => _loading = false);
    }
  }

  void _show({bool? gone, String? what}) {
    setState(() {
      _gone = gone ?? _gone;
      _what = what ?? _what;
    });
    _load();
  }

  void _toggle(int id) => setState(() {
        if (!_chosen.remove(id) && _chosen.length < _most) _chosen.add(id);
      });

  Future<void> _tap(_Row file) async {
    if (_chosen.isNotEmpty) return _toggle(file['id'] as int);
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _FilePage(file, device: widget.id, previews: _previews)));
    if (changed == true) await _load();
  }

  Future<void> _act(Future<bool> Function(BuildContext, int, List<int>, {required bool gone}) work) async {
    if (await work(context, widget.id, _chosen.toList(), gone: _gone)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data, chosen = _chosen.length;
    return PopScope(
      canPop: chosen == 0,
      onPopInvokedWithResult: (done, _) {
        if (!done) setState(_chosen.clear);
      },
      child: Scaffold(
        appBar: chosen > 0
            ? AppBar(
                leading: IconButton(tooltip: 'Auswahl aufheben', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_chosen.clear)),
                title: Text('$chosen ausgewählt'),
                actions: [
                  IconButton(
                      tooltip: 'Alle auswählen',
                      icon: const Icon(Icons.select_all_rounded),
                      onPressed: () => setState(() => _chosen.addAll(_rows.map((r) => r['id'] as int).where((id) => !_chosen.contains(id)).take(_most - chosen).toList()))),
                  IconButton(tooltip: 'Vom Server löschen', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _act(_delete)),
                ],
              )
            : AppBar(
                title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Bilder und Dateien'),
                Text(widget.name, style: context.tt.bodySmall),
              ])),
        bottomNavigationBar: chosen == 0
            ? null
            : SafeArea(
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: FilledButton.icon(
                        onPressed: () => _act(_restore), icon: const Icon(Icons.restore_rounded), label: Text(_gone ? 'Aufs Handy zurückholen' : 'Auf ein Handy holen')))),
        body: data == null
            ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorState(error: _error, onRetry: _load))
            : RefreshIndicator(
                onRefresh: _load,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n.metrics.extentAfter < 600) _load(more: true);
                    return false;
                  },
                  child: CustomScrollView(slivers: [
                    SliverPadding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 0), sliver: SliverToBoxAdapter(child: _top(data))),
                    SliverPadding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), sliver: _what == 'media' ? _grid() : _list()),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : _rows.isEmpty
                                ? EmptyState(icon: Icons.photo_library_outlined, title: _query.isNotEmpty ? 'Nichts gefunden' : _gone ? 'Nichts gelöscht' : 'Noch nichts gesichert')
                                : _more
                                    ? Center(child: TextButton(onPressed: () => _load(more: true), child: const Text('Mehr laden')))
                                    : const SizedBox(),
                      ),
                    ),
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _top(_Row data) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text('Belegt ${fmtBytes(data['used'])} von ${data['quota_gb']} GB. Was am Handy gelöscht wird, bleibt hier noch ${data['days'] == 1 ? 'einen Tag' : '${data['days']} Tage'}.', style: context.tt.bodySmall),
        ),
        if ('${data['problem'] ?? ''}'.isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: NoteCard(Icons.info_outline_rounded, _amber, 'Das ist noch offen', '${data['problem']}'))
        else if (data['active'] != true)
          const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: NoteCard(Icons.pause_circle_outline_rounded, _amber, 'Ausgeschaltet', 'Neue Dateien kommen erst wieder, wenn es unter „Was gesichert wird“ eingeschaltet ist.')),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, label: Text('Auf dem Handy (${fmtInt(data['present'])})')),
                ButtonSegment(value: true, label: Text('Dort gelöscht (${fmtInt(data['deleted'])})')),
              ],
              selected: {_gone},
              onSelectionChanged: (v) => _show(gone: v.first)),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final (value, label) in const [('media', 'Bilder und Videos'), ('files', 'Andere Dateien')])
            ChoiceChip(label: Text(label), selected: _what == value, onSelected: (_) => _show(what: value)),
        ]),
        const SizedBox(height: 8),
        TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Name oder Ordner suchen', isDense: true),
            onChanged: (v) {
              _wait?.cancel();
              _wait = Timer(const Duration(milliseconds: 350), () {
                _query = v.trim();
                _load();
              });
            }),
      ]);

  Widget _grid() => SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, mainAxisSpacing: 4, crossAxisSpacing: 4),
        itemCount: _rows.length,
        itemBuilder: (context, n) {
          final f = _rows[n], on = _chosen.contains(f['id']);
          return Semantics(
            label: '${f['name']}',
            selected: on,
            button: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: GestureDetector(
                onTap: () => _tap(f),
                onLongPress: () => _toggle(f['id'] as int),
                child: Stack(fit: StackFit.expand, children: [
                  _Preview(f, _previews),
                  if (f['kind'] == 'video') const Positioned(right: 6, bottom: 6, child: Icon(Icons.play_circle_fill_rounded, size: 20, color: Colors.white70)),
                  if (on) ColoredBox(color: context.cs.primary.withValues(alpha: .35)),
                  if (on) Positioned(left: 6, top: 6, child: Icon(Icons.check_circle_rounded, color: context.cs.primary)),
                ]),
              ),
            ),
          );
        },
      );

  Widget _list() => SliverList.builder(
        itemCount: _rows.length,
        itemBuilder: (context, n) {
          final f = _rows[n], on = _chosen.contains(f['id']);
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: Icon(on ? Icons.check_circle_rounded : _icon(f['kind']), color: on ? context.cs.primary : null),
            title: Text('${f['name']}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(['${f['folder']}', fmtBytes(f['size']), _when(f)].where((v) => v.isNotEmpty).join(' · ')),
            selected: on,
            onTap: () => _tap(f),
            onLongPress: () => _toggle(f['id'] as int),
          );
        },
      );
}

String _when(Map f) => f['deleted_at'] != null ? '${f['replaced'] == true ? 'ersetzt' : 'gelöscht'} ${relativeTime(f['deleted_at'] as String?)}' : _taken(f['modified']);

/// Eine Datei: Vorschau, woher sie kommt, zurückholen.
class _FilePage extends StatelessWidget {
  final _Row file;
  final int device;
  final _Previews previews;
  const _FilePage(this.file, {required this.device, required this.previews});

  @override
  Widget build(BuildContext context) {
    final gone = file['deleted_at'] != null, id = file['id'] as int, size = file['size'] as num? ?? 0;
    final facts = {
      'Ordner': '${file['folder']}',
      'Vom': _taken(file['modified']),
      'Größe': fmtBytes(size),
      if (gone) file['replaced'] == true ? 'Am Handy ersetzt' : 'Am Handy gelöscht': relativeTime(file['deleted_at'] as String?),
    };
    Future<void> act(Future<bool> Function(BuildContext, int, List<int>, {required bool gone}) work) async {
      if (await work(context, device, [id], gone: gone) && context.mounted) Navigator.pop(context, true);
    }

    return Scaffold(
      appBar: AppBar(title: Text('${file['name']}', overflow: TextOverflow.ellipsis)),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
        ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(height: 300, child: _Preview(file, previews, fit: BoxFit.contain))),
        if (file['preview'] == true && size <= _maxFull)
          Align(
              child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _FullPage(id, '${file['name']}'))),
                  icon: const Icon(Icons.zoom_out_map_rounded, size: 18),
                  label: const Text('In voller Größe ansehen'))),
        const SizedBox(height: 8),
        for (final f in facts.entries)
          if (f.value.isNotEmpty) ListTile(dense: true, title: Text(f.key), subtitle: Text(f.value)),
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: () => act(_restore), icon: const Icon(Icons.restore_rounded), label: Text(gone ? 'Aufs Handy zurückholen' : 'Auf ein Handy holen')),
        const SizedBox(height: 8),
        TextButton(onPressed: () => act(_delete), child: const Text('Vom Server löschen', style: TextStyle(color: _red))),
      ]),
    );
  }
}

/// Das Original, zum Vergrößern. Der Server vermerkt den Abruf.
class _FullPage extends StatelessWidget {
  final int id;
  final String name;
  const _FullPage(this.id, this.name);

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
        body: AsyncView<Uint8List?>(
          load: () => context.session.api!.getBytes('/api/mdm/media/$id/file', timeout: const Duration(minutes: 3)),
          builder: (context, bytes, reload) => InteractiveViewer(
              maxScale: 8,
              child: Center(
                  child: bytes == null
                      ? const Text('Keine Vorschau')
                      : Image.memory(bytes, errorBuilder: (_, _, _) => const Text('Dieses Bild kann die App nicht anzeigen.', style: TextStyle(color: Colors.white70))))),
        ),
      );
}
