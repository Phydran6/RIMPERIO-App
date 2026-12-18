// ---------------------------------------------------------------------------
// Datei:        lib/screens/system_access.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.18.12.00.00
//
// Beschreibung: Zugang eines Systems (FRITZ!Box, NAS, Proxmox, VMware) – ab
//               Server 0.21.0, Fähigkeit „system-access“ (Proxmox ab Server
//               0.37.0, „system-access-pve“; VMware ab 0.39.0,
//               „hypervisors-vmware“):
//               * anzeigen, welcher Zugang benutzt wird (Benutzer, Passwort
//                 und TOTP vorhanden?, Vaultwarden oder lokal) – live aus
//                 Vaultwarden gelesen, RIMPERIO hat nur die Referenz
//               * Vorschlag des passenden Vaultwarden-Eintrags (Server 0.22.0:
//                 …/suggest) zum Bestätigen – jeder andere bleibt wählbar
//               * einen vorhandenen Vaultwarden-Eintrag suchen und zuordnen –
//                 RIMPERIO liest ihn bei jedem Lauf, samt TOTP; ohne Suchwort
//                 alle Einträge, nicht lesbare werden gezählt
//               * Benutzer, Passwort und TOTP-Schlüssel jederzeit ändern
//               Bei FRITZ!Box, Proxmox und VMware prüft der Server die
//               Anmeldung vorher. Proxmox: Benutzer mit „!“ = API-Token, das
//               Passwort ist sein Geheimnis; kein TOTP.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Kann der Server Zugänge ändern und Vaultwarden-Einträge zuordnen?
bool systemAccess(BuildContext context) => context.session.hasCapability('system-access');

/// Liegt der Proxmox-Login im Tresor und lässt er sich hier ändern? (Server 0.37.0)
bool systemAccessPve(BuildContext context) => context.session.hasCapability('system-access-pve');

String _s(Object? v) => v == null ? '' : '$v';

class SystemAccessPage extends StatefulWidget {
  /// `fritzbox`, `nas` oder `pve`
  final String kind;
  final int id;
  final String name;
  const SystemAccessPage({super.key, required this.kind, required this.id, required this.name});
  @override
  State<SystemAccessPage> createState() => _SystemAccessPageState();
}

class _SystemAccessPageState extends State<SystemAccessPage> {
  final _key = GlobalKey<AsyncViewState<Map<String, dynamic>>>();
  final _q = TextEditingController();
  final _user = TextEditingController();
  final _pw = TextEditingController();
  final _totp = TextEditingController();
  List<Map<String, dynamic>>? _items;
  String _searchNote = '';
  bool _busy = false;
  bool _dropTotp = false;
  bool _obscure = true;

  String get _path => '/api/vault/systems/${widget.kind}/${widget.id}';
  bool get _isBox => widget.kind == 'fritzbox';
  bool get _isPve => widget.kind == 'pve';
  bool get _isVmw => widget.kind == 'vmware';

  /// Proxmox und VMware kennen kein TOTP.
  bool get _noTotp => _isPve || _isVmw;

  /// Prüft der Server die Anmeldung vor dem Speichern?
  bool get _tests => _isBox || _isPve || _isVmw;
  String get _testedAt => _isPve ? 'an Proxmox' : (_isVmw ? 'an VMware' : 'an der Box');

  @override
  void dispose() {
    _q.dispose();
    _user.dispose();
    _pw.dispose();
    _totp.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _busy = true);
    try {
      final r = await context.session.api!.getJson('/api/vault/items', {'q': _q.text.trim()});
      if (mounted) {
        setState(() {
          _items = ((r['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
          final total = r['total'];
          _searchNote = [
            if (total is num) '${_items!.length} von $total Anmelde-Einträgen',
            _s(r['message']),
          ].where((x) => x.isNotEmpty).join(' – ');
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Zustand des Zugangs – und (ab Server 0.22.0) der Vorschlag des passenden Eintrags.
  Future<Map<String, dynamic>> _load() async {
    final api = context.session.api!;
    final d = Map<String, dynamic>.of(await api.getJson(_path));
    if (d['vault_active'] == true) {
      try {
        d['_suggest'] = await api.getJson('$_path/suggest');
      } catch (_) {
        // älterer Server oder Vaultwarden gerade nicht erreichbar – die Suche bleibt
      }
    }
    return d;
  }

  Widget _tile(Map<String, dynamic> i, String linkedId) {
    final cs = context.cs;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        i['has_totp'] == true ? Icons.verified_user_rounded : Icons.person_rounded,
        color: i['has_totp'] == true ? const Color(0xFF30A46C) : cs.outline,
      ),
      title: Text(_s(i['name'])),
      subtitle: Text(
        [
          _s(i['username']),
          _s(i['organization']).isNotEmpty ? _s(i['organization']) : _s(i['folder']),
          if (i['has_totp'] == true) 'TOTP',
        ].where((x) => x.isNotEmpty).join(' · '),
      ),
      trailing: _s(i['id']) == linkedId
          ? const Chip(label: Text('benutzt'))
          : TextButton(onPressed: _busy ? null : () => _link(i), child: const Text('Zuordnen')),
    );
  }

  List<Widget> _suggestion(Map<String, dynamic> d, String linkedId, TextStyle muted) {
    final sg = d['_suggest'];
    if (sg is! Map) return const [];
    final best = sg['best'] is Map ? Map<String, dynamic>.from(sg['best'] as Map) : null;
    final others = ((sg['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((i) => best == null || i['id'] != best['id'])
        .take(3)
        .toList();
    if (best == null && others.isEmpty) return const [];
    final isCurrent = best != null && _s(best['id']) == linkedId;
    final why = best == null ? '' : ((best['why'] as List?) ?? const []).join(', ');
    return [
      if (best != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isCurrent ? 'Zugeordnet ist der passende Eintrag' : 'Vorschlag aus Vaultwarden',
                  style: TextStyle(color: context.cs.primary, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(_s(best['name']), style: const TextStyle(fontSize: 16)),
                Text(
                  [
                    _s(best['username']).isEmpty ? 'ohne Benutzer' : 'Benutzer ${_s(best['username'])}',
                    if (best['has_totp'] == true) 'mit TOTP' else if (_isBox) 'ohne TOTP',
                    if (why.isNotEmpty) why,
                  ].join(' · '),
                  style: muted,
                ),
                if (!isCurrent) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _link(best),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Übernehmen'),
                  ),
                  const SizedBox(height: 4),
                  Text('… oder unten einen anderen Eintrag wählen.', style: muted),
                ],
              ],
            ),
          ),
        ),
      if (others.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(best == null ? 'Passende Einträge' : 'Weitere passende Einträge', style: muted),
        ),
        for (final i in others) _tile(i, linkedId),
      ],
    ];
  }

  Future<bool> _put(Map<String, Object?> body, String done) async {
    setState(() => _busy = true);
    try {
      final r = await context.session.api!.putJson(_path, body);
      if (!mounted) return true;
      showInfo(context, done + (r['tested'] == true ? ' Anmeldung $_testedAt geprüft.' : ''));
      _key.currentState?.reload();
      return true;
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _link(Map<String, dynamic> i) async {
    final ok = await confirmDialog(
      context,
      'Eintrag zuordnen?',
      '„${_s(i['name'])}“ (${_s(i['username']).isEmpty ? 'ohne Benutzer' : _s(i['username'])}) für „${widget.name}“ '
          'verwenden?${_tests ? ' Die Anmeldung wird vorher $_testedAt geprüft.' : ''}',
      action: 'Zuordnen',
    );
    if (!ok || !mounted) return;
    await _put({'cipher_id': i['id'], 'test': true}, '„${_s(i['name'])}“ zugeordnet.');
  }

  Future<void> _save() async {
    final body = <String, Object?>{'test': true};
    if (_user.text.trim().isNotEmpty) body['username'] = _user.text.trim();
    if (_pw.text.isNotEmpty) body['password'] = _pw.text;
    if (_dropTotp) {
      body['totp'] = '';
    } else if (_totp.text.trim().isNotEmpty) {
      body['totp'] = _totp.text.trim();
    }
    if (body.length == 1) {
      showInfo(context, 'Nichts zu ändern.');
      return;
    }
    if (await _put(body, 'Zugang gespeichert.') && mounted) {
      setState(() {
        _user.clear();
        _pw.clear();
        _totp.clear();
        _dropTotp = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final muted = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);
    return Scaffold(
      appBar: AppBar(title: Text('Zugang · ${widget.name}')),
      body: AsyncView<Map<String, dynamic>>(
        key: _key,
        load: _load,
        builder: (context, d, reload) {
          final secret = d['secret'] as Map?;
          final linkedId = secret?['backend'] == 'vaultwarden' ? _s(secret?['external_id']) : '';
          final where = secret == null
              ? '–'
              : (secret['backend'] == 'vaultwarden'
                    ? (secret['linked'] == true ? 'Vaultwarden · zugeordnet' : 'Vaultwarden')
                    : 'lokal verschlüsselt');
          final readable = d['readable'] == true;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.key_rounded),
                        title: Text(
                          _s(d['entry_name']).isNotEmpty
                              ? _s(d['entry_name'])
                              : (_s(secret?['name']).isEmpty ? 'Kein Zugang hinterlegt' : _s(secret?['name'])),
                        ),
                        subtitle: Text(where),
                      ),
                      ListTile(
                        dense: true,
                        title: Text(_isPve ? 'Token-ID / Benutzer' : 'Benutzer'),
                        trailing: Text(_s(d['username']).isEmpty ? '–' : _s(d['username'])),
                      ),
                      ListTile(
                        dense: true,
                        title: Text(_isPve ? 'Geheimnis' : 'Passwort'),
                        trailing: Text(readable ? (d['has_password'] == true ? 'hinterlegt' : 'fehlt') : '–'),
                      ),
                      if (!_noTotp)
                        ListTile(
                          dense: true,
                          title: const Text('TOTP (Einmalkennwort)'),
                          trailing: Text(readable ? (d['has_totp'] == true ? 'hinterlegt' : 'keins') : '–'),
                        ),
                    ],
                  ),
                ),
                if (_s(d['message']).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(_s(d['message']), style: const TextStyle(color: Color(0xFFE5484D), fontSize: 13)),
                  ),
                Text(
                  '${secret?['backend'] == 'vaultwarden' ? 'In RIMPERIO liegt nur eine verschlüsselte Referenz auf den '
                            'Vaultwarden-Eintrag. ' : ''}'
                  'RIMPERIO liest den Zugang bei jedem Gebrauch live – ein geändertes Passwort oder TOTP in Vaultwarden gilt '
                  'sofort.${_isBox ? ' Verlangt die Box für die Sicherung eine zusätzliche Bestätigung (Fehler 866), '
                            'bestätigt RIMPERIO mit dem TOTP. Dafür an der Box unter System → FRITZ!Box-Benutzer → '
                            '${_s(d['username']).isEmpty ? 'Benutzer' : _s(d['username'])} → „Bestätigung per App (Einmalkennwort)“ '
                            'einen Authenticator einrichten und den Einrichtungsschlüssel hier oder im Vaultwarden-Eintrag als TOTP '
                            'hinterlegen.' : ''}'
                  '${_isPve ? ' Benutzer mit „!“ (z. B. root@pam!rimperio) ist ein API-Token, das Passwort des Eintrags '
                            'sein Geheimnis; sonst meldet sich RIMPERIO mit benutzer@realm und Passwort an.' : ''}',
                  style: muted,
                ),
                const SectionHeader('Vaultwarden-Eintrag zuordnen'),
                if (d['vault_active'] != true)
                  Text('Vaultwarden ist nicht angebunden (Weboberfläche: Integrationen → Vaultwarden).', style: muted)
                else ...[
                  ..._suggestion(d, linkedId, muted),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _q,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _search(),
                          decoration: const InputDecoration(
                            hintText: 'Suchen: Name, Benutzer, Adresse',
                            helperText: 'leer = alle Einträge',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Suchen',
                        onPressed: _busy ? null : _search,
                        icon: const Icon(Icons.search_rounded),
                      ),
                    ],
                  ),
                  if (_searchNote.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_searchNote, style: muted),
                    ),
                  if (_items != null && _items!.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Keine passenden Anmelde-Einträge.', style: muted),
                    ),
                  for (final i in _items ?? const <Map<String, dynamic>>[]) _tile(i, linkedId),
                  const SizedBox(height: 4),
                  Text(
                    'Der Eintrag bleibt dein Eintrag: RIMPERIO benennt ihn nicht um und löscht ihn nie.',
                    style: muted,
                  ),
                ],
                const SectionHeader('Zugang ändern'),
                TextField(
                  controller: _user,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: _isPve ? 'Token-ID oder Benutzer' : 'Benutzer',
                    hintText: _s(d['username']).isEmpty ? 'unverändert' : _s(d['username']),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _pw,
                  obscureText: _obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: _isPve ? 'Neues Token-Geheimnis / Passwort' : 'Neues Passwort',
                    hintText: 'leer = unverändert',
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                if (!_noTotp) const SizedBox(height: 8),
                if (!_noTotp)
                  TextField(
                    controller: _totp,
                    enabled: !_dropTotp,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'TOTP-Schlüssel (Einrichtungsschlüssel oder otpauth://)',
                      hintText: d['has_totp'] == true ? 'hinterlegt – leer = unverändert' : 'z. B. JBSW Y3DP EHPK 3PXP',
                    ),
                  ),
                if (d['has_totp'] == true && !_noTotp)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _dropTotp,
                    onChanged: (v) => setState(() => _dropTotp = v == true),
                    title: const Text('TOTP entfernen'),
                  ),
                if (secret?['linked'] == true)
                  Text('Änderungen werden in den zugeordneten Vaultwarden-Eintrag geschrieben.', style: muted),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_rounded),
                  label: Text(_tests ? 'Prüfen und speichern' : 'Speichern'),
                ),
                const SizedBox(height: 24),
              ],
            ),
          );
        },
      ),
    );
  }
}
