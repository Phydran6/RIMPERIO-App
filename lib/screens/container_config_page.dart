// ---------------------------------------------------------------------------
// Datei:        lib/screens/container_config_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.17.20.40.00
//
// Beschreibung: Compose-Einstellungen eines Zusatzdienstes (PostgreSQL, Caddy,
//               n8n, Portainer, Open WebUI, Postfix, guacd) bearbeiten.
//               „Anpassung“ ist der eigene YAML-Abschnitt in
//               docker-compose.override.yml auf dem Server, „Wirksam“ die
//               Einstellung, mit der der Dienst tatsächlich läuft (Passwörter
//               verdeckt). Prüfen, speichern, anwenden – der Server prüft mit
//               docker compose config, erzeugt den Container neu und nimmt die
//               Änderung selbst zurück, wenn er danach nicht sauber läuft.
//               Quelle: /api/app/server/containers/{component}/config
//               (Server 0.38.0, Fähigkeit „container-config“).
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../core/api.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.35);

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

  final _text = TextEditingController();
  Map<String, dynamic>? _data;
  Object? _error;
  String _loaded = '';
  bool _busy = false;
  bool _showEffective = false;
  String? _checkMessage;
  bool _checkOk = false;

  String get _base => '/api/app/server/containers/${Uri.encodeComponent(widget.component)}/config';
  bool get _dirty => _data != null && _text.text != _loaded;

  @override
  void initState() {
    super.initState();
    // Neuer Text: alte Prüfmeldung gilt nicht mehr, „ungespeichert“ neu bewerten.
    _text.addListener(() => setState(() => _checkMessage = null));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await context.session.api!.getJson(_base, null, _slow);
      if (!mounted) return;
      final content = '${d['content'] ?? ''}';
      // Ohne Anpassung steht die Vorlage (nur Kommentare) im Feld – leer
      // gespeichert bleibt es bei der Grundeinstellung.
      _loaded = content.isNotEmpty ? content : '${d['template'] ?? ''}';
      _text.text = _loaded;
      setState(() => _data = d);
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
        setState(() {
          _checkOk = false;
          _checkMessage = _msg(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
        setState(() {
          _checkOk = false;
          _checkMessage = _msg(e);
        });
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
        appBar: AppBar(title: Text('${widget.label} – Einstellungen')),
        body: d == null
            ? (_error != null
                ? ErrorState(error: _error, onRetry: _load)
                : const Center(child: CircularProgressIndicator()))
            : _body(d),
      ),
    );
  }

  Widget _body(Map<String, dynamic> d) {
    final cs = context.cs;
    final hints = ((d['hints'] as List?) ?? const []).map((e) => '$e').toList();
    final effective = '${d['effective'] ?? ''}';
    final effectiveError = '${d['effective_error'] ?? ''}';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      Text(
        'Was hier steht, legt der Server in ${d['file'] ?? 'docker-compose.override.yml'} über die '
        'Grundeinstellung von „${d['service'] ?? widget.component}“. Server-Updates lassen die Datei unangetastet.',
        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
      ),
      const SizedBox(height: 12),
      SegmentedButton<bool>(
        segments: [
          ButtonSegment(
              value: false,
              label: Text(d['customized'] == true ? 'Anpassung' : 'Anpassung (keine)'),
              icon: const Icon(Icons.edit_note_rounded)),
          const ButtonSegment(value: true, label: Text('Wirksam'), icon: Icon(Icons.visibility_outlined)),
        ],
        selected: {_showEffective},
        onSelectionChanged: (s) => setState(() => _showEffective = s.first),
      ),
      const SizedBox(height: 12),
      if (_showEffective) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF0B0F17), borderRadius: BorderRadius.circular(10)),
          child: SelectableText(
            effective.isNotEmpty ? effective : (effectiveError.isNotEmpty ? effectiveError : 'Keine Angabe.'),
            style: _mono.copyWith(color: const Color(0xFFE5E7EB)),
          ),
        ),
        const SizedBox(height: 6),
        Text('Grundeinstellung und Anpassung zusammen, Werte wie \${DB_PASSWORD} kommen aus der .env.',
            style: TextStyle(color: cs.outline, fontSize: 12)),
      ] else ...[
        TextField(
          key: const Key('config-editor'),
          controller: _text,
          enabled: !_busy,
          minLines: 12,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          autocorrect: false,
          enableSuggestions: false,
          smartQuotesType: SmartQuotesType.disabled,
          smartDashesType: SmartDashesType.disabled,
          style: _mono,
          decoration: const InputDecoration(border: OutlineInputBorder(), alignLabelWithHint: true),
        ),
        if (_checkMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (_checkOk ? const Color(0xFF30A46C) : cs.error).withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(_checkMessage!,
                style: TextStyle(color: _checkOk ? const Color(0xFF30A46C) : cs.error, fontSize: 13)),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : () => _save(apply: true),
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.play_arrow_rounded),
          label: const Text('Speichern und anwenden'),
        ),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 4, children: [
          OutlinedButton(onPressed: _busy ? null : _check, child: const Text('Prüfen')),
          TextButton(onPressed: _busy ? null : () => _save(apply: false), child: const Text('Nur speichern')),
          if (d['customized'] == true)
            TextButton(
              onPressed: _busy ? null : () => _save(apply: true, content: ''),
              style: TextButton.styleFrom(foregroundColor: cs.error),
              child: const Text('Anpassungen entfernen'),
            ),
        ]),
        if (hints.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final h in hints)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline_rounded, size: 16, color: RimTheme.gold.withValues(alpha: .8)),
                const SizedBox(width: 6),
                Expanded(child: Text(h, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5))),
              ]),
            ),
        ],
      ],
    ]);
  }
}
