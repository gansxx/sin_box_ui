import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../analytics/widgets/survey_widget.dart';
import '../core/services/core_engine.dart';
import '../diagnostics/diagnostics_dialog.dart';
import '../settings/models/app_settings.dart';
import '../state/app_providers.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  String _serviceModeLabel(ServiceMode mode, AppStrings s) {
    return switch (mode) {
      ServiceMode.systemProxy => s.svcSystemProxy,
      ServiceMode.vpn => s.svcVpn,
      ServiceMode.proxyOnly => s.svcProxyOnly,
    };
  }

  Future<void> _showQuickNodeSwitcher(BuildContext context, AppStrings s) async {
    final profile = ref.read(profilesProvider).activeProfile;
    if (profile == null || profile.nodes.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        shrinkWrap: true,
        itemCount: profile.nodes.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (ctx, i) {
          final node = profile.nodes[i];
          final selected = node.id == profile.selectedNode?.id;
          final d = node.latencyMs;
          final dColor = d == null
              ? Colors.grey
              : d < 250
                  ? AppTheme.primaryEmerald
                  : d < 600
                      ? AppTheme.accentAmber
                      : AppTheme.accentRed;
          return ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            leading: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? AppTheme.primaryEmerald : null,
            ),
            title: Text(
              node.tag,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            subtitle: Text(
              '${node.protocolBadge} · ${node.server}:${node.serverPort}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontFamily: AppTheme.monoFont),
            ),
            trailing: Text(
              d != null ? '$d ms' : '--',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFamily: AppTheme.monoFont,
                color: dColor,
              ),
            ),
            onTap: () {
              Navigator.pop(ctx);
              ref.read(connectionProvider.notifier).switchNode(profile, node);
            },
          );
        },
      ),
    );
  }

  Future<void> _showRouteGroupPicker(BuildContext context, AppStrings s) async {
    final settings = ref.read(settingsProvider);
    final groups = settings.routeRuleGroups;
    if (groups.isEmpty) return;
    final activeId = settings.activeRouteGroup?.id;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        shrinkWrap: true,
        itemCount: groups.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (ctx, i) {
          final g = groups[i];
          final selected = g.id == activeId;
          return ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            leading: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? AppTheme.primaryEmerald : null,
            ),
            title: Text(
              g.name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            subtitle: Text(
              g.description ?? '${g.rules.length} rules · final=${g.routeFinal}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
            trailing: Chip(
              label: Text(
                g.routeFinal.toUpperCase(),
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
              ),
              visualDensity: VisualDensity.compact,
            ),
            onTap: () async {
              Navigator.pop(ctx);
              await ref.read(settingsProvider.notifier).selectRouteGroup(g.id);
              if (ref.read(connectionProvider).isConnected) {
                ref.read(configDirtyProvider.notifier).state = true;
              }
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final profiles = ref.watch(profilesProvider);
    final activeProfile = profiles.activeProfile;
    final activeNode = activeProfile?.selectedNode;
    final conn = ref.watch(connectionProvider);
    final updateState = ref.watch(updateProvider);
    final surveyState = ref.watch(surveyProvider);
    final cs = Theme.of(context).colorScheme;

    final isConnected = conn.isConnected;
    final isConnecting = conn.status == CoreConnectionState.connecting;
    final isError = conn.status == CoreConnectionState.error;

    final ringColor = isConnected
        ? AppTheme.primaryEmerald
        : isConnecting
            ? AppTheme.accentAmber
            : isError
                ? AppTheme.accentRed
                : cs.primary;

    final statusText = switch (conn.status) {
      CoreConnectionState.disconnected => s.statusDisconnected,
      CoreConnectionState.connecting => s.statusConnecting,
      CoreConnectionState.connected => s.statusConnected,
      CoreConnectionState.disconnecting => s.statusDisconnecting,
      CoreConnectionState.error => s.statusError,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('SingBox UI'),
        actions: [
          IconButton(
            tooltip: s.runDiagnostics,
            icon: const Icon(Icons.troubleshoot_rounded),
            onPressed: () => showDiagnosticsDialog(context, ref),
          ),
          IconButton(
            tooltip: s.isZh ? '反馈 / Survey' : 'Feedback / Survey',
            icon: const Icon(Icons.feedback_outlined),
            onPressed: () => showSurveyFeedbackDialog(context, ref),
          ),
          if (MediaQuery.sizeOf(context).width < 840) ...[
            IconButton(
              tooltip: s.navProxies,
              icon: const Icon(Icons.public_rounded),
              onPressed: () => ref.read(navIndexProvider.notifier).state = 2,
            ),
            IconButton(
              tooltip: s.navLogs,
              icon: const Icon(Icons.terminal_rounded),
              onPressed: () => ref.read(navIndexProvider.notifier).state = 5,
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              avatar: Icon(
                settings.serviceMode == ServiceMode.vpn
                    ? Icons.shield_rounded
                    : Icons.lan_outlined,
                size: 16,
                color: settings.serviceMode == ServiceMode.vpn
                    ? AppTheme.primaryEmerald
                    : cs.primary,
              ),
              label: Text(
                settings.serviceMode == ServiceMode.vpn
                    ? 'TUN'
                    : _serviceModeLabel(settings.serviceMode, s),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Update Available Banner (dismissible)
                  if ((updateState.result?.hasUpdate ?? false) &&
                      !updateState.bannerDismissed) ...[
                    Card(
                      color: AppTheme.primaryEmerald.withValues(alpha: 0.14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: AppTheme.primaryEmerald.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.system_update_rounded,
                              color: AppTheme.primaryEmerald,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${s.updateAvailable}: ${updateState.result!.remoteVersion}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            FilledButton.tonal(
                              onPressed: updateState.updating
                                  ? null
                                  : () {
                                      final res = updateState.result!;
                                      if (res.isGitRepo ||
                                          res.selectedAsset != null ||
                                          Platform.isWindows) {
                                        ref
                                            .read(updateProvider.notifier)
                                            .applyAndRestart();
                                      } else {
                                        ref.read(navIndexProvider.notifier).state =
                                            6;
                                      }
                                    },
                              child: Text(s.updateNow),
                            ),
                            TextButton(
                              onPressed: () =>
                                  ref.read(navIndexProvider.notifier).state = 6,
                              child: Text(s.navSettings),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => ref
                                  .read(updateProvider.notifier)
                                  .dismissBanner(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Active Profile Banner
                  Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => ref.read(navIndexProvider.notifier).state = 1,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: (activeNode != null
                                        ? AppTheme.primaryEmerald
                                        : cs.primary)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                activeNode != null
                                    ? Icons.dns_rounded
                                    : Icons.add_link_rounded,
                                color: activeNode != null
                                    ? AppTheme.primaryEmerald
                                    : cs.primary,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: activeNode == null
                                  ? Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.noProfileSelected,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          s.addProfileHint,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                activeNode.tag,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 15,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: cs.primary.withValues(alpha: 0.14),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                activeNode.protocolBadge,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: cs.primary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          activeProfile?.autoFailover == true &&
                                                  conn.autoSelectedNodeTag != null
                                              ? '${activeNode.server}:${activeNode.serverPort} · auto→${conn.autoSelectedNodeTag}'
                                              : '${activeNode.server}:${activeNode.serverPort}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontFamily: AppTheme.monoFont,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                            const SizedBox(width: 8),
                            if (activeProfile != null &&
                                activeProfile.nodes.length > 1) ...[
                              IconButton.filledTonal(
                                tooltip: s.expandNodes,
                                onPressed: () =>
                                    _showQuickNodeSwitcher(context, s),
                                icon: const Icon(Icons.swap_horiz_rounded,
                                    size: 18),
                              ),
                              const SizedBox(width: 4),
                            ],
                            FilledButton.tonal(
                              onPressed: () =>
                                  ref.read(navIndexProvider.notifier).state = 1,
                              child: Text(
                                activeNode == null ? s.importNow : s.switchProfile,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 28),

                  // Central Animated Hiddify-style Power Button
                  Center(
                    child: AnimatedBuilder(
                      animation: _pulseCtrl,
                      builder: (context, child) {
                        final pulse = isConnected || isConnecting
                            ? _pulseCtrl.value
                            : 0.0;
                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 210 + pulse * 26,
                              height: 210 + pulse * 26,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: ringColor.withValues(
                                  alpha: isConnected
                                      ? 0.08 + (1 - pulse) * 0.06
                                      : 0.05,
                                ),
                              ),
                            ),
                            Container(
                              width: 178 + pulse * 10,
                              height: 178 + pulse * 10,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: ringColor.withValues(
                                    alpha: isConnected ? 0.45 : 0.22,
                                  ),
                                  width: 2,
                                ),
                              ),
                            ),
                            child!,
                          ],
                        );
                      },
                      child: Material(
                        color: isConnected
                            ? AppTheme.primaryEmerald
                            : isConnecting
                                ? AppTheme.accentAmber
                                : cs.surfaceContainerHighest,
                        shape: const CircleBorder(),
                        elevation: isConnected ? 10 : 2,
                        shadowColor: ringColor.withValues(alpha: 0.45),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            if (activeProfile == null) {
                              ref.read(navIndexProvider.notifier).state = 1;
                              return;
                            }
                            ref.read(connectionProvider.notifier).toggle();
                          },
                          child: SizedBox(
                            width: 148,
                            height: 148,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (isConnecting)
                                  const SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3.5,
                                      color: Colors.white,
                                    ),
                                  )
                                else
                                  Icon(
                                    Icons.power_settings_new_rounded,
                                    size: 56,
                                    color: isConnected
                                        ? Colors.white
                                        : isError
                                            ? AppTheme.accentRed
                                            : cs.onSurface,
                                  ),
                                const SizedBox(height: 6),
                                Text(
                                  isConnected ? formatDuration(conn.elapsed) : s.tapToConnect,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isConnected || isConnecting
                                        ? Colors.white
                                        : cs.onSurfaceVariant,
                                    fontFamily: isConnected ? AppTheme.monoFont : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Status label + Error banner
                  Center(
                    child: Column(
                      children: [
                        Text(
                          statusText,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: ringColor,
                          ),
                        ),
                        if (isConnecting &&
                            conn.connectivityStatus ==
                                ConnectivityStatus.checking) ...[
                          const SizedBox(height: 6),
                          Text(
                            s.connectingTestingLatency,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.accentAmber,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (isConnected) ...[
                          const SizedBox(height: 8),
                          InkWell(
                            borderRadius: BorderRadius.circular(20),
                                  onTap: conn.connectivityStatus ==
                                          ConnectivityStatus.unreachable
                                      ? () => showDiagnosticsDialog(
                                            context,
                                            ref,
                                            triggerReason:
                                                conn.connectivityMessage,
                                          )
                                      : () => ref
                                          .read(connectionProvider.notifier)
                                          .testActiveDelay(),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: (conn.connectivityStatus ==
                                            ConnectivityStatus.reachable
                                        ? AppTheme.primaryEmerald
                                        : conn.connectivityStatus ==
                                                ConnectivityStatus.unreachable
                                            ? AppTheme.accentRed
                                            : AppTheme.accentAmber)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (conn.connectivityStatus ==
                                      ConnectivityStatus.checking)
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  else
                                    Icon(
                                      conn.connectivityStatus ==
                                              ConnectivityStatus.reachable
                                          ? Icons.verified_rounded
                                          : Icons.warning_amber_rounded,
                                      size: 14,
                                      color: conn.connectivityStatus ==
                                              ConnectivityStatus.reachable
                                          ? AppTheme.primaryEmerald
                                          : AppTheme.accentRed,
                                    ),
                                  const SizedBox(width: 6),
                                  Text(
                                    conn.connectivityStatus ==
                                            ConnectivityStatus.checking
                                        ? s.connectivityChecking
                                        : conn.connectivityStatus ==
                                                ConnectivityStatus.reachable
                                            ? '${s.connectivityOk}${conn.connectivityMessage != null ? ' · ${conn.connectivityMessage}' : ''}'
                                            : s.connectivityFail,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: conn.connectivityStatus ==
                                              ConnectivityStatus.reachable
                                          ? AppTheme.primaryEmerald
                                          : conn.connectivityStatus ==
                                                  ConnectivityStatus.unreachable
                                              ? AppTheme.accentRed
                                              : cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (isError && conn.errorMessage != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.accentRed.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.accentRed.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  conn.errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.accentRed,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    FilledButton.tonalIcon(
                                      style: FilledButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => showDiagnosticsDialog(
                                        context,
                                        ref,
                                        triggerReason: conn.errorMessage,
                                      ),
                                      icon: const Icon(
                                        Icons.troubleshoot_rounded,
                                        size: 16,
                                      ),
                                      label: Text(s.runDiagnostics),
                                    ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: () => ref
                                          .read(navIndexProvider.notifier)
                                          .state = 5,
                                      child: Text(s.viewLogs),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Routing mode & Service mode (System Proxy / TUN / Proxy Only) switchers
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SegmentedButton<RoutingMode>(
                          segments: [
                            ButtonSegment(
                              value: RoutingMode.rule,
                              icon: const Icon(Icons.alt_route_rounded, size: 18),
                              label: Text(s.modeRule),
                            ),
                            ButtonSegment(
                              value: RoutingMode.global,
                              icon: const Icon(Icons.public_rounded, size: 18),
                              label: Text(s.modeGlobal),
                            ),
                            ButtonSegment(
                              value: RoutingMode.direct,
                              icon: const Icon(Icons.near_me_outlined, size: 18),
                              label: Text(s.modeDirect),
                            ),
                          ],
                          selected: {settings.routingMode},
                          onSelectionChanged: (sel) {
                            ref
                                .read(connectionProvider.notifier)
                                .switchRoutingMode(sel.first);
                          },
                        ),
                        SegmentedButton<ServiceMode>(
                          segments: [
                            if (!Platform.isAndroid)
                              ButtonSegment(
                                value: ServiceMode.systemProxy,
                                icon: const Icon(Icons.computer_rounded, size: 18),
                                label: Text(s.svcSystemProxy),
                              ),
                            ButtonSegment(
                              value: ServiceMode.vpn,
                              icon: const Icon(Icons.shield_outlined, size: 18),
                              label: Text(s.svcVpn),
                            ),
                            ButtonSegment(
                              value: ServiceMode.proxyOnly,
                              icon: const Icon(Icons.lan_outlined, size: 18),
                              label: Text(s.svcProxyOnly),
                            ),
                          ],
                          selected: {settings.serviceMode},
                          onSelectionChanged: (sel) {
                            ref
                                .read(connectionProvider.notifier)
                                .switchServiceMode(sel.first);
                          },
                        ),
                        if (settings.activeRouteGroup != null)
                          ActionChip(
                            avatar: const Icon(Icons.alt_route_rounded, size: 16),
                            label: Text(
                              '${s.activeRouteGroupLabel}: ${settings.activeRouteGroup!.name}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: () => _showRouteGroupPicker(context, s),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Telemetry Grid
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cols = constraints.maxWidth >= 560 ? 4 : 2;
                      final width =
                          (constraints.maxWidth - (cols - 1) * 12) / cols;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          _MetricCard(
                            width: width,
                            icon: Icons.arrow_upward_rounded,
                            iconColor: AppTheme.primaryIndigo,
                            label: s.upload,
                            value: formatSpeed(conn.upSpeed),
                            subValue: formatBytes(conn.totalUp),
                          ),
                          _MetricCard(
                            width: width,
                            icon: Icons.arrow_downward_rounded,
                            iconColor: AppTheme.primaryEmerald,
                            label: s.download,
                            value: formatSpeed(conn.downSpeed),
                            subValue: formatBytes(conn.totalDown),
                          ),
                          _MetricCard(
                            width: width,
                            icon: Icons.speed_rounded,
                            iconColor: AppTheme.accentAmber,
                            label: s.latency,
                            value: conn.testingDelay
                                ? '...'
                                : conn.latencyMs != null
                                    ? '${conn.latencyMs} ms'
                                    : s.notTested,
                            subValue: s.test,
                            onTap: isConnected
                                ? () => ref
                                    .read(connectionProvider.notifier)
                                    .testActiveDelay()
                                : null,
                          ),
                          _MetricCard(
                            width: width,
                            icon: Icons.travel_explore_rounded,
                            iconColor: cs.primary,
                            label: s.exitIp,
                            value: conn.testingIp
                                ? '...'
                                : (conn.exitIp ?? s.notTested),
                            subValue: isConnected ? s.viewDetails : s.navIpCheck,
                            onTap: () => ref.read(navIndexProvider.notifier).state = 4,
                          ),
                        ],
                      );
                    },
                  ),

                  // PostHog-style Survey popover card when an active remote survey exists
                  if (surveyState.activeSurvey != null &&
                      !surveyState.dismissed) ...[
                    const SizedBox(height: 20),
                    SurveyPopoverCard(
                      survey: surveyState.activeSurvey!,
                      onDismiss: () =>
                          ref.read(surveyProvider.notifier).dismissActive(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.width,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.subValue,
    this.onTap,
  });

  final double width;
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String subValue;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 16, color: iconColor),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFamily: AppTheme.monoFont,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subValue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: onTap != null ? cs.primary : cs.onSurfaceVariant,
                    fontWeight: onTap != null ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
