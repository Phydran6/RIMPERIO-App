// ---------------------------------------------------------------------------
// Datei:        lib/screens/dashboard_page.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.31.12.00.00
//
// Beschreibung: Startbildschirm — „Was ist los?“ (Analyse-Chat), Logs heute,
//               Probleme, Geräte, offene Freigaben und die Verteilung nach Schweregrad.
//               Oben rechts nur bei HTTP ein Hinweis „Unverschlüsselt“.
//               Gezeigt wird nur, was zu den Modulen des Servers gehört
//               (RMM, MDM, LogM).
//               Quellen: /api/app/summary, /api/app/patching/summary.
// ---------------------------------------------------------------------------
import 'package:flutter/material.dart';

import '../ui/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'chat_page.dart';
import 'live_page.dart';
import 'logs_page.dart';
import 'mdm_page.dart';
import 'patches_page.dart';

class DashboardPage extends StatelessWidget {
  final void Function(int tab) onOpenTab;
  const DashboardPage({super.key, required this.onOpenTab});

  @override
  Widget build(BuildContext context) {
    final s = context.session;
    final caps = (s.bootstrap?['server']?['capabilities'] as List?)?.cast<String>() ?? const [];
    final hasPatches = caps.contains('patch-approvals');
    final hasLogs = s.hasModule(const ['logs']);
    final hasMdm = s.hasModule(const ['mdm']) && caps.contains('mdm');
    final hasDevices = s.hasModule(const ['rmm', 'logs']);
    final hasChat = caps.contains('ai-chat');

    return AsyncView<(Map<String, dynamic>, Map<String, dynamic>?)>(
      load: () async {
        final summary = await s.api!.getJson('/api/app/summary');
        Map<String, dynamic>? patch;
        if (hasPatches) {
          try {
            patch = await s.api!.getJson('/api/app/patching/summary');
          } catch (_) {}
        }
        return (summary, patch);
      },
      builder: (context, data, reload) {
        final (sum, patch) = data;
        final dev = (sum['devices'] as Map?) ?? const {};
        final byLevel = ((sum['by_level_today'] as Map?) ?? const {}).cast<String, dynamic>();
        final problems = sum['problems_today'] as int? ?? 0;
        final offline = dev['offline'] as int? ?? 0;
        final approvals = patch?['needs_approval'] as int? ?? 0;
        final approvalsNow = patch?['needs_approval_immediate'] as int? ?? 0;
        final approvalsCritical = patch?['needs_approval_critical'] as int? ?? 0;
        final failedRuns = patch?['runs_failed_7d'] as int? ?? 0;

        return RefreshIndicator(
          onRefresh: reload,
          child: CustomScrollView(slivers: [
            SliverAppBar.large(
              title: Text(s.serverName),
              actions: [
                // Verschlüsselt ist der Normalfall und steht unter „Mehr“ – hier nur warnen.
                if (!s.isSecure)
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: Pill('Unverschlüsselt', color: Color(0xFFF2555A), icon: Icons.lock_open_rounded),
                  ),
              ],
            ),
            const SliverToBoxAdapter(child: LiveStrip(every: Duration(seconds: 10), margin: EdgeInsets.fromLTRB(16, 0, 16, 12))),
            if (hasChat)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _AskCard(problems: problems, offline: offline),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: StatGrid(spacing: 12, children: [
                  if (hasLogs)
                    StatTile(
                      icon: Icons.receipt_long_rounded,
                      label: 'Logs heute',
                      value: fmtInt(sum['logs_today']),
                      onTap: () => LogsPage.open(context),
                    ),
                  if (hasLogs)
                    StatTile(
                      icon: Icons.error_outline_rounded,
                      label: 'Probleme heute',
                      value: fmtInt(problems),
                      color: problems > 0 ? const Color(0xFFF2555A) : const Color(0xFF30A46C),
                      onTap: () => LogsPage.open(context),
                    ),
                  if (hasDevices)
                    StatTile(
                      icon: Icons.devices_rounded,
                      label: 'Geräte online',
                      value: '${dev['online'] ?? 0} / ${dev['total'] ?? 0}',
                      color: offline > 0 ? const Color(0xFFF5A524) : const Color(0xFF30A46C),
                      onTap: () => onOpenTab(1),
                    ),
                  if (hasPatches)
                    StatTile(
                      icon: Icons.system_update_alt_rounded,
                      label: approvalsNow > 0
                          ? 'Updates freigeben · $approvalsNow sofort'
                          : approvalsCritical > 0
                              ? 'Updates freigeben · $approvalsCritical kritisch'
                              : 'Updates freigeben',
                      value: fmtInt(approvals),
                      color: approvalsNow > 0
                          ? const Color(0xFFF2555A)
                          : approvals > 0
                              ? RimTheme.gold
                              : const Color(0xFF30A46C),
                      onTap: () => PatchesPage.open(context),
                    )
                  else if (hasLogs)
                    StatTile(
                      icon: Icons.storage_rounded,
                      label: 'Logs gesamt',
                      value: fmtInt(sum['logs_total']),
                    ),
                ]),
              ),
            ),
            if (failedRuns > 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    color: const Color(0xFF5A1E1E),
                    child: ListTile(
                      leading: const Icon(Icons.report_rounded, color: Color(0xFFFFB4B4)),
                      title: Text('$failedRuns fehlgeschlagene Update-Läufe (7 Tage)',
                          style: const TextStyle(color: Colors.white)),
                      trailing: const Icon(Icons.chevron_right, color: Colors.white70),
                      onTap: () => PatchesPage.open(context, initialTab: 2),
                    ),
                  ),
                ),
              ),
            if (hasMdm)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    child: ListTile(
                      leading: const Icon(Icons.phonelink_setup_rounded),
                      title: const Text('Mobilgeräte'),
                      subtitle: const Text('Handys und Tablets verwalten'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => MdmPage.open(context),
                    ),
                  ),
                ),
              ),
            if (hasLogs) const SliverToBoxAdapter(child: SectionHeader('Heute nach Schweregrad')),
            if (hasLogs)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _LevelBars(byLevel: byLevel),
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                child: Text(
                  'Stand ${clockTime(sum['generated_at'] as String?)} · '
                  '${hasLogs ? '${fmtInt(sum['logs_total'])} Logs insgesamt · ' : ''}'
                  'Server ${s.bootstrap?['server']?['version'] ?? ''}',
                  style: TextStyle(color: context.cs.outline, fontSize: 12),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Einstieg in den Analyse-Chat – sieht aus wie ein Suchfeld.
class _AskCard extends StatelessWidget {
  final int problems;
  final int offline;
  const _AskCard({required this.problems, required this.offline});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final hint = [
      if (problems > 0) '${fmtInt(problems)} Probleme heute',
      if (offline > 0) '$offline offline',
    ].join(' · ');
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: () => ChatPage.open(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(children: [
            Icon(Icons.psychology_alt_rounded, color: cs.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Was ist los?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                Text(hint.isEmpty ? 'Fragen – RIMPERIO prüft Logs, Alarme und Checks' : '$hint – frag, was dahintersteckt',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
              ]),
            ),
            Icon(Icons.arrow_forward_rounded, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }
}

class _LevelBars extends StatelessWidget {
  final Map<String, dynamic> byLevel;
  const _LevelBars({required this.byLevel});

  static const _order = ['emergency', 'alert', 'critical', 'error', 'warning', 'notice', 'info', 'debug'];

  @override
  Widget build(BuildContext context) {
    final rows = _order.where((l) => (byLevel[l] as num? ?? 0) > 0).toList();
    if (rows.isEmpty) {
      return Text('Heute noch keine Logs.', style: TextStyle(color: context.cs.outline));
    }
    final max = rows.map((l) => (byLevel[l] as num).toDouble()).reduce((a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final l in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              SizedBox(width: 72, child: Text(Severity.label(l), style: const TextStyle(fontSize: 13))),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (byLevel[l] as num).toDouble() / max,
                    minHeight: 10,
                    color: severityColor(context, l),
                    backgroundColor: context.cs.surfaceContainerHighest,
                  ),
                ),
              ),
              SizedBox(
                width: 64,
                child: Text(fmtInt(byLevel[l]),
                    textAlign: TextAlign.right, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              ),
            ]),
          ),
      ],
    );
  }
}
