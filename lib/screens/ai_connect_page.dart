// ---------------------------------------------------------------------------
// Datei:        lib/screens/ai_connect_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.21.10.00.00
//
// Beschreibung: Mehr → KI verbinden (nur Admin, Server-Fähigkeit "ai-connect").
//               Übersicht: was ist verbunden, testen, trennen, für Benutzer
//               freigeben. Darunter die Wege nach Art – eigene KI im Netz
//               (Open WebUI, Ollama, OpenAI-kompatibel), KI-Dienst (Claude-Abo
//               Pro/Max ohne API-Guthaben per Token aus „claude setup-token“,
//               Claude über die Anthropic Console, ChatGPT, Gemini über Google AI
//               Studio, OpenRouter) und Workflow (n8n). Ein Tipp
//               öffnet den Assistenten für genau diesen Weg: Adresse, Schlüssel
//               (mit Knopf zur Schlüssel-Seite im Browser), Modelle laden und
//               wählen (lange Listen wie bei OpenRouter mit Suche und „Nur
//               kostenlose“, Hinweis wenn ein Modell Guthaben braucht),
//               verbinden und gleich testen.
//               Claude-Abo ab Server 0.49.0 (Fähigkeit "ai-claude-login") ohne
//               Kommandozeile: „Mit Claude-Konto anmelden“ öffnet die Anmeldeseite,
//               den Code von Claude einfügen, fertig (POST /api/ai/claude-login/
//               start|finish). Übersicht zeigt Token gültig bis / noch N Tage und
//               die Auslastung des Abos, bei erreichtem Limit bis wann.
//               Mehrere KIs ab Server 0.51.0 (Fähigkeit "ai-connections"):
//               „Weitere KIs (Ausweichen)“ – z. B. Ollama, die einspringt, wenn
//               das Claude-Limit erreicht ist. Hinzufügen mit demselben
//               Assistenten (POST/PUT/DELETE /api/ai/connections), an/aus als
//               Ausweich (PUT /api/ai/routing), testen je KI (?connection=).
//               Welche KI je Bereich fragt, legt die Weboberfläche fest.
//               Server: GET/PUT /api/ai/config, POST /api/ai/models, POST /api/ai/test.
//               Was die Wege können, liefert der Server (Katalog) – neue Wege
//               erscheinen ohne App-Update unter „Weitere“.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../ui/scope.dart';
import '../ui/widgets.dart';

/// Kurzer Name und Symbol je Weg; unbekannte Wege nehmen den Namen vom Server.
const _short = <String, String>{
  'openwebui': 'Open WebUI',
  'ollama': 'Ollama',
  'openai_compatible': 'OpenAI-kompatibel',
  'claude_code': 'Claude-Abo (Pro/Max)',
  'anthropic': 'Claude (API)',
  'openai': 'ChatGPT',
  'gemini': 'Gemini',
  'openrouter': 'OpenRouter',
  'n8n_local': 'n8n auf diesem Server',
  'n8n_external': 'n8n extern',
};

const _subtitle = <String, String>{
  'openwebui': 'Deine Open-WebUI-Instanz – Modell aus der Liste wählen',
  'ollama': 'Direkt an Ollama im eigenen Netz, ohne Schlüssel',
  'openai_compatible': 'LM Studio, vLLM, LiteLLM, LocalAI …',
  'claude_code': 'Wie in der Claude-App – ohne API-Guthaben, zählt gegen das Abo-Limit',
  'anthropic': 'API-Schlüssel aus der Anthropic Console – braucht Guthaben',
  'openai': 'Schlüssel auf der OpenAI-Plattform erstellen und einfügen',
  'gemini': 'Schlüssel in Google AI Studio erstellen und einfügen',
  'openrouter': 'Ein Schlüssel für Claude, GPT, Gemini, Llama, Mistral …',
  'n8n_local': 'Workflow im n8n-Container neben RIMPERIO',
  'n8n_external': 'Webhook eines n8n außerhalb dieses Servers',
};

const _groups = <(String, List<String>)>[
  ('Eigene KI im Netz', ['openwebui', 'ollama', 'openai_compatible']),
  ('KI-Dienst im Internet', ['claude_code', 'anthropic', 'openai', 'gemini', 'openrouter']),
  ('Workflow', ['n8n_local', 'n8n_external']),
];

IconData _icon(String id) => switch (id) {
      'openwebui' => Icons.forum_outlined,
      'ollama' => Icons.memory_rounded,
      'openai_compatible' => Icons.hub_outlined,
      'claude_code' => Icons.workspace_premium_outlined,
      'anthropic' => Icons.auto_awesome_rounded,
      'openai' => Icons.chat_bubble_outline_rounded,
      'gemini' => Icons.diamond_outlined,
      'openrouter' => Icons.alt_route_rounded,
      'n8n_local' || 'n8n_external' => Icons.account_tree_outlined,
      _ => Icons.psychology_outlined,
    };

/// Das Theme macht Knöpfe volle Breite; in Zeilen und neben Text kompakt.
final _compact = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(0, 44)));

String _name(Map<String, dynamic> p) => _short[p['id']] ?? '${p['label'] ?? p['id']}';

Future<void> _openUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  var ok = false;
  try {
    ok = uri != null && uri.hasScheme && await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) showInfo(context, 'Konnte $url nicht öffnen.');
}

/// Probelauf auf dem Server und Ergebnis als Dialog. true = Verbindung steht.
Future<bool> _runTest(BuildContext context, {String? connection}) async {
  final api = context.session.api!;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [
        CircularProgressIndicator(),
        SizedBox(width: 20),
        Expanded(child: Text('Frage die KI mit einer Beispielzeile …')),
      ]),
    ),
  );
  Map<String, dynamic>? res;
  Object? err;
  try {
    final query = connection == null ? '' : '?connection=${Uri.encodeQueryComponent(connection)}';
    res = await api.postJson('/api/ai/test$query', const {}, timeout: const Duration(seconds: 150));
  } catch (e) {
    err = e;
  }
  if (!context.mounted) return false;
  Navigator.of(context, rootNavigator: true).pop();
  final ok = res?['ok'] == true;
  final text = err != null
      ? (err is ApiException ? err.message : '$err')
      : ok
          ? 'Antwort${res?['model'] != null ? ' von ${res!['model']}' : ''}:\n\n${res?['answer'] ?? ''}'
          : '${res?['message'] ?? 'Keine Antwort.'}';
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
          size: 36, color: ok ? const Color(0xFF30A46C) : const Color(0xFFE5484D)),
      title: Text(ok ? 'Verbindung steht' : 'Test fehlgeschlagen'),
      content: SingleChildScrollView(child: SelectableText(text)),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
  return ok;
}

// =============================================================================
// Übersicht
// =============================================================================
class AiConnectPage extends StatefulWidget {
  const AiConnectPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiConnectPage()));

  @override
  State<AiConnectPage> createState() => _AiConnectPageState();
}

class _AiConnectPageState extends State<AiConnectPage> {
  final _view = GlobalKey<AsyncViewState<Map<String, dynamic>>>();

  Future<void> _reload() async => _view.currentState?.reload();

  Future<void> _put(Map<String, Object?> body, String done) async {
    try {
      await context.session.api!.putJson('/api/ai/config', body);
      if (mounted) showInfo(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _reload();
  }

  Future<void> _disconnect() async {
    final ok = await confirmDialog(context, 'KI trennen?',
        'Analyse-Chat, Log-Auswertung und KI-Einschätzung der Updates sind danach aus. '
            'Ein gespeicherter Schlüssel wird gelöscht.',
        action: 'Trennen', danger: true);
    if (ok) await _put({'provider': 'off', 'clear_api_key': true}, 'KI getrennt.');
  }

  Future<void> _wizard(Map<String, dynamic> provider, Map<String, dynamic> config,
      {String? connectionId, List<String> fallback = const []}) async {
    final changed =
        await AiProviderWizard.open(context, provider, config, connectionId: connectionId, fallback: fallback);
    if (changed == true) await _reload();
  }

  /// Weitere KI: Weg wählen, dann derselbe Assistent.
  Future<void> _addExtra(List<Map<String, dynamic>> providers, Map<String, dynamic> config) async {
    final hasClaude = config['provider'] == 'claude_code' ||
        ((config['connections'] as List?) ?? const []).any((c) => c is Map && c['provider'] == 'claude_code');
    final choice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(
            title: Text('Weitere KI hinzufügen'),
            subtitle: Text('Springt ein, wenn die Haupt-KI nicht antwortet – z. B. Ollama, wenn das '
                'Claude-Limit erreicht ist.'),
          ),
          for (final p in providers)
            if (!(hasClaude && p['id'] == 'claude_code'))
              ListTile(
                leading: Icon(_icon('${p['id']}')),
                title: Text(_name(p)),
                subtitle: Text(_subtitle[p['id']] ?? '${p['hint'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, p),
              ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    await _wizard(choice, const {}, connectionId: '', fallback: _fallback(config));
  }

  static List<String> _fallback(Map<String, dynamic> config) =>
      ((config['fallback'] as List?) ?? const []).map((e) => '$e').toList();

  Future<void> _setFallback(List<String> ids, String done) async {
    try {
      await context.session.api!.putJson('/api/ai/routing', {'fallback': ids});
      if (mounted) showInfo(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _reload();
  }

  Future<void> _removeExtra(Map<String, dynamic> conn) async {
    final ok = await confirmDialog(context, '„${conn['name']}“ entfernen?',
        'Bereiche, die diese KI nutzen, fragen danach wieder die Haupt-KI. Ein gespeicherter Schlüssel wird gelöscht.',
        action: 'Entfernen', danger: true);
    if (!ok || !mounted) return;
    try {
      await context.session.api!.delete('/api/ai/connections/${conn['id']}');
      if (mounted) showInfo(context, 'KI entfernt.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _reload();
  }

  List<Widget> _extras(Map<String, dynamic> config, List<Map<String, dynamic>> providers,
      Map<String, Map<String, dynamic>> byId) {
    final cs = context.cs;
    final extras = [
      for (final c in (config['connections'] as List? ?? const []))
        if (c is Map) Map<String, dynamic>.from(c)
    ];
    final fallback = _fallback(config);
    return [
      const SectionHeader('Weitere KIs (Ausweichen)'),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text(
          'Antwortet die Haupt-KI nicht – Claude-Limit erreicht, Dienst nicht erreichbar –, fragt RIMPERIO '
          'diese KIs der Reihe nach. Welche KI je Bereich (Chat, Logs, Updates …) fragt, legst du in der '
          'Weboberfläche unter KI-Auswertung fest.',
          style: TextStyle(color: cs.outline),
        ),
      ),
      for (final c in extras)
        ListTile(
          leading: Icon(_icon('${c['provider']}'), color: fallback.contains(c['id']) ? cs.primary : null),
          title: Text('${c['name'] ?? _short[c['provider']] ?? c['provider']}'),
          subtitle: Text([
            _short[c['provider']] ?? '${c['provider_label'] ?? c['provider']}',
            if ('${c['model'] ?? ''}'.isNotEmpty) '${c['model']}',
            fallback.contains(c['id']) ? 'Ausweich ${fallback.indexOf('${c['id']}') + 1}' : 'kein Ausweich',
          ].join(' · ')),
          trailing: PopupMenuButton<String>(
            onSelected: (v) {
              final id = '${c['id']}';
              switch (v) {
                case 'test':
                  _runTest(context, connection: id);
                case 'edit':
                  final p = byId['${c['provider']}'];
                  if (p != null) _wizard(p, c, connectionId: id, fallback: fallback);
                case 'fallback':
                  fallback.contains(id)
                      ? _setFallback([...fallback]..remove(id), 'Springt nicht mehr ein.')
                      : _setFallback([...fallback, id], 'Springt ein, wenn die KI davor nicht antwortet.');
                case 'remove':
                  _removeExtra(c);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'test', child: Text('Testen')),
              const PopupMenuItem(value: 'edit', child: Text('Ändern')),
              PopupMenuItem(
                  value: 'fallback', child: Text(fallback.contains(c['id']) ? 'Nicht mehr ausweichen' : 'Als Ausweich nutzen')),
              const PopupMenuItem(value: 'remove', child: Text('Entfernen')),
            ],
          ),
        ),
      ListTile(
        leading: const Icon(Icons.add_circle_outline_rounded),
        title: const Text('Weitere KI hinzufügen'),
        subtitle: const Text('z. B. Ollama als Ausweich für das Claude-Abo'),
        onTap: () => _addExtra(providers, config),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('KI verbinden')),
      body: AsyncView<Map<String, dynamic>>(
        key: _view,
        load: () => context.session.api!.getJson('/api/ai/config'),
        builder: (context, data, reload) {
          final config = Map<String, dynamic>.from(data['config'] as Map? ?? const {});
          final providers = [
            for (final p in (data['providers'] as List? ?? const []))
              if (p is Map && p['id'] != 'off') Map<String, dynamic>.from(p)
          ];
          final byId = {for (final p in providers) p['id'] as String: p};
          final known = _groups.expand((g) => g.$2).toSet();
          final current = '${config['provider'] ?? 'off'}';

          Widget tile(Map<String, dynamic> p) {
            final active = p['id'] == current;
            return ListTile(
              leading: Icon(_icon('${p['id']}'), color: active ? context.cs.primary : null),
              title: Text(_name(p)),
              subtitle: Text(_subtitle[p['id']] ?? '${p['hint'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: active
                  ? Icon(Icons.check_circle_rounded, color: context.cs.primary)
                  : const Icon(Icons.chevron_right),
              onTap: () => _wizard(p, config),
            );
          }

          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                _StatusCard(
                  config: config,
                  provider: byId[current],
                  onTest: () => _runTest(context),
                  onEdit: byId[current] == null ? null : () => _wizard(byId[current]!, config),
                  onDisconnect: _disconnect,
                ),
                if (context.session.hasCapability('ai-connections')) ..._extras(config, providers, byId),
                if (current != 'off')
                  SwitchListTile(
                    secondary: const Icon(Icons.group_outlined),
                    title: const Text('Auch für Benutzer freigeben'),
                    subtitle: const Text('Sonst können nur Administratoren Logs an die KI geben'),
                    value: config['enabled_for_users'] == true,
                    onChanged: (v) => _put({'enabled_for_users': v},
                        v ? 'Für alle Benutzer freigegeben.' : 'Nur noch für Administratoren.'),
                  ),
                for (final g in _groups)
                  if (g.$2.any(byId.containsKey)) ...[
                    SectionHeader(g.$1),
                    for (final id in g.$2)
                      if (byId[id] != null) tile(byId[id]!),
                  ],
                if (providers.any((p) => !known.contains(p['id']))) ...[
                  const SectionHeader('Weitere'),
                  for (final p in providers)
                    if (!known.contains(p['id'])) tile(p),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final Map<String, dynamic> config;
  final Map<String, dynamic>? provider;
  final VoidCallback onTest;
  final VoidCallback? onEdit;
  final VoidCallback onDisconnect;
  const _StatusCard(
      {required this.config, required this.provider, required this.onTest, required this.onEdit, required this.onDisconnect});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final on = provider != null;
    final model = '${config['model'] ?? ''}';
    final url = '${config['webhook_url'] ?? ''}';
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(on ? _icon('${provider!['id']}') : Icons.power_off_outlined,
                size: 32, color: on ? cs.primary : cs.outline),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(on ? 'Verbunden: ${_name(provider!)}' : 'Keine KI verbunden',
                    style: Theme.of(context).textTheme.titleMedium),
                if (on && model.isNotEmpty) Text('Modell: $model'),
                if (on && url.isNotEmpty)
                  Text(url, style: TextStyle(color: cs.outline), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (on && provider!['local'] == true)
                  Text('Logdaten bleiben im eigenen Netz', style: TextStyle(color: cs.outline)),
              ]),
            ),
          ]),
          if (on && config['claude'] is Map) ...[
            const SizedBox(height: 12),
            ClaudeAboStatus(info: (config['claude'] as Map).cast<String, dynamic>(), onRenew: onEdit),
          ],
          const SizedBox(height: 8),
          Text(
            on
                ? 'Die KI beantwortet den Analyse-Chat, erklärt Logzeilen und schätzt Updates ein.'
                : 'Unten einen Weg wählen – der Assistent führt durch Adresse, Schlüssel und Modell.',
            style: TextStyle(color: cs.outline),
          ),
          if (on) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                  style: _compact,
                  onPressed: onTest, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Testen')),
              if (onEdit != null)
                OutlinedButton.icon(
                    style: _compact,
                    onPressed: onEdit, icon: const Icon(Icons.tune_rounded), label: const Text('Ändern')),
              TextButton.icon(
                  onPressed: onDisconnect, icon: const Icon(Icons.link_off_rounded), label: const Text('Trennen')),
            ]),
          ],
        ]),
      ),
    );
  }
}

// =============================================================================
// Assistent je Weg
// =============================================================================

/// Was der Assistent je Weg zusätzlich erklärt. Fehlt ein Eintrag, reicht der
/// Hinweis des Servers.
class _Guide {
  final String? url;     // zur Adresse
  final String? key;     // zum Schlüssel
  final String? keyButton;
  final String? models;  // wenn die Liste leer bleibt
  final String? webhook;
  const _Guide({this.url, this.key, this.keyButton, this.models, this.webhook});
}

const _guides = <String, _Guide>{
  'claude_code': _Guide(
    key: '1. Auf einem Rechner (PC/Mac) Claude Code installieren, falls noch nicht da – im Terminal:\n'
        '  curl -fsSL https://claude.ai/install.sh | bash\n'
        '  (Windows PowerShell: irm https://claude.ai/install.ps1 | iex)\n'
        '2. Im Terminal „claude setup-token“ ausführen und im Browser mit dem Claude-Konto anmelden, '
        'das das Abo (Pro oder Max) hat.\n'
        '3. Das angezeigte Token (sk-ant-oat…) kopieren und hier einfügen. Es gilt ein Jahr.\n'
        'RIMPERIO startet damit das offizielle Claude Code im Server – ohne Werkzeuge, nur Text. Jede '
        'Anfrage zählt gegen die Limits deines Abos, wie eine Nachricht in der Claude-App. Nur für dein '
        'eigenes Abo und deine eigene Nutzung – für andere (z. B. Kunden) einen API-Schlüssel nehmen.',
    keyButton: 'Anleitung öffnen',
  ),
  'anthropic': _Guide(
    key: '1. Anthropic Console öffnen und anmelden (eigenes Konto – ein Claude-Abo auf claude.ai '
        'gilt hier nicht; dafür den Weg „Claude-Abo“ nehmen).\n'
        '2. Unter „Billing“ Guthaben aufladen – ohne Guthaben lehnt die API ab.\n'
        '3. „API Keys“ → „Create Key“, Name z. B. RIMPERIO, den Schlüssel (sk-ant-…) kopieren '
        'und hier einfügen.',
    keyButton: 'Anthropic Console öffnen',
  ),
  'openai': _Guide(
    key: '1. OpenAI-Plattform öffnen und anmelden (ein ChatGPT-Plus-Abo gilt hier nicht).\n'
        '2. Unter „Billing“ Guthaben aufladen.\n'
        '3. „API keys“ → „Create new secret key“, den Schlüssel (sk-…) kopieren und hier einfügen.',
    keyButton: 'OpenAI-Plattform öffnen',
  ),
  'gemini': _Guide(
    key: '1. Google AI Studio öffnen und mit einem Google-Konto anmelden.\n'
        '2. „API-Schlüssel erstellen“ (Get API key), ein Projekt wählen und den Schlüssel (meist AIza…) '
        'kopieren und hier einfügen.\n'
        'Die kostenlose Stufe geht ohne Abrechnung, mit Ratenlimit – dort darf Google die Eingaben, also '
        'die Logzeilen, aber zur Verbesserung seiner Produkte nutzen. Für vertrauliche Logs im Projekt die '
        'Abrechnung aktivieren; dann nicht mehr.',
    keyButton: 'Google AI Studio öffnen',
    models: 'Die Modellliste kam nicht – den Namen von Hand eintragen, z. B. gemini-helium.',
  ),
  'openrouter': _Guide(
    key: '1. openrouter.ai öffnen und anmelden.\n'
        '2. „Keys“ → „Create Key“, Name z. B. RIMPERIO, den Schlüssel (sk-or-…) kopieren und hier '
        'einfügen.\n'
        'Kostenlos geht es ohne Guthaben: Modell „openrouter/free“ (Vorgabe) oder eines mit „:free“ – mit '
        'Tageslimit, und die Anbieter dürfen die Eingaben teils zum Training nutzen. Alle anderen Modelle '
        'brauchen Guthaben (unter „Credits“ aufladen).\n'
        'Die Logzeilen gehen an OpenRouter und an den Anbieter des Modells. Unter „Settings → Privacy“ '
        'lässt sich festlegen, dass sie nicht gespeichert oder zum Training genutzt werden.',
    keyButton: 'OpenRouter öffnen',
    models: 'Die Modellliste kam nicht – den Namen als „anbieter/modell“ eintragen, z. B. '
        'google/gemma-4-31b-it:free, oder bei „openrouter/free“ bleiben.',
  ),
  'openwebui': _Guide(
    url: 'Die Adresse, unter der du Open WebUI im Browser öffnest. Sie muss vom RIMPERIO-Server '
        'aus erreichbar sein.',
    keyButton: 'Open WebUI öffnen',
    models: 'Keine Modelle? In Open WebUI unter Admin-Bereich → Einstellungen → Verbindungen '
        'prüfen, ob Ollama bzw. ein Anbieter eingetragen ist.',
  ),
  'ollama': _Guide(
    url: 'Ollama hört von Haus aus nur auf dem eigenen Rechner. Dort einmal\n'
        '  sudo systemctl edit ollama\n'
        'und unter [Service] Environment="OLLAMA_HOST=0.0.0.0" eintragen, dann\n'
        '  sudo systemctl restart ollama\n'
        'Unter Windows/macOS die Umgebungsvariable OLLAMA_HOST=0.0.0.0 setzen und Ollama neu starten.',
    models: 'Noch kein Modell? Auf dem Ollama-Rechner z. B. „ollama pull llama3.2“ ausführen '
        'und dann neu laden.',
  ),
  'openai_compatible': _Guide(
    url: 'LM Studio: Developer → „Start Server“ und „Serve on Local Network“ einschalten '
        '(Port 1234). vLLM, LiteLLM, LocalAI: die Basis-Adresse des Servers.',
  ),
  'n8n_local': _Guide(
    webhook: '1. n8n als Zusatzdienst installieren (Weboberfläche → RIMPERIO-Server → Zusatzdienste).\n'
        '2. In n8n einen Workflow mit einem „Webhook“-Knoten (POST, Pfad „rimperio“) anlegen; am Ende '
        'ein „Respond to Webhook“-Knoten mit der Antwort der KI.\n'
        '3. Workflow aktivieren. Die Adresse unten passt dann schon.',
  ),
  'n8n_external': _Guide(
    webhook: 'Im Webhook-Knoten die „Production URL“ kopieren (nicht die Test-URL) und den Workflow '
        'aktivieren. Zur Absicherung im Knoten „Header Auth“ wählen und denselben Header unten '
        'eintragen.',
  ),
};

class AiProviderWizard extends StatefulWidget {
  final Map<String, dynamic> provider;

  /// Haupt-KI: die Einstellung; weitere KI: die Verbindung (gleiche Felder).
  final Map<String, dynamic> config;

  /// null = Haupt-KI, '' = neue weitere KI, sonst die id der weiteren KI (ab Server 0.51.0).
  final String? connectionId;

  /// Allgemeine Ausweich-Reihenfolge – eine neue weitere KI kommt ans Ende.
  final List<String> fallback;
  const AiProviderWizard(
      {super.key, required this.provider, required this.config, this.connectionId, this.fallback = const []});

  /// true, wenn etwas gespeichert wurde.
  static Future<bool?> open(BuildContext context, Map<String, dynamic> provider, Map<String, dynamic> config,
          {String? connectionId, List<String> fallback = const []}) =>
      Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => AiProviderWizard(
              provider: provider, config: config, connectionId: connectionId, fallback: fallback)));

  @override
  State<AiProviderWizard> createState() => _AiProviderWizardState();
}

class _AiProviderWizardState extends State<AiProviderWizard> {
  late final String _id = '${widget.provider['id']}';
  late final bool _same = widget.config['provider'] == _id;
  late final _Guide _guide = _guides[_id] ?? const _Guide();

  late final _url = TextEditingController(
      text: _same ? '${widget.config['webhook_url'] ?? ''}' : '${widget.provider['default_url'] ?? ''}');
  final _key = TextEditingController();
  final _filter = TextEditingController();
  late final _model = TextEditingController(
      text: _same && '${widget.config['model'] ?? ''}'.isNotEmpty
          ? '${widget.config['model']}'
          : '${widget.provider['default_model'] ?? ''}');
  late final _header = TextEditingController(text: _same ? '${widget.config['webhook_header'] ?? ''}' : '');
  late final _label = TextEditingController(text: '${widget.config['name'] ?? ''}');
  bool get _extra => widget.connectionId != null;
  late bool _verifyTls = _same ? widget.config['verify_tls'] != false : true;

  bool _showKey = false;
  bool _loadingModels = false;
  // Claude-Abo per Assistent
  final _code = TextEditingController();
  String? _loginId;
  String? _loginUrl;
  bool _loginBusy = false;
  bool _allModels = false;
  bool? _freeOnly; // null: an, solange ein kostenloses Modell gewählt ist
  bool _saving = false;
  List<Map<String, dynamic>>? _models;
  String? _modelsError;

  bool get _needsUrl => widget.provider['needs_url'] == true;
  bool get _needsKey => widget.provider['needs_key'] == true;
  bool get _keyOptional => widget.provider['key_optional'] == true;
  bool get _hasKey => _needsKey || _keyOptional;
  bool get _keySaved => _same && widget.config['api_key_set'] == true;
  bool get _isWebhook => _id.startsWith('n8n');
  bool get _hasModels => !_isWebhook;
  // Die Modellliste von OpenRouter ist öffentlich - laden geht auch ohne Schlüssel.
  // Beim Claude-Abo kennt der Server die Kurznamen selbst (sonnet, opus, haiku).
  bool get _modelsNeedKey => _needsKey && _id != 'openrouter' && _id != 'claude_code';
  // Claude-Abo: anmelden per Assistent, wenn der Server es kann (ab 0.49.0).
  bool get _useLogin => _id == 'claude_code' && context.session.hasCapability('ai-claude-login');

  /// Ab so vielen Modellen gibt es eine Suche (OpenRouter: mehrere hundert).
  static const _manyModels = 24;

  /// Der Server kennzeichnet kostenlose Modelle (OpenRouter: `free`).
  bool get _hasFreeInfo => _models?.any((m) => m['free'] == true) ?? false;

  static bool _isFreeId(String id) => id == 'openrouter/free' || id.endsWith(':free');

  bool get _onlyFree => _hasFreeInfo && (_freeOnly ?? _isFreeId(_model.text.trim()));

  /// Das gewählte Modell steht in der Liste und kostet Guthaben.
  bool get _selectedIsPaid {
    if (!_hasFreeInfo) return false;
    final id = _model.text.trim();
    final m = _models!.where((m) => m['id'] == id).firstOrNull;
    return m != null && m['free'] != true;
  }

  /// Modelle, die zu Suche und Filter passen (ohne beides: alle).
  List<Map<String, dynamic>> get _matches {
    final all = _models ?? const <Map<String, dynamic>>[];
    final q = _filter.text.trim().toLowerCase();
    final onlyFree = _onlyFree;
    return all
        .where((m) => !onlyFree || m['free'] == true)
        .where((m) => q.isEmpty || '${m['id']} ${m['label'] ?? ''}'.toLowerCase().contains(q))
        .toList();
  }

  int get _matchCount => _matches.length;

  List<Map<String, dynamic>> get _shownModels =>
      _allModels ? _matches : _matches.take(_manyModels).toList();

  @override
  void initState() {
    super.initState();
    // Schon eingerichtet: die Liste gleich zeigen.
    if (_same && _hasModels) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadModels(quiet: true);
      });
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _filter.dispose();
    _model.dispose();
    _header.dispose();
    _label.dispose();
    _code.dispose();
    if (_loginId != null) {
      // Angefangene Anmeldung nicht auf dem Server stehen lassen.
      _loginApi?.postJson('/api/ai/claude-login/cancel', {'login_id': _loginId}).ignore();
    }
    super.dispose();
  }

  Api? _loginApi;

  /// Schritt 1: Claude Code auf dem Server startet die Anmeldung, die App öffnet die Seite.
  Future<void> _startLogin() async {
    setState(() => _loginBusy = true);
    _loginApi = context.session.api;
    try {
      final r = await _loginApi!
          .postJson('/api/ai/claude-login/start', const {}, timeout: const Duration(seconds: 90));
      if (!mounted) return;
      setState(() {
        _loginId = '${r['login_id']}';
        _loginUrl = '${r['url']}';
        _loginBusy = false;
        _code.clear();
      });
      // Nicht abwarten: der Browser kommt nach vorn, die App wartet auf den Code.
      unawaited(_openUrl(context, _loginUrl!));
    } catch (e) {
      if (mounted) {
        setState(() => _loginBusy = false);
        showError(context, e);
      }
    }
  }

  Future<void> _pasteCode() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim() ?? '';
    if (t.isEmpty) {
      if (mounted) showInfo(context, 'Die Zwischenablage ist leer.');
      return;
    }
    setState(() => _code.text = t);
  }

  /// Schritt 2: Code an den Server, der speichert das Token und testet.
  Future<void> _finishLogin() async {
    final code = _code.text.trim();
    if (code.isEmpty) {
      showInfo(context, 'Bitte den Code von der Claude-Seite einfügen.');
      return;
    }
    setState(() => _loginBusy = true);
    Map<String, dynamic>? r;
    try {
      r = await context.session.api!.postJson('/api/ai/claude-login/finish', {
        'login_id': _loginId,
        'code': code,
        if (_model.text.trim().isNotEmpty) 'model': _model.text.trim(),
        // Weitere KI: die Haupt-KI nicht ersetzen.
        if (_extra) 'as_extra': true,
      }, timeout: const Duration(seconds: 200));
    } catch (e) {
      if (mounted) {
        // Ein falscher Code beendet die Anmeldung - neu starten.
        setState(() {
          _loginBusy = false;
          _loginId = null;
          _loginUrl = null;
        });
        showError(context, e);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _loginBusy = false;
      _loginId = null;
    });
    final test = (r['test'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ok = test['ok'] == true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 36, color: ok ? const Color(0xFF30A46C) : const Color(0xFFE5484D)),
        title: Text(ok ? 'Angemeldet' : 'Token gespeichert, Test fehlgeschlagen'),
        content: SingleChildScrollView(
            child: SelectableText(ok
                ? 'RIMPERIO nutzt jetzt dein Claude-Abo. Das Token gilt ein Jahr – RIMPERIO erinnert '
                    'rechtzeitig vor dem Ablauf.'
                : '${test['message'] ?? 'Keine Antwort.'}')),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  Widget _loginStep(ColorScheme cs) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Ohne Kommandozeile: RIMPERIO öffnet die Anmeldeseite von Claude. Mit dem Konto anmelden, '
          'das dein Pro- oder Max-Abo hat, „Autorisieren“ tippen und den Code, den Claude danach zeigt, '
          'hier einfügen.'),
      const SizedBox(height: 12),
      if (_loginId == null)
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _loginBusy ? null : _startLogin,
            icon: _loginBusy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.login_rounded),
            label: Text(_keySaved ? 'Neu anmelden (Token erneuern)' : 'Mit Claude-Konto anmelden'),
          ),
        )
      else ...[
        OutlinedButton.icon(
          style: _compact,
          onPressed: () => _openUrl(context, _loginUrl!),
          icon: const Icon(Icons.open_in_new_rounded),
          label: const Text('Anmeldeseite erneut öffnen'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _code,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Code von Claude',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: 'Einfügen',
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: _pasteCode,
            ),
          ),
          onSubmitted: (_) => _finishLogin(),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _loginBusy ? null : _finishLogin,
            icon: _loginBusy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.check_rounded),
            label: Text(_loginBusy ? 'Prüfe …' : 'Fertig'),
          ),
        ),
      ],
      const SizedBox(height: 8),
      Text(
        'Angemeldet wird direkt bei Anthropic – RIMPERIO sieht kein Passwort. Nur für dein eigenes Abo und '
        'deine eigene Nutzung; für Kunden einen API-Schlüssel nehmen.',
        style: TextStyle(color: cs.outline, fontSize: 12),
      ),
      Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Token lieber von Hand einfügen'),
          children: [
            if (_guide.key != null) ...[Text(_guide.key!), const SizedBox(height: 8)],
            _keyField(),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _saving ? null : _connect,
                icon: const Icon(Icons.link_rounded),
                label: const Text('Mit Token verbinden'),
              ),
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _keyField() => TextField(
        controller: _key,
        obscureText: !_showKey,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: _id == 'claude_code' ? 'Abo-Token' : 'API-Schlüssel',
          helperText: _keySaved ? 'Leer lassen = gespeicherten Schlüssel behalten' : null,
          border: const OutlineInputBorder(),
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Einfügen',
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: _paste,
            ),
            IconButton(
              tooltip: _showKey ? 'Verbergen' : 'Anzeigen',
              icon: Icon(_showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ]),
        ),
      );

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim() ?? '';
    if (t.isEmpty) {
      if (mounted) showInfo(context, 'Die Zwischenablage ist leer.');
      return;
    }
    setState(() => _key.text = t);
  }

  Future<void> _loadModels({bool quiet = false}) async {
    if (_needsUrl && _url.text.trim().isEmpty) {
      setState(() => _modelsError = 'Bitte zuerst die Adresse eintragen.');
      return;
    }
    if (_modelsNeedKey && _key.text.trim().isEmpty && !_keySaved) {
      setState(() => _modelsError = 'Bitte zuerst den Schlüssel einfügen.');
      return;
    }
    setState(() {
      _loadingModels = true;
      _modelsError = null;
    });
    try {
      final r = await context.session.api!.postJson('/api/ai/models', {
        'provider': _id,
        'webhook_url': _url.text.trim(),
        'api_key': _key.text.trim(),
        'verify_tls': _verifyTls,
        // Gespeicherten Schlüssel der richtigen KI nehmen (Server ab 0.51.0, ältere ignorieren es).
        'connection': widget.connectionId ?? 'main',
      });
      final list = [
        for (final m in (r['models'] as List? ?? const []))
          if (m is Map && m['id'] != null) Map<String, dynamic>.from(m)
      ];
      if (!mounted) return;
      setState(() {
        _models = list;
        final err = '${r['error'] ?? ''}';
        _modelsError = err.isNotEmpty ? err : (list.isEmpty ? (_guide.models ?? 'Die Gegenstelle nennt keine Modelle.') : null);
        // Adresse so übernehmen, wie der Server sie verstanden hat.
        final base = '${r['base'] ?? ''}';
        if (_needsUrl && !_isWebhook && base.isNotEmpty) _url.text = base;
        final ids = list.map((m) => '${m['id']}').toList();
        final current = _model.text.trim();
        // Die Vorgabe des Servers (z. B. openrouter/free) bleibt, auch wenn sie nicht in der Liste steht.
        final keep = current.isNotEmpty && current == '${widget.provider['default_model'] ?? ''}';
        if (list.isNotEmpty && !ids.contains(current) && !keep) _model.text = ids.first;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _modelsError = e is ApiException ? e.message : '$e');
      if (!quiet) showError(context, e);
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  String? _missing() {
    if (_needsUrl && _url.text.trim().isEmpty) return 'Bitte die Adresse eintragen.';
    if (_needsKey && _key.text.trim().isEmpty && !_keySaved) {
      return _id == 'claude_code' ? 'Bitte das Token aus „claude setup-token“ einfügen.' : 'Bitte den Schlüssel einfügen.';
    }
    if (_hasModels && _model.text.trim().isEmpty && widget.provider['default_model'].toString().isEmpty) {
      return 'Bitte ein Modell wählen – „Modelle laden“ zeigt, was es gibt.';
    }
    return null;
  }

  Future<void> _connect() async {
    final miss = _missing();
    if (miss != null) {
      showInfo(context, miss);
      return;
    }
    setState(() => _saving = true);
    final body = {
      'provider': _id,
      if (_hasModels) 'model': _model.text.trim(),
      'webhook_url': _url.text.trim(),
      'verify_tls': _verifyTls,
      if (_key.text.trim().isNotEmpty) 'api_key': _key.text.trim(),
      if (_isWebhook) 'webhook_header': _header.text.trim(),
    };
    String? testId;
    try {
      final api = context.session.api!;
      if (!_extra) {
        await api.putJson('/api/ai/config', body);
      } else if (widget.connectionId!.isEmpty) {
        // Neue weitere KI: anlegen und ans Ende der Ausweich-Reihenfolge.
        final r = await api.postJson('/api/ai/connections', {...body, 'name': _label.text.trim()});
        testId = '${(r['connection'] as Map?)?['id'] ?? ''}';
        if (testId.isNotEmpty) await api.putJson('/api/ai/routing', {'fallback': [...widget.fallback, testId]});
      } else {
        testId = widget.connectionId;
        await api.putJson('/api/ai/connections/$testId', {...body, 'name': _label.text.trim()});
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, e);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final ok = await _runTest(context, connection: testId);
    // Weitere KI ist gespeichert, auch wenn der Test scheitert – zurück zur Übersicht.
    if ((ok || _extra) && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final p = widget.provider;
    var n = 0;
    final keyUrl = '${p['key_url'] ?? ''}';
    final keyHint = '${p['key_hint'] ?? ''}';

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(_extra ? 'Weitere KI: ${_name(p)}' : _name(p))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(_icon(_id), color: cs.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${p['hint'] ?? ''}'),
                      if (p['local'] == true) ...[
                        const SizedBox(height: 6),
                        Text('Läuft der Dienst im eigenen Netz, verlassen die Logdaten es nicht.',
                            style: TextStyle(color: cs.outline)),
                      ],
                    ]),
                  ),
                ]),
              ),
            ),
            if (_extra)
              _Step(++n, 'Name',
                  child: TextField(
                    controller: _label,
                    maxLength: 60,
                    decoration: InputDecoration(
                      labelText: 'Name (optional)',
                      hintText: 'z. B. ${_name(p)} im Büro',
                      border: const OutlineInputBorder(),
                    ),
                  )),
            if (_isWebhook && _guide.webhook != null) _Step(++n, 'Workflow vorbereiten', child: Text(_guide.webhook!)),
            if (_needsUrl)
              _Step(++n, _isWebhook ? 'Webhook-Adresse' : 'Adresse',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (_guide.url != null) ...[Text(_guide.url!), const SizedBox(height: 12)],
                    TextField(
                      controller: _url,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: _isWebhook ? 'Webhook-URL' : 'Adresse',
                        hintText: '${p['url_placeholder'] ?? ''}'.isNotEmpty
                            ? '${p['url_placeholder']}'
                            : (_isWebhook ? 'https://n8n.firma.de/webhook/rimperio' : 'https://…'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Zertifikat prüfen'),
                      subtitle: const Text('Aus nur für selbst signierte Zertifikate im eigenen Netz'),
                      value: _verifyTls,
                      onChanged: (v) => setState(() => _verifyTls = v),
                    ),
                  ])),
            if (_hasKey && !_useLogin)
              _Step(++n, _id == 'claude_code' ? 'Token' : (_needsKey ? 'Schlüssel' : 'Schlüssel (meist nicht nötig)'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (_guide.key != null) ...[Text(_guide.key!), const SizedBox(height: 8)],
                    if (keyHint.isNotEmpty) ...[Text(keyHint), const SizedBox(height: 8)],
                    if (keyUrl.isNotEmpty)
                      OutlinedButton.icon(
                        style: _compact,
                        onPressed: () => _openUrl(context, keyUrl),
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: Text(_guide.keyButton ?? 'Schlüssel-Seite öffnen'),
                      )
                    else if (_needsUrl && _guide.keyButton != null)
                      OutlinedButton.icon(
                        style: _compact,
                        onPressed: () => _url.text.trim().isEmpty
                            ? showInfo(context, 'Erst die Adresse eintragen.')
                            : _openUrl(context, _url.text.trim()),
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: Text(_guide.keyButton!),
                      ),
                    const SizedBox(height: 12),
                    _keyField(),
                  ])),
            if (_isWebhook)
              _Step(++n, 'Absicherung (optional)',
                  child: TextField(
                    controller: _header,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Header',
                      hintText: 'X-Auth: geheim',
                      border: OutlineInputBorder(),
                    ),
                  )),
            if (_hasModels)
              _Step(++n, 'Modell',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FilledButton.tonalIcon(
                      style: _compact,
                      onPressed: _loadingModels ? null : () => _loadModels(),
                      icon: _loadingModels
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_rounded),
                      label: Text(_models == null ? 'Modelle laden' : 'Neu laden'),
                    ),
                    if (_modelsError != null) ...[
                      const SizedBox(height: 8),
                      Text(_modelsError!, style: TextStyle(color: cs.error)),
                    ],
                    if (_hasFreeInfo) ...[
                      const SizedBox(height: 12),
                      FilterChip(
                        avatar: const Icon(Icons.money_off_rounded, size: 18),
                        label: const Text('Nur kostenlose'),
                        selected: _onlyFree,
                        onSelected: (v) => setState(() {
                          _freeOnly = v;
                          _allModels = false;
                        }),
                      ),
                    ],
                    if (_models != null && _models!.length > _manyModels) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _filter,
                        autocorrect: false,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Modelle durchsuchen',
                          hintText: 'z. B. claude, gpt, gemini, llama, free',
                          prefixIcon: const Icon(Icons.search_rounded),
                          border: const OutlineInputBorder(),
                          suffixIcon: _filter.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Leeren',
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () => setState(_filter.clear),
                                ),
                        ),
                      ),
                    ],
                    if (_models != null && _models!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final m in _shownModels)
                          ChoiceChip(
                            label: Text('${m['label'] ?? m['id']}'),
                            selected: _model.text.trim() == '${m['id']}',
                            onSelected: (_) => setState(() => _model.text = '${m['id']}'),
                          ),
                      ]),
                      if ((_filter.text.trim().isNotEmpty || _onlyFree) && _shownModels.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('Kein Modell passt zur Suche.', style: TextStyle(color: cs.outline)),
                        ),
                      if (!_allModels && _matchCount > _manyModels)
                        TextButton(
                          onPressed: () => setState(() => _allModels = true),
                          child: Text('Alle $_matchCount zeigen'),
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: _model,
                      autocorrect: false,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Modell',
                        helperText: '${p['default_model'] ?? ''}'.isNotEmpty
                            ? 'Vorgabe: ${p['default_model']}'
                            : 'Aus der Liste wählen oder von Hand eintragen',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (_selectedIsPaid) ...[
                      const SizedBox(height: 8),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.info_outline_rounded, size: 18, color: cs.tertiary),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text('Dieses Modell kostet Guthaben beim Anbieter. Ohne Guthaben '
                              '„Nur kostenlose“ wählen, z. B. openrouter/free.'),
                        ),
                      ]),
                    ],
                  ])),
            if (_useLogin) _Step(++n, _keySaved ? 'Neu anmelden' : 'Bei Claude anmelden', child: _loginStep(cs)),
            if (!_useLogin || _keySaved)
            _Step(++n, _useLogin ? 'Nur Modell speichern und testen' : 'Verbinden und testen',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    'Speichert die Angaben auf dem Server und schickt eine erfundene Beispielzeile an die KI – '
                    'echte Logs gehen dabei nicht raus.',
                    style: TextStyle(color: cs.outline),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _connect,
                      icon: _saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.link_rounded),
                      label: Text(_same ? 'Speichern und testen' : 'Verbinden'),
                    ),
                  ),
                ])),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int number;
  final String title;
  final Widget child;
  const _Step(this.number, this.title, {required this.child});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          radius: 14,
          backgroundColor: cs.primaryContainer,
          child: Text('$number', style: TextStyle(fontSize: 13, color: cs.onPrimaryContainer)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
            child,
          ]),
        ),
      ]),
    );
  }
}

// =============================================================================
// Claude-Abo: Token gültig bis, Auslastung, Limit
// =============================================================================
class ClaudeAboStatus extends StatelessWidget {
  final Map<String, dynamic> info;
  final VoidCallback? onRenew;
  const ClaudeAboStatus({super.key, required this.info, this.onRenew});

  static String _date(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final state = '${info['token_state'] ?? 'unknown'}';
    final days = (info['token_days_left'] as num?)?.toInt();
    final usage = (info['usage'] as Map?)?.cast<String, dynamic>() ?? const {};
    final util = (usage['utilization'] as num?)?.toDouble();
    final limited = usage['limited'] == true;
    final warning = usage['warning'] == true;
    final bad = state == 'expired' || state == 'invalid';
    final color = bad
        ? cs.error
        : state == 'soon'
            ? cs.tertiary
            : const Color(0xFF30A46C);
    final label = switch (state) {
      'ok' => 'Token gültig',
      'soon' => 'Token läuft bald ab',
      'expired' => 'Token abgelaufen',
      'invalid' => 'Token ungültig – neu anmelden',
      _ => 'Token',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (info['token_expires_at'] != null || bad)
        Row(children: [
          Icon(bad ? Icons.error_outline_rounded : Icons.verified_outlined, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
              if (info['token_expires_at'] != null)
                TextSpan(
                    text: ' · bis ${_date('${info['token_expires_at']}')}'
                        '${days != null && days >= 0 ? ' (noch $days Tage)' : ''}'
                        '${info['token_estimated'] == true ? ', geschätzt' : ''}'),
            ])),
          ),
        ]),
      if (limited || warning || util != null) ...[
        const SizedBox(height: 10),
        Text(
          limited
              ? '${usage['message'] ?? 'Nutzungslimit erreicht.'}'
              : 'Abo-Auslastung: ${util?.round() ?? 0} %'
                  '${'${usage['resets_text'] ?? ''}'.isNotEmpty ? ' · zurück ${usage['resets_text']}' : ''}',
          style: TextStyle(color: limited ? cs.error : (warning ? cs.tertiary : cs.onSurfaceVariant)),
        ),
        if (util != null) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (util / 100).clamp(0.0, 1.0),
              minHeight: 6,
              color: limited ? cs.error : (warning ? cs.tertiary : const Color(0xFF30A46C)),
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
        ],
      ],
      if ((bad || state == 'soon') && onRenew != null) ...[
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          style: _compact,
          onPressed: onRenew,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Token erneuern'),
        ),
      ],
    ]);
  }
}
