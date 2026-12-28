// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_controls_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.21.30.00
//
// Beschreibung: Einstellungen eines Android-Handys aus der Ferne: sehen, ändern,
//               festhalten, auf andere Handys übertragen; was dafür am Handy
//               fehlt und wie man es freischaltet; alle übrigen Werte von
//               Android. Quelle: /api/mdm/devices/{id}/controls (ab Server
//               0.85.0, Fähigkeit „mdm-controls“).
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Im Thema sind Knöpfe so breit wie die Seite – hier stehen sie neben anderen.
final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40));

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

const _icons = {
  'display': Icons.brightness_6_rounded,
  'sound': Icons.volume_up_rounded,
  'network': Icons.wifi_rounded,
  'security': Icons.shield_outlined,
  'power': Icons.battery_charging_full_rounded,
  'time': Icons.schedule_rounded,
  'assist': Icons.accessibility_new_rounded,
  'bans': Icons.block_rounded,
  'raw': Icons.data_object_rounded,
};

/// So steht es gerade in der Liste: das Gewünschte, solange es unterwegs ist – sonst das, was am Handy gilt.
(String, String) shownControl(Map item) {
  final wanted = item['wanted'] as Map?;
  final coming = wanted != null && const ['waiting', 'grant'].contains(item['state']);
  return coming ? ('${wanted['value']}', '${wanted['text']}') : ('${item['value'] ?? ''}', '${item['text'] ?? ''}');
}

/// Verbote gelten, bis sie jemand aufhebt. „Festhalten“ gibt es bei ihnen nicht eigens.
bool _isBan(Map item) => '${item['key']}'.startsWith('ban:');

class MdmControlsPage extends StatefulWidget {
  final int id;
  final String name;
  const MdmControlsPage({super.key, required this.id, required this.name});

  static Future<void> open(BuildContext context, int id, String name) async {
    if (!context.session.hasCapability('mdm-controls')) {
      showInfo(context, 'Dafür braucht der Server RIMPERIO 0.85.0 oder neuer – bitte zuerst unter „RIMPERIO-Server“ aktualisieren.');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmControlsPage(id: id, name: name)));
  }

  @override
  State<MdmControlsPage> createState() => _MdmControlsPageState();
}

class _MdmControlsPageState extends State<MdmControlsPage> {
  Map<String, dynamic>? _data;
  Object? _error;
  String _query = '';
  Timer? _timer;

  /// Das Handy wurde gefragt und hat seitdem noch nicht geantwortet.
  bool _asking = false;

  /// Eine Änderung ist auf dem Weg zum Server: Bis zur Antwort zählt die Anzeige von vorher nicht.
  final _sending = <String, Object>{};
  int _ticks = 0;
  bool _busy = false;

  String get _path => '/api/mdm/devices/${widget.id}/controls';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    _timer = pollWhileVisible(const Duration(seconds: 2), _tick);
    _load(ask: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Solange etwas unterwegs ist, alle zwei Sekunden, danach einmal in der Minute.
  void _tick() {
    _ticks++;
    final moving = _asking || (_data?['waiting'] as int? ?? 0) > 0;
    if ((moving && _ticks < 90) || _ticks % 30 == 0) _load(ask: _ticks % 30 == 0);
    if (_ticks > 15 && _asking) setState(() => _asking = false); // antwortet gerade nicht
  }

  Future<void> _load({bool ask = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final got = await context.session.api!.getJson(_path, {if (ask) 'ask': 'true'});
      if (!mounted) return;
      setState(() {
        if (got['asked'] == true) {
          _asking = true;
          _ticks = 0;
        } else if (got['seen_at'] != _data?['seen_at']) {
          _asking = false;
        }
        _data = got;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _busy = false;
    }
  }

  Future<void> _put(Map<String, Object> body, {String key = '', Object? value}) async {
    if (value != null) setState(() => _sending[key] = value);
    try {
      final got = await context.session.api!.putJson(_path, body);
      if (!mounted) return;
      setState(() {
        _data = {...got, 'asked': false};
        _ticks = 0;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending.remove(key));
    }
  }

  Future<void> _set(Map item, Object value, {bool? hold}) => _put({
        'set': {
          item['key']: {'value': value, 'hold': hold ?? (item['wanted'] as Map?)?['hold'] == true},
        }
      }, key: '${item['key']}', value: value);

  Future<void> _clear(List<Object?> keys) => _put({'clear': keys});

  List<Map> get _items => [for (final g in (_data?['groups'] as List?) ?? const []) ...((g as Map)['items'] as List).cast<Map>()];

  @override
  Widget build(BuildContext context) {
    final data = _data, admin = context.session.isAdmin;
    final wanted = _items.where((i) => i['wanted'] != null).toList();
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Einstellungen'),
          Text(widget.name, style: context.tt.bodySmall),
        ]),
        actions: [
          if (admin && data?['supported'] == true)
            PopupMenuButton<String>(
              tooltip: 'Mehr',
              onSelected: (v) async {
                switch (v) {
                  case 'copy':
                    await _copy(wanted.length);
                  case 'clear':
                    if (await confirmDialog(context, 'Alle Vorgaben aufheben?',
                        'Am Handy bleibt alles, wie es ist. Die Person kann danach alles wieder selbst ändern.', action: 'Aufheben')) {
                      await _clear([for (final i in wanted) i['key']]);
                    }
                  case 'raw':
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmRawValuesPage(id: widget.id)));
                    await _load();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'copy', enabled: wanted.isNotEmpty, child: const Text('Auf andere Handys übertragen')),
                PopupMenuItem(value: 'clear', enabled: wanted.isNotEmpty, child: const Text('Alle Vorgaben aufheben')),
                const PopupMenuItem(value: 'raw', child: Text('Weitere Werte')),
              ],
            ),
        ],
      ),
      body: data == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : ErrorState(error: _error, onRetry: () => _load(ask: true)))
          : data['supported'] != true
              ? RefreshIndicator(
                  onRefresh: () => _load(ask: true),
                  child: ListView(children: [
                    EmptyState(icon: Icons.tune_rounded, title: 'Hier geht das noch nicht', text: '${data['reason'] ?? ''}'),
                  ]))
              : RefreshIndicator(onRefresh: () => _load(ask: true), child: _list(data, admin)),
    );
  }

  Widget _list(Map<String, dynamic> data, bool admin) {
    final q = _query.toLowerCase(), access = data['access'] as Map;
    final groups = ((data['groups'] as List).cast<Map>())
        .map((g) => (g, (g['items'] as List).cast<Map>().where((i) => '${i['title']} ${i['hint']} ${g['title']}'.toLowerCase().contains(q)).toList()))
        .where((g) => g.$2.isNotEmpty)
        .toList();
    final held = _items.where((i) => (i['wanted'] as Map?)?['hold'] == true && !_isBan(i)).length;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      _Status(asking: _asking, seen: data['seen_at'] as String?, waiting: data['waiting'] as int? ?? 0, held: held),
      if (q.isEmpty) _AccessCard(access, name: widget.name),
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Einstellung suchen', isDense: true),
            onChanged: (v) => setState(() => _query = v.trim())),
      ),
      if (groups.isEmpty) const EmptyState(icon: Icons.search_off_rounded, title: 'Nichts gefunden'),
      for (final (g, items) in groups) ...[
        SectionHeader('${g['title']}', trailing: Icon(_icons[g['key']] ?? Icons.tune_rounded, size: 18, color: context.cs.primary)),
        if (g['key'] == 'bans')
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Text('Gelten sofort und so lange, bis sie hier wieder erlaubt werden.', style: context.tt.bodySmall)),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (n, item) in items.indexed) ...[
              if (n > 0) const Divider(height: 1, indent: 16),
              _ControlTile(item,
                  sending: _sending['${item['key']}'],
                  onSet: admin ? (v) => _set(item, v) : null,
                  onOpen: () => _open(item, admin)),
            ],
          ]),
        ),
      ],
    ]);
  }

  /// Alles zu einem Punkt: auswählen, festhalten, Vorgabe aufheben.
  Future<void> _open(Map item, bool admin) async {
    final out = await showModalBottomSheet<(String, Object?, bool)>(
        context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true, builder: (_) => _ControlSheet(item, admin: admin));
    if (out == null) return;
    final (what, value, hold) = out;
    if (what == 'clear') {
      await _clear([item['key']]);
    } else {
      await _set(item, value!, hold: hold);
    }
  }

  Future<void> _copy(int count) async {
    final api = context.session.api!;
    try {
      final all = (await api.getRaw('/api/mdm/devices', {'status': 'enrolled'}) as List).cast<Map>();
      final others = all.where((d) => d['id'] != widget.id && d['platform'] == 'android' && const ['app', 'owner'].contains(d['channel'])).toList();
      if (!mounted) return;
      if (others.isEmpty) {
        showInfo(context, 'Es gibt noch kein zweites Android-Handy, das das kann.');
        return;
      }
      final ids = await showDialog<List<int>>(context: context, builder: (_) => _CopyDialog(others, count: count, from: widget.name));
      if (ids == null || !mounted) return;
      final out = (await api.postJson('$_path/copy', {'device_ids': ids}))['result'] as List;
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => _CopiedDialog(out.cast<Map>()));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }
}

/// Wie aktuell ist das, was hier steht?
class _Status extends StatelessWidget {
  final bool asking;
  final String? seen;
  final int waiting, held;
  const _Status({required this.asking, required this.seen, required this.waiting, required this.held});

  @override
  Widget build(BuildContext context) {
    final at = parseServerTime(seen);
    final old = at == null || DateTime.now().difference(at).inMinutes >= 20;
    final text = asking
        ? 'Das Handy wird gefragt …'
        : old
            ? 'Das Handy ist gerade nicht erreichbar. Stand: ${relativeTime(seen)}'
            : 'Stand: ${relativeTime(seen)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (asking)
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(old ? Icons.cloud_off_rounded : Icons.check_circle_outline_rounded, size: 16, color: old ? _amber : _green),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: context.tt.bodySmall)),
        ]),
        if (waiting > 0 || held > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              if (waiting > 0) Pill(waiting == 1 ? 'Eine Änderung unterwegs' : '$waiting Änderungen unterwegs', color: _amber, icon: Icons.schedule_rounded),
              if (held > 0) Pill(held == 1 ? 'Eine festgehalten' : '$held festgehalten', color: context.cs.primary, icon: Icons.push_pin_rounded),
            ]),
          ),
      ]),
    );
  }
}

/// Was geht auf diesem Handy, und wie geht mehr?
class _AccessCard extends StatelessWidget {
  final Map access;
  final String name;
  const _AccessCard(this.access, {required this.name});

  @override
  Widget build(BuildContext context) {
    final level = '${access['level']}';
    final missing = ((access['grants'] as List?) ?? const []).cast<Map>().where((g) => g['given'] != true).toList();
    final (icon, color, title, text) = switch (level) {
      'owner' => (Icons.verified_user_rounded, _green, 'Vollständig verwaltet', 'Alle Einstellungen, Verbote und Regeln lassen sich hier steuern.'),
      'secure' => (Icons.lock_open_rounded, _green, 'Alle Einstellungen freigeschaltet', 'Verbote, WLAN und Bluetooth brauchen zusätzlich die volle Verwaltung.'),
      _ => (Icons.lock_outline_rounded, _amber, 'Erst die einfachen Einstellungen',
          'Nachtlicht, Internet-Filter, Energiesparen und vieles mehr gibt Android erst nach einer einmaligen Freischaltung am Handy frei.'),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: context.tt.titleMedium)),
          ]),
          const SizedBox(height: 6),
          Text(text),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Am Handy noch nicht erlaubt: ${missing.map((g) => g['title']).join(', ')}.', style: context.tt.bodySmall),
          ],
          if (level != 'owner' || missing.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: level == 'basic'
                  ? FilledButton.tonal(style: _small, onPressed: () => _help(context), child: const Text('So schalte ich alles frei'))
                  : TextButton(onPressed: () => _help(context), child: Text(missing.isEmpty ? 'Volle Verwaltung einrichten' : 'So geht noch mehr')),
            ),
          ],
        ]),
      ),
    );
  }

  Future<void> _help(BuildContext context) => showModalBottomSheet(
      context: context, isScrollControlled: true, showDragHandle: true, useSafeArea: true, builder: (_) => MdmUnlockHelp(access: access, name: name));
}

/// Anleitung: am Handy selbst oder mit einem Computer.
class MdmUnlockHelp extends StatelessWidget {
  final Map access;
  final String name;
  const MdmUnlockHelp({super.key, required this.access, required this.name});

  @override
  Widget build(BuildContext context) {
    final level = '${access['level']}', commands = access['commands'] as Map, grants = (access['grants'] as List).cast<Map>();
    final missing = grants.where((g) => g['given'] != true).toList();

    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 12, backgroundColor: context.cs.primary, child: Text('$n', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.cs.onPrimary))),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ]),
        );
    Widget command(String text) => Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          decoration: BoxDecoration(color: context.cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Expanded(child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
            IconButton(
                tooltip: 'Kopieren',
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: text));
                  showInfo(context, 'Kopiert');
                }),
          ]),
        );
    Widget head(String text) => Padding(padding: const EdgeInsets.only(top: 24), child: Text(text, style: context.tt.titleMedium));

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .85,
      maxChildSize: .95,
      builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
        Text('Mehr steuern', style: context.tt.headlineSmall),
        Text(name, style: TextStyle(color: context.cs.onSurfaceVariant)),
        if (level == 'basic') ...[
          head('Alle Einstellungen freischalten'),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Einmal am Handy, danach nie wieder. Nichts wird gelöscht, und es ist kein Eingriff ins System. Die Person am Handy stimmt vorher zu.'),
          ),
          if (access['on_phone'] == true) ...[
            step(1, 'Am Handy die App „RIMPERIO Verwaltung“ öffnen.'),
            step(2, '„Alle Einstellungen freischalten“ antippen und zustimmen.'),
            step(3, 'Den Schritten folgen. Das Handy muss dafür im WLAN sein, und es dauert ungefähr zwei Minuten.'),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Dieses Handy hat Android 11 oder älter. Dort geht es nur einmal mit einem Computer.'),
            ),
        ],
        if (level != 'owner') ...[
          head('Volle Verwaltung'),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Für Kinder-Handys und Geräte, die Sie ganz verwalten: dazu Verbote, feste Regeln, WLAN und Bluetooth, Apps ohne Nachfrage und Zurücksetzen aus der Ferne. '
                'Das Handy wird dafür nicht zurückgesetzt. Ihre Konten bleiben angemeldet. Ein Arbeitsprofil oder „Sicherer Ordner“ muss aber vorher weg.'),
          ),
          if (access['on_phone'] == true) ...[
            step(1, 'Am Handy in „RIMPERIO Verwaltung“ auf „${level == 'basic' ? 'Alle Einstellungen freischalten' : 'Volle Verwaltung einrichten'}“ tippen.'),
            step(2, '„Volle Verwaltung gleich mit einrichten“ ankreuzen und zustimmen.'),
            step(3, 'Die App pausiert kurz die Apps, zu denen Konten gehören, und weckt sie danach wieder.'),
          ],
        ],
        if (missing.isNotEmpty) ...[
          head('Am Handy noch erlauben'),
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('In „RIMPERIO Verwaltung“ unter „Freigaben“ einschalten:')),
          for (final g in missing)
            ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.circle_outlined, size: 18), title: Text('${g['title']}'), subtitle: Text('${g['text']}')),
        ],
        if (level != 'owner') ...[
          head('Mit einem Computer'),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Am Handy „USB-Debugging“ einschalten, per Kabel verbinden und mit dem Programm „adb“ ausführen:'),
          ),
          if (level == 'basic') command('${commands['secure']}'),
          command('${commands['owner']}'),
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(level == 'basic' ? 'Der erste schaltet alle Einstellungen frei, der zweite richtet die volle Verwaltung ein.' : 'Richtet die volle Verwaltung ein.',
                  style: context.tt.bodySmall)),
        ],
      ]),
    );
  }
}

/// Eine Zeile: Name, was gilt, und wenn möglich gleich der Schalter oder Regler dazu.
class _ControlTile extends StatefulWidget {
  final Map item;

  /// Gerade abgeschickter Wert, bis der Server geantwortet hat.
  final Object? sending;
  final void Function(Object value)? onSet;
  final VoidCallback onOpen;
  const _ControlTile(this.item, {required this.sending, required this.onSet, required this.onOpen});

  @override
  State<_ControlTile> createState() => _ControlTileState();
}

class _ControlTileState extends State<_ControlTile> {
  /// Nur, solange der Finger auf dem Regler liegt.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final item = widget.item, wanted = item['wanted'] as Map?, type = '${item['type']}';
    final possible = item['possible'] == true, active = possible && widget.onSet != null;
    final (value, text) = widget.sending == null ? shownControl(item) : ('${widget.sending}', '');
    final dim = context.cs.onSurfaceVariant;
    final note = _note(context, item);
    final title = Row(children: [
      Flexible(child: Text('${item['title']}')),
      if (wanted?['hold'] == true && !_isBan(item))
        Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.push_pin_rounded, size: 14, color: context.cs.primary, semanticLabel: 'festgehalten')),
      // Was dafür fehlt, sagt die Karte ganz oben und die Seite dahinter.
      if (possible && '${item['missing'] ?? ''}'.isNotEmpty)
        Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.lock_outline_rounded, size: 14, color: dim, semanticLabel: 'braucht eine Freigabe am Handy')),
    ]);
    if (type == 'percent') {
      final now = _drag ?? double.tryParse(value) ?? 0;
      return InkWell(
        onTap: widget.onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: DefaultTextStyle.merge(style: context.tt.bodyLarge?.copyWith(color: possible ? null : dim), child: title)),
              Text(_drag != null ? '${_drag!.round()} %' : value.isEmpty ? 'unbekannt' : '${now.round()} %', style: TextStyle(color: dim)),
            ]),
            ?note,
            Slider(
                value: now.clamp(0, 100).toDouble(),
                max: 100,
                divisions: 20,
                semanticFormatterCallback: (v) => '${v.round()} Prozent',
                onChanged: active ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: active
                    ? (v) {
                        setState(() => _drag = null);
                        widget.onSet!(v.round());
                      }
                    : null),
          ]),
        ),
      );
    }
    return ListTile(
      title: title,
      textColor: possible ? null : dim,
      subtitle: note,
      onTap: widget.onOpen,
      trailing: type == 'switch' && value.isNotEmpty
          ? Switch(value: value == 'on', onChanged: active ? (v) => widget.onSet!(v ? 'on' : 'off') : null)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(widget.sending != null ? '…' : text.isEmpty ? 'unbekannt' : text, textAlign: TextAlign.end, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: dim))),
              Icon(Icons.chevron_right, color: dim),
            ]),
    );
  }
}

/// Zweite Zeile: nur, wenn es etwas zu sagen gibt.
Widget? _note(BuildContext context, Map item) {
  final wanted = item['wanted'] as Map?;
  (String, Color)? said = switch (item['state']) {
    'waiting' => ('unterwegs', _amber),
    'grant' => ('Fehlt am Handy: ${item['error']}', _amber),
    'error' => ('${wanted?['text']}: ${item['error']}', _red),
    _ => null,
  };
  if (item['possible'] != true) said = ('${item['reason']}', context.cs.onSurfaceVariant);
  if (said == null && wanted != null && wanted['hold'] != true && !_isBan(item) && wanted['value'] != item['value'] && '${item['value'] ?? ''}'.isNotEmpty) {
    said = ('Am Handy inzwischen geändert', context.cs.onSurfaceVariant);
  }
  return said == null ? null : Text(said.$1, style: TextStyle(color: said.$2, fontSize: 13));
}

/// Ein Punkt im Detail. Rückgabe: („set“ | „clear“, Wert, festhalten).
class _ControlSheet extends StatefulWidget {
  final Map item;
  final bool admin;
  const _ControlSheet(this.item, {required this.admin});

  @override
  State<_ControlSheet> createState() => _ControlSheetState();
}

class _ControlSheetState extends State<_ControlSheet> {
  late final Map _wanted = (widget.item['wanted'] as Map?) ?? const {};
  late bool _hold = _wanted['hold'] == true;
  late String _value = shownControl(widget.item).$1;
  late final _text = TextEditingController(text: _custom ? _value : widget.item['type'] == 'text' ? _value : '');
  String? _wrong;

  List<Map> get _options => ((widget.item['options'] as List?) ?? const []).cast<Map>();
  bool get _known => _options.any((o) => o['value'] == _value);

  /// Eigene Eingabe statt eines Vorschlags, zum Beispiel ein anderer DNS-Server.
  bool get _custom => '${widget.item['custom'] ?? ''}'.isNotEmpty && !_known && _value.isNotEmpty;
  late bool _own = _custom;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final type = widget.item['type'];
    final typed = type == 'text' || _own;
    final value = typed ? _text.text.trim() : _value;
    if (value.isEmpty) return setState(() => _wrong = 'Bitte ausfüllen');
    Navigator.pop(context, ('set', type == 'percent' ? double.parse(value).round() : value, _hold));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item, type = '${item['type']}', active = widget.admin && item['possible'] == true;
    final dim = TextStyle(color: context.cs.onSurfaceVariant), note = _note(context, item);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${item['title']}', style: context.tt.titleLarge),
          if ('${item['hint'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${item['hint']}', style: dim)),
          const SizedBox(height: 12),
          _fact('Am Handy gilt', '${item['text'] ?? ''}'.isEmpty ? 'unbekannt' : '${item['text']}'),
          if (_wanted.isNotEmpty) _fact('Vorgabe', '${_wanted['text']}${_wanted['by'] == null ? '' : ' (${_wanted['by']}, ${relativeTime(_wanted['at'] as String?)})'}'),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: note),
          if ('${item['missing_text'] ?? ''}'.isNotEmpty && item['state'] != 'grant')
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('${item['missing_text']}', style: const TextStyle(color: _amber, fontSize: 13))),
          if (active) ...[
            const SizedBox(height: 8),
            if (type == 'percent')
              Slider(
                  value: (double.tryParse(_value) ?? 50).clamp(0, 100).toDouble(),
                  max: 100,
                  divisions: 20,
                  label: '${(double.tryParse(_value) ?? 50).round()} %',
                  onChanged: (v) => setState(() => _value = '${v.round()}'))
            else if (type == 'text')
              _field('Wert')
            else
              RadioGroup<String>(
                groupValue: _own ? '\u0000' : _value,
                onChanged: (v) => setState(() {
                  _own = v == '\u0000';
                  if (!_own) _value = v ?? '';
                }),
                child: Column(children: [
                  for (final o in _options)
                    RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true, value: '${o['value']}', title: Text('${o['label']}', style: context.tt.bodyLarge)),
                  if ('${item['custom'] ?? ''}'.isNotEmpty)
                    RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true, value: '\u0000', title: Text('Eigene Angabe', style: context.tt.bodyLarge)),
                ]),
              ),
            if (_own) _field('${item['custom']}'),
            if (item['holdable'] == true && !_isBan(item))
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Festhalten'),
                  subtitle: const Text('Stellt am Handy jemand um, stellt RIMPERIO es zurück.'),
                  value: _hold,
                  onChanged: (v) => setState(() => _hold = v)),
            const SizedBox(height: 12),
            Row(children: [
              if (_wanted.isNotEmpty) ...[
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, ('clear', null, false)), child: const Text('Vorgabe aufheben'))),
                const SizedBox(width: 12),
              ],
              Expanded(child: FilledButton(onPressed: _value.isEmpty && !_own && type != 'text' && type != 'percent' ? null : _save, child: const Text('Übernehmen'))),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(label, style: TextStyle(color: context.cs.onSurfaceVariant))),
          Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );

  Widget _field(String label) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
            controller: _text,
            autocorrect: false,
            decoration: InputDecoration(labelText: label, errorText: _wrong),
            onChanged: (_) => setState(() => _wrong = null),
            onSubmitted: (_) => _save()),
      );
}

class _CopyDialog extends StatefulWidget {
  final List<Map> devices;
  final int count;
  final String from;
  const _CopyDialog(this.devices, {required this.count, required this.from});

  @override
  State<_CopyDialog> createState() => _CopyDialogState();
}

class _CopyDialogState extends State<_CopyDialog> {
  final _ids = <int>{};

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Auf andere Handys übertragen'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${widget.count == 1 ? 'Eine Vorgabe' : '${widget.count} Vorgaben'} von „${widget.from}“ gelten danach auch hier:'),
            const SizedBox(height: 8),
            for (final d in widget.devices)
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${d['display_name']}'),
                  subtitle: '${d['user_name'] ?? ''}'.isEmpty ? null : Text('${d['user_name']}'),
                  value: _ids.contains(d['id']),
                  onChanged: (v) => setState(() => v == true ? _ids.add(d['id'] as int) : _ids.remove(d['id']))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(style: _small, onPressed: _ids.isEmpty ? null : () => Navigator.pop(context, _ids.toList()), child: const Text('Übertragen')),
        ],
      );
}

class _CopiedDialog extends StatelessWidget {
  final List<Map> rows;
  const _CopiedDialog(this.rows);

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Übertragen'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final r in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon('${r['error'] ?? ''}'.isEmpty ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded, color: '${r['error'] ?? ''}'.isEmpty ? _green : _red),
                title: Text('${r['name']}'),
                subtitle: Text('${r['error'] ?? ''}'.isNotEmpty
                    ? '${r['error']}'
                    : [
                        r['copied'] == 1 ? 'Eine Vorgabe übernommen' : '${r['copied']} Vorgaben übernommen',
                        if ((r['left'] as List).isNotEmpty) 'Geht dort nicht: ${(r['left'] as List).join(', ')}',
                      ].join('\n')),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen'))],
      );
}

/// Alles, was Android sonst noch in seinen Tabellen führt. Für alle, die genau wissen, was sie suchen.
class MdmRawValuesPage extends StatefulWidget {
  final int id;
  const MdmRawValuesPage({super.key, required this.id});

  @override
  State<MdmRawValuesPage> createState() => _MdmRawValuesPageState();
}

class _MdmRawValuesPageState extends State<MdmRawValuesPage> {
  String _query = '';

  Future<void> _edit(BuildContext context, {String key = '', String value = ''}) async {
    final out = await showDialog<(String, String, bool)>(context: context, builder: (_) => _RawDialog(name: key, value: value));
    if (out == null || !context.mounted) return;
    try {
      await context.session.api!.putJson('/api/mdm/devices/${widget.id}/controls', {
        'set': {'raw:${out.$1}': {'value': out.$2, 'hold': out.$3}},
      });
      if (context.mounted) showInfo(context, 'Unterwegs. Unter „Weitere Werte“ in den Einstellungen steht, ob es geklappt hat.');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Weitere Werte')),
        floatingActionButton: FloatingActionButton.extended(onPressed: () => _edit(context), icon: const Icon(Icons.add_rounded), label: const Text('Wert setzen')),
        body: AsyncView<Map<String, dynamic>>(
          load: () => context.session.api!.getJson('/api/mdm/devices/${widget.id}/controls/raw'),
          builder: (context, data, reload) {
            final q = _query.toLowerCase();
            final rows = (data['rows'] as List).cast<Map>().where((r) => '${r['where']}/${r['name']} ${r['value']}'.toLowerCase().contains(q)).toList();
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                itemCount: rows.length + 1,
                itemBuilder: (context, n) {
                  if (n == 0) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(8, 0, 8, 12),
                        child: Text('Alle Werte, die Android und der Hersteller intern führen. Nur ändern, was Sie kennen: '
                            'Ein falscher Wert kann das Handy durcheinanderbringen. Werte mit Schloss gibt Android nicht frei.'),
                      ),
                      TextField(
                          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Name oder Wert', isDense: true),
                          onChanged: (v) => setState(() => _query = v.trim())),
                      if (data['at'] != null)
                        Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 4), child: Text('Stand: ${relativeTime(data['at'] as String?)}', style: context.tt.bodySmall)),
                      if (rows.isEmpty) const EmptyState(icon: Icons.data_object_rounded, title: 'Nichts da', text: 'Das Handy hat diese Werte noch nicht gemeldet, oder die Suche passt auf keinen.'),
                    ]);
                  }
                  final r = rows[n - 1], locked = r['locked'] == true;
                  return ListTile(
                      dense: true,
                      title: Text('${r['name']}'),
                      subtitle: Text('${r['value']}'.isEmpty ? '(leer)' : '${r['value']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                      trailing: locked ? const Icon(Icons.lock_outline_rounded, size: 18, semanticLabel: 'gesperrt') : Text('${r['where']}', style: context.tt.bodySmall),
                      onTap: locked ? null : () => _edit(context, key: '${r['where']}/${r['name']}', value: '${r['value']}'));
                },
              ),
            );
          },
        ),
      );
}

class _RawDialog extends StatefulWidget {
  final String name, value;
  const _RawDialog({required this.name, required this.value});

  @override
  State<_RawDialog> createState() => _RawDialogState();
}

class _RawDialogState extends State<_RawDialog> {
  late String _where = widget.name.contains('/') ? widget.name.split('/').first : 'system';
  late final _name = TextEditingController(text: widget.name.contains('/') ? widget.name.substring(widget.name.indexOf('/') + 1) : '');
  late final _value = TextEditingController(text: widget.value);
  bool _hold = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.name.isEmpty ? 'Wert setzen' : 'Wert ändern'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.name.isEmpty) ...[
              SegmentedButton<String>(
                  segments: const [ButtonSegment(value: 'system', label: Text('system')), ButtonSegment(value: 'secure', label: Text('secure')), ButtonSegment(value: 'global', label: Text('global'))],
                  selected: {_where},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _where = v.first)),
              const SizedBox(height: 12),
              TextField(controller: _name, autocorrect: false, decoration: const InputDecoration(labelText: 'Name'), onChanged: (_) => setState(() {})),
            ] else
              Align(alignment: Alignment.centerLeft, child: SelectableText(widget.name)),
            const SizedBox(height: 12),
            TextField(controller: _value, autocorrect: false, minLines: 1, maxLines: 4, decoration: const InputDecoration(labelText: 'Wert')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Festhalten'), value: _hold, onChanged: (v) => setState(() => _hold = v)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
              style: _small,
              onPressed: _name.text.trim().isEmpty ? null : () => Navigator.pop(context, ('$_where/${_name.text.trim()}', _value.text.trim(), _hold)),
              child: const Text('Setzen')),
        ],
      );
}
