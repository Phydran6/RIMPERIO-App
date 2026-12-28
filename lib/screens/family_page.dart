// ---------------------------------------------------------------------------
// Datei:        lib/screens/family_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.12.00.00
//
// Beschreibung: Familie (Kindersicherung) — Kinder mit Stand von heute, Pause,
//               mehr Zeit, Lernzeit, freigeben, Wünsche entscheiden, Zeiten,
//               Apps und Internet einstellen, Bildschirmzeit. Quelle:
//               /api/family (ab Server 0.67.0, Fähigkeit „family“). Handys und
//               Tablets lädt ein Admin hier ein, PCs verbindet die Weboberfläche.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'mdm_invite_page.dart';

/// Im Thema sind Knöpfe so breit wie die Seite – hier stehen mehrere nebeneinander.
final _small = FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 14));
final _smallOut = OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 14));

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);
const _colors = {
  'blue': Color(0xFF2563EB),
  'green': Color(0xFF15803D),
  'orange': Color(0xFFC2410C),
  'pink': Color(0xFFBE185D),
  'purple': Color(0xFF7C3AED),
  'teal': Color(0xFF0F766E),
};
const familyDays = {
  'mon': 'Montag', 'tue': 'Dienstag', 'wed': 'Mittwoch', 'thu': 'Donnerstag', 'fri': 'Freitag', 'sat': 'Samstag', 'sun': 'Sonntag',
};

/// 95 → „1 Std. 35 Min.“
String fmtMinutes(int n) {
  final h = n ~/ 60, m = n % 60;
  if (h == 0) return '$m Min.';
  return m == 0 ? '$h Std.' : '$h Std. $m Min.';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Zeitpunkt (Unix-Sekunden) in Worten.
String fmtUntil(int stamp, [DateTime? now]) {
  final at = DateTime.fromMillisecondsSinceEpoch(stamp * 1000);
  final today = now ?? DateTime.now();
  final days = DateTime(at.year, at.month, at.day, 12).difference(DateTime(today.year, today.month, today.day, 12)).inDays;
  final time = '${_two(at.hour)}:${_two(at.minute)} Uhr';
  return switch (days) {
    0 => time,
    1 => 'morgen, $time',
    _ => '${familyDays.values.elementAt(at.weekday - 1)}, $time',
  };
}

/// Was gilt gerade? (Farbe, kurz, Erklärung)
(Color, String, String) nowText(Map now) {
  final until = now['until'] is int && now['until'] != 0 ? fmtUntil(now['until'] as int) : '';
  if (now['mode'] == 'blocked') {
    final what = switch (now['reason']) {
      'pause' => 'Pause',
      'time' => 'Keine Gerätezeit',
      'limit' => 'Zeit aufgebraucht',
      _ => 'Gesperrt',
    };
    return (_red, what, until.isNotEmpty ? 'Weiter geht es: $until' : (now['reason'] == 'pause' ? 'bis jemand weitermachen lässt' : ''));
  }
  if (now['mode'] == 'learning') return (RimTheme.gold, 'Lernzeit', 'nur Lern-Apps, bis $until');
  if (now['reason'] == 'free') return (_green, 'Freigegeben', 'ohne Regeln für die Zeit, bis $until');
  return (_green, 'Gerätezeit', until.isEmpty ? '' : 'bis $until');
}

bool _special(Map now) => now['reason'] == 'pause' || now['reason'] == 'free' || now['mode'] == 'learning';

/// Pause, weiter, mehr Zeit. Ohne [child] für alle Kinder.
class FamilyActions extends StatefulWidget {
  final int? child;
  final Map? now;
  final Future<void> Function() onDone;
  const FamilyActions({super.key, this.child, this.now, required this.onDone});
  @override
  State<FamilyActions> createState() => _FamilyActionsState();
}

class _FamilyActionsState extends State<FamilyActions> {
  bool _busy = false;

  Future<void> _act(String what, [int minutes = 0]) async {
    setState(() => _busy = true);
    final path = widget.child == null ? '/api/family/action' : '/api/family/children/${widget.child}/action';
    try {
      await context.session.api!.postJson(path, {'do': what, 'minutes': minutes});
      await widget.onDone();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _menu(String label, IconData icon, List<(String, String, int)> entries) => MenuAnchor(
        menuChildren: [
          for (final e in entries) MenuItemButton(onPressed: () => _act(e.$2, e.$3), child: Text(e.$1)),
        ],
        builder: (context, menu, _) => OutlinedButton.icon(
            style: _smallOut, onPressed: _busy ? null : () => menu.isOpen ? menu.close() : menu.open(), icon: Icon(icon, size: 18), label: Text(label)),
      );

  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    final all = widget.child == null;
    final special = now != null && _special(now);
    final end = now == null
        ? ''
        : now['mode'] == 'learning'
            ? 'Lernzeit beenden'
            : now['reason'] == 'free'
                ? 'Freigabe beenden'
                : 'Pause beenden';
    return Wrap(spacing: 8, runSpacing: 4, children: [
      if (special)
        FilledButton.icon(style: _small, onPressed: _busy ? null : () => _act('resume'), icon: const Icon(Icons.play_arrow_rounded, size: 18), label: Text(end)),
      if (now?['reason'] != 'pause')
        FilledButton.tonalIcon(
            style: _small, onPressed: _busy ? null : () => _act('pause'),
            icon: const Icon(Icons.pause_rounded, size: 18),
            label: Text(all ? 'Pause für alle' : 'Pause')),
      if (all) OutlinedButton(style: _smallOut, onPressed: _busy ? null : () => _act('resume'), child: const Text('Weiter für alle')),
      _menu(all ? 'Mehr Zeit für alle' : 'Mehr Zeit', Icons.more_time_rounded,
          [for (final m in [15, 30, 60, 120]) ('+ ${fmtMinutes(m)}', 'extra', m)]),
      if (!all)
        _menu('Mehr', Icons.more_horiz_rounded, [
          for (final m in [30, 60]) ('Pause für ${fmtMinutes(m)}', 'pause', m),
          for (final m in [30, 60]) ('Lernzeit ${fmtMinutes(m)}', 'learning', m),
          for (final m in [60, 120]) ('Alles frei für ${fmtMinutes(m)}', 'free', m),
        ]),
    ]);
  }
}

/// Offene Wünsche. Ohne [child] von allen Kindern.
class _Requests extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final Future<void> Function() onDone;
  const _Requests(this.items, {required this.onDone});

  Future<void> _decide(BuildContext context, Map r, bool approve) async {
    var minutes = (r['data'] as Map?)?['minutes'] as int? ?? 0;
    if (approve && minutes > 0) {
      final choices = {15, 30, 60, 90, minutes}.toList()..sort();
      final picked = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(title: const Text('Wie viel Zeit?'), children: [
          for (final m in choices)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, m),
                child: Text(fmtMinutes(m), style: TextStyle(fontWeight: m == minutes ? FontWeight.w700 : null))),
        ]),
      );
      if (picked == null || !context.mounted) return;
      minutes = picked;
    }
    try {
      await context.session.api!.postJson('/api/family/requests/${r['id']}', {'approve': approve, 'minutes': minutes});
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
    await onDone();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        for (final r in items)
          Card(
            color: context.cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['text']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                Text([
                  if ('${(r['data'] as Map?)?['note'] ?? ''}'.isNotEmpty) '„${r['data']['note']}“',
                  relativeTime(r['created_at'] as String?),
                ].join(' · ')),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(onPressed: () => _decide(context, r, false), child: const Text('Ablehnen')),
                  const SizedBox(width: 8),
                  FilledButton(style: _small, onPressed: () => _decide(context, r, true), child: const Text('Erlauben')),
                ]),
              ]),
            ),
          ),
      ]);
}

Future<List<Map<String, dynamic>>> _loadRequests(BuildContext context) async =>
    ((await context.session.api!.getRaw('/api/family/requests')) as List).cast<Map<String, dynamic>>();

class _Face extends StatelessWidget {
  final Map c;
  const _Face(this.c);
  @override
  Widget build(BuildContext context) => CircleAvatar(
      backgroundColor: _colors[c['color']] ?? _colors['blue'],
      child: Text('${c['name']}'.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)));
}

class _TimeBar extends StatelessWidget {
  final Map c;
  const _TimeBar(this.c);
  @override
  Widget build(BuildContext context) {
    final used = c['used'] as int? ?? 0, limit = c['limit'] as int?;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Heute ${fmtMinutes(used)}${limit == null ? '' : ' von ${fmtMinutes(limit)}'}'),
      if (limit != null && limit > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: LinearProgressIndicator(
              value: (used / limit).clamp(0, 1).toDouble(),
              color: used >= limit ? _red : null,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3)),
        ),
    ]);
  }
}

class FamilyPage extends StatelessWidget {
  const FamilyPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FamilyPage()));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('Kindersicherung')),
      body: AsyncView<(Map<String, dynamic>, List<Map<String, dynamic>>)>(
        load: () async {
          final data = await api.getJson('/api/family');
          return (data, context.mounted ? await _loadRequests(context) : const <Map<String, dynamic>>[]);
        },
        builder: (context, data, reload) {
          final children = ((data.$1['children'] as List?) ?? const []).cast<Map<String, dynamic>>();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              if (children.isEmpty)
                EmptyState(
                    icon: Icons.family_restroom_rounded,
                    title: 'Noch kein Kind',
                    text: data.$1['can_manage'] == true
                        ? 'Anlegen in der Weboberfläche: Mobilgeräte → Kindersicherung. Dort verbindet ihr auch die Geräte.'
                        : 'Ein Admin muss euch erst als Eltern eintragen.'),
              _Requests(data.$2, onDone: reload),
              if (children.length > 1)
                Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 8), child: FamilyActions(onDone: reload)),
              for (final c in children) _ChildCard(c, onChanged: reload),
            ]),
          );
        },
      ),
    );
  }
}

class _ChildCard extends StatelessWidget {
  final Map<String, dynamic> c;
  final Future<void> Function() onChanged;
  const _ChildCard(this.c, {required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final now = nowText(c['now'] as Map);
    final devices = ((c['devices'] as List?) ?? const []).cast<Map>();
    final problems = devices.where((d) => '${d['problem'] ?? ''}'.isNotEmpty).length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FamilyChildPage(id: c['id'] as int)));
          await onChanged();
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(
              leading: _Face(c),
              title: Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: now.$3.isEmpty ? null : Text(now.$3),
              trailing: Pill(now.$2, color: now.$1)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (devices.isEmpty)
                const Text('Noch kein Gerät verbunden – die Regeln wirken noch nirgends.')
              else ...[
                _TimeBar(c),
                if (problems > 0)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(problems == 1 ? 'Ein Gerät braucht Aufmerksamkeit' : '$problems Geräte brauchen Aufmerksamkeit',
                          style: TextStyle(color: severityColor(context, 'warning')))),
                const SizedBox(height: 8),
                FamilyActions(child: c['id'] as int, now: c['now'] as Map, onDone: onChanged),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class FamilyChildPage extends StatefulWidget {
  final int id;
  const FamilyChildPage({super.key, required this.id});
  @override
  State<FamilyChildPage> createState() => _FamilyChildPageState();
}

typedef _ChildData = ({Map<String, dynamic> child, Map<String, dynamic> usage, List<Map<String, dynamic>> wishes, List<Map<String, dynamic>> apps});

class _FamilyChildPageState extends State<FamilyChildPage> {
  Future<_ChildData> _load() async {
    final api = context.session.api!;
    final path = '/api/family/children/${widget.id}';
    final got = await Future.wait<Object?>([
      api.getJson(path), api.getJson('$path/usage'), api.getRaw('/api/family/requests'), api.getRaw('$path/apps'),
    ]);
    return (
      child: got[0] as Map<String, dynamic>,
      usage: got[1] as Map<String, dynamic>,
      wishes: (got[2] as List).cast<Map<String, dynamic>>().where((r) => r['child_id'] == widget.id).toList(),
      apps: (got[3] as List).cast<Map<String, dynamic>>(),
    );
  }

  Future<void> _save(Map<String, dynamic> rules, Future<void> Function() reload) async {
    try {
      await context.session.api!.putJson('/api/family/children/${widget.id}/rules', {'rules': rules});
      if (mounted) showInfo(context, 'Gespeichert. Die Geräte bekommen es gleich.');
      await reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _holiday(String current, Future<void> Function() reload) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
        context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: now, helpText: 'Ferien bis');
    if (picked == null || !mounted) return;
    await _setHoliday('${picked.year}-${_two(picked.month)}-${_two(picked.day)}', reload);
  }

  Future<void> _setHoliday(String until, Future<void> Function() reload) async {
    try {
      await context.session.api!.postJson('/api/family/children/${widget.id}/action', {'do': 'holiday', 'until': until});
      await reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Kind')),
        body: AsyncView<_ChildData>(
          load: _load,
          builder: (context, d, reload) {
            final c = d.child, rules = (c['rules'] as Map).cast<String, dynamic>();
            final now = nowText(c['now'] as Map);
            final holiday = '${c['holiday_until'] ?? ''}';
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.all(12), children: [
                ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: _Face(c),
                    title: Text('${c['name']}', style: Theme.of(context).textTheme.titleLarge),
                    subtitle: now.$3.isEmpty ? null : Text(now.$3),
                    trailing: Pill(now.$2, color: now.$1)),
                _Requests(d.wishes, onDone: reload),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _TimeBar(c),
                      const SizedBox(height: 12),
                      FamilyActions(child: widget.id, now: c['now'] as Map, onDone: reload),
                    ]),
                  ),
                ),
                ListTile(
                    leading: const Icon(Icons.beach_access_rounded),
                    title: Text(holiday.isEmpty ? 'Ferien' : 'Ferien bis ${holiday.split('-').reversed.join('.')}'),
                    subtitle: const Text('Jeder Tag zählt wie Samstag'),
                    onTap: () => _holiday(holiday, reload),
                    trailing: holiday.isEmpty
                        ? const Icon(Icons.chevron_right)
                        : IconButton(tooltip: 'Ferien beenden', icon: const Icon(Icons.close), onPressed: () => _setHoliday('', reload))),
                const SectionHeader('Bildschirmzeit'),
                UsageBars(((d.usage['days'] as List?) ?? const []).cast<Map<String, dynamic>>()),
                for (final a in ((d.usage['apps'] as List?) ?? const []).cast<Map>().take(5))
                  ListTile(dense: true, title: Text('${a['name']}'), trailing: Text(fmtMinutes(a['minutes'] as int))),
                const SectionHeader('Zeiten'),
                for (final e in familyDays.entries)
                  _DayTile(e.key, e.value, ((rules['days'] as Map)[e.key] as Map).cast<String, dynamic>(),
                      onSave: (day, all) => _save({
                            'days': {
                              if (all) for (final k in ['mon', 'tue', 'wed', 'thu', 'fri']) k: day else e.key: day,
                            }
                          }, reload)),
                const SectionHeader('Apps und Internet'),
                ListTile(
                    leading: const Icon(Icons.apps_rounded),
                    title: const Text('Apps und Programme'),
                    subtitle: Text(_appSummary(rules)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final changed = await Navigator.of(context).push<Map<String, dynamic>>(
                          MaterialPageRoute(builder: (_) => FamilyAppsPage(rules: rules, apps: d.apps)));
                      if (changed != null) await _save(changed, reload);
                    }),
                _choice('Neue Apps', Icons.add_to_home_screen_rounded, '${rules['store']}',
                    const {'free': 'erlaubt', 'ask': 'erst nach Nachfrage', 'off': 'gar nicht'}, (v) => _save({'store': v}, reload)),
                _choice(
                    'Webfilter',
                    Icons.public_rounded,
                    '${rules['web']}',
                    {
                      'off': 'aus',
                      'adult': 'Seiten für Erwachsene sperren',
                      if (((rules['sites_allowed'] as List?) ?? const []).isNotEmpty) 'strict': 'nur erlaubte Seiten',
                    },
                    (v) => _save({'web': v}, reload)),
                const SectionHeader('Geräte'),
                if ((c['devices'] as List).isEmpty)
                  const ListTile(title: Text('Noch kein Gerät'), subtitle: Text('PCs verbindet die Weboberfläche: Mobilgeräte → Kindersicherung.')),
                for (final g in (c['devices'] as List).cast<Map>()) _device(g),
                if (context.session.isAdmin && context.session.hasCapability('mdm'))
                  ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('Handy oder Tablet hinzufügen'),
                      onTap: () async {
                        await MdmInvitePage.open(context, child: widget.id);
                        await reload();
                      }),
              ]),
            );
          },
        ),
      );

  Widget _choice(String title, IconData icon, String value, Map<String, String> options, void Function(String) save) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(options[value] ?? value),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final picked = await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(title: Text(title), children: [
              for (final o in options.entries)
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, o.key),
                    child: Text(o.value, style: TextStyle(fontWeight: o.key == value ? FontWeight.w700 : null))),
            ]),
          );
          if (picked != null && picked != value) save(picked);
        },
      );

  Widget _device(Map g) {
    final problem = '${g['problem'] ?? ''}', hint = '${g['hint'] ?? ''}';
    return ListTile(
      leading: Icon(switch (g['kind']) {
        'pc' => Icons.computer_rounded,
        'fritz' => Icons.router_rounded,
        _ => Icons.smartphone_rounded,
      }),
      title: Text('${g['label'] ?? ''}'.isEmpty ? '${g['name']}' : '${g['label']}'),
      subtitle: Text(problem.isNotEmpty ? problem : hint.isNotEmpty ? hint : 'heute ${fmtMinutes(g['minutes'] as int? ?? 0)}',
          style: problem.isEmpty ? null : TextStyle(color: severityColor(context, 'warning'))),
    );
  }
}

String _appSummary(Map rules) {
  final parts = [
    for (final (key, text) in const [('blocked', 'gesperrt'), ('always', 'immer erlaubt'), ('learning', 'zum Lernen')])
      if ((rules[key] as List).isNotEmpty) '${(rules[key] as List).length} $text',
    if ((rules['app_limits'] as Map).isNotEmpty) '${(rules['app_limits'] as Map).length} mit Zeitgrenze',
  ];
  return parts.isEmpty ? 'keine Regeln' : parts.join(', ');
}

/// Balken je Tag; Antippen zeigt den Wert.
class UsageBars extends StatelessWidget {
  final List<Map<String, dynamic>> days;
  const UsageBars(this.days, {super.key});

  @override
  Widget build(BuildContext context) {
    final top = days.fold<int>(0, (m, d) => (d['minutes'] as int) > m ? d['minutes'] as int : m);
    if (top == 0) {
      return const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text('Noch keine Zeiten. Android-Geräte und PCs melden sie, iPhones nicht.'));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('höchstens ${fmtMinutes(top)} am Tag', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final d in days)
              Expanded(
                child: Tooltip(
                  triggerMode: TooltipTriggerMode.tap,
                  message: '${_date(d)}: ${fmtMinutes(d['minutes'] as int)}',
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Container(
                        height: 96 * (d['minutes'] as int) / top,
                        width: 14,
                        decoration: BoxDecoration(
                            color: context.cs.primary, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)))),
                    SizedBox(height: 20, child: Text(_weekday(d).substring(0, 2), style: Theme.of(context).textTheme.labelSmall)),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  static String _weekday(Map d) => familyDays.values.elementAt(DateTime.parse('${d['day']}').weekday - 1);
  static String _date(Map d) {
    final at = DateTime.parse('${d['day']}');
    return '${_weekday(d)}, ${at.day}.${at.month}.';
  }
}

class _DayTile extends StatelessWidget {
  final String id, name;
  final Map<String, dynamic> day;
  final Future<void> Function(Map<String, dynamic> day, bool all) onSave;
  const _DayTile(this.id, this.name, this.day, {required this.onSave});

  @override
  Widget build(BuildContext context) {
    final limit = day['limit'] as int?;
    return ListTile(
      dense: true,
      title: Text(name),
      subtitle: Text(day['off'] == true
          ? 'keine Gerätezeit'
          : '${day['from']} bis ${day['to']} Uhr${limit == null ? '' : ', höchstens ${fmtMinutes(limit)}'}'),
      trailing: const Icon(Icons.edit_outlined, size: 18),
      onTap: () async {
        final got = await showDialog<(Map<String, dynamic>, bool)>(
            context: context, builder: (_) => _DayDialog(name, day, school: !const ['sat', 'sun'].contains(id)));
        if (got != null) await onSave(got.$1, got.$2);
      },
    );
  }
}

class _DayDialog extends StatefulWidget {
  final String name;
  final Map<String, dynamic> day;
  final bool school;
  const _DayDialog(this.name, this.day, {required this.school});
  @override
  State<_DayDialog> createState() => _DayDialogState();
}

class _DayDialogState extends State<_DayDialog> {
  late final Map<String, dynamic> _day = {...widget.day};
  bool _all = false;

  Future<void> _pick(String key) async {
    final now = '${_day[key]}'.split(':').map(int.parse).toList();
    final got = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: now[0] % 24, minute: now[1]),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!));
    if (got == null || !mounted) return;
    final text = '${_two(got.hour)}:${_two(got.minute)}';
    setState(() => _day[key] = key == 'to' && text == '00:00' ? '24:00' : text);
  }

  @override
  Widget build(BuildContext context) {
    final off = _day['off'] == true;
    final limit = _day['limit'] as int?;
    final limits = {15, 30, 45, 60, 90, 120, 150, 180, 240, 300, ?limit}.toList()..sort();
    return AlertDialog(
      title: Text(widget.name),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Geräte erlaubt'),
              value: !off,
              onChanged: (v) => setState(() => _day['off'] = !v)),
          if (!off) ...[
            for (final (key, text) in const [('from', 'Von'), ('to', 'Bis')])
              ListTile(contentPadding: EdgeInsets.zero, title: Text(text), trailing: Text('${_day[key]} Uhr'), onTap: () => _pick(key)),
            DropdownButtonFormField<int?>(
                initialValue: limit,
                decoration: const InputDecoration(labelText: 'Höchstens am Tag'),
                items: [
                  const DropdownMenuItem(child: Text('keine Grenze')),
                  for (final m in limits) DropdownMenuItem(value: m, child: Text(fmtMinutes(m))),
                ],
                onChanged: (v) => setState(() => _day['limit'] = v)),
          ],
          if (widget.school)
            CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Für Montag bis Freitag'),
                value: _all,
                onChanged: (v) => setState(() => _all = v == true)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(style: _small, onPressed: () => Navigator.pop(context, (_day, _all)), child: const Text('Speichern')),
      ],
    );
  }
}

/// Je App: normal, nie, immer, zum Lernen – dazu eine Zeitgrenze.
class FamilyAppsPage extends StatefulWidget {
  final Map<String, dynamic> rules;
  final List<Map<String, dynamic>> apps;
  const FamilyAppsPage({super.key, required this.rules, required this.apps});
  @override
  State<FamilyAppsPage> createState() => _FamilyAppsPageState();
}

class _FamilyAppsPageState extends State<FamilyAppsPage> {
  static const _lists = {'blocked': 'Nie erlaubt', 'always': 'Immer erlaubt', 'learning': 'Zum Lernen'};
  late final Map<String, Set<String>> _sets = {for (final k in _lists.keys) k: {...(widget.rules[k] as List).cast<String>()}};
  late final Map<String, int> _limits = {...(widget.rules['app_limits'] as Map).cast<String, int>()};
  late final Map<String, String> _names = {
    for (final a in widget.apps) '${a['id']}': '${a['name']}',
    for (final id in [..._sets.values.expand((s) => s), ..._limits.keys])
      if (!widget.apps.any((a) => a['id'] == id)) id: id,
  };
  String _query = '';
  bool _dirty = false;

  void _change(void Function() f) => setState(() {
        f();
        _dirty = true;
      });

  Future<void> _limit(String id) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text('${_names[id]} am Tag'), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 0), child: const Text('keine Grenze')),
        for (final m in [15, 30, 45, 60, 90, 120]) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, m), child: Text(fmtMinutes(m))),
      ]),
    );
    if (picked == null) return;
    _change(() => picked == 0 ? _limits.remove(id) : _limits[id] = picked);
  }

  Future<void> _leave() async {
    if (await confirmDialog(context, 'Verwerfen?', 'Die Änderungen sind noch nicht gespeichert.', action: 'Verwerfen') && mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final shown = _names.entries.where((e) => e.value.toLowerCase().contains(q) || e.key.toLowerCase().contains(q)).toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Apps und Programme'), actions: [
          TextButton(
              onPressed: _dirty
                  ? () {
                      setState(() => _dirty = false);
                      Navigator.pop(context, <String, dynamic>{for (final e in _sets.entries) e.key: e.value.toList(), 'app_limits': _limits});
                    }
                  : null,
              child: const Text('Speichern')),
        ]),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Suchen'),
                onChanged: (v) => setState(() => _query = v.trim())),
          ),
          Expanded(
            child: shown.isEmpty
                ? const EmptyState(
                    icon: Icons.apps_rounded,
                    title: 'Keine Apps',
                    text: 'Die Liste füllt sich, sobald ein Gerät des Kindes seine Apps gemeldet hat.')
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final id = shown[i].key;
                      final on = [for (final l in _lists.entries) if (_sets[l.key]!.contains(id)) l.value];
                      if (_limits[id] != null) on.add('${fmtMinutes(_limits[id]!)} am Tag');
                      return ListTile(
                        title: Text(shown[i].value),
                        subtitle: Text(on.isEmpty ? 'nach den Zeiten' : on.join(', ')),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Regel für ${shown[i].value}',
                          onSelected: (v) => v == 'limit'
                              ? _limit(id)
                              : _change(() {
                                  if (v == 'blocked' && !_sets[v]!.contains(id)) _sets['always']!.remove(id);
                                  if (v == 'always' && !_sets[v]!.contains(id)) _sets['blocked']!.remove(id);
                                  if (!_sets[v]!.remove(id)) _sets[v]!.add(id);
                                }),
                          itemBuilder: (_) => [
                            for (final l in _lists.entries)
                              CheckedPopupMenuItem(value: l.key, checked: _sets[l.key]!.contains(id), child: Text(l.value)),
                            const PopupMenuItem(value: 'limit', child: Text('Zeit am Tag …')),
                          ],
                        ),
                      );
                    }),
          ),
        ]),
      ),
    );
  }
}
