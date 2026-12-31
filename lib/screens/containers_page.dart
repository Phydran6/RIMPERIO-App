// ---------------------------------------------------------------------------
// Datei:        lib/screens/containers_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Zusatzdienste des RIMPERIO-Servers selbst aktualisieren –
//               Open WebUI, n8n, Portainer, Caddy, PostgreSQL & Co. Je Dienst
//               die laufende und die neueste Version (wie Open WebUI es in
//               seiner eigenen Oberfläche zeigt), „Was ist neu?“ mit den
//               Release-Notizen und „Jetzt aktualisieren“: vorher Sicherung,
//               dann Image holen und Container neu erzeugen – im Hintergrund
//               auf dem Server, die Seite zeigt den Fortschritt und darf
//               zwischendurch geschlossen werden.
//               „Einstellungen“ öffnet je Dienst das Compose-YAML
//               (ContainerConfigPage, ab Server 0.39.0); das Anwenden läuft als
//               Auftrag wie ein Update und erscheint hier mit Fortschritt.
//               Images ohne Versionsnummer zeigen ihr Baudatum (ab Server
//               0.62.3).
//               Quelle: /api/app/server/containers (Server 0.24.0).
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'container_config_page.dart';
import 'live_page.dart';

/// Lesbare Namen der bekannten Dienste.
const _labels = {
  'openwebui': 'Open WebUI',
  'n8n': 'n8n',
  'portainer': 'Portainer',
  'caddy': 'Caddy',
  'postgres': 'PostgreSQL',
  'postfix': 'Postfix',
  'guacd': 'guacd (Fernzugriff)',
  'docker-proxy': 'Docker-Proxy',
};

String containerLabel(Map item) => _labels['${item['component']}'] ?? '${item['component'] ?? item['name']}';

/// „Version 2.11.9“ – oder, wenn das Image keine nennt, sein Baudatum
/// („Stand 20.12.2026 (HAProxy 3.4.10)“).
String containerVersionText(Map item) {
  final installed = '${item['installed'] ?? ''}';
  final base = '${item['base'] ?? ''}';
  final built = DateTime.tryParse('${item['build_date'] ?? ''}')?.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final text = installed.isNotEmpty
      ? 'Version $installed'
      : built != null
          ? 'Stand ${two(built.day)}.${two(built.month)}.${built.year}'
          : 'Version unbekannt';
  return base.isEmpty ? text : '$text ($base)';
}

const _green = Color(0xFF30A46C);
const _red = Color(0xFFE5484D);

class ContainersPage extends StatefulWidget {
  const ContainersPage({super.key});
  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ContainersPage()));
  @override
  State<ContainersPage> createState() => _ContainersPageState();
}

class _ContainersPageState extends State<ContainersPage> {
  Map<String, dynamic>? _data;
  Object? _error;
  bool _checking = false;
  Map<String, Map> _jobs = {};
  Timer? _timer;

  // Die erste Prüfung fragt Registries und GitHub – länger als die üblichen 20 s.
  static const _slow = Duration(seconds: 90);

  @override
  void initState() {
    super.initState();
    // Erst nach dem ersten Bild: vorher ist die Sitzung (SessionScope) nicht greifbar.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (force) setState(() => _checking = true);
    try {
      final d = await context.session.api!
          .getJson('/api/app/server/containers', {'force': force ? true : null}, _slow);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
      });
      _setJobs((d['jobs'] as List?) ?? const []);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted && force) setState(() => _checking = false);
    }
  }

  void _setJobs(List list) {
    final before = _jobs;
    final now = {for (final j in list.whereType<Map>()) '${j['component']}': j};
    setState(() => _jobs = now);
    final running = now.values.any((j) => j['status'] == 'running');
    if (running && _timer == null) {
      _timer = pollWhileVisible(const Duration(seconds: 3), () => _poll());
    } else if (!running) {
      _timer?.cancel();
      _timer = null;
    }
    // Gerade fertig geworden: Bescheid geben und den Stand neu holen.
    for (final j in now.values) {
      final was = before['${j['component']}'];
      if (was?['status'] == 'running' && j['status'] != 'running' && mounted) {
        final name = _labels['${j['component']}'] ?? '${j['component']}';
        final config = j['kind'] == 'config';
        showInfo(
            context,
            j['status'] == 'done'
                ? (config ? '$name läuft mit der neuen Einstellung.' : '$name ist aktualisiert.')
                : (config ? '$name: Einstellung nicht übernommen.' : '$name: Update fehlgeschlagen.'));
        _load(force: true);
      }
    }
  }

  Future<void> _poll() async {
    try {
      final d = await context.session.api!.getJson('/api/app/server/containers/jobs');
      if (mounted) _setJobs((d['jobs'] as List?) ?? const []);
    } catch (_) {
      // Wird gerade Caddy neu erzeugt, ist der Server kurz weg – weiter fragen.
    }
  }

  Future<void> _update(Map item) async {
    final name = containerLabel(item);
    final from = '${item['installed'] ?? ''}';
    final to = '${item['latest'] ?? ''}';
    var backup = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('$name aktualisieren?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (from.isNotEmpty && to.isNotEmpty && item['newer'] == true) ...[
              Text('$from → $to', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
            ],
            const Text('Der Server holt das neue Image und erzeugt den Container damit neu. '
                'Das läuft im Hintergrund weiter, auch wenn die App geschlossen wird.'),
            if (item['critical'] == true) ...[
              const SizedBox(height: 8),
              Text('Gehört zum Kern – RIMPERIO ist dabei kurz nicht erreichbar.',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ],
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: backup,
              onChanged: (v) => setState(() => backup = v),
              title: const Text('Vorher Sicherung anlegen'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Aktualisieren'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final component = '${item['component']}';
    try {
      final job = await context.session.api!.postJson(
          '/api/app/server/containers/$component/update', {'confirm': component, 'backup': backup});
      if (!mounted) return;
      _setJobs([..._jobs.values.where((j) => '${j['component']}' != component), job]);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _configure(Map item) async {
    if (!context.session.hasCapability('container-config')) {
      showInfo(context, 'Dafür braucht der Server RIMPERIO 0.39.0 oder neuer – '
          'bitte zuerst unter „RIMPERIO-Server“ aktualisieren.');
      return;
    }
    final component = '${item['component']}';
    final job = await ContainerConfigPage.open(context, component: component, label: containerLabel(item));
    if (job == null || !mounted) return;
    _setJobs([..._jobs.values.where((j) => '${j['component']}' != component), job]);
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) showInfo(context, 'Adresse lässt sich nicht öffnen: $url');
    }
  }

  void _notes(Map item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Text('${item['release_name'] ?? ''}'.isEmpty ? containerLabel(item) : '${item['release_name']}',
              style: Theme.of(ctx).textTheme.titleLarge),
          if ('${item['published_at'] ?? ''}'.isNotEmpty)
            Text('Erschienen ${relativeTime('${item['published_at']}')}',
                style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          SelectableText('${item['notes'] ?? ''}'),
          if ('${item['release_url'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _openUrl('${item['release_url']}'),
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Auf GitHub öffnen'),
            ),
          ],
        ]),
      ),
    );
  }

  Future<void> _logs(Map item) async {
    List<String> lines;
    try {
      final d = await context.session.api!
          .getJson('/api/app/server/containers/${Uri.encodeComponent('${item['name']}')}/logs', {'lines': 150});
      lines = ((d['lines'] as List?) ?? const []).map((e) => '$e').toList();
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .8,
        builder: (ctx, scroll) => Container(
          color: const Color(0xFF0B0F17),
          child: ListView(controller: scroll, padding: const EdgeInsets.all(10), children: [
            SelectableText(lines.isEmpty ? 'Keine Ausgabe.' : lines.join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFFE5E7EB))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Zusatzdienste'), actions: [
        IconButton(
          tooltip: 'Auf Updates prüfen',
          onPressed: _checking ? null : () => _load(force: true),
          icon: _checking
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh),
        ),
      ]),
      body: d == null
          ? (_error != null ? ErrorState(error: _error, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: () => _load(force: true),
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [const LiveStrip(area: 'container'), ..._content(d)]),
            ),
    );
  }

  List<Widget> _content(Map<String, dynamic> d) {
    final cs = context.cs;
    if (d['available'] != true) {
      return [
        const SizedBox(height: 24),
        Icon(Icons.link_off_rounded, size: 40, color: cs.outline),
        const SizedBox(height: 12),
        Text('Kein Zugriff auf den Host', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text('${d['reason'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
      ];
    }
    final items = ((d['items'] as List?) ?? const []).whereType<Map>().toList();
    final own = ((d['own'] as List?) ?? const []).whereType<Map>().toList();
    final pending = ((d['pending'] as List?) ?? const []).length;
    final newer = items.where((i) => i['newer'] == true || i['update_available'] == true).length;
    return [
      Card(
        child: ListTile(
          leading: Icon(newer > 0 ? Icons.system_update_alt_rounded : Icons.verified_rounded,
              color: newer > 0 ? RimTheme.gold : _green),
          title: Text(newer > 0
              ? (newer == 1 ? '1 Dienst kann aktualisiert werden' : '$newer Dienste können aktualisiert werden')
              : 'Alles aktuell'),
          subtitle: Text(pending == 0 && newer > 0
              ? 'Neue Version erschienen – das Image kommt meist kurz danach.'
              : 'Läuft der Autopilot, holt er neue Images ohnehin selbst (alle 6 Stunden).'),
        ),
      ),
      if (items.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 24),
          child: EmptyState(
              icon: Icons.extension_off_outlined,
              title: 'Keine Zusatzdienste',
              text: 'Open WebUI, n8n, Portainer & Co. schaltet man in der Weboberfläche unter '
                  'System → Zusatzdienste ein.'),
        ),
      for (final item in items) _card(item),
      if (own.isNotEmpty) ...[
        const SectionHeader('RIMPERIO selbst'),
        Text('Aus dem Quellcode gebaut – aktualisiert über „RIMPERIO-Server“.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
        const SizedBox(height: 4),
        for (final o in own)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.circle, size: 10, color: o['running'] == true ? _green : _red),
            title: Text('${o['component']}'),
            subtitle: Text('${o['role'] ?? ''}'),
          ),
      ],
    ];
  }

  Widget _card(Map item) {
    final cs = context.cs;
    final job = _jobs['${item['component']}'];
    final running = job?['status'] == 'running';
    final installed = '${item['installed'] ?? ''}';
    final latest = '${item['latest'] ?? ''}';
    final updateAvailable = item['update_available'] == true;
    final isAdmin = context.session.isAdmin;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(containerLabel(item), style: Theme.of(context).textTheme.titleMedium),
                if ('${item['role'] ?? ''}'.isNotEmpty)
                  Text('${item['role']}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              ]),
            ),
            Pill(item['running'] == true ? 'läuft' : '${item['state'] ?? 'aus'}',
                color: item['running'] == true ? _green : RimTheme.gold),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(containerVersionText(item),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            if (item['newer'] == true)
              Pill('$latest erschienen', color: RimTheme.gold, icon: Icons.arrow_upward_rounded)
            else if (latest.isNotEmpty && installed.isNotEmpty)
              const Pill('neueste', color: _green, icon: Icons.check_rounded),
          ]),
          const SizedBox(height: 4),
          Text(
            updateAvailable
                ? 'Ein neueres Image liegt bereit.'
                : ('${item['update_error'] ?? ''}'.isNotEmpty ? '${item['update_error']}' : 'Image ist aktuell.'),
            style: TextStyle(color: updateAvailable ? RimTheme.gold : cs.onSurfaceVariant, fontSize: 13),
          ),
          Text('${item['image'] ?? ''}', style: TextStyle(color: cs.outline, fontSize: 12)),
          if (job != null) ...[
            const SizedBox(height: 10),
            _jobView(job),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (isAdmin && item['can_update'] == true)
              FilledButton.icon(
                onPressed: running ? null : () => _update(item),
                icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                label: Text(running ? 'Läuft…' : (updateAvailable ? 'Jetzt aktualisieren' : 'Neu holen')),
              ),
            if ('${item['notes'] ?? ''}'.isNotEmpty)
              TextButton(onPressed: () => _notes(item), child: const Text('Was ist neu?'))
            else if ('${item['release_url'] ?? ''}'.isNotEmpty)
              TextButton(onPressed: () => _openUrl('${item['release_url']}'), child: const Text('Versionen')),
            TextButton(onPressed: () => _logs(item), child: const Text('Protokoll')),
            // Ältere Server liefern can_configure nicht – der Knopf erklärt dann das nötige Update.
            if (isAdmin && (item['can_configure'] == true || !item.containsKey('can_configure')))
              TextButton(
                onPressed: running ? null : () => _configure(item),
                child: const Text('Einstellungen'),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _jobView(Map job) {
    final status = '${job['status']}';
    final color = status == 'failed' ? _red : (status == 'done' ? _green : RimTheme.gold);
    final config = job['kind'] == 'config';
    final title = switch (status) {
      'running' => job['step'] == 'backup'
          ? 'Sicherung läuft…'
          : (config ? 'Einstellung wird angewendet…' : 'Update läuft…'),
      'done' => config ? 'Einstellung übernommen' : 'Update fertig',
      _ => config ? 'Einstellung nicht übernommen' : 'Update fehlgeschlagen',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        if (status == 'running') ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(color: color),
        ],
        const SizedBox(height: 6),
        Text('${job['message'] ?? ''}', style: const TextStyle(fontSize: 13)),
        if ('${(job['pre_backup'] as Map?)?['message'] ?? ''}'.isNotEmpty)
          Text('${(job['pre_backup'] as Map)['message']}', style: TextStyle(fontSize: 12, color: context.cs.outline)),
      ]),
    );
  }
}
