import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_build_info.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../analytics/widgets/survey_widget.dart';
import '../core/services/windows_tray_service.dart';
import '../core/services/windows_tun_helper.dart';
import '../diagnostics/diagnostics_dialog.dart';
import '../state/app_providers.dart';
import 'models/app_settings.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _editNumberDialog(
    BuildContext context, {
    required String title,
    required int current,
    required void Function(int) onSave,
  }) async {
    final ctrl = TextEditingController(text: current.toString());
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = int.tryParse(ctrl.text.trim());
              if (v != null && v > 0) onSave(v);
              Navigator.pop(ctx);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  Future<void> _editTextDialog(
    BuildContext context, {
    required String title,
    required String current,
    required void Function(String) onSave,
  }) async {
    final ctrl = TextEditingController(text: current);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isNotEmpty) onSave(v);
              Navigator.pop(ctx);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = AppStrings.of(settings.locale);
    final conn = ref.watch(connectionProvider);
    final updateState = ref.watch(updateProvider);
    final updateNotifier = ref.read(updateProvider.notifier);
    final isAdminAsync = Platform.isWindows ? ref.watch(windowsAdminProvider) : null;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(s.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _SectionTitle(s.sectionGeneral),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(s.theme),
                  trailing: SegmentedButton<AppThemeMode>(
                    segments: [
                      ButtonSegment(value: AppThemeMode.system, label: Text(s.themeSystem)),
                      ButtonSegment(value: AppThemeMode.light, label: Text(s.themeLight)),
                      ButtonSegment(value: AppThemeMode.dark, label: Text(s.themeDark)),
                    ],
                    selected: {settings.themeMode},
                    onSelectionChanged: (sel) =>
                        notifier.update(settings.copyWith(themeMode: sel.first)),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.language_rounded),
                  title: Text(s.language),
                  trailing: SegmentedButton<AppLocale>(
                    segments: const [
                      ButtonSegment(value: AppLocale.zh, label: Text('中文')),
                      ButtonSegment(value: AppLocale.en, label: Text('EN')),
                    ],
                    selected: {settings.locale},
                    onSelectionChanged: (sel) =>
                        notifier.update(settings.copyWith(locale: sel.first)),
                  ),
                ),
                if (Platform.isWindows) ...[
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.minimize_rounded),
                    title: Text(
                      s.isZh ? '关闭窗口时最小化到系统托盘' : 'Minimize to tray on close',
                    ),
                    subtitle: Text(
                      s.isZh
                          ? '可在任务栏托盘图标右键快捷连接、切模式/节点或退出'
                          : 'Right-click tray icon for quick controls or exit',
                      style: const TextStyle(fontSize: 11),
                    ),
                    value: settings.minimizeToTray,
                    onChanged: (v) =>
                        notifier.update(settings.copyWith(minimizeToTray: v)),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.rocket_launch_outlined),
                    title: Text(
                      s.isZh
                          ? 'Windows 开机自启（最小化到托盘）'
                          : 'Launch at Windows startup (minimized)',
                    ),
                    value: settings.launchAtStartup,
                    onChanged: (v) async {
                      try {
                        await WindowsStartupHelper.setEnabled(v);
                        await notifier.update(
                          settings.copyWith(launchAtStartup: v),
                        );
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      }
                    },
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 18),
          _SectionTitle(s.sectionNetwork),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.vpn_lock_rounded),
                  title: Text(s.serviceMode),
                  trailing: DropdownButton<ServiceMode>(
                    value: settings.serviceMode,
                    underline: const SizedBox.shrink(),
                    items: [
                      if (!Platform.isAndroid)
                        DropdownMenuItem(
                          value: ServiceMode.systemProxy,
                          child: Text(s.svcSystemProxy),
                        ),
                      DropdownMenuItem(
                        value: ServiceMode.vpn,
                        child: Text(s.svcVpn),
                      ),
                      DropdownMenuItem(
                        value: ServiceMode.proxyOnly,
                        child: Text(s.svcProxyOnly),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        ref.read(connectionProvider.notifier).switchServiceMode(v);
                      }
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.layers_outlined),
                  title: Text(s.tunStack),
                  trailing: DropdownButton<TunStack>(
                    value: settings.tunStack,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: TunStack.mixed, child: Text('mixed')),
                      DropdownMenuItem(value: TunStack.system, child: Text('system')),
                      DropdownMenuItem(value: TunStack.gvisor, child: Text('gvisor')),
                    ],
                    onChanged: (v) {
                      if (v != null) notifier.update(settings.copyWith(tunStack: v));
                    },
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.security_rounded),
                  title: Text(s.tunStrictRoute),
                  value: settings.strictRoute,
                  onChanged: (v) => notifier.update(settings.copyWith(strictRoute: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.alt_route_rounded),
                  title: Text(s.tunAutoRoute),
                  value: settings.tunAutoRoute,
                  onChanged: (v) => notifier.update(settings.copyWith(tunAutoRoute: v)),
                ),
                if (Platform.isWindows) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      (isAdminAsync?.valueOrNull ?? false)
                          ? Icons.verified_user_rounded
                          : Icons.admin_panel_settings_outlined,
                      color: (isAdminAsync?.valueOrNull ?? false)
                          ? AppTheme.primaryEmerald
                          : AppTheme.accentAmber,
                    ),
                    title: Text(s.adminPrivilege),
                    subtitle: Text(
                      (isAdminAsync?.valueOrNull ?? false)
                          ? s.adminGranted
                          : s.adminRequired,
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: (isAdminAsync?.valueOrNull ?? false)
                        ? const Icon(Icons.check_circle, color: AppTheme.primaryEmerald)
                        : TextButton.icon(
                            onPressed: () async {
                              try {
                                await WindowsTunHelper.relaunchAsAdmin();
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.shield_outlined, size: 16),
                            label: Text(s.relaunchAsAdmin),
                          ),
                  ),
                ],
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.settings_ethernet_rounded),
                  title: Text(s.mixedPort),
                  trailing: Text(
                    '${settings.mixedPort}',
                    style: const TextStyle(fontFamily: AppTheme.monoFont),
                  ),
                  onTap: () => _editNumberDialog(
                    context,
                    title: s.mixedPort,
                    current: settings.mixedPort,
                    onSave: (v) => notifier.update(settings.copyWith(mixedPort: v)),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.api_rounded),
                  title: Text(s.clashApiPort),
                  trailing: Text(
                    '${settings.clashApiPort}',
                    style: const TextStyle(fontFamily: AppTheme.monoFont),
                  ),
                  onTap: () => _editNumberDialog(
                    context,
                    title: s.clashApiPort,
                    current: settings.clashApiPort,
                    onSave: (v) => notifier.update(settings.copyWith(clashApiPort: v)),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(s.remoteDns),
                  trailing: Text(
                    settings.remoteDns,
                    style: const TextStyle(fontFamily: AppTheme.monoFont),
                  ),
                  onTap: () => _editTextDialog(
                    context,
                    title: s.remoteDns,
                    current: settings.remoteDns,
                    onSave: (v) => notifier.syncLegacyDns('dns_remote', v),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.dns_rounded),
                  title: Text(s.directDns),
                  trailing: Text(
                    settings.directDns,
                    style: const TextStyle(fontFamily: AppTheme.monoFont),
                  ),
                  onTap: () => _editTextDialog(
                    context,
                    title: s.directDns,
                    current: settings.directDns,
                    onSave: (v) => notifier.syncLegacyDns('dns_direct', v),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: Text(s.mtu),
                  trailing: Text(
                    '${settings.mtu}',
                    style: const TextStyle(fontFamily: AppTheme.monoFont),
                  ),
                  onTap: () => _editNumberDialog(
                    context,
                    title: s.mtu,
                    current: settings.mtu,
                    onSave: (v) => notifier.update(settings.copyWith(mtu: v)),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.home_work_outlined),
                  title: Text(s.bypassLan),
                  value: settings.bypassLan,
                  onChanged: (v) => notifier.update(settings.copyWith(bypassLan: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.six_mp_outlined),
                  title: Text(s.enableIpv6),
                  value: settings.enableIpv6,
                  onChanged: (v) => notifier.update(settings.copyWith(enableIpv6: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.analytics_outlined),
                  title: Text(
                    s.isZh ? '匿名使用统计 (PostHog)' : 'Anonymous Analytics (PostHog)',
                  ),
                  subtitle: Text(
                    s.isZh ? '不含节点信息与隐私数据，可随时关闭' : 'No proxy secrets collected',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: settings.analyticsEnabled,
                  onChanged: (v) =>
                      notifier.update(settings.copyWith(analyticsEnabled: v)),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.feedback_outlined),
                  title: Text(
                    s.isZh ? '功能需求与反馈 (Survey)' : 'Feature Requests & Survey',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showSurveyFeedbackDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.troubleshoot_rounded,
                      color: AppTheme.primaryIndigo),
                  title: Text(s.diagnosticsTitle),
                  subtitle: Text(
                    Platform.isWindows
                        ? (s.isZh
                            ? 'UI 内运行 debug.exe 诊断报告，也可一键打开 Web 面板'
                            : 'Run debug.exe diagnostics inside UI or open Web dashboard')
                        : (s.isZh
                            ? '检测本地端口、DNS、代理连通性与配置有效性'
                            : 'Check local ports, DNS, proxy reachability & config'),
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showDiagnosticsDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.subject_rounded),
                  title: Text(s.logLevel),
                  trailing: DropdownButton<String>(
                    value: settings.logLevel,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'debug', child: Text('debug')),
                      DropdownMenuItem(value: 'info', child: Text('info')),
                      DropdownMenuItem(value: 'warn', child: Text('warn')),
                      DropdownMenuItem(value: 'error', child: Text('error')),
                    ],
                    onChanged: (v) {
                      if (v != null) notifier.update(settings.copyWith(logLevel: v));
                    },
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.save_outlined),
                  title: Text(s.saveLogsToFile),
                  subtitle: Text(
                    s.saveLogsToFileSubtitle,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: settings.saveLogsToFile,
                  onChanged: (v) =>
                      notifier.update(settings.copyWith(saveLogsToFile: v)),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: Text(s.maxLogEntries),
                  trailing: DropdownButton<int>(
                    value: const [200, 500, 1000, 2000]
                            .contains(settings.maxLogEntries)
                        ? settings.maxLogEntries
                        : 500,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 200, child: Text('200')),
                      DropdownMenuItem(value: 500, child: Text('500')),
                      DropdownMenuItem(value: 1000, child: Text('1000')),
                      DropdownMenuItem(value: 2000, child: Text('2000')),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        notifier.update(settings.copyWith(maxLogEntries: v));
                      }
                    },
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          _SectionTitle(s.sectionUpdate),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.system_update_rounded, color: AppTheme.primaryEmerald),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${AppBuildInfo.githubOwner}/${AppBuildInfo.githubRepo}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              updateState.result != null
                                  ? '${updateState.result!.branch} · ${updateState.result!.currentVersion} → ${updateState.result!.remoteVersion}'
                                  : 'v${AppBuildInfo.appVersion} (${AppBuildInfo.appCommit})',
                              style: TextStyle(
                                fontSize: 12,
                                fontFamily: AppTheme.monoFont,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: updateState.checking
                            ? null
                            : () => updateNotifier.check(),
                        icon: updateState.checking
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(s.checkUpdate),
                      ),
                    ],
                  ),
                  if (updateState.result != null) ...[
                    const SizedBox(height: 12),
                    if (updateState.result!.error != null)
                      Text(
                        updateState.result!.error!,
                        style: const TextStyle(color: AppTheme.accentRed, fontSize: 12),
                      )
                    else if (!updateState.result!.hasUpdate)
                      Row(
                        children: [
                          const Icon(Icons.check_circle_outline, size: 16, color: AppTheme.primaryEmerald),
                          const SizedBox(width: 6),
                          Text(s.upToDate, style: const TextStyle(fontSize: 13)),
                        ],
                      )
                    else ...[
                      Text(
                        s.updateAvailable,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryEmerald,
                        ),
                      ),
                      if (updateState.result!.incomingCommits.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        ...updateState.result!.incomingCommits.take(6).map(
                              (c) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  '• ${c.hash} ${c.subject}',
                                  style: const TextStyle(
                                    fontFamily: AppTheme.monoFont,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                      ],
                      if (updateState.result!.hasUncommittedChanges) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.accentAmber.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            s.dirtyWorktreeWarning,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                      if (updateState.result!.releaseNotes != null &&
                          updateState.result!.releaseNotes!.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          updateState.result!.releaseNotes!.trim(),
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                      ],
                      if (updateState.result!.transportRoute != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          s.isZh
                              ? '检查链路：${updateState.result!.transportRoute}'
                              : 'Route: ${updateState.result!.transportRoute}',
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (updateState.downloadProgress != null) ...[
                        const SizedBox(height: 10),
                        LinearProgressIndicator(value: updateState.downloadProgress),
                        const SizedBox(height: 4),
                        Text(
                          updateState.downloadDetail ??
                              '${(updateState.downloadProgress! * 100).toStringAsFixed(0)}%',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: AppTheme.monoFont,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (updateState.result!.isGitRepo ||
                              updateState.result!.selectedAsset != null)
                            FilledButton.icon(
                              onPressed: (updateState.updating ||
                                      updateState.result!.hasUncommittedChanges)
                                  ? null
                                  : () => updateNotifier.applyAndRestart(),
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: Text(
                                updateState.result!.isGitRepo
                                    ? s.updateAndRestart
                                    : s.autoDownloadInstall,
                              ),
                            ),
                          if (Platform.isWindows)
                            FilledButton.tonalIcon(
                              onPressed: updateState.updating
                                  ? null
                                  : () => updateNotifier.launchStandaloneUpdater(),
                              icon: const Icon(Icons.open_in_new_rounded, size: 18),
                              label: Text(s.launchStandaloneUpdater),
                            ),
                          if (updateState.result!.releasePageUrl != null)
                            OutlinedButton.icon(
                              onPressed: () => updateNotifier.openReleaseInBrowser(
                                updateState.result!.releasePageUrl!,
                              ),
                              icon: const Icon(Icons.public_rounded, size: 18),
                              label: Text(s.openRelease),
                            ),
                        ],
                      ),
                    ],
                  ],
                  if (Platform.isWindows &&
                      !(updateState.result?.hasUpdate ?? false)) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: updateState.updating
                              ? null
                              : () => updateNotifier.launchStandaloneUpdater(),
                          icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                          label: Text(s.launchStandaloneUpdater),
                        ),
                        if (updateState.result?.isGitRepo ?? false)
                          OutlinedButton.icon(
                            onPressed: updateState.checking
                                ? null
                                : () => updateNotifier.checkReleases(),
                            icon: const Icon(Icons.cloud_download_outlined, size: 18),
                            label: Text(s.checkReleaseBtn),
                          ),
                      ],
                    ),
                  ],
                  if (updateState.statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      updateState.statusMessage!,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),
          _SectionTitle(s.sectionAbout),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      'assets/images/app_icon.png',
                      width: 34,
                      height: 34,
                      fit: BoxFit.cover,
                    ),
                  ),
                  title: const Text(AppBuildInfo.appName),
                  subtitle: Text(
                    'v${AppBuildInfo.appVersion} · ${AppBuildInfo.githubRepoUrl}',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('sing-box Core'),
                  subtitle: Text(conn.coreVersion),
                ),
                if (Platform.isAndroid) ...[
                  const Divider(height: 1),
                  const ListTile(
                    leading: Icon(Icons.swap_horiz_rounded),
                    title: Text('Android TUN Bridge'),
                    subtitle: Text('hev-socks5-tunnel ${AppBuildInfo.hevTunnelVersion}'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> launchWindowsDebugger(BuildContext context, bool isZh) async {
  final exeDir = p.dirname(Platform.resolvedExecutable);
  final candidates = [
    p.join(exeDir, 'debug.exe'),
    p.join(Directory.current.path, 'build', 'windows', 'x64', 'runner', 'Release', 'debug.exe'),
  ];
  String? found;
  for (final c in candidates) {
    if (await File(c).exists()) {
      found = c;
      break;
    }
  }
  if (found == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isZh
              ? '未找到 debug.exe（请先构建 Windows Release 包）'
              : 'debug.exe not found (build Windows Release first)'),
          backgroundColor: AppTheme.accentRed,
        ),
      );
    }
    return;
  }
  await Process.start(found, ['--serve', '--open'], mode: ProcessStartMode.detached);
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
