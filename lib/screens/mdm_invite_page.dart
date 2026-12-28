// ---------------------------------------------------------------------------
// Datei:        lib/screens/mdm_invite_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.12.00.00
//
// Beschreibung: Gerät hinzufügen — Einladung anlegen, per E-Mail schicken, als
//               QR-Code zeigen oder über eine andere App teilen; sehen, wie weit
//               das Gerät ist; offene Einladungen erneut schicken oder
//               zurückziehen; Geräte aus einem alten Arbeitsprofil umstellen.
//               Was es zur Auswahl gibt, sagt der Server (ab 0.84.0, Fähigkeit
//               „mdm-invite“). In der Familie entsteht nie ein Arbeitsprofil.
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

typedef _Row = Map<String, dynamic>;

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40));
final _smallOut = OutlinedButton.styleFrom(minimumSize: const Size(0, 40));

List<_Row> _rows(Object? v) => ((v as List?) ?? const []).cast<_Row>();

String _date(Object? iso) {
  final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  return at == null ? '' : '${at.day}.${at.month}.${at.year}';
}

/// Noch nicht erledigt: gilt noch oder lässt sich mit einem neuen Link wiederbeleben.
bool inviteOpen(Map r) => (r['progress'] as Map?)?['step'] != 'done' && ('${r['blocked'] ?? ''}'.isEmpty || r['renewable'] == true);

/// Wie weit ist das Gerät? (Zeichen, Farbe)
(IconData, Color?) _step(Map p) => switch (p['level']) {
      'ok' => (Icons.check_circle_rounded, _green),
      'warn' => (Icons.warning_amber_rounded, _amber),
      'bad' || 'error' => (Icons.error_outline_rounded, _red),
      _ => (p['step'] == 'waiting' ? Icons.schedule_rounded : Icons.sync_rounded, null),
    };

class MdmInvitePage extends StatefulWidget {
  /// Dieses Gerät steckt noch in einem Arbeitsprofil und zieht mit der Einladung in den privaten Bereich um.
  final Map<String, dynamic>? replaces;

  /// Gleich für dieses Kind (Family).
  final int? child;
  const MdmInvitePage({super.key, this.replaces, this.child});

  static Future<void> open(BuildContext context, {Map<String, dynamic>? replaces, int? child}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MdmInvitePage(replaces: replaces, child: child)));

  @override
  State<MdmInvitePage> createState() => _MdmInvitePageState();
}

class _MdmInvitePageState extends State<MdmInvitePage> {
  final _view = GlobalKey<AsyncViewState<(_Row, List<_Row>)>>();
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: '${widget.replaces?['user_name'] ?? ''}');
  late final _email = TextEditingController(text: '${widget.replaces?['user_email'] ?? ''}');
  late int? _child = widget.child;
  String? _kind;
  bool _mail = true;
  bool _busy = false;
  _Row? _done;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<(_Row, List<_Row>)> _load() async {
    final s = context.session, api = s.api!;
    final options = s.hasCapability('mdm-invite') ? await api.getJson('/api/mdm/enrollments/options') : await _older();
    return (options, _rows(await api.getRaw('/api/mdm/enrollments')));
  }

  /// Server vor 0.84.0 nennen die Auswahl noch nicht. Ein Arbeitsprofil bietet die App dort nicht an: Solche Server sagen
  /// dem Handy nicht, ob es um die Familie oder eine Firma geht.
  Future<_Row> _older() async {
    final s = context.session, api = s.api!;
    final home = s.hasCapability('mdm-areas') && ((await api.getJson('/api/mdm/org'))['settings'] as Map?)?['mode'] == 'home';
    final children = home && s.hasCapability('family') ? _rows((await api.getJson('/api/family'))['children']) : const <_Row>[];
    _Row kind(String title, String text, String platform, String channel, {bool best = false, String blocked = ''}) => {
          'key': channel, 'title': title, 'text': text, 'platform': platform, 'channel': channel, 'best': best, 'blocked': blocked,
          'ownership': channel == 'app' && !home ? 'personal' : 'company', 'child': channel != 'app',
        };
    return {
      'mode': home ? 'home' : 'company', 'chosen': true, 'mail': true, 'children': children, 'old': true,
      'kinds': [
        kind('Android-Handy, das schon benutzt wird', 'Bleibt, wie es ist: kein Arbeitsprofil, kein Zurücksetzen.', 'android', 'app',
            best: true, blocked: s.hasCapability('mdm-android-app') ? '' : 'Dafür braucht RIMPERIO den Server 0.82.0 oder neuer.'),
        kind('Android, neu oder zurückgesetzt', 'Volle Verwaltung. Das Handy wird dafür neu eingerichtet.', 'android', 'owner'),
        kind('iPhone oder iPad', 'RIMPERIO stellt alles ein, was Apple erlaubt.', 'apple', 'device'),
      ],
    };
  }

  /// Gewählt, sonst das Naheliegende: beim Umstellen der private Bereich, für ein Kind ein Gerät mit Kindersicherung.
  _Row? _selected(List<_Row> kinds) {
    bool free(_Row k) => '${k['blocked'] ?? ''}'.isEmpty;
    if (widget.replaces != null) return kinds.where((k) => k['channel'] == 'app').firstOrNull;
    return kinds.where((k) => k['key'] == _kind).firstOrNull ??
        (widget.child == null ? null : kinds.where((k) => free(k) && k['child'] == true).firstOrNull) ??
        kinds.where((k) => free(k) && k['best'] == true).firstOrNull ??
        kinds.where(free).firstOrNull;
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() => _busy = true);
    try {
      await work();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _choose(String mode) => _run(() async {
        await context.session.api!.putJson('/api/mdm/org', {'settings': {'mode': mode}});
        await _view.currentState?.reload();
      });

  Future<void> _create(_Row kind, bool mail) async {
    if (!_form.currentState!.validate()) return;
    await _run(() async {
      final got = await context.session.api!.postJson('/api/mdm/enrollments', {
        'platform': kind['platform'], 'channel': kind['channel'], 'ownership': kind['ownership'],
        'user_name': _name.text.trim(), 'user_email': _email.text.trim(), 'send_mail': mail,
        if (kind['child'] == true && _child != null) 'child_id': _child,
        if (widget.replaces != null) 'replaces': widget.replaces!['id'],
      });
      if (mounted) setState(() => _done = got);
    });
  }

  Future<void> _again(_Row r, bool mail) => _run(() async {
        final got = await context.session.api!.postJson('/api/mdm/enrollments/${r['id']}/resend', {'send_mail': mail});
        if (mounted) setState(() => _done = {...got, 'again': true});
      });

  Future<void> _revoke(_Row r) async {
    if (!await confirmDialog(context, 'Einladung zurückziehen?', 'Der Link gilt danach nicht mehr. Angemeldete Geräte bleiben.',
            action: 'Zurückziehen', danger: true) ||
        !mounted) {
      return;
    }
    await _run(() async {
      await context.session.api!.delete('/api/mdm/enrollments/${r['id']}');
      await _view.currentState?.reload();
    });
  }

  void _next() => setState(() {
        _done = null;
        _name.clear();
        _email.clear();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.replaces == null ? 'Gerät hinzufügen' : 'Gerät umstellen')),
        body: AsyncView<(_Row, List<_Row>)>(
          key: _view,
          load: _load,
          builder: (context, data, reload) {
            final (options, rows) = data;
            if (_done != null) {
              return MdmInviteResult(
                  key: ValueKey(_done!['token']), invite: _done!, options: options, onNext: widget.replaces == null ? _next : null);
            }
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (options['old'] == true) const _Hint('Mit RIMPERIO-Server 0.84.0 oder neuer stehen hier auch offene Einladungen, und sie lassen sich erneut schicken.'),
                if (options['chosen'] != true) _Mode(busy: _busy, onChoose: _choose),
                ..._fields(options),
                if (widget.replaces == null) ..._open(options, rows.where(inviteOpen).toList()),
              ]),
            );
          },
        ),
      );

  List<Widget> _fields(_Row options) {
    final kinds = _rows(options['kinds']), children = _rows(options['children']);
    final kind = _selected(kinds);
    final typed = _email.text.trim().isNotEmpty;
    final mail = typed && _mail && options['mail'] == true;
    return [
      if (widget.replaces != null)
        _Hint('„${widget.replaces!['display_name']}“ meldet sich mit der neuen Einladung im privaten Bereich an. Danach verschwindet das alte '
            'Arbeitsprofil von selbst. Private Apps und Daten bleiben, wie sie sind.\n\nSchneller geht es am Handy: dort die App „RIMPERIO '
            'Verwaltung“ mit dem kleinen Koffer im Symbol öffnen und „Jetzt umziehen“ antippen.')
      else
        RadioGroup<String>(
          groupValue: kind?['key'] as String?,
          onChanged: (v) => setState(() => _kind = v),
          child: Column(children: [
            for (final k in kinds)
              RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: '${k['key']}',
                  enabled: '${k['blocked'] ?? ''}'.isEmpty,
                  title: Text('${k['title']}'),
                  subtitle: Text('${k['blocked'] ?? ''}'.isEmpty ? '${k['text']}' : '${k['blocked']}')),
          ]),
        ),
      const SizedBox(height: 8),
      if (kind?['child'] == true && children.isNotEmpty) ...[
        DropdownButtonFormField<int?>(
            initialValue: _child,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Für wen?'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Familiengerät, ohne Kindersicherung')),
              for (final c in children) DropdownMenuItem(value: c['id'] as int, child: Text('${c['name']} – mit Kindersicherung')),
            ],
            onChanged: (v) => setState(() => _child = v)),
        const SizedBox(height: 12),
      ],
      Form(
        key: _form,
        child: Column(children: [
          TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(labelText: 'Name der Person')),
          const SizedBox(height: 12),
          TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              decoration: InputDecoration(labelText: kind?['email'] == true ? 'Verwalteter Apple-Account' : 'E-Mail', helperText: 'Dorthin geht die Einladung.'),
              validator: (v) {
                final text = (v ?? '').trim();
                if (text.isEmpty) return kind?['email'] == true ? 'Ohne diese Adresse geht es nicht' : null;
                return RegExp(r'^\S+@\S+\.\S+$').hasMatch(text) ? null : 'Die Adresse ist nicht vollständig';
              },
              onChanged: (_) => setState(() {})),
        ]),
      ),
      if (typed && options['mail'] == true)
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Einladung per E-Mail schicken'),
            value: _mail,
            onChanged: (v) => setState(() => _mail = v))
      else if (typed)
        const _Hint('Der Server kann noch keine E-Mails verschicken (Weboberfläche: Einstellungen → E-Mail). Den Link kannst du gleich mit einer '
            'anderen App teilen.'),
      const SizedBox(height: 16),
      FilledButton(
          onPressed: _busy || kind == null || '${kind['blocked'] ?? ''}'.isNotEmpty ? null : () => _create(kind, mail),
          child: Text(mail ? 'Einladung schicken' : 'Einladung anlegen')),
    ];
  }

  List<Widget> _open(_Row options, List<_Row> rows) => [
        if (rows.isNotEmpty) const SectionHeader('Offene Einladungen'),
        for (final r in rows)
          Builder(builder: (context) {
            final p = (r['progress'] as Map?) ?? const {};
            final (icon, color) = _step(p);
            final who = ['${r['user_name']}', '${r['user_email']}', '${r['label']}'].firstWhere((v) => v.isNotEmpty, orElse: () => 'Ohne Namen');
            final mail = '${r['user_email']}'.isNotEmpty && options['mail'] == true;
            final ends = _date(r['expires_at']);
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon, color: color),
              title: Text(who),
              subtitle: Text([
                '${p['label'] ?? ''}',
                '${p['device'] ?? ''}',
                '${p['text'] ?? ''}',
                if ('${p['mailed'] ?? ''}'.isNotEmpty && p['step'] == 'waiting') 'E-Mail ${relativeTime('${p['mailed']}')}',
                '${r['blocked'] ?? ''}'.isNotEmpty ? '${r['blocked']}' : ends.isEmpty ? '' : 'gilt bis $ends',
              ].where((v) => v.isNotEmpty).join(' · ')),
              trailing: PopupMenuButton<String>(
                enabled: !_busy,
                tooltip: 'Einladung für $who',
                onSelected: (v) => switch (v) {
                  'mail' => _again(r, true),
                  'link' => _again(r, false),
                  _ => _revoke(r),
                },
                itemBuilder: (_) => [
                  if (r['renewable'] == true && mail) const PopupMenuItem(value: 'mail', child: Text('Erneut per E-Mail schicken')),
                  if (r['renewable'] == true) const PopupMenuItem(value: 'link', child: Text('Neuer Link und QR-Code')),
                  const PopupMenuItem(value: 'revoke', child: Text('Zurückziehen')),
                ],
              ),
            );
          }),
      ];
}

class _Hint extends StatelessWidget {
  final String text;
  final Color? color;
  final IconData icon;
  const _Hint(this.text, {this.color, this.icon = Icons.info_outline_rounded});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: color ?? context.cs.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}

/// Einmal am Anfang: Davon hängt ab, was es zur Auswahl gibt.
class _Mode extends StatelessWidget {
  final bool busy;
  final Future<void> Function(String mode) onChoose;
  const _Mode({required this.busy, required this.onChoose});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Familie oder Enterprise?', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text('Family legt nie ein Arbeitsprofil an und bringt Kindersicherung und Sicherungen mit. Enterprise trennt auf privaten '
                'Handys Firma und Privates, auf Wunsch mit einem Arbeitsprofil.'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilledButton(style: _small, onPressed: busy ? null : () => onChoose('home'), child: const Text('Familie')),
              OutlinedButton(style: _smallOut, onPressed: busy ? null : () => onChoose('company'), child: const Text('Enterprise')),
            ]),
          ]),
        ),
      );
}

/// Die fertige Einladung: verschickt? QR-Code, Link zum Teilen und – sobald sich etwas tut – wie weit das Gerät ist.
class MdmInviteResult extends StatefulWidget {
  final Map<String, dynamic> invite, options;
  final VoidCallback? onNext;
  const MdmInviteResult({super.key, required this.invite, required this.options, this.onNext});
  @override
  State<MdmInviteResult> createState() => _MdmInviteResultState();
}

class _MdmInviteResultState extends State<MdmInviteResult> {
  late Map _progress = (widget.invite['progress'] as Map?) ?? const {};
  Timer? _timer;

  _Row get _d => widget.invite;
  bool get _home => widget.options['mode'] == 'home';

  @override
  void initState() {
    super.initState();
    if (_d['id'] != null) _timer = pollWhileVisible(const Duration(seconds: 5), _refresh);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final rows = _rows(await context.session.api!.getRaw('/api/mdm/enrollments'));
      final mine = rows.where((r) => r['id'] == _d['id']).firstOrNull;
      if (!mounted || mine == null) return;
      setState(() => _progress = (mine['progress'] as Map?) ?? const {});
      if (_progress['step'] == 'done') _timer?.cancel();
    } catch (_) {
      // Der nächste Versuch kommt gleich.
    }
  }

  String get _how => switch (_d['channel']) {
        'owner' => 'Am neuen oder zurückgesetzten Handy auf dem ersten Bild sechsmal auf dieselbe Stelle tippen und dann diesen Code lesen. '
            'Er steht auch auf der Seite hinter dem Link.',
        'app' => 'Diesen Code mit der Kamera des Handys lesen oder den Link dort öffnen. Dann „RIMPERIO Verwaltung“ installieren und „Jetzt '
            'anmelden“ antippen. Es entsteht kein Arbeitsprofil, das Handy bleibt, wie es ist.',
        'work' => 'Diesen Code mit der Kamera des Handys lesen oder den Link dort öffnen. Die App richtet einen getrennten Bereich für die Firma ein.',
        _ => 'Diesen Code mit der Kamera des iPhones oder iPads lesen – oder den Link dort in Safari öffnen.',
      };

  String get _message {
    final name = '${_d['user_name'] ?? ''}'.trim(), org = '${widget.options['name'] ?? ''}'.trim();
    final hello = 'Hallo${name.isEmpty ? '' : ' $name'}, ';
    final where = org.isEmpty ? 'bei RIMPERIO' : 'bei „$org“';
    return _home ? '${hello}bitte melde dein Handy $where an: ${_d['url']}' : '${hello}bitte melden Sie Ihr Gerät $where an: ${_d['url']}';
  }

  Future<void> _share(String address) async {
    final ok = await launchUrl(Uri.parse(address), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) showError(context, 'Dafür fehlt hier die passende App. Der Link lässt sich kopieren.');
  }

  @override
  Widget build(BuildContext context) {
    final provisioning = _d['provisioning_qr'] as String?;
    final step = '${_progress['step'] ?? 'waiting'}', done = step == 'done';
    final (icon, color) = _step(_progress);
    final text = Uri.encodeComponent(_message), subject = Uri.encodeComponent('Einladung zu ${widget.options['name'] ?? 'RIMPERIO'}');
    final ends = _date(_d['expires_at']);
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (_d['mailed'] == true) _Hint('Die Einladung ist per E-Mail an ${_d['user_email']} unterwegs.', icon: Icons.mark_email_read_outlined, color: _green),
      if ('${_d['mail_error'] ?? ''}'.isNotEmpty) _Hint('${_d['mail_error']}', icon: Icons.error_outline_rounded, color: _amber),
      if (_d['again'] == true) const _Hint('Das ist ein neuer Link. Der alte gilt nicht mehr.'),
      if (step != 'waiting')
        Card(
          child: ListTile(
              leading: Icon(icon, color: color),
              title: Text('${_progress['label']}'),
              subtitle: Text(['${_progress['device'] ?? ''}', '${_progress['text'] ?? ''}'].where((v) => v.isNotEmpty).join('\n'))),
        ),
      if (done)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_d['channel'] == 'app'
                ? 'Das Handy ist verbunden. Die App dort zeigt jetzt, welche Freigaben sie braucht – die Person entscheidet bei jeder einzeln.'
                : 'Das Gerät ist verbunden und holt sich seine Einstellungen.'))
      else ...[
        const SizedBox(height: 8),
        Text(_how, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
        Center(
          child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: Image.memory(base64Decode((provisioning ?? '${_d['qr']}').split(',').last),
                  width: 300, height: 300, filterQuality: FilterQuality.none, gaplessPlayback: true, semanticLabel: 'QR-Code zum Anmelden')),
        ),
        const SizedBox(height: 16),
        SelectableText('${_d['url']}'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          OutlinedButton.icon(
              style: _smallOut,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '${_d['url']}'));
                showInfo(context, 'Link kopiert.');
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Kopieren')),
          OutlinedButton.icon(
              style: _smallOut,
              onPressed: () => _share('https://wa.me/?text=$text'),
              icon: const Icon(Icons.chat_outlined, size: 18),
              label: const Text('WhatsApp')),
          OutlinedButton.icon(
              style: _smallOut,
              onPressed: () => _share('sms:${defaultTargetPlatform == TargetPlatform.iOS ? '&' : '?'}body=$text'),
              icon: const Icon(Icons.sms_outlined, size: 18),
              label: const Text('SMS')),
          OutlinedButton.icon(
              style: _smallOut,
              onPressed: () => _share('mailto:${Uri.encodeComponent('${_d['user_email'] ?? ''}')}?subject=$subject&body=$text'),
              icon: const Icon(Icons.mail_outline_rounded, size: 18),
              label: const Text('Mail-App')),
        ]),
        const SizedBox(height: 12),
        Text(ends.isEmpty ? 'Der Link gilt für ein Gerät.' : 'Der Link gilt bis $ends und für ein Gerät. Was am Handy passiert, steht hier, sobald es losgeht.',
            style: Theme.of(context).textTheme.bodySmall),
      ],
      const SizedBox(height: 20),
      FilledButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Fertig')),
      if (widget.onNext != null) ...[
        const SizedBox(height: 8),
        OutlinedButton(onPressed: widget.onNext, child: const Text('Weiteres Gerät')),
      ],
    ]);
  }
}
