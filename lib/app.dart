import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_build_info.dart';
import 'core/l10n/app_strings.dart';
import 'core/theme/app_theme.dart';
import 'features/core/services/windows_tray_service.dart';
import 'features/diagnostics/diagnostics_dialog.dart';
import 'features/home/home_screen.dart';
import 'features/ip_check/ip_check_screen.dart';
import 'features/logs/logs_screen.dart';
import 'features/profile/profiles_screen.dart';
import 'features/proxies/proxies_screen.dart';
import 'features/routing/route_rules_screen.dart';
import 'features/settings/models/app_settings.dart';
import 'features/settings/settings_screen.dart';
import 'features/state/app_providers.dart';

class SingBoxApp extends ConsumerWidget {
  const SingBoxApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final themeMode = switch (settings.themeMode) {
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
      AppThemeMode.system => ThemeMode.system,
    };

    return MaterialApp(
      title: AppBuildInfo.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const _MainShell(),
    );
  }
}

class _MainShell extends ConsumerStatefulWidget {
  const _MainShell();

  @override
  ConsumerState<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<_MainShell> {
  static const List<Widget> _pages = [
    HomeScreen(), // 0
    ProfilesScreen(), // 1
    ProxiesScreen(), // 2
    RouteRulesScreen(), // 3
    IpCheckScreen(), // 4
    LogsScreen(), // 5
    SettingsScreen(), // 6
  ];

  static const List<String> _routeNames = [
    'home',
    'groups',
    'proxies',
    'routing',
    'ip_check',
    'logs',
    'settings',
  ];

  static const List<int> _mobilePageIndices = [0, 1, 3, 4, 6];

  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        try {
          await ref
              .read(connectionProvider.notifier)
              .disconnect()
              .timeout(const Duration(seconds: 6));
        } catch (_) {}
        return AppExitResponse.exit;
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(domainInspectorProvider).ensurePersistentCacheLoaded());
      unawaited(ref.read(updateProvider.notifier).checkOnStartup());
      unawaited(ref.read(surveyProvider.notifier).loadActiveSurveys());
      if (Platform.isWindows) {
        WindowsTrayService.instance.init(
          onToggleConnect: () => ref.read(connectionProvider.notifier).toggle(),
          onSwitchRoutingMode: (mode) =>
              ref.read(connectionProvider.notifier).switchRoutingMode(mode),
          onSelectNode: (nodeId) async {
            final prof = ref.read(profilesProvider).activeProfile;
            if (prof == null) return;
            final node = prof.nodes.where((n) => n.id == nodeId).firstOrNull;
            if (node != null) {
              await ref.read(connectionProvider.notifier).switchNode(prof, node);
            }
          },
          onOpenDiagnostics: () async {
            if (!mounted) return;
            await showDiagnosticsDialog(context, ref);
          },
          onQuitRequested: () async {
            try {
              await ref
                  .read(connectionProvider.notifier)
                  .disconnect()
                  .timeout(const Duration(seconds: 6));
            } catch (_) {}
            await WindowsTrayService.instance.quitApp();
          },
        );
        _syncTrayState();
      }
      if (ref.read(settingsProvider).analyticsEnabled) {
        unawaited(
          ref.read(analyticsClientProvider).capture(
                '\$app_opened',
                currentUrl: 'app://${AppBuildInfo.posthogAppId}/home',
              ),
        );
      }
    });
  }

  void _syncTrayState() {
    if (!Platform.isWindows || !mounted) return;
    final settings = ref.read(settingsProvider);
    final conn = ref.read(connectionProvider);
    final profile = ref.read(profilesProvider).activeProfile;
    final activeNode = profile?.selectedNode;
    final displayTag =
        conn.proxySelectedTag ?? conn.autoSelectedNodeTag ?? activeNode?.tag ?? '';
    final nodes = profile?.nodes
            .map((n) => (
                  id: n.id,
                  tag: n.tag,
                  selected: n.id == profile.selectedNodeId,
                ))
            .toList() ??
        const <({String id, String tag, bool selected})>[];
    unawaited(
      WindowsTrayService.instance.syncState(
        connected: conn.isConnected,
        routingMode: settings.routingMode,
        activeNode: displayTag,
        minimizeToTray: settings.minimizeToTray,
        isZh: settings.locale == AppLocale.zh,
        nodes: nodes,
      ),
    );
  }

  void _selectTab(int i) {
    ref.read(navIndexProvider.notifier).state = i;
    if (ref.read(settingsProvider).analyticsEnabled &&
        i >= 0 &&
        i < _routeNames.length) {
      unawaited(
        ref.read(analyticsClientProvider).capture(
              '\$pageview',
              currentUrl: 'app://${AppBuildInfo.posthogAppId}/${_routeNames[i]}',
              properties: {'screen': _routeNames[i]},
            ),
      );
    }
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  bool _promptShowing = false;

  void _showDiagnosticPrompt(String reason) {
    if (!mounted || _promptShowing) return;
    final locale = ref.read(settingsProvider).locale;
    final s = AppStrings.of(locale);
    _promptShowing = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: AppTheme.accentRed,
          size: 32,
        ),
        title: Text(s.connectFailedPromptTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            '$reason\n\n'
            '${s.isZh ? '是否立即调用诊断工具排查本地端口、DNS、节点可达性与系统代理状态？' : 'Would you like to run diagnostics to inspect local ports, DNS, proxy reachability, and system settings?'}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.notNow),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _selectTab(5);
            },
            child: Text(s.viewLogs),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(
                showDiagnosticsDialog(
                  context,
                  ref,
                  autoRun: true,
                  triggerReason: reason,
                ),
              );
            },
            icon: const Icon(Icons.troubleshoot_rounded, size: 16),
            label: Text(s.runDiagnostics),
          ),
        ],
      ),
    ).whenComplete(() => _promptShowing = false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      connectionProvider.select((c) => c.diagnosticPromptNonce),
      (prev, next) {
        if (next > (prev ?? 0)) {
          final conn = ref.read(connectionProvider);
          final reason = conn.diagnosticPromptReason ??
              conn.errorMessage ??
              'Connection latency test timed out.';
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showDiagnosticPrompt(reason);
          });
        }
      },
    );

    if (Platform.isWindows) {
      ref.listen(connectionProvider, (_, _) => _syncTrayState());
      ref.listen(settingsProvider, (_, _) => _syncTrayState());
      ref.listen(profilesProvider, (_, _) => _syncTrayState());
    }

    final index = ref.watch(navIndexProvider);
    final locale = ref.watch(settingsProvider.select((s) => s.locale));
    final hasUpdate =
        ref.watch(updateProvider.select((u) => u.result?.hasUpdate ?? false));
    final s = AppStrings.of(locale);
    final cs = Theme.of(context).colorScheme;

    final isWide = MediaQuery.sizeOf(context).width >= 840;

    Widget settingsIcon(bool selected) {
      final icon = Icon(selected ? Icons.settings : Icons.settings_outlined);
      if (!hasUpdate) return icon;
      return Badge(
        smallSize: 8,
        backgroundColor: AppTheme.primaryEmerald,
        child: icon,
      );
    }

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(
                  right:
                      BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
                ),
              ),
              child: NavigationRail(
                extended: MediaQuery.sizeOf(context).width >= 1060,
                backgroundColor: Colors.transparent,
                selectedIndex: index,
                onDestinationSelected: _selectTab,
                leading: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.asset(
                          'assets/images/app_icon.png',
                          width: 36,
                          height: 36,
                          fit: BoxFit.cover,
                        ),
                      ),
                      if (MediaQuery.sizeOf(context).width >= 1060) ...[
                        const SizedBox(width: 10),
                        const Text(
                          'SingBox UI',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                destinations: [
                  NavigationRailDestination(
                    icon: const Icon(Icons.bolt_outlined),
                    selectedIcon: const Icon(Icons.bolt_rounded),
                    label: Text(s.navHome),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.layers_outlined),
                    selectedIcon: const Icon(Icons.layers_rounded),
                    label: Text(s.navProfiles),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.public_outlined),
                    selectedIcon: const Icon(Icons.public_rounded),
                    label: Text(s.navProxies),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.alt_route_outlined),
                    selectedIcon: const Icon(Icons.alt_route_rounded),
                    label: Text(s.navRouting),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.travel_explore_outlined),
                    selectedIcon: const Icon(Icons.travel_explore_rounded),
                    label: Text(s.navIpCheck),
                  ),
                  NavigationRailDestination(
                    icon: const Icon(Icons.terminal_outlined),
                    selectedIcon: const Icon(Icons.terminal_rounded),
                    label: Text(s.navLogs),
                  ),
                  NavigationRailDestination(
                    icon: settingsIcon(false),
                    selectedIcon: settingsIcon(true),
                    label: Text(s.navSettings),
                  ),
                ],
              ),
            ),
            Expanded(
              child: IndexedStack(index: index, children: _pages),
            ),
          ],
        ),
      );
    }

    final mobileSelected = _mobilePageIndices.indexOf(index);
    return Scaffold(
      body: IndexedStack(index: index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: mobileSelected >= 0 ? mobileSelected : 0,
        onDestinationSelected: (i) => _selectTab(_mobilePageIndices[i]),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.bolt_outlined),
            selectedIcon: const Icon(Icons.bolt_rounded),
            label: s.navHome,
          ),
          NavigationDestination(
            icon: const Icon(Icons.layers_outlined),
            selectedIcon: const Icon(Icons.layers_rounded),
            label: s.navProfiles,
          ),
          NavigationDestination(
            icon: const Icon(Icons.alt_route_outlined),
            selectedIcon: const Icon(Icons.alt_route_rounded),
            label: s.navRouting,
          ),
          NavigationDestination(
            icon: const Icon(Icons.travel_explore_outlined),
            selectedIcon: const Icon(Icons.travel_explore_rounded),
            label: s.navIpCheck,
          ),
          NavigationDestination(
            icon: settingsIcon(false),
            selectedIcon: settingsIcon(true),
            label: s.navSettings,
          ),
        ],
      ),
    );
  }
}
