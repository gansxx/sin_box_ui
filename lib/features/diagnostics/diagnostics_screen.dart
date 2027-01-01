import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../config/services/singbox_config_generator.dart';
import '../state/app_providers.dart';
import 'diagnostics_service.dart';

/// Opens the native, consumer-friendly in-app Diagnostics screen.
Future<void> openDiagnosticsScreen(
  BuildContext context,
  WidgetRef ref, {
  bool autoRun = true,
  String? triggerReason,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => DiagnosticsScreen(
        autoRun: autoRun,
        triggerReason: triggerReason,
      ),
    ),
  );
}

class DiagnosticsScreen extends ConsumerStatefulWidget {
  const DiagnosticsScreen({
    super.key,
    this.autoRun = true,
    this.triggerReason,
  });

  final bool autoRun;
  final String? triggerReason;

  @override
  ConsumerState<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends ConsumerState<DiagnosticsScreen> {
  bool _running = false;
  DiagnosticReport? _report;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.autoRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final settings = ref.read(settingsProvider);
      final profilesState = ref.read(profilesProvider);
      final active = profilesState.activeProfile;
      String? configJson;
      if (active != null && active.nodes.isNotEmpty) {
        configJson = SingBoxConfigGenerator.generateJson(
          profile: active,
          allProfiles: profilesState.profiles,
          settings: settings,
          isAndroid: Platform.isAndroid,
        );
      }
      final report = await DiagnosticsService.runInAppDiagnostics(
        settings: settings,
        engine: ref.read(coreEngineProvider),
        configJson: configJson,
      );
      if (!mounted) return;
      setState(() {
        _running = false;
        _report = report;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = e.toString();
      });
    }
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

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final isConnected =
        ref.watch(connectionProvider.select((c) => c.isConnected));
    final s = AppStrings.of(settings.locale);
    final cs = Theme.of(context).colorScheme;
    final report = _report;
    final summary = report != null
        ? UserDiagnosticSummary.fromReport(
            report,
            isZh: s.isZh,
            isConnected: isConnected,
          )
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(s.isZh ? '一键网络诊断' : 'Network Troubleshooter'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: _running ? null : _run,
              icon: _running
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
            constraints: const BoxConstraints(maxWidth: 780),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (widget.triggerReason != null &&
                    widget.triggerReason!.trim().isNotEmpty) ...[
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
                            widget.triggerReason!,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                if (_running && summary == null)
                  _buildRunningCard(s.isZh, cs)
                else if (_error != null)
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
                            s.isZh ? '诊断过程出现错误' : 'Diagnostics encountered an error',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _error!,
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
                else if (summary != null) ...[
                  _buildHeroCard(summary, s.isZh, cs),
                  const SizedBox(height: 16),
                  Text(
                    s.isZh ? '分项体检结果' : 'Checkup Breakdown',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final stage in summary.stages) ...[
                    _buildStageCard(stage, s.isZh, cs),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                  _buildDeveloperDetails(report!, s, settings, cs),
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
                                ? '一键排查网络、DNS、代理内核与节点连通性'
                                : 'Check device network, DNS, core, and node health',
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

  Widget _buildRunningCard(bool isZh, ColorScheme cs) {
    final labels = isZh
        ? const [
            '检查本机网络与权限状态',
            '检查代理内核与配置文件',
            '测试国内外域名解析 (DNS)',
            '探测代理节点连通性与延迟',
          ]
        : const [
            'Checking device network & permissions',
            'Verifying proxy core & configuration',
            'Testing DNS resolution',
            'Probing proxy node reachability',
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
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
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
                  onPressed: _running ? null : _run,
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
    AppStrings s,
    dynamic settings,
    ColorScheme cs,
  ) {
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: false,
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
          '${report.source} · PASS ${report.passCount} / WARN ${report.warnCount} / FAIL ${report.failCount}',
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
                for (final item in report.checks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '[${item.severity}] ${item.id} (${item.durationMs}ms): ${item.summary}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
