import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../config/services/singbox_config_generator.dart';
import '../state/app_providers.dart';
import 'diagnostics_service.dart';

Future<void> showDiagnosticsDialog(
  BuildContext context,
  WidgetRef ref, {
  bool autoRun = true,
  String? triggerReason,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _DiagnosticsDialog(
      autoRun: autoRun,
      triggerReason: triggerReason,
    ),
  );
}

class _DiagnosticsDialog extends ConsumerStatefulWidget {
  const _DiagnosticsDialog({
    required this.autoRun,
    this.triggerReason,
  });

  final bool autoRun;
  final String? triggerReason;

  @override
  ConsumerState<_DiagnosticsDialog> createState() => _DiagnosticsDialogState();
}

class _DiagnosticsDialogState extends ConsumerState<_DiagnosticsDialog> {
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

  Color _severityColor(String sev) {
    return switch (sev.toUpperCase()) {
      'PASS' => AppTheme.primaryEmerald,
      'WARN' => AppTheme.accentAmber,
      'FAIL' => AppTheme.accentRed,
      _ => AppTheme.primaryIndigo,
    };
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final cs = Theme.of(context).colorScheme;
    final report = _report;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.troubleshoot_rounded,
                    color: AppTheme.primaryIndigo,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.diagnosticsTitle,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (report != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        report.source,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (widget.triggerReason != null &&
                  widget.triggerReason!.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.accentRed.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.accentRed.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: AppTheme.accentRed,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.triggerReason!,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _running ? null : _run,
                    icon: _running
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(s.reRunDiagnostics),
                  ),
                  if (report != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: report.rawJson));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(s.copied)),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(s.copyReportJson),
                    ),
                  if (Platform.isWindows)
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final launched =
                            await DiagnosticsService.launchExternalDebuggerDashboard(
                          settings,
                        );
                        if (!launched && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                s.isZh
                                    ? '未找到 debug.exe（请先构建 Windows Release 包）'
                                    : 'debug.exe not found',
                              ),
                              backgroundColor: AppTheme.accentRed,
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(s.openWebDebugger),
                    ),
                ],
              ),
              if (report != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _SummaryChip('PASS', report.passCount, AppTheme.primaryEmerald),
                    _SummaryChip('WARN', report.warnCount, AppTheme.accentAmber),
                    _SummaryChip('FAIL', report.failCount, AppTheme.accentRed),
                    _SummaryChip('INFO', report.infoCount, AppTheme.primaryIndigo),
                    if (report.host.hostName.isNotEmpty)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${report.host.hostName} · Admin: ${report.host.isAdmin ? "YES" : "NO"}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: AppTheme.monoFont,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: _running && report == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 12),
                            Text(
                              s.isZh ? '正在执行诊断探测...' : 'Running diagnostic probes...',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      )
                    : _error != null
                        ? Center(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: AppTheme.accentRed),
                            ),
                          )
                        : report == null
                            ? Center(
                                child: Text(
                                  s.isZh ? '点击“重新诊断”开始检测' : 'Click Re-run to start',
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                              )
                            : ListView.separated(
                                itemCount: report.checks.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 6),
                                itemBuilder: (ctx, i) {
                                  final item = report.checks[i];
                                  final color = _severityColor(item.severity);
                                  return Card(
                                    margin: EdgeInsets.zero,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      side: BorderSide(
                                        color: color.withValues(alpha: 0.35),
                                      ),
                                    ),
                                    child: ExpansionTile(
                                      dense: true,
                                      tilePadding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 2,
                                      ),
                                      leading: Container(
                                        width: 52,
                                        alignment: Alignment.center,
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 3,
                                          horizontal: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          item.severity,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            fontFamily: AppTheme.monoFont,
                                            color: color,
                                          ),
                                        ),
                                      ),
                                      title: Text(
                                        item.title,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      subtitle: Text(
                                        item.summary,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      trailing: Text(
                                        '${item.durationMs} ms',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontFamily: AppTheme.monoFont,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      childrenPadding: const EdgeInsets.fromLTRB(
                                        14,
                                        0,
                                        14,
                                        12,
                                      ),
                                      children: [
                                        if (item.recommendations.isNotEmpty) ...[
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              s.isZh ? '建议：' : 'Recommendations:',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          ...item.recommendations.map(
                                            (rec) => Padding(
                                              padding: const EdgeInsets.only(bottom: 3),
                                              child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text('• ',
                                                      style: TextStyle(fontSize: 11)),
                                                  Expanded(
                                                    child: Text(
                                                      rec,
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                        ],
                                        if (item.evidenceJson != '{}')
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: cs.surfaceContainerHighest
                                                  .withValues(alpha: 0.45),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: SelectableText(
                                              item.evidenceJson,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontFamily: AppTheme.monoFont,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip(this.label, this.count, this.color);

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        '$label: $count',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          fontFamily: AppTheme.monoFont,
          color: color,
        ),
      ),
    );
  }
}
