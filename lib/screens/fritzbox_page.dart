// ---------------------------------------------------------------------------
// Datei:        lib/screens/fritzbox_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: FRITZ!Box über einen RIMPERIO-Agent im selben Netz (Sonde) —
//               Zustand, Internet, WLAN, Geräte im Heimnetz, FRITZ!OS-Update.
//               Neustart (Wort NEUSTART), Update (Wort UPDATE) und
//               Wake-on-LAN für Administratoren. Quelle: /api/fritzbox
//               (ab Server 0.13.0, Fähigkeit „fritzbox“). Einrichten geht in
//               der Weboberfläche. Ab Server 0.16.0 (Fähigkeit „fritzbox-full“)
//               zusätzlich der Abschnitt „Alles an der Box“: Oberfläche der
//               Box, Protokolle, Einstellungen, Sicherung, alle Funktionen
//               (fritzbox_tools.dart). Ab Server 0.21.0 (Fähigkeit
//               „system-access“) „Zugang“: Kennwort, TOTP oder
//               Vaultwarden-Eintrag zuordnen (system_access.dart).
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import 'system_access.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'fritzbox_tools.dart';
import 'live_page.dart';
import 'nas_page.dart' show fmtBytes;

String _statusLevel(String? s) => switch (s) {
      'ok' => 'info',
      'warning' => 'warning',
      'critical' || 'down' => 'critical',
      _ => 'notice',
    };

String _statusText(String? s) => switch (s) {
      'ok' => 'in Ordnung',
      'warning' => 'Hinweis',
      'critical' => 'kritisch',
      'down' => 'nicht erreichbar',
      _ => 'ungeprüft',
    };

String _rate(Object? v) {
  final n = (v is num) ? v.toDouble() : null;
  if (n == null || n <= 0) return '–';
  if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(1)} Gbit/s';
  if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(0)} Mbit/s';
  return '${(n / 1e3).toStringAsFixed(0)} kbit/s';
}

String _uptime(Object? v) {
  final s = (v is num) ? v.toInt() : 0;
  if (s <= 0) return '–';
  final d = s ~/ 86400, h = (s % 86400) ~/ 3600;
  return d > 0 ? '$d T $h h' : '$h h ${(s % 3600) ~/ 60} min';
}

String _band(Map w) => switch ('${w['band']}') {
      '2400' => '2,4 GHz',
      '5000' => '5 GHz',
      '6000' => '6 GHz',
      _ => 'Netz ${w['index']}',
    };

String _probeText(Map a) =>
    'Sonde ${a['hostname']}${a['ready'] == true ? '' : ' (nicht verbunden)'}';

class FritzBoxPage extends StatelessWidget {
  const FritzBoxPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FritzBoxPage()));

  @override
  Widget build(BuildContext context) {
    final api = context.session.api!;
    return Scaffold(
      appBar: AppBar(title: const Text('FRITZ!Box')),
      body: AsyncView<List<Map<String, dynamic>>>(
        load: () async => ((await api.getRaw('/api/fritzbox')) as List).cast<Map<String, dynamic>>(),
        builder: (context, items, reload) => RefreshIndicator(
          onRefresh: reload,
          child: items.isEmpty
              ? ListView(children: const [
                  EmptyState(
                      icon: Icons.router_rounded,
                      title: 'Keine FRITZ!Box verbunden',
                      text: 'Einrichten in der Weboberfläche: Geräte → FRITZ!Box → FRITZ!Box verbinden. '
                          'Dafür genügt ein Rechner mit RIMPERIO-Agent im Netz der Box.'),
                ])
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: items.length,
                  itemBuilder: (context, i) => _BoxCard(items[i], onChanged: reload),
                ),
        ),
      ),
    );
  }
}

class _BoxCard extends StatelessWidget {
  final Map<String, dynamic> b;
  final Future<void> Function() onChanged;
  const _BoxCard(this.b, {required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final net = (b['internet'] as Map?) ?? const {};
    final upd = (b['update'] as Map?) ?? const {};
    final problems = ((b['problems'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final via = b['via_agent'] as Map?;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => FritzBoxDetailPage(id: b['id'] as int)));
            await onChanged();
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListTile(
              leading: SeverityDot(_statusLevel(b['status'] as String?)),
              title: Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text([b['model'], if (b['firmware'] != null) 'FRITZ!OS ${b['firmware']}']
                  .where((e) => e != null && '$e'.isNotEmpty)
                  .join(' · ')),
              trailing: Text(_statusText(b['status'] as String?),
                  style: TextStyle(color: severityColor(context, _statusLevel(b['status'] as String?)), fontSize: 12)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 6, runSpacing: 6, children: [
                  if (net['status'] != null)
                    Pill(net['status'] == 'Connected' ? 'Internet verbunden' : 'Internet: ${net['status']}',
                        color: net['status'] == 'Connected' ? const Color(0xFF30A46C) : const Color(0xFFE5484D),
                        icon: Icons.public_rounded),
                  if (upd['available'] == true)
                    Pill('FRITZ!OS ${upd['version'] ?? 'Update'}', color: RimTheme.gold, icon: Icons.system_update_alt_rounded),
                  if (b['hosts_active'] != null) Pill('${b['hosts_active']} Geräte aktiv', color: cs.outline),
                  Pill('gelesen ${relativeTime(b['last_ok_at'] as String?)}', color: cs.outline),
                  if (via != null)
                    Pill(_probeText(via),
                        color: via['ready'] == true ? cs.primary : const Color(0xFFE5484D), icon: Icons.hub_rounded),
                ]),
                for (final p in problems.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('• ${p['text']}',
                        style: TextStyle(color: severityColor(context, p['level'] as String?), fontSize: 13)),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class FritzBoxDetailPage extends StatefulWidget {
  final int id;
  const FritzBoxDetailPage({super.key, required this.id});
  @override
  State<FritzBoxDetailPage> createState() => _FritzBoxDetailPageState();
}

class _FritzBoxDetailPageState extends State<FritzBoxDetailPage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  bool _allHosts = false;

  Future<void> _refresh() async {
    try {
      await context.session.api!.postJson('/api/fritzbox/${widget.id}/refresh', {});
      if (mounted) showInfo(context, 'Zustand gelesen.');
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _action(Map<String, dynamic> d, String action) async {
    final reboot = action == 'reboot';
    final word = reboot ? 'NEUSTART' : 'UPDATE';
    final via = d['via_agent'] as Map?;
    final ok = await confirmWord(
        context,
        reboot ? '„${d['name']}“ neu starten?' : 'FRITZ!OS-Update einspielen?',
        (reboot
                ? 'Internet, WLAN und Telefonie sind für ein bis zwei Minuten weg.'
                : 'Die Box lädt das Update, spielt es ein und startet neu – einige Minuten ohne Internet.') +
            (via != null ? ' Die Sonde ${via['hostname']} meldet sich danach von selbst wieder.' : ''),
        word);
    if (!ok || !mounted) return;
    try {
      final r = await context.session.api!
          .postJson('/api/fritzbox/${widget.id}/action', {'action': action, 'confirm': word});
      if (mounted) showInfo(context, '${r['message'] ?? 'Gestartet.'}');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _wake(Map h) async {
    try {
      final r = await context.session.api!
          .postJson('/api/fritzbox/${widget.id}/action', {'action': 'wake', 'mac': h['mac']});
      if (mounted) showInfo(context, '${r['message'] ?? 'Gesendet.'}');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    return Scaffold(
      appBar: AppBar(title: const Text('FRITZ!Box'), actions: [
        if (admin) IconButton(tooltip: 'Neu lesen', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ]),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: () => context.session.api!.getJson('/api/fritzbox/${widget.id}'),
        builder: (context, d, reload) {
          final cs = context.cs;
          final st = (d['state'] as Map?) ?? const {};
          final sys = (st['system'] as Map?) ?? const {};
          final wan = (st['wan'] as Map?) ?? const {};
          final upd = (st['update'] as Map?) ?? const {};
          final wlan = ((st['wlan'] as List?) ?? const []).cast<Map>();
          final hosts = ((st['hosts'] as List?) ?? const []).cast<Map>();
          final shown = _allHosts ? hosts : hosts.where((h) => h['active'] == true).toList();
          final problems = ((d['problems'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final via = d['via_agent'] as Map?;
          Widget row(String k, String v) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(k, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
                  Expanded(child: Text(v, style: const TextStyle(fontSize: 13))),
                ]),
              );
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              LiveStrip(about: 'fritz:${widget.id}'),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: SeverityDot(_statusLevel(d['status'] as String?)),
                title: Text('${d['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                subtitle: Text('${_statusText(d['status'] as String?)} · gelesen ${relativeTime(d['last_ok_at'] as String?)}'),
              ),
              if (d['last_error'] != null)
                Text('${d['last_error']}', style: const TextStyle(color: Color(0xFFE5484D))),
              for (final p in problems)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('• ${p['text']}', style: TextStyle(color: severityColor(context, p['level'] as String?))),
                ),
              const SectionHeader('System'),
              row('Modell', '${sys['model'] ?? d['model'] ?? '–'}'),
              row('FRITZ!OS', '${sys['firmware'] ?? '–'}'),
              row('Laufzeit', _uptime(sys['uptime'])),
              row('Update', upd['available'] == true ? 'verfügbar: ${upd['version'] ?? ''}' : (st['update'] != null ? 'aktuell' : '–')),
              row('Sonde', via == null ? 'keine – direkt vom Server' : _probeText(via)),
              const SectionHeader('Internet'),
              row('Verbindung', wan['connection_status'] == 'Connected' ? 'verbunden seit ${_uptime(wan['uptime'])}' : '${wan['connection_status'] ?? '–'}'),
              row('Anschluss', '${wan['access_type'] ?? '–'} · Leitung ${wan['link_status'] ?? '–'}'),
              row('Externe IP', '${wan['external_ip'] ?? '–'}'),
              row('Leitung', '${_rate(wan['max_down_bps'])} ↓ · ${_rate(wan['max_up_bps'])} ↑'),
              row('Datenmenge', '${fmtBytes(wan['bytes_received'])} ↓ · ${fmtBytes(wan['bytes_sent'])} ↑'),
              if (wlan.isNotEmpty) ...[
                const SectionHeader('WLAN'),
                for (final w in wlan)
                  row(_band(w), '${w['ssid'] ?? '–'} · ${w['enabled'] == true ? 'an' : 'aus'}'
                      '${w['clients'] != null ? ' · ${w['clients']} Geräte' : ''}'),
              ],
              if (admin) ...[
                const SectionHeader('Aktionen'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                      onPressed: () => _action(d, 'reboot'),
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('Neustart')),
                  if (upd['available'] == true)
                    FilledButton.icon(
                        onPressed: () => _action(d, 'update'),
                        icon: const Icon(Icons.system_update_alt_rounded),
                        label: const Text('Update einspielen')),
                ]),
              ],
              if (fritzFull(context)) ...[
                const SectionHeader('Alles an der Box'),
                if (admin)
                  _ToolTile(
                    icon: Icons.open_in_browser_rounded,
                    title: 'Oberfläche der Box öffnen',
                    subtitle: 'Jede Einstellung wie in fritz.box – im Browser, über RIMPERIO',
                    onTap: () => openFritzWeb(context, widget.id),
                  ),
                _ToolTile(
                  icon: Icons.receipt_long_rounded,
                  title: 'Protokolle',
                  subtitle: admin ? 'Ereignisprotokoll und Anrufliste' : 'Ereignisprotokoll',
                  onTap: () => _push(FritzLogsPage(id: widget.id, name: '${d['name']}')),
                ),
                if (admin)
                  _ToolTile(
                    icon: Icons.tune_rounded,
                    title: 'Einstellungen',
                    subtitle: 'WLAN und Portfreigaben',
                    onTap: () => _push(FritzSettingsPage(id: widget.id, name: '${d['name']}', hosts: hosts)),
                  ),
                _ToolTile(
                  icon: Icons.backup_rounded,
                  title: 'Sicherung',
                  subtitle: 'Konfiguration der Box sichern',
                  onTap: () => _push(FritzBackupPage(id: widget.id, name: '${d['name']}')),
                ),
                if (admin && systemAccess(context))
                  _ToolTile(
                    icon: Icons.key_rounded,
                    title: 'Zugang',
                    subtitle: 'Kennwort, TOTP oder Vaultwarden-Eintrag zuordnen',
                    onTap: () => _push(SystemAccessPage(kind: 'fritzbox', id: widget.id, name: '${d['name']}')),
                  ),
                if (admin)
                  _ToolTile(
                    icon: Icons.apps_rounded,
                    title: 'Alle Funktionen',
                    subtitle: 'Jede TR-064-Aktion der Box',
                    onTap: () => _push(FritzFunctionsPage(id: widget.id, name: '${d['name']}')),
                  ),
              ],
              SectionHeader('Heimnetz · ${st['hosts_active'] ?? '–'} aktiv',
                  trailing: TextButton(
                      onPressed: () => setState(() => _allHosts = !_allHosts),
                      child: Text(_allHosts ? 'nur aktive' : 'alle'))),
              if (shown.isEmpty) Text('Keine Geräte.', style: TextStyle(color: cs.onSurfaceVariant)),
              for (final h in shown)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.circle, size: 10, color: h['active'] == true ? const Color(0xFF30A46C) : cs.outline),
                  title: Text('${(h['name'] ?? '').toString().isEmpty ? '–' : h['name']}'),
                  subtitle: Text('${h['ip'] ?? ''} · ${h['mac'] ?? ''}'),
                  trailing: admin && h['active'] != true && '${h['mac'] ?? ''}'.isNotEmpty
                      ? TextButton(onPressed: () => _wake(h), child: const Text('Aufwecken'))
                      : null,
                ),
            ]),
          );
        },
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _ToolTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          leading: Icon(icon, color: context.cs.primary),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      );
}
