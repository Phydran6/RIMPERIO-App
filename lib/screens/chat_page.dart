// ---------------------------------------------------------------------------
// Datei:        lib/screens/chat_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.21.10.00.00
//
// Beschreibung: Analyse-Chat — „Was ist los?“ fragen. Der Server prüft dazu
//               selbst Logs, Alarme, Prüfungen, offline Geräte, NAS und
//               Meldungen und fragt die eingestellte KI (/api/app/chat; ab
//               Server 0.43.0 im Hintergrund über /api/app/chat/jobs, die App
//               holt die Antwort ab – kein HTTP 504 bei langsamer KI). Die
//               Antwort beginnt mit „Das hier könnte es sein: …“, die belegten
//               Logzeilen lassen sich antippen. Der Verlauf bleibt erhalten,
//               solange die App läuft (je Gerät bzw. allgemein).
//               Claude-Abo (ab Server 0.49.0, „limit“ im Status): Limit
//               erreicht → Hinweis mit Zeitpunkt wie in der Claude-App, Fragen
//               bis dahin gesperrt; kurz davor eine Warnung.
//               Mehrere KIs (ab Server 0.51.0, Fähigkeit „ai-connections“):
//               oben „KI wählen“ (automatisch mit Ausweichen oder genau eine),
//               die Antwort sagt, welche KI geantwortet hat; springt bei
//               erreichtem Claude-Limit eine andere KI ein, wird weiter gefragt.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'logs_page.dart';

/// Eine Nachricht im Verlauf.
class ChatMessage {
  final bool fromUser;
  final String text;
  final String? summary;
  final List<Map<String, dynamic>> evidence;
  final bool error;
  final String? meta;
  const ChatMessage.user(this.text)
      : fromUser = true,
        summary = null,
        evidence = const [],
        error = false,
        meta = null;
  const ChatMessage.answer(this.text, {this.summary, this.evidence = const [], this.meta})
      : fromUser = false,
        error = false;
  const ChatMessage.failure(this.text)
      : fromUser = false,
        summary = null,
        evidence = const [],
        error = true,
        meta = null;

  /// Was als Verlauf an den Server geht (ohne Fehler).
  static List<Map<String, String>> history(List<ChatMessage> all) => [
        for (final m in all)
          if (!m.error) {'role': m.fromUser ? 'user' : 'assistant', 'content': m.text},
      ];
}

class ChatPage extends StatefulWidget {
  /// Auf ein Gerät zugespitzt (aus der Geräteliste) – sonst alles.
  final String? host;
  const ChatPage({super.key, this.host});

  static Future<void> open(BuildContext context, {String? host}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(host: host)));

  /// Verlauf je Gerät, solange die App läuft.
  static final Map<String, List<ChatMessage>> conversations = {};

  /// Wie oft die App nach der Antwort fragt (Tests setzen es kürzer).
  static Duration pollInterval = const Duration(seconds: 2);

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  static const _windows = <int?, String>{
    null: 'Automatisch',
    1: '1 Stunde',
    6: '6 Stunden',
    24: '24 Stunden',
    168: '7 Tage'
  };
  static const _steps = [
    'Sammle Logzeilen …',
    'Prüfe Alarme und Checks …',
    'Sehe nach offline Geräten …',
    'Frage die KI …',
    'Die KI denkt nach …',
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  Map<String, dynamic>? _status;
  Object? _statusError;
  bool _busy = false;
  int _step = 0;
  int _elapsed = 0;
  Timer? _stepTimer;
  int? _hours;

  /// Gewählte KI (id); leer = automatisch (Zuordnung des Servers mit Ausweichen).
  String _connection = '';

  /// Eingerichtete KIs (ab Server 0.51.0).
  List<Map<String, dynamic>> get _connections =>
      ((_status?['connections'] as List?) ?? const []).cast<Map>().map((e) => e.cast<String, dynamic>()).toList();

  /// Wer im Chat der Reihe nach fragt, z. B. „Claude-Abo → Ollama“.
  String get _chainText =>
      ((_status?['chain'] as List?) ?? const []).cast<Map>().map((e) => '${e['name']}').join(' → ');

  /// Ist die gewählte KI das Claude-Abo (bei „automatisch“: zählt das Limit des Servers)?
  bool get _pickedClaude =>
      _connection.isEmpty || _connections.any((c) => c['id'] == _connection && c['provider'] == 'claude_code');

  String get _key => widget.host ?? '';

  /// Stand des Claude-Abo-Limits (nur beim Weg „Claude-Abo“, sonst null).
  Map<String, dynamic>? get _limit => (_status?['limit'] as Map?)?.cast<String, dynamic>();

  /// Limit erreicht und noch nicht zurückgesetzt.
  bool get _limited {
    final l = _limit;
    if (l == null || !_pickedClaude) return false;
    // Automatisch mit Ausweich-KI meldet der Server limited=false (claude_limited=true).
    if (l['limited'] != true && !(_connection.isNotEmpty && l['claude_limited'] == true)) return false;
    final reset = DateTime.tryParse('${l['resets_at'] ?? ''}');
    return reset == null || reset.isAfter(DateTime.now());
  }
  List<ChatMessage> get _messages => ChatPage.conversations.putIfAbsent(_key, () => []);

  @override
  void initState() {
    super.initState();
    // context.session braucht den fertigen Baum – erst nach dem ersten Bild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadStatus();
    });
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    setState(() {
      _status = null;
      _statusError = null;
    });
    try {
      final d = await context.session.api!.getJson('/api/app/chat/status');
      if (mounted) setState(() => _status = d);
    } catch (e) {
      if (mounted) setState(() => _statusError = e);
    }
  }

  Future<void> _ask([String? preset]) async {
    final q = (preset ?? _input.text).trim();
    if (q.isEmpty || _busy || _limited) return;
    final history = ChatMessage.history(_messages);
    setState(() {
      _messages.add(ChatMessage.user(q));
      _busy = true;
      _step = 0;
      _elapsed = 0;
    });
    _input.clear();
    _stepTimer = Timer.periodic(const Duration(milliseconds: 2200), (_) {
      if (mounted && _step < _steps.length - 1) setState(() => _step++);
    });
    _scrollDown();
    try {
      final session = context.session;
      final body = {
        'question': q,
        'history': history,
        if (_hours != null) 'hours': _hours,
        if (widget.host != null) 'host': widget.host,
        if (_connection.isNotEmpty) 'connection': _connection,
      };
      final r = session.hasCapability('ai-chat-jobs')
          ? await _askInBackground(session.api!, body)
          : await session.api!.postJson('/api/app/chat', body, timeout: const Duration(minutes: 5));
      final evidence =
          ((r['evidence'] as List?) ?? const []).cast<Map>().map((e) => e.cast<String, dynamic>()).toList();
      final secs = r['duration_seconds'];
      _messages.add(ChatMessage.answer(
        '${r['answer'] ?? ''}'.trim(),
        summary: r['summary'] as String?,
        evidence: evidence,
        meta: [
          if (r['connection_name'] != null) '${r['connection_name']}',
          if (r['model'] != null) '${r['model']}',
          if (secs != null) '$secs s',
          if (r['fallback_note'] != null) '\n↪ ${r['fallback_note']}',
        ].join(' · ').replaceAll(' · \n', '\n'),
      ));
      HapticFeedback.lightImpact();
    } catch (e) {
      _messages.add(ChatMessage.failure('$e'));
      // Limit erreicht (HTTP 429 oder im Auftrag): Hinweis oben mit Zeitpunkt.
      if (e is _LimitError) {
        if (mounted) setState(() => _status = {...?_status, 'limit': e.limit});
      } else if (e is ApiException && e.status == 429) {
        unawaited(_refreshLimit());
      }
    } finally {
      _stepTimer?.cancel();
      if (mounted) setState(() => _busy = false);
      _scrollDown();
    }
  }

  /// Ab Server 0.43.0: Frage abgeben, Antwort abholen. Eine langsame KI
  /// (kostenlose OpenRouter-Modelle stehen oft minutenlang an) hält so keine
  /// Verbindung offen, die ein Proxy vor dem Server mit HTTP 504 kappen würde.
  Future<Map<String, dynamic>> _askInBackground(Api api, Map<String, Object?> body) async {
    var job = await api.postJson('/api/app/chat/jobs', body, timeout: const Duration(minutes: 1));
    final id = '${job['job']}';
    // Der Server bricht selbst nach deadline_seconds ab; etwas Luft obendrauf.
    final limit = Duration(seconds: ((job['deadline_seconds'] as num?)?.toInt() ?? 300) + 90);
    final watch = Stopwatch()..start();
    var misses = 0;
    while (job['status'] == 'running') {
      if (watch.elapsed > limit) {
        throw const ApiException('Die KI hat nicht rechtzeitig geantwortet. Bitte später nochmal fragen.');
      }
      await Future<void>.delayed(ChatPage.pollInterval);
      try {
        job = await api.getJson('/api/app/chat/jobs/$id');
        misses = 0;
        final secs = (job['elapsed_seconds'] as num?)?.round();
        if (mounted && secs != null) setState(() => _elapsed = secs);
      } on ApiException catch (e) {
        // Kurz kein Netz (Funkloch, WLAN-Wechsel): weiter versuchen. Kennt der
        // Server die Frage nicht mehr (Neustart), hilft Warten nicht.
        if (e.status == 404 || e.isUnauthorized || ++misses >= 5) rethrow;
      }
    }
    if (job['status'] != 'done') {
      final limit = job['limit'];
      if (limit is Map) throw _LimitError('${job['error']}', limit.cast<String, dynamic>());
      throw ApiException('${job['error'] ?? 'Die KI hat nicht geantwortet.'}');
    }
    return (job['result'] as Map).cast<String, dynamic>();
  }

  /// Nur den Limit-Stand neu holen, ohne den Chat neu aufzubauen.
  Future<void> _refreshLimit() async {
    try {
      final d = await context.session.api!.getJson('/api/app/chat/status');
      if (mounted) setState(() => _status = d);
    } catch (_) {}
  }

  /// Fehler und die Frage davor entfernen, dann dieselbe Frage neu stellen.
  void _retry() {
    if (_messages.length < 2 || !_messages.last.error) return;
    final question = _messages[_messages.length - 2].text;
    setState(() {
      _messages.removeLast();
      _messages.removeLast();
    });
    _ask(question);
  }

  void _clear() {
    setState(() => _messages.clear());
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 200,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Analyse-Chat'),
          Text(widget.host ?? 'Was ist los?', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        ]),
        actions: [
          if (_connections.length > 1)
            PopupMenuButton<String>(
              tooltip: 'KI wählen',
              icon: Badge(isLabelVisible: _connection.isNotEmpty, child: const Icon(Icons.smart_toy_outlined)),
              initialValue: _connection,
              onSelected: (v) => setState(() => _connection = v),
              itemBuilder: (_) => [
                CheckedPopupMenuItem<String>(
                  value: '',
                  checked: _connection.isEmpty,
                  child: Text(_chainText.isEmpty ? 'Automatisch' : 'Automatisch ($_chainText)'),
                ),
                for (final c in _connections)
                  CheckedPopupMenuItem<String>(
                    value: '${c['id']}',
                    checked: _connection == c['id'],
                    child: Text('Nur ${c['name']}'),
                  ),
              ],
            ),
          PopupMenuButton<int?>(
            tooltip: 'Zeitraum',
            icon: Badge(isLabelVisible: _hours != null, child: const Icon(Icons.schedule_rounded)),
            initialValue: _hours,
            onSelected: (v) => setState(() => _hours = v),
            itemBuilder: (_) => [
              for (final e in _windows.entries)
                CheckedPopupMenuItem<int?>(value: e.key, checked: e.key == _hours, child: Text(e.value)),
            ],
          ),
          IconButton(
            tooltip: 'Neues Gespräch',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: _messages.isEmpty || _busy ? null : _clear,
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_statusError != null) {
      return ErrorState(error: _statusError!, onRetry: _loadStatus);
    }
    final st = _status;
    if (st == null) return const Center(child: CircularProgressIndicator());
    if (st['allowed'] != true) {
      return EmptyState(
        icon: Icons.psychology_alt_outlined,
        title: 'Analyse-Chat nicht verfügbar',
        text: '${st['reason'] ?? 'Die KI-Anbindung ist nicht eingerichtet.'}',
      );
    }
    return Column(children: [
      Expanded(
        child: _messages.isEmpty && !_busy
            ? _intro(st)
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                itemCount: _messages.length + (_busy ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i == _messages.length) return _thinking();
                  return _bubble(_messages[i], isLast: i == _messages.length - 1);
                },
              ),
      ),
      if (_limit != null) _limitBanner(),
      _composer(),
    ]);
  }

  /// Wie in der Claude-App: Limit erreicht → bis wann; kurz davor → Warnung.
  Widget _limitBanner() {
    final cs = context.cs;
    final l = _limit!;
    final util = (l['utilization'] as num?)?.round();
    final when = '${l['resets_text'] ?? ''}';
    String? text;
    if (_limited) {
      text = '${l['message'] ?? ''}'.isNotEmpty ? '${l['message']}' : 'Dein Claude-Nutzungslimit ist erreicht.';
    } else if (l['claude_limited'] == true && _connection.isEmpty) {
      // Ab Server 0.51.0: eine andere KI springt ein – nur ein Hinweis.
      text = '${l['message'] ?? ''}'.isNotEmpty ? '${l['message']}' : 'Claude-Limit erreicht – es antwortet eine andere KI.';
    } else if (l['warning'] == true) {
      text = 'Dein Claude-Nutzungslimit ist bald erreicht${util != null ? ' ($util %)' : ''}'
          '${when.isNotEmpty ? ' – zurück $when' : ''}.';
    }
    if (text == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      color: _limited ? cs.errorContainer : cs.tertiaryContainer,
      child: Row(children: [
        Icon(_limited ? Icons.hourglass_bottom_rounded : Icons.info_outline_rounded,
            size: 20, color: _limited ? cs.onErrorContainer : cs.onTertiaryContainer),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text,
              style: TextStyle(color: _limited ? cs.onErrorContainer : cs.onTertiaryContainer)),
        ),
      ]),
    );
  }

  Widget _intro(Map<String, dynamic> st) {
    final cs = context.cs;
    final host = widget.host;
    final suggestions = <String>[
      if (host != null) ...[
        'Was ist mit $host los?',
        'Warum ist $host langsam?',
        'Was ist auf $host heute Nacht passiert?',
      ] else
        ...((st['suggestions'] as List?)?.cast<String>() ?? const ['Was ist los?']),
    ];
    final local = st['local'] == true;
    final picked = _connections.where((c) => c['id'] == _connection).toList();
    final via = picked.isNotEmpty
        ? '${picked.first['name']}'
        : (_chainText.isNotEmpty ? _chainText : '${st['provider_label'] ?? st['provider']}');
    final viaLocal = picked.isNotEmpty ? picked.first['local'] == true : local;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const SizedBox(height: 12),
      Icon(Icons.psychology_alt_rounded, size: 56, color: cs.primary),
      const SizedBox(height: 16),
      Text('Frag einfach, was los ist.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(
        'RIMPERIO prüft dazu selbst die passenden Logs, Alarme, Prüfungen, offline Geräte und Meldungen '
        'und sagt dir, was es sein könnte – mit Belegen zum Antippen.',
        textAlign: TextAlign.center,
        style: TextStyle(color: cs.onSurfaceVariant),
      ),
      const SizedBox(height: 24),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final s in suggestions)
            ActionChip(
                avatar: const Icon(Icons.bolt_rounded, size: 18),
                label: Text(s),
                onPressed: _limited ? null : () => _ask(s)),
        ],
      ),
      const SizedBox(height: 32),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(viaLocal ? Icons.home_work_outlined : Icons.cloud_outlined, size: 16, color: cs.outline),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            '${viaLocal ? 'Bleibt im eigenen Netz' : 'Geht an'}: $via',
            style: TextStyle(color: cs.outline, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ),
      ]),
    ]);
  }

  Widget _thinking() {
    final cs = context.cs;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 4, bottom: 8, right: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Flexible(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: Text(
                  _elapsed >= 20
                      ? '${_steps[_step]}  ${_elapsed ~/ 60}:${(_elapsed % 60).toString().padLeft(2, '0')}'
                      : _steps[_step],
                  key: ValueKey(_step),
                  style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _bubble(ChatMessage m, {required bool isLast}) {
    final cs = context.cs;
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 4, bottom: 8, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(18)),
          child: Text(m.text, style: TextStyle(color: cs.onPrimaryContainer)),
        ),
      );
    }
    if (m.error) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(top: 4, bottom: 8, right: 48),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
          decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline_rounded, color: cs.onErrorContainer, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(m.text, style: TextStyle(color: cs.onErrorContainer))),
            ]),
            if (isLast && !_busy)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                    onPressed: _retry, icon: const Icon(Icons.refresh_rounded), label: const Text('Nochmal')),
              ),
          ]),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8, right: 24),
        child: Material(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SelectableText(m.text, style: const TextStyle(height: 1.35)),
              if (m.summary != null) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Icon(Icons.fact_check_outlined, size: 15, color: cs.outline),
                  const SizedBox(width: 6),
                  Expanded(child: Text(m.summary!, style: TextStyle(color: cs.outline, fontSize: 12))),
                ]),
              ],
              if (m.evidence.isNotEmpty) _evidence(m.evidence),
              Row(children: [
                if (m.meta != null && m.meta!.isNotEmpty)
                  Expanded(child: Text(m.meta!, style: TextStyle(color: cs.outline, fontSize: 11)))
                else
                  const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Kopieren',
                  icon: Icon(Icons.copy_rounded, size: 18, color: cs.outline),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: m.text));
                    showInfo(context, 'Antwort kopiert.');
                  },
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _evidence(List<Map<String, dynamic>> items) {
    final cs = context.cs;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(Icons.receipt_long_rounded, size: 18, color: cs.primary),
        title: Text('Belege (${items.length})', style: TextStyle(color: cs.primary, fontSize: 14)),
        children: [
          for (final e in items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Severity.icon(e['level'] as String?),
                  color: severityColor(context, e['level'] as String?), size: 20),
              title: Text('${e['text'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
              subtitle: Text('#${e['id']} · ${e['host'] ?? '–'} · ${clockTime(e['ts'] as String?)}'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => LogDetailPage(id: e['id'] as int, preview: {
                  'id': e['id'],
                  'ts': e['ts'],
                  'host': e['host'],
                  'level': e['level'],
                  'source': e['source'],
                  'message': e['text'],
                }),
              )),
            ),
        ],
      ),
    );
  }

  Widget _composer() {
    final cs = context.cs;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: .5))),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _input,
              enabled: !_busy && !_limited,
              minLines: 1,
              maxLines: 5,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _ask(),
              decoration: InputDecoration(
                hintText: _limited
                    ? 'Limit erreicht'
                    : (widget.host != null ? 'Frage zu ${widget.host} …' : 'Was ist los?'),
                counterText: '',
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filled(
            tooltip: 'Fragen',
            onPressed: _busy || _limited ? null : _ask,
            icon: const Icon(Icons.send_rounded),
          ),
        ]),
      ),
    );
  }
}

/// Claude-Abo: Nutzungslimit erreicht – mit dem Stand vom Server.
class _LimitError extends ApiException {
  final Map<String, dynamic> limit;
  const _LimitError(super.message, this.limit) : super(status: 429);
}
