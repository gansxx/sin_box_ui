import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_build_info.dart';
import 'core/l10n/app_strings.dart';
import 'core/theme/app_theme.dart';
import 'features/home/home_screen.dart';
import 'features/logs/logs_screen.dart';
import 'features/profile/profiles_screen.dart';
import 'features/proxies/proxies_screen.dart';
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

class _MainShell extends ConsumerWidget {
  const _MainShell();

  static const List<Widget> _pages = [
    HomeScreen(),
    ProfilesScreen(),
    ProxiesScreen(),
    LogsScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                  right: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
                ),
              ),
              child: NavigationRail(
                extended: MediaQuery.sizeOf(context).width >= 1060,
                backgroundColor: Colors.transparent,
                selectedIndex: index,
                onDestinationSelected: (i) =>
                    ref.read(navIndexProvider.notifier).state = i,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AppTheme.primaryIndigo, AppTheme.primaryEmerald],
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.shield_rounded,
                          color: Colors.white,
                          size: 20,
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

    return Scaffold(
      body: IndexedStack(index: index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) =>
            ref.read(navIndexProvider.notifier).state = i,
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
            icon: const Icon(Icons.public_outlined),
            selectedIcon: const Icon(Icons.public_rounded),
            label: s.navProxies,
          ),
          NavigationDestination(
            icon: const Icon(Icons.terminal_outlined),
            selectedIcon: const Icon(Icons.terminal_rounded),
            label: s.navLogs,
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
