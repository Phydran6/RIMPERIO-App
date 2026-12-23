// ---------------------------------------------------------------------------
// Datei:        lib/screens/fritzbox_tools.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.30.00
//
// Beschreibung: FRITZ!Box – alles, was die Box kann (ab Server 0.16.0,
//               Fähigkeit „fritzbox-full“):
//               * Oberfläche der Box öffnen (komplette Weboberfläche im
//                 Browser des Handys, über RIMPERIO und die Sonde)
//               * Protokolle: Ereignisprotokoll mit Filtern, Anrufliste
//               * Einstellungen: WLAN (an/aus, Name, Schlüssel, Kanal,
//                 sichtbar), Portfreigaben (anlegen, an/aus, entfernen)
//               * Sicherung: jetzt sichern, Kennwort der Sicherung,
//                 Backup-Aufträge und Läufe; verlangt die Box eine
//                 Bestätigung (Fehler 866), führt ein Knopf zum Zugang (TOTP);
//                 Administratoren legen Aufträge direkt an – „Weiteres Ziel
//                 hinzufügen“ sichert die Box auf beliebig viele Orte (ab
//                 Server 0.48.0 im vorhandenen Auftrag, sonst je Ort einer)
//               * Alle Funktionen: jede TR-064-Aktion der Box, nach Themen
//                 sortiert, mit verständlichen Titeln und Feldern (ab Server
//                 0.63.0) und dem jetzigen Stand im Formular
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'backup_job_edit_page.dart';
import 'nas_page.dart' show fmtBytes;
import 'system_access.dart';

/// Kann der Server Oberfläche, Protokolle, Einstellungen, Sicherung, TR-064?
bool fritzFull(BuildContext context) => context.session.hasCapability('fritzbox-full');

/// Komplette Weboberfläche der Box im Browser des Handys. Der Server meldet
/// sich an und liefert eine Startadresse (60 s gültig, einmal einlösbar); die
/// Sitzung gilt danach nur in diesem Browser.
Future<void> openFritzWeb(BuildContext context, int id) async {
  final api = context.session.api!;
  try {
    final r = await api.postJson('/api/fritzbox/$id/web', {});
    final url = api.server.resolve('${r['url']}');
    // Custom Tab teilt Cookies und Service Worker mit dem Browser; geht das
    // nicht, der Browser selbst.
    final ok = await launchUrl(url, mode: LaunchMode.inAppBrowserView).catchError((_) => false) ||
        await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) showInfo(context, 'Kein Browser zum Öffnen gefunden.');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

String _str(Object? v) => v == null ? '' : '$v';

/// Ist ein Lauf an der zusätzlichen Bestätigung der Box gescheitert (866 bzw.
/// „an der Box nicht bestätigt“, Server ab 0.19.1)?
bool _needsConfirm(String error) => error.contains('866') || error.contains('nicht bestätigt');

// =============================================================================
// Protokolle: Ereignisprotokoll und Anrufliste
// =============================================================================
const fritzSources = {
  'fritzbox-sys': 'System',
  'fritzbox-net': 'Internet',
  'fritzbox-wlan': 'WLAN',
  'fritzbox-fon': 'Telefonie',
  'fritzbox-usb': 'USB',
  'fritzbox-auth': 'Anmeldung',
  'fritzbox-audit': 'Einstellungen',
  'fritzbox': 'sonstige',
};

class FritzLogsPage extends StatelessWidget {
  final int id;
  final String name;
  const FritzLogsPage({super.key, required this.id, required this.name});

  @override
  Widget build(BuildContext context) {
    final admin = context.session.isAdmin;
    return DefaultTabController(
      length: admin ? 2 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Protokolle · $name'),
          bottom: TabBar(tabs: [
            const Tab(text: 'Ereignisse'),
            if (admin) const Tab(text: 'Anrufliste'),
          ]),
        ),
        body: TabBarView(children: [
          _EventsTab(id: id),
          if (admin) _CallsTab(id: id),
        ]),
      ),
    );
  }
}

class _EventsTab extends StatefulWidget {
  final int id;
  const _EventsTab({required this.id});
  @override
  State<_EventsTab> createState() => _EventsTabState();
}

class _EventsTabState extends State<_EventsTab> {
  final _items = <Map<String, dynamic>>[];
  bool _more = false;
  bool _busy = false;
  Object? _error;
  String _level = '';
  String _source = '';
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    // context.session braucht den fertigen Baum – erst nach dem ersten Bild laden.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load({bool older = false}) async {
    setState(() => _busy = true);
    try {
      final r = await context.session.api!.getJson('/api/fritzbox/${widget.id}/logs', {
        'limit': 100,
        'level': _level,
        'source': _source,
        'q': _q.text.trim(),
        if (older && _items.isNotEmpty) 'before_id': _items.last['id'],
      });
      final got = ((r['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        if (!older) _items.clear();
        _items.addAll(got);
        _more = r['more'] == true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fetchNow() async {
    setState(() => _busy = true);
    try {
      final b = await context.session.api!.postJson('/api/fritzbox/${widget.id}/refresh?logs=true', {});
      final err = ((b['state'] as Map?)?['errors'] as Map?)?['logs'];
      if (mounted) showInfo(context, err != null ? '$err' : 'Protokoll von der Box geholt.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String>(
            value: _level,
            items: const [
              DropdownMenuItem(value: '', child: Text('alle Stufen')),
              DropdownMenuItem(value: 'emergency,alert,critical,error', child: Text('Fehler')),
              DropdownMenuItem(value: 'warning', child: Text('Warnungen')),
              DropdownMenuItem(value: 'notice', child: Text('Hinweise')),
              DropdownMenuItem(value: 'info', child: Text('Info')),
            ],
            onChanged: (v) {
              setState(() => _level = v ?? '');
              _load();
            },
          ),
          DropdownButton<String>(
            value: _source,
            items: [
              const DropdownMenuItem(value: '', child: Text('alle Bereiche')),
              for (final e in fritzSources.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) {
              setState(() => _source = v ?? '');
              _load();
            },
          ),
          if (context.session.isAdmin)
            TextButton.icon(
                onPressed: _busy ? null : _fetchNow,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Jetzt von der Box holen')),
        ]),
        TextField(
          controller: _q,
          decoration: InputDecoration(
              isDense: true,
              hintText: 'Suchen …',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _load())),
          onSubmitted: (_) => _load(),
        ),
        const SizedBox(height: 8),
        if (_error != null) Text('$_error', style: const TextStyle(color: Color(0xFFE5484D))),
        if (_items.isEmpty && !_busy)
          const EmptyState(icon: Icons.receipt_long_rounded, title: 'Keine Einträge'),
        if (_items.isEmpty && _busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        for (final e in _items)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Severity.icon(_str(e['level'])), color: severityColor(context, _str(e['level'])), size: 20),
            title: Text(_str(e['message'])),
            subtitle: Text([
              fullTime(_str(e['timestamp'])),
              fritzSources[e['source']] ?? _str(e['source']),
              if (e['event_id'] != null) 'ID ${e['event_id']}',
            ].join(' · '), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
          ),
        if (_more)
          TextButton(onPressed: _busy ? null : () => _load(older: true), child: const Text('Ältere laden')),
      ]),
    );
  }
}

const _callLabels = {'1': 'eingehend', '2': 'verpasst', '3': 'ausgehend', '10': 'abgewiesen'};

class _CallsTab extends StatefulWidget {
  final int id;
  const _CallsTab({required this.id});
  @override
  State<_CallsTab> createState() => _CallsTabState();
}

class _CallsTabState extends State<_CallsTab> {
  String _type = '';

  IconData _icon(String t) => switch (t) {
        '2' => Icons.phone_missed_rounded,
        '3' || '11' => Icons.call_made_rounded,
        '10' => Icons.phone_disabled_rounded,
        _ => Icons.call_received_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return AsyncView<List<Map<String, dynamic>>>(
      load: () async =>
          ((await context.session.api!.getRaw('/api/fritzbox/${widget.id}/calls', {'limit': 300})) as List)
              .cast<Map<String, dynamic>>(),
      builder: (context, calls, reload) {
        final shown = _type.isEmpty ? calls : calls.where((c) => c['type'] == _type).toList();
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.all(12), children: [
            Wrap(spacing: 6, children: [
              for (final e in {'': 'alle', ..._callLabels}.entries)
                ChoiceChip(
                    label: Text(e.value), selected: _type == e.key, onSelected: (_) => setState(() => _type = e.key)),
            ]),
            if (shown.isEmpty) const EmptyState(icon: Icons.phone_rounded, title: 'Keine Anrufe'),
            for (final c in shown)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_icon(_str(c['type'])),
                    color: c['type'] == '2' ? const Color(0xFFE5484D) : cs.onSurfaceVariant),
                title: Text(_str(c['name']).isNotEmpty ? _str(c['name']) : (_str(c['number']).isEmpty ? 'unbekannt' : _str(c['number']))),
                subtitle: Text([
                  fullTime(_str(c['timestamp'])),
                  _str(c['type_label']),
                  if (_str(c['name']).isNotEmpty && _str(c['number']).isNotEmpty) _str(c['number']),
                  if (_str(c['device']).isNotEmpty) _str(c['device']),
                ].join(' · '), style: const TextStyle(fontSize: 12)),
                trailing: Text(_str(c['duration']), style: const TextStyle(fontSize: 12)),
              ),
          ]),
        );
      },
    );
  }
}

// =============================================================================
// Einstellungen: WLAN und Portfreigaben
// =============================================================================
class FritzSettingsPage extends StatefulWidget {
  final int id;
  final String name;
  final List<Map> hosts;
  const FritzSettingsPage({super.key, required this.id, required this.name, this.hosts = const []});
  @override
  State<FritzSettingsPage> createState() => _FritzSettingsPageState();
}

class _FritzSettingsPageState extends State<FritzSettingsPage> {
  final _wlanKey = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();
  final _portKey = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  bool _keys = false;

  String _band(Map w) => switch ('${w['band']}') {
        '2400' => '2,4 GHz',
        '5000' => '5 GHz',
        '6000' => '6 GHz',
        _ => 'WLAN ${w['index']}',
      };

  Future<void> _editWlan(Map<String, dynamic> w) async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WlanSheet(w: w, title: '${_band(w)} · ${w['ssid']}'),
    );
    if (body == null || body.isEmpty || !mounted) return;
    final pw = body['passphrase'] as String?;
    if (pw != null && (pw.length < 8 || pw.length > 63)) {
      showInfo(context, 'Der Schlüssel braucht 8 bis 63 Zeichen.');
      return;
    }
    if (body['enabled'] == false &&
        !await confirmDialog(context, 'WLAN ausschalten?', 'Geräte in „${w['ssid']}“ verlieren die Verbindung.',
            action: 'Ausschalten', danger: true)) {
      return;
    }
    if (!mounted) return;
    try {
      final r = await context.session.api!.putJson('/api/fritzbox/${widget.id}/wlan/${w['index']}', body);
      if (mounted) showInfo(context, _str(r['message']));
      _wlanKey.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _sendPort(Map<String, dynamic> p) async {
    try {
      final r = await context.session.api!.postJson('/api/fritzbox/${widget.id}/ports', p);
      if (mounted) showInfo(context, _str(r['message']));
      _portKey.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _deletePort(Map p) async {
    final ok = await confirmDialog(context, 'Portfreigabe entfernen?',
        '${p['protocol']} ${p['external_port']} → ${p['internal_client']}:${p['internal_port']}',
        action: 'Entfernen', danger: true);
    if (!ok || !mounted) return;
    try {
      final r = await context.session.api!.postJson('/api/fritzbox/${widget.id}/ports/delete',
          {'external_port': p['external_port'], 'protocol': p['protocol'], 'remote_host': p['remote_host'] ?? ''});
      if (mounted) showInfo(context, _str(r['message']));
      _portKey.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _addPort() async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PortSheet(hosts: widget.hosts.where((h) => _str(h['ip']).isNotEmpty).toList()),
    );
    if (body != null && mounted) await _sendPort(body);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      appBar: AppBar(title: Text('Einstellungen · ${widget.name}'), actions: [
        IconButton(
            tooltip: 'Oberfläche der Box',
            icon: const Icon(Icons.open_in_browser_rounded),
            onPressed: () => openFritzWeb(context, widget.id)),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Text('Die häufigsten Einstellungen direkt. Jede andere Einstellung: Oberfläche der Box (oben rechts) '
            'oder „Alle Funktionen“.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
        SectionHeader('WLAN',
            trailing: TextButton(
                onPressed: () {
                  setState(() => _keys = !_keys);
                  _wlanKey.currentState?.reload();
                },
                child: Text(_keys ? 'Schlüssel verbergen' : 'Schlüssel anzeigen'))),
        AsyncView<List<Map<String, dynamic>>>(
          key: _wlanKey,
          load: () async => ((await context.session.api!
                  .getRaw('/api/fritzbox/${widget.id}/wlan', {if (_keys) 'keys': 'true'})) as List)
              .cast<Map<String, dynamic>>(),
          builder: (context, wlans, reload) => Column(children: [
            if (wlans.isEmpty) Text('Keine Funknetze gemeldet.', style: TextStyle(color: cs.onSurfaceVariant)),
            for (final w in wlans)
              Card(
                child: ListTile(
                  leading: Icon(w['enabled'] == true ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                      color: w['enabled'] == true ? const Color(0xFF30A46C) : cs.outline),
                  title: Text(_str(w['ssid']).isEmpty ? '–' : _str(w['ssid'])),
                  subtitle: Text([
                    _band(w),
                    w['enabled'] == true ? 'an' : 'aus',
                    if (w['channel'] != null) 'Kanal ${w['channel']}',
                    if (w['visible'] == false) 'versteckt',
                    if (_str(w['passphrase']).isNotEmpty) 'Schlüssel: ${w['passphrase']}',
                  ].join(' · ')),
                  trailing: const Icon(Icons.edit_rounded),
                  onTap: () => _editWlan(w),
                ),
              ),
          ]),
        ),
        SectionHeader('Portfreigaben',
            trailing: TextButton.icon(onPressed: _addPort, icon: const Icon(Icons.add_rounded), label: const Text('Neu'))),
        AsyncView<Map<String, dynamic>>(
          key: _portKey,
          load: () => context.session.api!.getJson('/api/fritzbox/${widget.id}/ports'),
          builder: (context, d, reload) {
            final items = ((d['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (items.isEmpty)
                Text('Keine Portfreigaben über TR-064 sichtbar.', style: TextStyle(color: cs.onSurfaceVariant)),
              for (final p in items)
                Card(
                  child: ListTile(
                    leading: Switch(
                      value: p['enabled'] == true,
                      onChanged: (v) => _sendPort({
                        'external_port': p['external_port'],
                        'protocol': p['protocol'],
                        'internal_client': p['internal_client'],
                        'internal_port': p['internal_port'],
                        'description': p['description'] ?? '',
                        'remote_host': p['remote_host'] ?? '',
                        'enabled': v,
                      }),
                    ),
                    title: Text(_str(p['description']).isEmpty ? '${p['protocol']} ${p['external_port']}' : _str(p['description'])),
                    subtitle: Text('${p['protocol']} ${p['external_port']} → ${p['internal_client']}:${p['internal_port']}'),
                    trailing: IconButton(
                        tooltip: 'Entfernen',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => _deletePort(p)),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Freigaben für die Box selbst (MyFRITZ!, Fernzugang) und IPv6 stehen in der Oberfläche der Box.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
              ),
            ]);
          },
        ),
      ]),
    );
  }
}

/// Formular für ein Funknetz; liefert nur die geänderten Felder zurück.
class _WlanSheet extends StatefulWidget {
  final Map<String, dynamic> w;
  final String title;
  const _WlanSheet({required this.w, required this.title});
  @override
  State<_WlanSheet> createState() => _WlanSheetState();
}

class _WlanSheetState extends State<_WlanSheet> {
  late final Map<String, dynamic> w = widget.w;
  late final _ssid = TextEditingController(text: _str(w['ssid']));
  late final _key = TextEditingController(text: _str(w['passphrase']));
  late bool _enabled = w['enabled'] == true;
  late bool? _visible = w['visible'] as bool?;
  late final int _oldChannel = (w['channel'] as num?)?.toInt() ?? 0;
  late int _channel = _oldChannel;

  @override
  void dispose() {
    _ssid.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final channels = ((w['possible_channels'] as List?) ?? const []).map((e) => int.tryParse('$e') ?? 0).toSet()
      ..add(0)
      ..add(_oldChannel);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('eingeschaltet'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v)),
          if (_visible != null)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Name sichtbar'),
                value: _visible!,
                onChanged: (v) => setState(() => _visible = v)),
          TextField(controller: _ssid, maxLength: 32, decoration: const InputDecoration(labelText: 'Name (SSID)')),
          TextField(
            controller: _key,
            maxLength: 63,
            decoration: InputDecoration(
                labelText: 'WLAN-Schlüssel',
                hintText: w.containsKey('passphrase') ? null : 'unverändert – neuen Schlüssel eingeben'),
          ),
          DropdownButtonFormField<int>(
            initialValue: _channel,
            decoration: const InputDecoration(labelText: 'Kanal'),
            items: [
              for (final c in (channels.toList()..sort()))
                DropdownMenuItem(value: c, child: Text(c == 0 ? 'automatisch' : '$c')),
            ],
            onChanged: (v) => setState(() => _channel = v ?? 0),
          ),
          const SizedBox(height: 8),
          Text('Hängt die Sonde selbst am WLAN, trennt ein Ausschalten oder ein neuer Schlüssel auch RIMPERIO von der Box.',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () {
                final b = <String, dynamic>{};
                final ssid = _ssid.text.trim();
                if (_enabled != (w['enabled'] == true)) b['enabled'] = _enabled;
                if (ssid != _str(w['ssid']) && ssid.isNotEmpty) b['ssid'] = ssid;
                if (_visible != null && _visible != w['visible']) b['visible'] = _visible;
                if (_channel != _oldChannel) b['channel'] = _channel;
                if (_key.text.isNotEmpty && _key.text != _str(w['passphrase'])) b['passphrase'] = _key.text;
                Navigator.pop(context, b);
              },
              child: const Text('Speichern'),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Formular für eine neue Portfreigabe.
class _PortSheet extends StatefulWidget {
  final List<Map> hosts;
  const _PortSheet({required this.hosts});
  @override
  State<_PortSheet> createState() => _PortSheetState();
}

class _PortSheetState extends State<_PortSheet> {
  final _desc = TextEditingController();
  final _ext = TextEditingController();
  final _ip = TextEditingController();
  final _intern = TextEditingController();
  String _proto = 'TCP';

  @override
  void dispose() {
    for (final c in [_desc, _ext, _ip, _intern]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Portfreigabe anlegen', style: Theme.of(context).textTheme.titleMedium),
          TextField(controller: _desc, maxLength: 64, decoration: const InputDecoration(labelText: 'Bezeichnung')),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'TCP', label: Text('TCP')), ButtonSegment(value: 'UDP', label: Text('UDP'))],
            selected: {_proto},
            onSelectionChanged: (v) => setState(() => _proto = v.first),
          ),
          TextField(
              controller: _ext, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port außen')),
          TextField(
              controller: _ip,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Gerät (IP im Heimnetz)', hintText: '192.168.178.20')),
          if (widget.hosts.isNotEmpty)
            Wrap(spacing: 6, children: [
              for (final h in widget.hosts.where((h) => h['active'] == true).take(12))
                ActionChip(
                    label: Text(_str(h['name']).isEmpty ? _str(h['ip']) : _str(h['name'])),
                    onPressed: () => setState(() => _ip.text = _str(h['ip']))),
            ]),
          TextField(
              controller: _intern,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Port innen', hintText: 'wie außen')),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () {
                final e = int.tryParse(_ext.text.trim());
                final i = int.tryParse(_intern.text.trim()) ?? e;
                if (e == null || _ip.text.trim().isEmpty) return;
                Navigator.pop(context, {
                  'external_port': e,
                  'protocol': _proto,
                  'internal_client': _ip.text.trim(),
                  'internal_port': i,
                  'description': _desc.text.trim(),
                  'enabled': true,
                });
              },
              child: const Text('Anlegen'),
            ),
          ]),
        ]),
      ),
    );
  }
}

// =============================================================================
// Sicherung
// =============================================================================
class FritzBackupPage extends StatefulWidget {
  final int id;
  final String name;
  const FritzBackupPage({super.key, required this.id, required this.name});
  @override
  State<FritzBackupPage> createState() => _FritzBackupPageState();
}

class _FritzBackupPageState extends State<FritzBackupPage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  String? _password;

  static const _status = {'done': 'erledigt', 'error': 'fehlgeschlagen', 'running': 'läuft', 'waiting': 'wartet'};

  Future<void> _showPassword() async {
    try {
      final r = await context.session.api!.getJson('/api/fritzbox/${widget.id}/export-password');
      if (mounted) setState(() => _password = _str(r['password']));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _run(Map j) async {
    try {
      await context.session.api!.postJson('/api/backups/jobs/${j['id']}/run', {});
      if (mounted) showInfo(context, 'Auftrag „${j['name']}“ gestartet.');
      await Future<void>.delayed(const Duration(seconds: 2));
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Weiteres Ziel (Kopie des ersten Auftrags) bzw. erster Auftrag aus der Vorlage.
  Future<void> _addTarget(List<Map<String, dynamic>> jobs) async {
    final made = jobs.isEmpty
        ? await BackupJobEditPage.createNew(context, BackupJobEditPage.fritzTemplate(widget.id, widget.name))
        : await BackupJobEditPage.copy(context, jobs.first);
    if (made) _key.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final admin = context.session.isAdmin;
    final editable = canEditBackupJobs(context);
    return Scaffold(
      appBar: AppBar(title: Text('Sicherung · ${widget.name}')),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: () => context.session.api!.getJson('/api/fritzbox/${widget.id}/backups'),
        builder: (context, d, reload) {
          final jobs = ((d['jobs'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final runs = ((d['runs'] as List?) ?? const []).cast<Map<String, dynamic>>();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              Text('Die Sicherung enthält alle Einstellungen der Box – dieselbe .export-Datei wie „System → Sicherung“. '
                  'Zugangsdaten darin sind mit dem Kennwort der Sicherung verschlüsselt; es liegt im Tresor.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              if (admin) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                    onPressed: _showPassword,
                    icon: const Icon(Icons.key_rounded),
                    label: const Text('Kennwort der Sicherung anzeigen')),
                if (_password != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: SelectableText(_password!, style: const TextStyle(fontFamily: 'monospace')),
                    trailing: IconButton(
                      tooltip: 'Kopieren',
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _password!));
                        showInfo(context, 'Kopiert.');
                      },
                    ),
                  ),
              ],
              const SectionHeader('Backup-Aufträge'),
              if (jobs.isEmpty)
                Text(
                    editable
                        ? 'Noch kein Auftrag. „Backup-Auftrag anlegen“ wählt Ort(e), Zeitplan und Aufbewahrung. '
                            'Er läuft auch automatisch vor jedem FRITZ!OS-Update aus RIMPERIO.'
                        : 'Noch kein Auftrag. Anlegen in der Weboberfläche: Backup → Aufträge → FRITZ!Box-Konfiguration '
                            '(Zeitplan, Ort, Aufbewahrung). Er läuft auch automatisch vor jedem FRITZ!OS-Update aus RIMPERIO.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              for (final j in jobs)
                Card(
                  child: ListTile(
                    leading: Icon(
                        j['last_status'] == 'done'
                            ? Icons.check_circle_rounded
                            : (j['last_status'] == 'error' ? Icons.error_rounded : Icons.schedule_rounded),
                        color: j['last_status'] == 'done'
                            ? const Color(0xFF30A46C)
                            : (j['last_status'] == 'error' ? const Color(0xFFE5484D) : cs.outline)),
                    title: Text(_str(j['name'])),
                    subtitle: Text('${BackupJobEditPage.targetNames(j, none: 'kein Ort')} · zuletzt ${relativeTime(j['last_ok_at'] as String?)}'),
                    trailing: admin
                        ? (j['running'] == true
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : TextButton(onPressed: () => _run(j), child: const Text('Jetzt')))
                        : null,
                    onTap: editable
                        ? () async {
                            if (await BackupJobEditPage.open(context, j)) _key.currentState?.reload();
                          }
                        : null,
                  ),
                ),
              if (editable) ...[
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  onPressed: () => _addTarget(jobs),
                  icon: Icon(jobs.isEmpty ? Icons.add_rounded : Icons.add_to_drive_rounded),
                  label: Text(jobs.isEmpty ? 'Backup-Auftrag anlegen' : 'Weiteres Ziel hinzufügen'),
                ),
                if (jobs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                        context.session.hasCapability('backup-multi-target')
                            ? 'Dieselbe Box zusätzlich auf weitere Orte sichern – im vorhandenen Auftrag ankreuzen.'
                            : 'Dieselbe Box zusätzlich auf weitere Orte sichern – je Ort ein Auftrag.',
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ),
              ],
              if (admin && systemAccess(context) && runs.isNotEmpty && _needsConfirm(_str(runs.first['error']))) ...[
                const SizedBox(height: 8),
                Text('Die Box verlangt für die Sicherung eine zusätzliche Bestätigung. Ohne Tastendruck bestätigt RIMPERIO '
                    'selbst, sobald im Zugang der Box ein TOTP-Schlüssel hinterlegt ist – oder ein Vaultwarden-Eintrag mit '
                    'TOTP zugeordnet.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                const SizedBox(height: 6),
                FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SystemAccessPage(kind: 'fritzbox', id: widget.id, name: widget.name))),
                    icon: const Icon(Icons.key_rounded),
                    label: const Text('Zugang mit TOTP einrichten')),
              ],
              if (runs.isNotEmpty) const SectionHeader('Letzte Läufe'),
              for (final r in runs)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${fullTime(r['started_at'] as String?)} · ${_status[r['status']] ?? r['status']}'),
                  subtitle: r['status'] == 'running' && _str((r['detail'] as Map?)?['confirm']).isNotEmpty
                      ? Text(_str((r['detail'] as Map)['confirm']),
                          style: const TextStyle(color: RimTheme.gold, fontWeight: FontWeight.w600))
                      : Text(_str(r['error']).isNotEmpty
                          ? _str(r['error'])
                          : '${fmtBytes(r['size_bytes'])} · FRITZ!OS ${(r['detail'] as Map?)?['firmware'] ?? '–'}'),
                ),
              const SectionHeader('Wiederherstellen'),
              Text('Datei in der Weboberfläche herunterladen (Backup → Läufe), dann Oberfläche der Box öffnen → '
                  'System → Sicherung → Wiederherstellen, Kennwort der Sicherung eingeben. Die Box verlangt dabei meist '
                  'eine Bestätigung direkt am Gerät.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              if (admin)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                      onPressed: () => openFritzWeb(context, widget.id),
                      icon: const Icon(Icons.open_in_browser_rounded),
                      label: const Text('Oberfläche der Box öffnen')),
                ),
            ]),
          );
        },
      ),
    );
  }
}

// =============================================================================
// Alle Funktionen (TR-064)
//
// Titel, Erklärungen und Feldnamen kommen vom Server (Fähigkeit
// „fritzbox-labels“, ab 0.63.0). Ein älterer Server liefert nur die
// technischen Namen – dann stehen die da, mit Hinweis aufs Server-Update.
// =============================================================================
const _changeColor = Color(0xFFF5A524);
const _dangerColor = Color(0xFFE5484D);

/// Erster nicht leerer Text aus [m], sonst [fallback].
String _text(Map<String, dynamic> m, String key, [String fallback = '']) {
  final v = _str(m[key]);
  return v.isNotEmpty ? v : fallback;
}

List<Map<String, dynamic>> _maps(Object? v) => ((v as List?) ?? const []).cast<Map<String, dynamic>>();

String _actionTitle(Map<String, dynamic> a) => _text(a, 'title', _str(a['name']));
String _argLabel(Map<String, dynamic> a) => _text(a, 'label', _str(a['name']));

IconData _groupIcon(String group) => switch (group) {
      'internet' => Icons.public_rounded,
      'wlan' => Icons.wifi_rounded,
      'home' => Icons.devices_rounded,
      'phone' => Icons.call_rounded,
      'smart' => Icons.lightbulb_outline_rounded,
      'storage' => Icons.folder_outlined,
      'remote' => Icons.vpn_lock_rounded,
      'system' => Icons.router_rounded,
      _ => Icons.build_outlined,
    };

class FritzFunctionsPage extends StatefulWidget {
  final int id;
  final String name;
  const FritzFunctionsPage({super.key, required this.id, required this.name});
  @override
  State<FritzFunctionsPage> createState() => _FritzFunctionsPageState();
}

class _FritzFunctionsPageState extends State<FritzFunctionsPage> {
  final _key = GlobalKey<AsyncViewState<List<Map<String, dynamic>>>>();
  String _q = '';
  String _mode = 'all';
  bool _fresh = false;

  /// Gesucht wird in Titel, Erklärung, Feldnamen und im technischen Namen;
  /// jedes Wort muss vorkommen.
  List<Map<String, dynamic>> _filter(List<Map<String, dynamic>> services) {
    final words = _q.trim().toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final out = <Map<String, dynamic>>[];
    for (final s in services) {
      final base = [for (final k in const ['group_title', 'title', 'desc', 'name']) _str(s[k])].join(' ');
      final actions = _maps(s['actions']).where((a) {
        if (_mode != 'all' && (a['readonly'] == true) != (_mode == 'read')) return false;
        final text = '$base ${_str(a['title'])} ${_str(a['hint'])} ${_str(a['name'])} '
                '${_maps(a['in']).map(_argLabel).join(' ')}'
            .toLowerCase();
        return words.every(text.contains);
      }).toList();
      if (actions.isNotEmpty) out.add({...s, 'actions': actions});
    }
    return out;
  }

  Widget _service(BuildContext context, Map<String, dynamic> s, bool searching) {
    final cs = context.cs;
    final actions = _maps(s['actions']);
    final read = actions.where((a) => a['readonly'] == true).toList();
    final write = actions.where((a) => a['readonly'] != true).toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        // Beim Suchen aufgeklappt – der Schlüssel wechselt, sonst bliebe der alte Zustand.
        key: PageStorageKey('${s['service']}${searching ? '?' : ''}'),
        shape: const Border(),
        initiallyExpanded: searching,
        leading: Icon(_groupIcon(_str(s['group'])), color: cs.primary),
        title: Text(_text(s, 'title', _str(s['name'])), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(_text(s, 'desc', '${actions.length} Funktionen'), style: const TextStyle(fontSize: 13)),
        children: [
          for (final (label, part) in [('Ansehen', read), ('Ändern', write)])
            if (part.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(label,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                ),
              ),
              for (final a in part)
                ListTile(
                  leading: Icon(a['readonly'] == true ? Icons.visibility_outlined : Icons.edit_outlined,
                      size: 20, color: a['readonly'] == true ? cs.onSurfaceVariant : _changeColor),
                  title: Text(_actionTitle(a), style: const TextStyle(fontSize: 15)),
                  subtitle: _str(a['hint']).isEmpty ? null : Text(_str(a['hint']), style: const TextStyle(fontSize: 13)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => FritzActionPage(id: widget.id, name: widget.name, service: s, action: a))),
                ),
            ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      appBar: AppBar(title: Text('Alle Funktionen · ${widget.name}'), actions: [
        IconButton(
            tooltip: 'Neu von der Box holen',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              _fresh = true;
              _key.currentState?.reload();
            }),
      ]),
      body: AsyncView<List<Map<String, dynamic>>>(
        key: _key,
        load: () async {
          final fresh = _fresh;
          _fresh = false;
          return ((await context.session.api!
                  .getRaw('/api/fritzbox/${widget.id}/tr064', {if (fresh) 'fresh': 'true'})) as List)
              .cast<Map<String, dynamic>>();
        },
        builder: (context, services, reload) {
          final searching = _q.trim().isNotEmpty;
          final shown = _filter(services);
          String? group;
          return ListView(padding: const EdgeInsets.all(12), children: [
            TextField(
              decoration: const InputDecoration(
                  isDense: true, hintText: 'Suchen, z. B. WLAN-Schlüssel', prefixIcon: Icon(Icons.search_rounded)),
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'all', label: Text('Alle')),
                ButtonSegment(value: 'read', label: Text('Ansehen')),
                ButtonSegment(value: 'write', label: Text('Ändern')),
              ],
              selected: {_mode},
              onSelectionChanged: (v) => setState(() => _mode = v.first),
            ),
            const SizedBox(height: 12),
            Text(
                context.session.hasCapability('fritzbox-labels')
                    ? 'Ansehen ändert nichts. Ändern fragt vorher nach und steht im Systemtagebuch.'
                    : 'Dieser RIMPERIO-Server liefert nur die technischen Namen. Verständliche Titel und '
                        'Erklärungen gibt es ab Server 0.63.0 – bitte Server aktualisieren.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text('Nichts gefunden.', textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            for (final s in shown) ...[
              if (_str(s['group_title']).isNotEmpty && group != (group = _str(s['group_title'])))
                SectionHeader(_str(s['group_title'])),
              _service(context, s, searching),
            ],
          ]);
        },
      ),
    );
  }
}

class FritzActionPage extends StatefulWidget {
  final int id;
  final String name;
  final Map<String, dynamic> service;
  final Map<String, dynamic> action;
  const FritzActionPage(
      {super.key, required this.id, required this.name, required this.service, required this.action});
  @override
  State<FritzActionPage> createState() => _FritzActionPageState();
}

class _FritzActionPageState extends State<FritzActionPage> {
  late final List<Map<String, dynamic>> _args = _maps(widget.action['in']);
  late final Map<String, TextEditingController> _ctrl = {
    for (final a in _args)
      if (_options(a) == null) _str(a['name']): TextEditingController(text: _str(a['default'])),
  };

  /// Auswahlfelder; null = noch nichts gewählt.
  late final Map<String, String?> _choice = {
    for (final a in _args)
      if (_options(a) != null) _str(a['name']): _str(a['default']).isEmpty ? null : _str(a['default']),
  };
  final _visible = <String>{};
  Map<String, dynamic>? _result;
  List<Map<String, dynamic>> _rows = const [];
  bool _busy = false;
  bool _filling = false;
  bool _filled = false;
  Object? _error;
  Object? _fillError;

  bool get _readonly => widget.action['readonly'] == true;
  Map<String, dynamic>? get _prefill => (widget.action['prefill'] as Map?)?.cast<String, dynamic>();
  List<String> get _needs => ((_prefill?['needs'] as List?) ?? const []).cast<String>();

  /// Auswahl eines Feldes: Wert → Text. null = freie Eingabe.
  static Map<String, String>? _options(Map<String, dynamic> a) {
    final labelled = _maps(a['options']);
    if (labelled.isNotEmpty) return {for (final o in labelled) _str(o['value']): _str(o['label'])};
    final allowed = (a['allowed'] as List?) ?? const [];
    if (allowed.isNotEmpty) return {for (final v in allowed) '$v': '$v'};
    if (a['type'] == 'boolean') return const {'1': 'Ja', '0': 'Nein'};
    return null;
  }

  bool get _complete => _choice.values.every((v) => v != null);
  String _value(String name) => _ctrl[name]?.text ?? _choice[name] ?? '';

  @override
  void initState() {
    super.initState();
    for (final n in _needs) {
      _ctrl[n]?.addListener(_changed);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_readonly && _args.isEmpty) {
        _run();
      } else if (_prefill != null && _needs.isEmpty) {
        _fill();
      }
    });
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<Map<String, dynamic>> _post(String action, Map<String, String> args, {bool confirm = false}) async =>
      await context.session.api!.postJson('/api/fritzbox/${widget.id}/tr064', {
        'service': widget.service['service'],
        'action': action,
        'args': args,
        'confirm': confirm,
      });

  /// Den jetzigen Stand der Box in die Felder holen.
  Future<void> _fill() async {
    setState(() {
      _filling = true;
      _filled = false;
      _fillError = null;
    });
    try {
      final r = await _post(_str(_prefill!['action']), {for (final n in _needs) n: _value(n)});
      if (!mounted) return;
      final got = {
        for (final e in ((r['result'] as Map?) ?? const {}).entries) '${e.key}'.toLowerCase(): _str(e.value),
      };
      for (final n in ((_prefill!['fields'] as List?) ?? const []).cast<String>()) {
        var v = got[n.toLowerCase()];
        // Verdecktes Kennwort (****) nicht zurückschreiben.
        if (v == null || RegExp(r'^\*+$').hasMatch(v)) continue;
        final arg = _args.firstWhere((a) => a['name'] == n);
        if (arg['type'] == 'boolean') v = v == '1' || v.toLowerCase() == 'true' ? '1' : '0';
        if (_choice.containsKey(n)) {
          _choice[n] = v.isEmpty && !_options(arg)!.containsKey('') ? null : v;
        } else {
          _ctrl[n]?.text = v;
        }
      }
      _filled = true;
    } catch (e) {
      _fillError = e;
    } finally {
      if (mounted) setState(() => _filling = false);
    }
  }

  Future<void> _run() async {
    if (!_readonly) {
      final warn = _text(widget.action, 'warn', 'Das ändert etwas an der Box.');
      if (!await confirmDialog(context, '${_actionTitle(widget.action)}?', '$warn\n\nBox: „${widget.name}“',
          action: 'Ausführen', danger: true)) {
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final r = await _post(_str(widget.action['name']), {for (final a in _args) _str(a['name']): _value(_str(a['name']))},
          confirm: !_readonly);
      if (mounted) {
        setState(() {
          _result = (r['result'] as Map?)?.cast<String, dynamic>() ?? {};
          _rows = r['rows'] is List
              ? _maps(r['rows'])
              : [for (final e in _result!.entries) {'label': e.key, 'text': _str(e.value)}];
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(BuildContext context, Map<String, dynamic> a) {
    final name = _str(a['name']);
    final unit = _str(a['unit']);
    final secret = a['secret'] == true;
    final label = '${_argLabel(a)}${unit.isEmpty ? '' : ' ($unit)'}';
    final hint = _str(a['hint']);
    final options = _options(a);
    if (options != null) {
      final now = _choice[name];
      // Zwei kurze Möglichkeiten (Ein/Aus) nebeneinander: der Stand ist auf einen Blick zu sehen.
      if (a['type'] == 'boolean') {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (hint.isNotEmpty) Text(hint, style: TextStyle(fontSize: 13, color: context.cs.onSurfaceVariant)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            emptySelectionAllowed: now == null,
            segments: [for (final e in options.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {?now},
            onSelectionChanged: _filling ? null : (v) => setState(() => _choice[name] = v.firstOrNull),
          ),
        ]);
      }
      return DropdownButtonFormField<String>(
        // Neuer Schlüssel nach dem Vorausfüllen, sonst behält das Feld den alten Wert.
        key: ValueKey('$name/$now'),
        initialValue: now,
        isExpanded: true,
        hint: const Text('Bitte wählen'),
        decoration: InputDecoration(labelText: label, helperText: hint.isEmpty ? null : hint, helperMaxLines: 3),
        items: [
          // Meldet die Box einen Wert, den sie selbst nicht als erlaubt nennt, bleibt er wählbar.
          for (final e in {...options, if (now != null && !options.containsKey(now)) now: now}.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: _filling ? null : (v) => setState(() => _choice[name] = v),
      );
    }
    final shown = _visible.contains(name);
    return TextField(
      controller: _ctrl[name],
      enabled: !_filling,
      obscureText: secret && !shown,
      enableSuggestions: !secret,
      autocorrect: false,
      keyboardType: RegExp(r'^(ui|i)\d$').hasMatch(_str(a['type'])) ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint.isEmpty ? null : hint,
        helperMaxLines: 3,
        suffixIcon: secret
            ? IconButton(
                tooltip: shown ? 'Verbergen' : 'Anzeigen',
                icon: Icon(shown ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                onPressed: () => setState(() => shown ? _visible.remove(name) : _visible.add(name)))
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final muted = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);
    final hint = _str(widget.action['hint']);
    final warn = _str(widget.action['warn']);
    return Scaffold(
      appBar: AppBar(title: Text(_text(widget.service, 'title', _str(widget.service['name'])))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(_actionTitle(widget.action), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Pill(_readonly ? 'nur ansehen' : 'ändert etwas', color: _readonly ? cs.onSurfaceVariant : _changeColor),
        ),
        if (hint.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(hint)),
        if (warn.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, size: 20, color: _changeColor),
              const SizedBox(width: 8),
              Expanded(child: Text(warn)),
            ]),
          ),
        const SizedBox(height: 16),
        if (_filling)
          Text('Lese den jetzigen Stand von der Box …', style: muted)
        else if (_fillError != null)
          Text('Der jetzige Stand ließ sich nicht lesen – bitte alle Felder selbst ausfüllen. ($_fillError)',
              style: const TextStyle(color: _dangerColor, fontSize: 13))
        else if (_filled)
          Text('Die Felder zeigen den jetzigen Stand der Box.', style: muted),
        if (_filling || _filled || _fillError != null) const SizedBox(height: 12),
        for (final a in _args) Padding(padding: const EdgeInsets.only(bottom: 16), child: _field(context, a)),
        if (_needs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              onPressed: _filling || _busy || _needs.any((n) => _value(n).trim().isEmpty) ? null : _fill,
              icon: const Icon(Icons.download_rounded),
              label: const Text('Jetzigen Stand laden'),
            ),
          ),
        FilledButton.icon(
          style: _readonly ? null : FilledButton.styleFrom(backgroundColor: _dangerColor),
          onPressed: _busy || _filling || !_complete ? null : _run,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(_readonly ? Icons.visibility_rounded : Icons.check_rounded),
          label: Text(_readonly ? (_result == null ? 'Ansehen' : 'Neu lesen') : 'Ausführen'),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('$_error', style: const TextStyle(color: _dangerColor)),
          ),
        if (_result != null) ...[
          const SizedBox(height: 16),
          if (!_readonly)
            const Text('Erledigt.', style: TextStyle(fontWeight: FontWeight.w600))
          else if (_rows.isEmpty)
            Text('Die Box hat dazu nichts gemeldet.', style: muted),
          for (final r in _rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_str(r['label']), style: muted),
                SelectableText(_str(r['text']), style: const TextStyle(fontSize: 15)),
              ]),
            ),
        ],
        const SizedBox(height: 16),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          title: Text('Technische Angaben', style: muted),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText('${widget.service['service']}#${widget.action['name']}', style: muted),
            for (final a in _args) SelectableText('${a['name']} (${a['type']}) – ${_argLabel(a)}', style: muted),
          ],
        ),
      ]),
    );
  }
}
