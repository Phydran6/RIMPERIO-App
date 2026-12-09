// ---------------------------------------------------------------------------
// Datei:        lib/screens/system_access.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.09.00.30.00
//
// Beschreibung: Zugang eines Systems (FRITZ!Box, NAS) – ab Server 0.19.0,
//               Fähigkeit „system-access“:
//               * anzeigen, welcher Zugang benutzt wird (Benutzer, Passwort
//                 und TOTP vorhanden?, Vaultwarden oder lokal)
//               * einen vorhandenen Vaultwarden-Eintrag suchen und zuordnen –
//                 RIMPERIO liest ihn bei jedem Lauf, samt TOTP
//               * Benutzer, Passwort und TOTP-Schlüssel jederzeit ändern
//               Bei einer FRITZ!Box prüft der Server die Anmeldung vorher.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Kann der Server Zugänge ändern und Vaultwarden-Einträge zuordnen?
bool systemAccess(BuildContext context) => context.session.hasCapability('system-access');

String _s(Object? v) => v == null ? '' : '$v';

class SystemAccessPage extends StatefulWidget {
  /// `fritzbox` oder `nas`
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
  bool _busy = false;
  bool _dropTotp = false;
  bool _obscure = true;

  String get _path => '/api/vault/systems/${widget.kind}/${widget.id}';
  bool get _isBox => widget.kind == 'fritzbox';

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
      if (mounted) setState(() => _items = ((r['items'] as List?) ?? const []).cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _put(Map<String, Object?> body, String done) async {
    setState(() => _busy = true);
    try {
      final r = await context.session.api!.putJson(_path, body);
      if (!mounted) return true;
      showInfo(context, done + (r['tested'] == true ? ' Anmeldung an der Box geprüft.' : ''));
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
          'verwenden?${_isBox ? ' Die Anmeldung wird vorher an der Box geprüft.' : ''}',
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
        load: () => context.session.api!.getJson(_path),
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
                        title: Text(_s(secret?['name']).isEmpty ? 'Kein Zugang hinterlegt' : _s(secret?['name'])),
                        subtitle: Text(where),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Benutzer'),
                        trailing: Text(_s(d['username']).isEmpty ? '–' : _s(d['username'])),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Passwort'),
                        trailing: Text(readable ? (d['has_password'] == true ? 'hinterlegt' : 'fehlt') : '–'),
                      ),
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
                  'RIMPERIO liest den Zugang bei jedem Gebrauch – ein geändertes Passwort oder TOTP in Vaultwarden gilt beim '
                  'nächsten Lauf.${_isBox ? ' Verlangt die Box für die Sicherung eine zusätzliche Bestätigung (Fehler 866), '
                            'bestätigt RIMPERIO mit dem TOTP. Dafür an der Box unter System → FRITZ!Box-Benutzer → '
                            '${_s(d['username']).isEmpty ? 'Benutzer' : _s(d['username'])} → „Bestätigung per App (Einmalkennwort)“ '
                            'einen Authenticator einrichten und den Einrichtungsschlüssel hier oder im Vaultwarden-Eintrag als TOTP '
                            'hinterlegen.' : ''}',
                  style: muted,
                ),
                const SectionHeader('Vaultwarden-Eintrag zuordnen'),
                if (d['vault_active'] != true)
                  Text('Vaultwarden ist nicht angebunden (Weboberfläche: Integrationen → Vaultwarden).', style: muted)
                else ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _q,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _search(),
                          decoration: const InputDecoration(hintText: 'Suchen: Name, Benutzer, Adresse', isDense: true),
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
                  if (_items != null && _items!.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Keine passenden Anmelde-Einträge.', style: muted),
                    ),
                  for (final i in _items ?? const <Map<String, dynamic>>[])
                    ListTile(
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
                    ),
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
                    labelText: 'Benutzer',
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
                    labelText: 'Neues Passwort',
                    hintText: 'leer = unverändert',
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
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
                if (d['has_totp'] == true)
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
                  label: Text(_isBox ? 'Prüfen und speichern' : 'Speichern'),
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
