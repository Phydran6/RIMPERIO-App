// ---------------------------------------------------------------------------
// Datei:        lib/screens/status_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      0.6.1
//
// Beschreibung: Dienste-Status — sind alle Teile des RIMPERIO-Servers online?
//               Ampel je Dienst (API, Datenbank, Log-Eingang, Hintergrund-
//               aufgaben, Caddy, Weboberfläche, Syslog, guacd, Agents), Befund,
//               Endpunkte zum direkten Prüfen aus der App und der Weg zu den
//               vollständigen Prüfschritten in der Weboberfläche.
//               Quelle: /api/health/services (Server ab 0.11.0, Fähigkeit
//               „service-status“).
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../ui/polling.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Endpunkte je Dienst, die sich aus der App prüfen lassen (GET).
/// `auth: false` = ohne Anmeldung (wie ein externer Monitor).
class _Ep {
  final String path;
  final String label;
  final bool auth;
  final bool admin;
  const _Ep(this.path, this.label, {this.auth = true, this.admin = false});
}

const _endpoints = <String, List<_Ep>>{
  'api': [
    _Ep('/api/health', 'Lebenszeichen', auth: false),
    _Ep('/api/health/ready', 'Bereitschaft (200/503)', auth: false),
    _Ep('/api/health/detailed', 'Kennzahlen'),
  ],
  'database': [
    _Ep('/api/database/status', 'Datenbank-Auskunft', admin: true),
    _Ep('/api/health/detailed', 'database_connected'),
  ],
  'ingest': [
    _Ep('/api/health', 'Letzter Log (last_log_at)', auth: false),
    _Ep('/api/logs?page_size=5', 'Neueste Logs'),
  ],
  'workers': [
    _Ep('/api/health/ready', 'Runde des Wachhunds (checked_at)', auth: false),
    _Ep('/api/diagnostics/last', 'Letzter Systemcheck', admin: true),
  ],
  'host': [
    _Ep('/api/health/detailed', 'CPU, RAM, Platte'),
  ],
  'caddy': [
    _Ep('/api/caddy/config', 'Aktive Konfiguration', admin: true),
  ],
  'frontend': [
    _Ep('/', 'Startseite', auth: false),
  ],
  'syslog': [
    _Ep('/api/logs?device_type=syslog&page_size=5', 'Neueste Syslog-Zeilen'),
  ],
  'agents': [
    _Ep('/api/rmm/agents', 'Agents (RMM)'),
    _Ep('/api/agents', 'Log-Quellen'),
  ],
};

class StatusPage extends StatefulWidget {
  const StatusPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StatusPage()));

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  Map<String, dynamic>? _data;
  Object? _error;
  bool _loading = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Erst nach dem ersten Bild: _load liest die Sitzung aus dem Kontext.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    // Wie die Seite in der Weboberfläche: alle 30 s neu, solange sie offen ist.
    _timer = pollWhileVisible(const Duration(seconds: 30), () => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final d = await context.session.api!.getJson('/api/health/services', {'force': force ? true : null});
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (_data != null) showError(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dienste-Status'),
        actions: [
          IconButton(
            tooltip: 'Jetzt prüfen',
            onPressed: _loading ? null : () => _load(force: true),
            icon: _loading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: d == null
          ? (_error != null
              ? ErrorState(error: _error, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: () => _load(force: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  _Overall(d),
                  const SizedBox(height: 8),
                  for (final group in ((d['groups'] as List?) ?? const []).cast<String>())
                    ..._group(group, _services(d).where((s) => s['group'] == group).toList()),
                  const SectionHeader('Für externe Monitore'),
                  const _MonitorCard(),
                  const SizedBox(height: 12),
                  _WebHint(),
                ],
              ),
            ),
    );
  }

  List<Map<String, dynamic>> _services(Map<String, dynamic> d) =>
      ((d['services'] as List?) ?? const []).cast<Map<String, dynamic>>();

  List<Widget> _group(String group, List<Map<String, dynamic>> items) {
    if (items.isEmpty) return const [];
    return [
      SectionHeader(group == 'Dienste' ? 'Dienste (Container)' : group),
      for (final s in items) _ServiceCard(s, key: ValueKey(s['id'])),
    ];
  }
}

/// Farbe und Text je Zustand (ok / warn / fail / skip).
Color statusColor(BuildContext context, String? status) => switch (status) {
      'ok' => severityColor(context, 'info'),
      'warn' => severityColor(context, 'warning'),
      'fail' => severityColor(context, 'critical'),
      _ => context.cs.outline,
    };

String statusLabel(String? status) => switch (status) {
      'ok' => 'online',
      'warn' => 'Hinweis',
      'fail' => 'gestört',
      'skip' => 'nicht prüfbar',
      _ => status ?? '–',
    };

class _Overall extends StatelessWidget {
  final Map<String, dynamic> data;
  const _Overall(this.data);

  @override
  Widget build(BuildContext context) {
    final overall = data['overall'] as String?;
    final counts = (data['counts'] as Map?) ?? const {};
    final fail = (counts['fail'] as num?)?.toInt() ?? 0;
    final warn = (counts['warn'] as num?)?.toInt() ?? 0;
    final c = statusColor(context, overall);
    final title = switch (overall) {
      'ok' => 'Alle Systeme online',
      'fail' => fail == 1 ? '1 System gestört' : '$fail Systeme gestört',
      _ => (warn + fail) == 1 ? 'Läuft – 1 Hinweis' : 'Läuft – ${warn + fail} Hinweise',
    };
    return Card(
      color: c.withValues(alpha: .12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.withValues(alpha: .5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(overall == 'ok' ? Icons.check_circle_rounded : Icons.warning_amber_rounded, color: c, size: 32),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(color: c, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                [
                  '${counts['ok'] ?? 0} online',
                  if (warn > 0) '$warn mit Hinweis',
                  if (fail > 0) '$fail gestört',
                  'geprüft ${clockTime(data['checked_at'] as String?)}',
                  'Version ${data['version'] ?? '–'}',
                ].join(' · '),
                style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 12),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _ServiceCard extends StatelessWidget {
  final Map<String, dynamic> s;
  const _ServiceCard(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    final status = s['status'] as String?;
    final c = statusColor(context, status);
    final latency = s['latency_ms'] as num?;
    final eps = (_endpoints[s['id']] ?? const <_Ep>[])
        .where((e) => !e.admin || context.session.isAdmin)
        .toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Theme(
          // Ohne Trennlinien des ExpansionTile.
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: status == 'fail',
            leading: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: c, shape: BoxShape.circle),
            ),
            title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${s['summary'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (latency != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(latency < 1 ? '< 1 ms' : '${latency.round()} ms',
                      style: TextStyle(color: context.cs.outline, fontSize: 12)),
                ),
              Pill(statusLabel(status), color: c),
            ]),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if ('${s['detail'] ?? ''}'.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.cs.surfaceContainerHighest.withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border(left: BorderSide(color: c, width: 3)),
                  ),
                  child: SelectableText('Befund: ${s['detail']}', style: const TextStyle(fontSize: 13)),
                ),
              if (eps.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('ENDPUNKTE',
                    style: TextStyle(
                        fontSize: 11, letterSpacing: .8, fontWeight: FontWeight.w700, color: context.cs.outline)),
                for (final e in eps) _EndpointTile(e),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EndpointTile extends StatefulWidget {
  final _Ep ep;
  const _EndpointTile(this.ep);
  @override
  State<_EndpointTile> createState() => _EndpointTileState();
}

class _EndpointTileState extends State<_EndpointTile> {
  ProbeResult? _result;
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    final r = await context.session.api!.probe(widget.ep.path, withAuth: widget.ep.auth);
    if (!mounted) return;
    setState(() {
      _result = r;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final c = r == null ? null : statusColor(context, r.ok ? 'ok' : 'fail');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text('GET ${widget.ep.path}',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
        subtitle: Text('${widget.ep.label} · ${widget.ep.auth ? (widget.ep.admin ? 'Admin' : 'Anmeldung') : 'öffentlich'}'),
        trailing: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : TextButton.icon(
                onPressed: _run,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Prüfen'),
              ),
      ),
      if (r != null)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border(left: BorderSide(color: c!, width: 3)),
            color: context.cs.surfaceContainerHighest.withValues(alpha: .4),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.status == 0 ? 'Keine Antwort · ${r.ms} ms' : 'HTTP ${r.status} · ${r.ms} ms',
                style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 13)),
            if (r.error != null) Text(r.error!, style: TextStyle(color: c, fontSize: 12)),
            if (r.body.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: SelectableText(r.body, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                ),
              ),
          ]),
        ),
    ]);
  }
}

class _MonitorCard extends StatelessWidget {
  const _MonitorCard();

  @override
  Widget build(BuildContext context) {
    final base = context.session.server?.base ?? '';
    Widget row(String path, String text) => ListTile(
          title: Text('$base$path', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
          subtitle: Text(text),
          trailing: IconButton(
            tooltip: 'Adresse kopieren',
            icon: const Icon(Icons.copy_rounded, size: 20),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '$base$path'));
              if (context.mounted) showInfo(context, 'Adresse kopiert');
            },
          ),
        );
    return Card(
      child: Column(children: [
        row('/api/health', 'Immer 200; Zustand im Rumpf (Suchwort „healthy“) – ohne Anmeldung.'),
        row('/api/health/ready', '200 nur, wenn RIMPERIO wirklich sammelt, sonst 503 – ohne Anmeldung.'),
      ]),
    );
  }
}

class _WebHint extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = context.session;
    final site = (s.bootstrap?['server']?['site_url'] as String?) ?? s.server?.base;
    if (site == null || site.isEmpty) return const SizedBox.shrink();
    final url = '${site.replaceAll(RegExp(r'/+$'), '')}/status';
    return Card(
      child: ListTile(
        leading: const Icon(Icons.open_in_new_rounded),
        title: const Text('Alle Prüfschritte in der Weboberfläche'),
        subtitle: const Text('curl- und Shell-Befehle je Dienst, Endpunkte und API-Referenz'),
        onTap: () async {
          // site_url kommt vom Server: nur http(s) an den Browser geben, kein
          // intent:, file: oder javascript:.
          final uri = Uri.tryParse(url);
          final ok = uri != null &&
              (uri.scheme == 'https' || uri.scheme == 'http') &&
              await launchUrl(uri, mode: LaunchMode.externalApplication);
          if (!ok && context.mounted) showInfo(context, 'Konnte $url nicht öffnen');
        },
      ),
    );
  }
}
