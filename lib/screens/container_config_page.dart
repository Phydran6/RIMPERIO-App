// ---------------------------------------------------------------------------
// Datei:        lib/screens/container_config_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: Compose-Einstellungen eines Zusatzdienstes (PostgreSQL, Caddy,
//               n8n, Portainer, Open WebUI, Postfix, guacd) bearbeiten.
//               „Aktuell“ zeigt die Einstellung, mit der der Dienst läuft
//               (Passwörter verdeckt), Abschnitt für Abschnitt; „Ändern“
//               übernimmt den Abschnitt in die „Anpassung“. Das ist der eigene
//               YAML-Abschnitt in docker-compose.override.yml auf dem Server.
//               Prüfen, speichern, anwenden – der Server prüft mit docker
//               compose config, erzeugt den Container neu und nimmt die
//               Änderung selbst zurück, wenn er danach nicht sauber läuft.
//               Quelle: /api/app/server/containers/{component}/config
//               (Server 0.39.0, Fähigkeit „container-config“).
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/yaml_text.dart';
import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../ui/yaml_editor.dart';

/// Was der Server aus Sicherheitsgründen nicht ändern lässt (hostd, compose.go)
/// – hier gar nicht erst anbieten.
const _locked = {
  'privileged', 'pid', 'ipc', 'uts', 'network_mode', 'userns_mode', 'cgroup', 'cgroup_parent', 'cap_add',
  'devices', 'device_cgroup_rules', 'security_opt', 'runtime', 'volumes_from', 'isolation', 'sysctls',
  'group_add', 'container_name', 'profiles', 'build', 'configs', 'secrets', 'external_links', 'links',
  'pull_policy', 'labels', //
};

/// Verständliche Namen der üblichen Abschnitte.
const _names = {
  'image': 'Image und Version',
  'environment': 'Umgebungsvariablen',
  'ports': 'Ports',
  'volumes': 'Volumes und Ordner',
  'networks': 'Netzwerke',
  'depends_on': 'Abhängigkeiten',
  'restart': 'Neustart-Verhalten',
  'healthcheck': 'Gesundheitsprüfung',
  'logging': 'Protokollierung',
  'command': 'Startbefehl',
  'entrypoint': 'Startprogramm',
  'mem_limit': 'Arbeitsspeicher-Grenze',
  'cpus': 'CPU-Grenze',
  'hostname': 'Hostname',
};

/// Bausteine zum Einfügen: Titel, Schlüssel, Eintrag darunter (oder Wert).
const _snippets = [
  ('Umgebungsvariable', 'environment', 'TZ: Europe/Berlin'),
  ('Port zusätzlich öffnen', 'ports', '- "127.0.0.1:8081:80"'),
  ('Volume einhängen', 'volumes', '- ./data/ordner:/ordner'),
  ('Arbeitsspeicher begrenzen', 'mem_limit', '1g'),
  ('CPU begrenzen', 'cpus', '1.5'),
];

class ContainerConfigPage extends StatefulWidget {
  const ContainerConfigPage({super.key, required this.component, required this.label});
  final String component;
  final String label;

  /// Öffnet die Seite. Ergebnis: der gestartete Auftrag (Anwenden), sonst null.
  static Future<Map?> open(BuildContext context, {required String component, required String label}) =>
      Navigator.of(context).push<Map?>(MaterialPageRoute(
          builder: (_) => ContainerConfigPage(component: component, label: label)));

  @override
  State<ContainerConfigPage> createState() => _ContainerConfigPageState();
}

class _ContainerConfigPageState extends State<ContainerConfigPage> {
  static const _slow = Duration(seconds: 60);

  final _text = YamlEditingController();
  final _focus = FocusNode();
  final _undo = UndoHistoryController();
  Map<String, dynamic>? _data;
  Object? _error;
  String _loaded = '';
  String _seen = '';
  bool _busy = false;
  bool _showEffective = false;
  String? _checkMessage;
  bool _checkOk = false;
  int? _errorLine;

  String get _base => '/api/app/server/containers/${Uri.encodeComponent(widget.component)}/config';
  bool get _dirty => _data != null && _text.text != _loaded;

  @override
  void initState() {
    super.initState();
    // Neuer Text: alte Prüfmeldung gilt nicht mehr, „ungespeichert“ neu bewerten.
    // (Der Listener meldet auch jede Bewegung der Schreibmarke.)
    _text.addListener(() {
      if (_text.text == _seen) return;
      setState(() {
        _seen = _text.text;
        _checkMessage = null;
        _errorLine = null;
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _undo.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await context.session.api!.getJson(_base, null, _slow);
      if (!mounted) return;
      _loaded = '${d['content'] ?? ''}';
      _text.text = _loaded;
      setState(() {
        // Ohne Anpassung zuerst zeigen, was gerade gilt.
        if (_data == null) _showEffective = d['customized'] != true && '${d['effective'] ?? ''}'.isNotEmpty;
        _data = d;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      final r = await context.session.api!.postJson('$_base/check', {'content': _text.text}, timeout: _slow);
      if (mounted) {
        setState(() {
          _checkOk = true;
          _checkMessage = '${r['message'] ?? 'In Ordnung.'}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _fail(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(Object e) {
    _checkOk = false;
    _checkMessage = _msg(e);
    // „Kein gültiges YAML (Zeile 3, Spalte 5)“: die Zeile im Editor markieren.
    _errorLine = int.tryParse(RegExp(r'Zeile (\d+)').firstMatch(_checkMessage!)?.group(1) ?? '');
  }

  /// Übernimmt eine Textänderung und zeigt sie im Editor.
  void _edit(TextEditingValue v) {
    setState(() => _showEffective = false);
    _text.value = v;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  Future<void> _change(YamlBlock block) async {
    if (block.key != 'environment' || block.entries.isEmpty) return _edit(yamlAdopt(_text.text, block));
    // Einzelne Variablen: nur übernehmen, was wirklich anders werden soll.
    final entry = await showModalBottomSheet<YamlBlock>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .7),
          child: ListView(shrinkWrap: true, children: [
            const ListTile(title: Text('Welche Variable ändern?')),
            for (final e in block.entries)
              ListTile(
                enabled: !e.masked,
                title: Text(e.key),
                subtitle: Text(e.masked ? 'Geheimnis – hier nicht sichtbar' : e.inline,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.of(c).pop(e),
              ),
          ]),
        ),
      ),
    );
    if (entry == null || !mounted) return;
    final pad = block.childIndent;
    _edit(yamlAddEntry(_text.text, block.key,
        [for (final l in entry.lines) l.length > pad ? l.substring(pad) : l.trimLeft()]));
  }

  void _insertSnippet((String, String, String) s) {
    final (_, key, value) = s;
    final scalar = key == 'mem_limit' || key == 'cpus';
    _edit(scalar ? yamlAddBlock(_text.text, ['$key: $value']) : yamlAddEntry(_text.text, key, [value]));
  }

  void _help(Map<String, dynamic> d) {
    final hints = ((d['hints'] as List?) ?? const []).map((e) => '$e');
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('So funktioniert es', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            for (final h in [
              '„Aktuell“ zeigt, womit ${widget.label} läuft. „Ändern“ übernimmt einen Abschnitt in die Anpassung.',
              'In der Anpassung steht nur, was abweicht. Der Server legt sie in '
                  '${d['file'] ?? 'docker-compose.override.yml'} ab; Server-Updates lassen die Datei unangetastet.',
              ...hints,
              'Kommentare (#) bleiben beim Speichern nicht erhalten.',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.info_outline_rounded, size: 18, color: RimTheme.gold),
                  const SizedBox(width: 10),
                  Expanded(child: Text(h)),
                ]),
              ),
          ]),
        ),
      ),
    );
  }

  String _msg(Object e) => e is ApiException ? e.message : '$e';

  Future<void> _save({required bool apply, String? content}) async {
    final d = _data!;
    final reset = content != null;
    if (apply) {
      final ok = await confirmDialog(
        context,
        reset ? 'Anpassungen entfernen?' : 'Speichern und anwenden?',
        [
          reset
              ? '${widget.label} läuft danach wieder mit der Grundeinstellung.'
              : '${widget.label} wird mit der neuen Einstellung neu erzeugt.',
          'Läuft der Dienst danach nicht sauber, holt der Server den alten Stand selbst zurück.',
          if (d['critical'] == true) 'Gehört zum Kern – RIMPERIO ist dabei kurz nicht erreichbar.',
        ].join('\n\n'),
        action: reset ? 'Entfernen' : 'Anwenden',
        danger: reset,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final r = await context.session.api!
          .putJson(_base, {'content': content ?? _text.text, 'apply': apply}, timeout: _slow);
      if (!mounted) return;
      final job = r['job'];
      if (job is Map) {
        Navigator.of(context).pop(job);
        return;
      }
      showInfo(context, '${r['message'] ?? 'Gespeichert.'}');
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _fail(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _discard() =>
      confirmDialog(context, 'Änderungen verwerfen?', 'Was hier geändert wurde, ist noch nicht gespeichert.',
          action: 'Verwerfen', danger: true);

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return PopScope(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy) return;
        if (await _discard() && context.mounted) {
          _loaded = _text.text;
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: FittedBox(fit: BoxFit.scaleDown, child: Text('${widget.label} – Einstellungen')),
          actions: [
            if (d != null) ...[
              IconButton(
                  tooltip: 'Hilfe', icon: const Icon(Icons.help_outline_rounded), onPressed: () => _help(d)),
              PopupMenuButton<bool>(
                enabled: !_busy,
                onSelected: (remove) => remove ? _save(apply: true, content: '') : _save(apply: false),
                itemBuilder: (_) => [
                  PopupMenuItem(value: false, enabled: _dirty, child: const Text('Nur speichern')),
                  if (d['customized'] == true)
                    PopupMenuItem(
                        value: true,
                        child: Text('Anpassungen entfernen', style: TextStyle(color: context.cs.error))),
                ],
              ),
            ],
          ],
        ),
        body: d == null
            ? (_error != null
                ? ErrorState(error: _error, onRetry: _load)
                : const Center(child: CircularProgressIndicator()))
            : SafeArea(top: false, child: _body(d, typing: MediaQuery.viewInsetsOf(context).bottom > 0)),
      ),
    );
  }

  /// [typing]: Tastatur offen – dann gehört der Platz dem Editor.
  Widget _body(Map<String, dynamic> d, {required bool typing}) {
    final editing = !_showEffective;
    // Die Schlüssel halten Editor und Leiste am Leben, wenn beim Öffnen der
    // Tastatur Nachbarn verschwinden – sonst gingen Eingabe und Menü verloren.
    return Column(children: [
      if (!(typing && editing))
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Aktuell'), icon: Icon(Icons.visibility_outlined)),
                ButtonSegment(value: false, label: Text('Anpassung'), icon: Icon(Icons.edit_note_rounded)),
              ],
              selected: {_showEffective},
              onSelectionChanged: (s) {
                _focus.unfocus();
                setState(() => _showEffective = s.first);
              },
            ),
          ),
        ),
      Expanded(key: const ValueKey('content'), child: editing ? _editor() : _effective(d)),
      if (editing) ...[
        if (_checkMessage != null) _message(),
        YamlToolbar(
          key: const ValueKey('toolbar'),
          controller: _text,
          focusNode: _focus,
          undo: _undo,
          enabled: !_busy,
          leading: PopupMenuButton<(String, String, String)>(
            tooltip: 'Baustein einfügen',
            enabled: !_busy,
            icon: const Icon(Icons.add_circle_outline_rounded, color: RimTheme.gold),
            onSelected: _insertSnippet,
            itemBuilder: (_) => [for (final s in _snippets) PopupMenuItem(value: s, child: Text(s.$1))],
          ),
        ),
        if (!typing) _actions(canApply: _dirty || d['customized'] == true),
      ],
    ]);
  }

  Widget _editor() => YamlEditor(
        fieldKey: const Key('config-editor'),
        controller: _text,
        focusNode: _focus,
        undo: _undo,
        readOnly: _busy,
        errorLine: _errorLine,
        hint: 'Noch keine Anpassung.\n'
            'Unter „Aktuell“ einen Abschnitt\n'
            'ändern oder unten mit + einen\n'
            'Baustein einfügen.',
      );

  Widget _message() {
    final color = _checkOk ? const Color(0xFF30A46C) : context.cs.error;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 140),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: color.withValues(alpha: .12),
      child: SingleChildScrollView(
          child: SelectableText(_checkMessage!, style: TextStyle(color: color, fontSize: 13))),
    );
  }

  Widget _actions({required bool canApply}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(children: [
          Expanded(
            flex: 2,
            child: OutlinedButton(
              onPressed: _busy ? null : _check,
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('Prüfen'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: FilledButton(
              onPressed: _busy || !canApply ? null : () => _save(apply: true),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Speichern und anwenden', textAlign: TextAlign.center),
            ),
          ),
        ]),
      );

  Widget _effective(Map<String, dynamic> d) {
    final cs = context.cs;
    final error = '${d['effective_error'] ?? ''}';
    final blocks = yamlBlocks('${d['effective'] ?? ''}');
    if (blocks.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        SelectableText(error.isNotEmpty ? error : 'Keine Angabe.', style: TextStyle(color: cs.error)),
      ]);
    }
    final own = {for (final b in yamlBlocks(_loaded)) b.key};
    // Was sich nicht ändern lässt, steht hinten.
    bool locked(YamlBlock b) => _locked.contains(b.key);
    final sorted = [...blocks.where((b) => !locked(b)), ...blocks.where(locked)];
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: sorted.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final b = sorted[i];
        // Verdeckte Werte nie übernehmen – sie würden das echte Passwort ersetzen.
        final hidden = b.masked && b.key != 'environment';
        return Card(
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.only(left: 14, right: 6),
                child: Row(children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: _names[b.key] ?? b.key, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (own.contains(b.key))
                        const TextSpan(
                            text: '  angepasst', style: TextStyle(color: RimTheme.gold, fontSize: 12)),
                    ])),
                  ),
                  if (locked(b) || hidden)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Tooltip(
                        message: hidden ? 'Enthält verdeckte Werte' : 'Von RIMPERIO vorgegeben',
                        triggerMode: TooltipTriggerMode.tap,
                        child: Icon(Icons.lock_outline_rounded, size: 18, color: cs.outline),
                      ),
                    )
                  else
                    TextButton(
                      key: Key('change-${b.key}'),
                      onPressed: _busy ? null : () => _change(b),
                      child: const Text('Ändern'),
                    ),
                ]),
              ),
            ),
            Container(color: yamlBackground, padding: const EdgeInsets.all(12), child: YamlView(b.text)),
          ]),
        );
      },
    );
  }
}
