import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../connections/models/domain_detail.dart';
import '../connections/widgets/domain_detail_sheet.dart';
import '../state/app_providers.dart';
import 'diagnostics_provider.dart';
import 'diagnostics_service.dart';

/// Opens the native, consumer-friendly in-app Diagnostics screen.
/// Previous diagnostic results and expand/collapse UI states are preserved
/// across visits unless [forceRerun] is true or a fresh [triggerReason] is given.
Future<void> openDiagnosticsScreen(
  BuildContext context,
  WidgetRef ref, {
  bool autoRun = true,
  bool forceRerun = false,
  String? triggerReason,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => DiagnosticsScreen(
        autoRun: autoRun,
        forceRerun: forceRerun,
        triggerReason: triggerReason,
      ),
    ),
  );
}

class DiagnosticsScreen extends ConsumerStatefulWidget {
  const DiagnosticsScreen({
    super.key,
    this.autoRun = true,
    this.forceRerun = false,
    this.triggerReason,
  });

  final bool autoRun;
  final bool forceRerun;
  final String? triggerReason;

  @override
  ConsumerState<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends ConsumerState<DiagnosticsScreen> {
  bool _batchAdding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final diagState = ref.read(diagnosticsProvider);
      final hasFreshReason = widget.triggerReason != null &&
          widget.triggerReason!.trim().isNotEmpty;
      final shouldRun = widget.forceRerun ||
          hasFreshReason ||
          (widget.autoRun && diagState.report == null && !diagState.running);
      if (shouldRun) {
        ref.read(diagnosticsProvider.notifier).run(
              triggerReason: hasFreshReason ? widget.triggerReason : null,
            );
      }
    });
  }

  Future<void> _run() {
    return ref.read(diagnosticsProvider.notifier).run(
          triggerReason: widget.triggerReason,
        );
  }

  Color _statusColor(DiagnosticStageStatus status) {
    return switch (status) {
      DiagnosticStageStatus.ok => AppTheme.primaryEmerald,
      DiagnosticStageStatus.warning => AppTheme.accentAmber,
      DiagnosticStageStatus.error => AppTheme.accentRed,
      DiagnosticStageStatus.info => AppTheme.primaryIndigo,
    };
  }

  String _statusLabel(DiagnosticStageStatus status, bool isZh) {
    return switch (status) {
      DiagnosticStageStatus.ok => isZh ? '正常' : 'OK',
      DiagnosticStageStatus.warning => isZh ? '需注意' : 'Notice',
      DiagnosticStageStatus.error => isZh ? '异常' : 'Issue',
      DiagnosticStageStatus.info => isZh ? '提示' : 'Info',
    };
  }

  IconData _statusIcon(DiagnosticStageStatus status) {
    return switch (status) {
      DiagnosticStageStatus.ok => Icons.check_circle_rounded,
      DiagnosticStageStatus.warning => Icons.info_rounded,
      DiagnosticStageStatus.error => Icons.error_rounded,
      DiagnosticStageStatus.info => Icons.help_outline_rounded,
    };
  }

  IconData _stageIcon(String id) {
    return switch (id) {
      'local_env' => Icons.laptop_windows_rounded,
      'core_engine' => Icons.memory_rounded,
      'dns_health' => Icons.dns_rounded,
      'proxy_tunnel' => Icons.public_rounded,
      'routing_icp' => Icons.verified_user_rounded,
      _ => Icons.tune_rounded,
    };
  }

  void _handleQuickAction(DiagnosticQuickAction action) {
    switch (action) {
      case DiagnosticQuickAction.none:
        return;
      case DiagnosticQuickAction.reconnect:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 0;
        ref.read(connectionProvider.notifier).connect();
      case DiagnosticQuickAction.switchNode:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 1;
      case DiagnosticQuickAction.openRouting:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 3;
      case DiagnosticQuickAction.openIpCheck:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 4;
      case DiagnosticQuickAction.openLogs:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 5;
      case DiagnosticQuickAction.openSettings:
        Navigator.of(context).pop();
        ref.read(navIndexProvider.notifier).state = 6;
    }
  }

  Future<void> _addSingleDomain(String domain, bool isZh) async {
    final res = await ref
        .read(settingsProvider.notifier)
        .addDirectDomainToActiveGroup(domain);
    if (!mounted) return;
    final isConnected = ref.read(connectionProvider).isConnected;
    if (res.added && isConnected) {
      ref.read(configDirtyProvider.notifier).state = true;
    }
    final msg = res.added
        ? (isZh
            ? '已将 ${res.normalizedDomain} 加入「${res.groupName}」直连规则'
            : 'Added ${res.normalizedDomain} to "${res.groupName}" direct rules')
        : (isZh
            ? '${res.normalizedDomain} 已在当前规则集直连规则中'
            : '${res.normalizedDomain} is already in direct rules');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        action: (res.added && isConnected)
            ? SnackBarAction(
                label: isZh ? '立即重载' : 'Reload',
                onPressed: () {
                  ref.read(connectionProvider.notifier).applyConfigChanges();
                },
              )
            : null,
      ),
    );
  }

  Future<void> _addAllDomains(
    List<IcpProxyAuditItem> items,
    bool isZh,
  ) async {
    if (_batchAdding) return;
    setState(() => _batchAdding = true);
    try {
      final res = await ref
          .read(settingsProvider.notifier)
          .addDirectDomainsToActiveGroup(items.map((e) => e.rootDomain));
      if (!mounted) return;
      final isConnected = ref.read(connectionProvider).isConnected;
      if (res.addedCount > 0 && isConnected) {
        ref.read(configDirtyProvider.notifier).state = true;
      }
      final msg = res.addedCount > 0
          ? (isZh
              ? '已批量将 ${res.addedCount} 个备案域名加入「${res.groupName}」直连规则'
              : 'Added ${res.addedCount} ICP domains to "${res.groupName}" direct rules')
          : (isZh
              ? '所有建议域名均已在直连规则中'
              : 'All suggested domains are already in direct rules');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          action: (res.addedCount > 0 && isConnected)
              ? SnackBarAction(
                  label: isZh ? '立即重载' : 'Reload',
                  onPressed: () {
                    ref.read(connectionProvider.notifier).applyConfigChanges();
                  },
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => _batchAdding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final diagState = ref.watch(diagnosticsProvider);
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final isConnected =
        ref.watch(connectionProvider.select((c) => c.isConnected));
    final configDirty = ref.watch(configDirtyProvider);
    final s = AppStrings.of(settings.locale);
    final cs = Theme.of(context).colorScheme;
    final report = diagState.report;
    final summary = report != null
        ? UserDiagnosticSummary.fromReport(
            report,
            isZh: s.isZh,
            isConnected: isConnected,
          )
        : null;
    final effectiveTriggerReason =
        widget.triggerReason ?? diagState.triggerReason;
    final timeFmt = DateFormat('HH:mm:ss');

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.isZh ? '一键网络诊断' : 'Network Troubleshooter'),
            if (diagState.lastRunAt != null)
              Text(
                s.isZh
                    ? '上次诊断：${timeFmt.format(diagState.lastRunAt!)}（结果已保留）'
                    : 'Last run: ${timeFmt.format(diagState.lastRunAt!)} (saved)',
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: diagState.running ? null : _run,
              icon: diagState.running
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 16),
              label: Text(s.isZh ? '重新诊断' : 'Re-run'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (diagState.running && summary != null) ...[
                  const LinearProgressIndicator(minHeight: 2.5),
                  const SizedBox(height: 8),
                  Text(
                    s.isZh
                        ? '正在后台重新诊断，当前仍保留上次结果...'
                        : 'Re-running diagnostics in background...',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                ],

                if (effectiveTriggerReason != null &&
                    effectiveTriggerReason.trim().isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.accentRed.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.accentRed.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: AppTheme.accentRed,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            effectiveTriggerReason,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.isZh ? '忽略' : 'Dismiss',
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () => ref
                              .read(diagnosticsProvider.notifier)
                              .clearTriggerReason(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                if (diagState.running && summary == null)
                  _buildRunningCard(s.isZh, cs)
                else if (diagState.error != null && summary == null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 40,
                            color: AppTheme.accentRed,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            s.isZh
                                ? '诊断过程出现错误'
                                : 'Diagnostics encountered an error',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            diagState.error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: _run,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: Text(s.isZh ? '重试' : 'Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (summary != null && report != null) ...[
                  _buildHeroCard(summary, diagState.running, s.isZh, cs),
                  if (configDirty && isConnected) ...[
                    const SizedBox(height: 12),
                    _buildDirtyReloadBanner(s.isZh),
                  ],
                  const SizedBox(height: 16),

                  // Priority: Failed & Warning & Info stages expanded first
                  if (summary.attentionStages.isNotEmpty) ...[
                    Text(
                      s.isZh
                          ? '需要优先关注的检查项 (${summary.attentionStages.length})'
                          : 'Needs Attention (${summary.attentionStages.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: summary.attentionStages.any(
                          (e) => e.status == DiagnosticStageStatus.error,
                        )
                            ? AppTheme.accentRed
                            : AppTheme.accentAmber,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final stage in summary.attentionStages) ...[
                      _buildStageCard(stage, s.isZh, cs),
                      const SizedBox(height: 10),
                    ],
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryEmerald.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color:
                              AppTheme.primaryEmerald.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.verified_rounded,
                            color: AppTheme.primaryEmerald,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              s.isZh
                                  ? '本次诊断未发现异常或警告项。'
                                  : 'No issues or warnings detected.',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryEmerald,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Interactive Active Connections ICP Direct Suggestions
                  if (report.icpAuditItems.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _buildIcpAuditCard(
                      report.icpAuditItems,
                      settings.activeRouteGroup?.name ??
                          (s.isZh ? '当前规则集' : 'Active Group'),
                      settingsNotifier,
                      s.isZh,
                      cs,
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Collapsed-by-default Passed stages
                  if (summary.passedStages.isNotEmpty) ...[
                    _buildPassedStagesSection(
                      summary.passedStages,
                      diagState,
                      s.isZh,
                      cs,
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Developer Technical Details (also prioritizes FAIL/WARN, collapses PASS)
                  _buildDeveloperDetails(
                    report,
                    diagState,
                    s,
                    cs,
                  ),
                ] else
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Icon(
                            Icons.health_and_safety_outlined,
                            size: 48,
                            color: cs.primary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            s.isZh
                                ? '一键排查网络、DNS、代理内核、节点连通性与活跃连接 ICP 分流'
                                : 'Check device network, DNS, core, node health, and active connection ICP routing',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _run,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(s.isZh ? '开始诊断' : 'Start Checkup'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDirtyReloadBanner(bool isZh) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.accentAmber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.accentAmber.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.bolt_rounded,
            size: 18,
            color: AppTheme.accentAmber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isZh
                  ? '已更新当前规则集的直连域名，重载连接后对新连接生效'
                  : 'Direct domain rules updated. Reload connection to apply.',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () =>
                ref.read(connectionProvider.notifier).applyConfigChanges(),
            child: Text(isZh ? '立即重载生效' : 'Reload Now'),
          ),
        ],
      ),
    );
  }

  Widget _buildIcpAuditCard(
    List<IcpProxyAuditItem> items,
    String groupName,
    SettingsNotifier settingsNotifier,
    bool isZh,
    ColorScheme cs,
  ) {
    final unadded = items
        .where((i) => !settingsNotifier.isDomainCoveredByActiveDirectRules(i.rootDomain))
        .toList();

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: unadded.isNotEmpty
              ? AppTheme.accentAmber.withValues(alpha: 0.45)
              : AppTheme.primaryEmerald.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_rounded,
                  size: 19,
                  color: unadded.isNotEmpty
                      ? AppTheme.accentAmber
                      : AppTheme.primaryEmerald,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh
                            ? '活跃连接 ICP 备案直连建议 (${items.length})'
                            : 'Active Connection ICP Direct Suggestions (${items.length})',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        isZh
                            ? '目标规则集：$groupName（点击可查域名详情）'
                            : 'Target rule group: $groupName',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (unadded.isNotEmpty)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primaryEmerald,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _batchAdding
                        ? null
                        : () => _addAllDomains(unadded, isZh),
                    icon: _batchAdding
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.done_all_rounded, size: 15),
                    label: Text(
                      isZh
                          ? '全部加入直连 (${unadded.length})'
                          : 'Add All (${unadded.length})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(height: 14),
              _buildIcpAuditRow(items[i], settingsNotifier, isZh, cs),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIcpAuditRow(
    IcpProxyAuditItem item,
    SettingsNotifier settingsNotifier,
    bool isZh,
    ColorScheme cs,
  ) {
    final added =
        settingsNotifier.isDomainCoveredByActiveDirectRules(item.rootDomain);
    final detailHost =
        item.hosts.isNotEmpty ? item.hosts.first : item.rootDomain;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showDomainDetailSheet(
              context,
              ref,
              host: detailHost,
              isProxied: true,
              chains: item.chains,
              process: item.processes.join(', '),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.rootDomain,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: AppTheme.monoFont,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (item.icp.licence != null)
                        Text(
                          item.icp.licence!,
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (item.icp.unitName != null) item.icp.unitName!,
                      if (item.icp.natureName != null) item.icp.natureName!,
                      isZh
                          ? '${item.connectionCount} 条连接 · ${formatBytes(item.totalBytes)}'
                          : '${item.connectionCount} conns · ${formatBytes(item.totalBytes)}',
                      if (item.processes.isNotEmpty)
                        item.processes.take(2).join('/'),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: cs.onSurfaceVariant,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (added)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.primaryEmerald.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              isZh ? '已加入直连 ✓' : 'Added ✓',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.primaryEmerald,
              ),
            ),
          )
        else
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              backgroundColor: AppTheme.primaryEmerald.withValues(alpha: 0.16),
              foregroundColor: AppTheme.primaryEmerald,
            ),
            onPressed: () => _addSingleDomain(item.rootDomain, isZh),
            icon: const Icon(Icons.add_rounded, size: 15),
            label: Text(
              isZh ? '加入直连' : 'Set Direct',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }

  Widget _buildPassedStagesSection(
    List<UserDiagnosticStage> passed,
    DiagnosticsState diagState,
    bool isZh,
    ColorScheme cs,
  ) {
    final runEpoch = diagState.lastRunAt?.microsecondsSinceEpoch ?? 0;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: AppTheme.primaryEmerald.withValues(alpha: 0.3),
        ),
      ),
      child: ExpansionTile(
        key: ValueKey<String>('passed_stages_$runEpoch'),
        initiallyExpanded: diagState.passedExpanded,
        onExpansionChanged: (v) =>
            ref.read(diagnosticsProvider.notifier).setPassedExpanded(v),
        leading: const Icon(
          Icons.check_circle_rounded,
          color: AppTheme.primaryEmerald,
        ),
        title: Text(
          isZh
              ? '已通过的检查项 (${passed.length} 项正常)'
              : 'Passed Checks (${passed.length} OK)',
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.primaryEmerald,
          ),
        ),
        subtitle: Text(
          isZh ? '默认折叠，点击展开详情' : 'Collapsed by default — tap to expand',
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          for (var i = 0; i < passed.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildStageCard(passed[i], isZh, cs),
          ],
        ],
      ),
    );
  }

  Widget _buildRunningCard(bool isZh, ColorScheme cs) {
    final labels = isZh
        ? const [
            '检查本机网络与权限状态',
            '检查代理内核与配置文件',
            '测试国内外域名解析 (DNS)',
            '探测代理节点连通性与延迟',
            '检查活跃代理连接的 ICP 备案与分流建议',
          ]
        : const [
            'Checking device network & permissions',
            'Verifying proxy core & configuration',
            'Testing DNS resolution',
            'Probing proxy node reachability',
            'Auditing active proxied domains for ICP records',
          ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.8),
                ),
                const SizedBox(width: 14),
                Text(
                  isZh ? '正在为您排查问题，请稍候...' : 'Checking your connection...',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final label in labels)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(
                      Icons.radio_button_checked_rounded,
                      size: 16,
                      color: cs.primary.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroCard(
    UserDiagnosticSummary summary,
    bool running,
    bool isZh,
    ColorScheme cs,
  ) {
    final color = _statusColor(summary.overallStatus);
    return Card(
      color: color.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: color.withValues(alpha: 0.4), width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    _statusIcon(summary.overallStatus),
                    size: 28,
                    color: color,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        summary.headline,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        summary.subHeadline,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (summary.primaryAction != DiagnosticQuickAction.none)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: color),
                    onPressed: () => _handleQuickAction(summary.primaryAction),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: Text(summary.primaryActionLabel),
                  ),
                OutlinedButton.icon(
                  onPressed: running ? null : _run,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(isZh ? '重新检查' : 'Check Again'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStageCard(
    UserDiagnosticStage stage,
    bool isZh,
    ColorScheme cs,
  ) {
    final color = _statusColor(stage.status);
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: (stage.status == DiagnosticStageStatus.error ||
                  stage.status == DiagnosticStageStatus.warning)
              ? color.withValues(alpha: 0.4)
              : cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_stageIcon(stage.id), size: 20, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stage.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _statusLabel(stage.status, isZh),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              stage.plainSummary,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
            if (stage.tips.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final tip in stage.tips)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        size: 14,
                        color: color,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tip,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (stage.quickAction != DiagnosticQuickAction.none) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _handleQuickAction(stage.quickAction),
                  icon: const Icon(Icons.chevron_right_rounded, size: 16),
                  label: Text(stage.quickActionLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDeveloperDetails(
    DiagnosticReport report,
    DiagnosticsState diagState,
    AppStrings s,
    ColorScheme cs,
  ) {
    final sortedChecks = [...report.checks]..sort(
        (a, b) => UserDiagnosticSummary.rawSeverityPriority(a.severity)
            .compareTo(UserDiagnosticSummary.rawSeverityPriority(b.severity)),
      );
    final issueChecks =
        sortedChecks.where((c) => c.severity.toUpperCase() != 'PASS').toList();
    final passChecks =
        sortedChecks.where((c) => c.severity.toUpperCase() == 'PASS').toList();

    final runEpoch = diagState.lastRunAt?.microsecondsSinceEpoch ?? 0;
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: ValueKey<String>('dev_details_$runEpoch'),
        initiallyExpanded: diagState.devDetailsExpanded,
        onExpansionChanged: (v) =>
            ref.read(diagnosticsProvider.notifier).setDevDetailsExpanded(v),
        leading: Icon(Icons.code_rounded, color: cs.onSurfaceVariant),
        title: Text(
          s.isZh ? '开发者技术详情（可选）' : 'Developer Technical Details (Optional)',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: cs.onSurfaceVariant,
          ),
        ),
        subtitle: Text(
          '${report.source} · FAIL ${report.failCount} / WARN ${report.warnCount} / PASS ${report.passCount}',
          style: TextStyle(
            fontSize: 11,
            fontFamily: AppTheme.monoFont,
            color: cs.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: report.rawJson));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(s.copied)),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: Text(s.copyReportJson),
              ),
              if (Platform.isWindows)
                OutlinedButton.icon(
                  onPressed: () async {
                    final ok =
                        await DiagnosticsService.launchExternalDebuggerDashboard(
                      ref.read(settingsProvider),
                    );
                    if (!ok && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            s.isZh ? '未找到 debug.exe' : 'debug.exe not found',
                          ),
                          backgroundColor: AppTheme.accentRed,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: Text(s.openWebDebugger),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in issueChecks)
                  _buildRawCheckTile(item, cs),
                if (passChecks.isNotEmpty)
                  ExpansionTile(
                    key: ValueKey<String>('raw_passed_$runEpoch'),
                    initiallyExpanded: diagState.rawPassedExpanded,
                    onExpansionChanged: (v) => ref
                        .read(diagnosticsProvider.notifier)
                        .setRawPassedExpanded(v),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 6),
                    title: Text(
                      s.isZh
                          ? '已通过的原始检测项 (${passChecks.length})'
                          : 'Passed Raw Checks (${passChecks.length})',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryEmerald,
                      ),
                    ),
                    children: [
                      for (final item in passChecks)
                        _buildRawCheckTile(item, cs),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRawCheckTile(DiagnosticCheckItem item, ColorScheme cs) {
    final sev = item.severity.toUpperCase();
    final color = switch (sev) {
      'FAIL' => AppTheme.accentRed,
      'WARN' => AppTheme.accentAmber,
      'PASS' => AppTheme.primaryEmerald,
      _ => AppTheme.primaryIndigo,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: sev == 'PASS' ? 0.06 : 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: color.withValues(alpha: sev == 'PASS' ? 0.18 : 0.35),
          ),
        ),
        child: Text(
          '[$sev] ${item.id} (${item.durationMs}ms): ${item.summary}',
          style: const TextStyle(
            fontSize: 11,
            fontFamily: AppTheme.monoFont,
          ),
        ),
      ),
    );
  }
}
