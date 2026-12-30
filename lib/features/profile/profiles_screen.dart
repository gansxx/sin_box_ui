import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../config/services/singbox_config_generator.dart';
import '../state/app_providers.dart';
import 'models/proxy_node.dart';

class ProfilesScreen extends ConsumerStatefulWidget {
  const ProfilesScreen({super.key});

  @override
  ConsumerState<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends ConsumerState<ProfilesScreen> {
  final Set<String> _expandedGroupIds = {};
  bool _initializedExpansion = false;

  Color _delayColor(int? ms) {
    if (ms == null) return Colors.grey;
    if (ms < 250) return AppTheme.primaryEmerald;
    if (ms < 600) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  Future<void> _importFromClipboard(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.profileInputHint)),
        );
      }
      return;
    }
    try {
      final profile =
          await ref.read(profilesProvider.notifier).importInput(text);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${profile.name} (${profile.nodes.length} ${s.nodesCount})'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: AppTheme.accentRed),
        );
      }
    }
  }

  Future<void> _showAddDialog(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    final nameCtrl = TextEditingController();
    final inputCtrl = TextEditingController();
    var autoFailover = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(s.addProfile),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(labelText: s.profileName),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: inputCtrl,
                  maxLines: 6,
                  minLines: 4,
                  decoration: InputDecoration(
                    hintText: s.profileInputHint,
                    errorText: errorText,
                  ),
                  style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.autoFailoverTitle, style: const TextStyle(fontSize: 13)),
                  subtitle: Text(
                    s.autoFailoverSubtitle,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: autoFailover,
                  onChanged: (v) => setState(() => autoFailover = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await ref.read(profilesProvider.notifier).importInput(
                        inputCtrl.text,
                        customName: nameCtrl.text,
                        autoFailover: autoFailover,
                      );
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  setState(() => errorText = e.toString());
                }
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    inputCtrl.dispose();
  }

  Future<void> _showAddNodeDialog(
    BuildContext context,
    WidgetRef ref,
    ProxyProfile profile,
    AppStrings s,
  ) async {
    final inputCtrl = TextEditingController();
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('${s.addNodeToGroup} → ${profile.name}'),
          content: SizedBox(
            width: 520,
            child: TextField(
              controller: inputCtrl,
              maxLines: 6,
              minLines: 4,
              decoration: InputDecoration(
                hintText: s.profileInputHint,
                errorText: errorText,
              ),
              style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await ref
                      .read(profilesProvider.notifier)
                      .addNodesToGroup(profile.id, inputCtrl.text);
                  if (ref.read(connectionProvider).isConnected) {
                    ref.read(configDirtyProvider.notifier).state = true;
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  setState(() => errorText = e.toString());
                }
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    inputCtrl.dispose();
  }

  Future<void> _showFailoverConfigDialog(
    BuildContext context,
    WidgetRef ref,
    ProxyProfile profile,
    AppStrings s,
  ) async {
    final urlCtrl = TextEditingController(text: profile.failoverUrl);
    final intervalCtrl =
        TextEditingController(text: profile.failoverIntervalSec.toString());
    final toleranceCtrl =
        TextEditingController(text: profile.failoverToleranceMs.toString());
    var interrupt = profile.interruptExistingConnections;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('${s.failoverSettings} · ${profile.name}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(labelText: s.failoverUrl),
                  style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: intervalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: s.failoverInterval),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: toleranceCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: s.failoverTolerance),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.interruptConnections, style: const TextStyle(fontSize: 13)),
                  value: interrupt,
                  onChanged: (v) => setState(() => interrupt = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final interval = int.tryParse(intervalCtrl.text.trim()) ?? 180;
                final tolerance = int.tryParse(toleranceCtrl.text.trim()) ?? 50;
                await ref.read(profilesProvider.notifier).updateFailoverConfig(
                      profile.id,
                      url: urlCtrl.text.trim().isEmpty
                          ? ProxyProfile.defaultFailoverUrl
                          : urlCtrl.text.trim(),
                      intervalSec: interval.clamp(10, 3600),
                      toleranceMs: tolerance.clamp(0, 5000),
                      interruptExistingConnections: interrupt,
                    );
                if (ref.read(connectionProvider).isConnected) {
                  ref.read(configDirtyProvider.notifier).state = true;
                }
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    urlCtrl.dispose();
    intervalCtrl.dispose();
    toleranceCtrl.dispose();
  }

  void _showQrDialog(BuildContext context, ProxyProfile profile, AppStrings s) {
    final data = profile.subscriptionUrl ??
        profile.selectedNode?.rawUri ??
        profile.name;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(profile.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: data,
                size: 220,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(s.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: data));
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(s.copied)));
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
        ],
      ),
    );
  }

  void _showConfigDialog(
    BuildContext context,
    WidgetRef ref,
    ProxyProfile profile,
    AppStrings s,
  ) {
    final settings = ref.read(settingsProvider);
    final allProfiles = ref.read(profilesProvider).profiles;
    final json = SingBoxConfigGenerator.generateJson(
      profile: profile,
      allProfiles: allProfiles,
      settings: settings,
      isAndroid: Platform.isAndroid,
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${profile.name} · sing-box JSON'),
        content: SizedBox(
          width: 640,
          height: 440,
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(s.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: json));
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(s.copied)));
            },
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final state = ref.watch(profilesProvider);
    final conn = ref.watch(connectionProvider);
    final dirty = ref.watch(configDirtyProvider);
    final cs = Theme.of(context).colorScheme;

    if (!_initializedExpansion && state.activeProfile != null) {
      _expandedGroupIds.add(state.activeProfile!.id);
      _initializedExpansion = true;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(s.profilesTitle),
        actions: [
          TextButton.icon(
            onPressed: state.busy
                ? null
                : () => _importFromClipboard(context, ref, s),
            icon: const Icon(Icons.content_paste_rounded, size: 18),
            label: Text(s.importFromClipboard),
          ),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: state.busy ? null : () => _showAddDialog(context, ref, s),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.addProfile),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (dirty && conn.isConnected)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.accentAmber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.accentAmber.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded,
                      size: 18, color: AppTheme.accentAmber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.ruleAppliedBanner,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: () =>
                        ref.read(connectionProvider.notifier).applyConfigChanges(),
                    child: Text(s.applyReload),
                  ),
                ],
              ),
            ),
          Expanded(
            child: state.profiles.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.layers_outlined,
                          size: 56,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          s.emptyProfiles,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.tonalIcon(
                          onPressed: () => _showAddDialog(context, ref, s),
                          icon: const Icon(Icons.add_link_rounded),
                          label: Text(s.addProfile),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: state.profiles.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, idx) {
                      final profile = state.profiles[idx];
                      final isActive = profile.id == state.activeProfile?.id;
                      final node = profile.selectedNode;
                      final used = (profile.uploadBytes ?? 0) +
                          (profile.downloadBytes ?? 0);
                      final total = profile.totalBytes ?? 0;
                      final ratio =
                          total > 0 ? (used / total).clamp(0.0, 1.0) : null;

                      return Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(
                            color: isActive
                                ? AppTheme.primaryEmerald
                                : cs.outlineVariant.withValues(alpha: 0.45),
                            width: isActive ? 1.8 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () => ref
                              .read(profilesProvider.notifier)
                              .selectProfile(profile.id),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      isActive
                                          ? Icons.check_circle_rounded
                                          : Icons.radio_button_unchecked_rounded,
                                      color: isActive
                                          ? AppTheme.primaryEmerald
                                          : cs.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        profile.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (profile.autoFailover) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primaryEmerald
                                              .withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          'AUTO',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.primaryEmerald,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    if (node != null)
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
                                          node.protocolBadge,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: cs.primary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${profile.nodes.length} ${s.nodesCount}'
                                  '${node != null ? ' · ${node.server}:${node.serverPort}' : ''}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                    fontFamily: AppTheme.monoFont,
                                  ),
                                ),
                                if (ratio != null) ...[
                                  const SizedBox(height: 10),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      minHeight: 6,
                                      backgroundColor:
                                          cs.surfaceContainerHighest,
                                      color: ratio > 0.85
                                          ? AppTheme.accentRed
                                          : AppTheme.primaryEmerald,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${formatBytes(used)} / ${formatBytes(total)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                // Opt-in Auto-Failover toggle bar
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHighest
                                        .withValues(alpha: 0.35),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.sync_alt_rounded,
                                        size: 18,
                                        color: profile.autoFailover
                                            ? AppTheme.primaryEmerald
                                            : cs.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              s.autoFailoverTitle,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              profile.autoFailover
                                                  ? '${profile.failoverIntervalSec}s · ±${profile.failoverToleranceMs}ms'
                                                  : s.autoFailoverSubtitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: s.failoverSettings,
                                        icon: const Icon(Icons.tune_rounded,
                                            size: 18),
                                        onPressed: () =>
                                            _showFailoverConfigDialog(
                                                context, ref, profile, s),
                                      ),
                                      Switch(
                                        value: profile.autoFailover,
                                        onChanged: (v) async {
                                          await ref
                                              .read(profilesProvider.notifier)
                                              .toggleAutoFailover(
                                                  profile.id, v);
                                          if (ref
                                              .read(connectionProvider)
                                              .isConnected) {
                                            ref
                                                .read(
                                                    configDirtyProvider.notifier)
                                                .state = true;
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                // Inline Manual Node Switcher Header
                                Material(
                                  color: cs.surfaceContainerHighest
                                      .withValues(alpha: 0.28),
                                  borderRadius: BorderRadius.circular(12),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () {
                                      setState(() {
                                        if (_expandedGroupIds.contains(profile.id)) {
                                          _expandedGroupIds.remove(profile.id);
                                        } else {
                                          _expandedGroupIds.add(profile.id);
                                        }
                                      });
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            _expandedGroupIds.contains(profile.id)
                                                ? Icons.expand_less_rounded
                                                : Icons.expand_more_rounded,
                                            size: 20,
                                            color: cs.primary,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              _expandedGroupIds.contains(profile.id)
                                                  ? '${s.collapseNodes} (${profile.nodes.length})'
                                                  : '${s.expandNodes} (${profile.nodes.length})',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: cs.primary,
                                              ),
                                            ),
                                          ),
                                          if (isActive && conn.isConnected) ...[
                                            if (conn.connectivityStatus ==
                                                ConnectivityStatus.checking)
                                              const SizedBox(
                                                width: 12,
                                                height: 12,
                                                child: CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            else if (conn.connectivityStatus ==
                                                ConnectivityStatus.reachable)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.primaryEmerald
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  conn.latencyMs != null
                                                      ? '${s.connectivityOk} · ${conn.latencyMs} ms'
                                                      : s.connectivityOk,
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    fontFamily: AppTheme.monoFont,
                                                    color: AppTheme.primaryEmerald,
                                                  ),
                                                ),
                                              )
                                            else if (conn.connectivityStatus ==
                                                ConnectivityStatus.unreachable)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.accentRed
                                                      .withValues(alpha: 0.14),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  s.timeout,
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppTheme.accentRed,
                                                  ),
                                                ),
                                              ),
                                            const SizedBox(width: 6),
                                            TextButton.icon(
                                              style: TextButton.styleFrom(
                                                visualDensity: VisualDensity.compact,
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                              ),
                                              onPressed:
                                                  conn.testingGroupId == profile.id
                                                      ? null
                                                      : () => ref
                                                          .read(connectionProvider
                                                              .notifier)
                                                          .testGroupNodes(profile),
                                              icon: conn.testingGroupId == profile.id
                                                  ? const SizedBox(
                                                      width: 12,
                                                      height: 12,
                                                      child:
                                                          CircularProgressIndicator(
                                                        strokeWidth: 1.8,
                                                      ),
                                                    )
                                                  : const Icon(Icons.speed_rounded,
                                                      size: 14),
                                              label: Text(
                                                s.test,
                                                style:
                                                    const TextStyle(fontSize: 11),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (_expandedGroupIds.contains(profile.id)) ...[
                                  const SizedBox(height: 8),
                                  if (isActive &&
                                      profile.autoFailover &&
                                      conn.isConnected &&
                                      conn.proxySelectedTag != null &&
                                      conn.proxySelectedTag != 'auto')
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.push_pin_rounded,
                                              size: 14,
                                              color: AppTheme.accentAmber),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              '${s.manualOverrideHint}: ${conn.proxySelectedTag}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: AppTheme.accentAmber,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                            ),
                                            onPressed: () => ref
                                                .read(connectionProvider.notifier)
                                                .switchBackToAuto(),
                                            child: Text(s.switchBackAuto,
                                                style:
                                                    const TextStyle(fontSize: 11)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ...profile.nodes.map((n) {
                                    final manualOverride = isActive &&
                                        profile.autoFailover &&
                                        conn.isConnected &&
                                        conn.proxySelectedTag != null &&
                                        conn.proxySelectedTag != 'auto';
                                    final isAutoNode = isActive &&
                                        profile.autoFailover &&
                                        conn.isConnected &&
                                        !manualOverride &&
                                        conn.autoSelectedNodeTag == n.tag;
                                    final isNodeSelected = isAutoNode ||
                                        (!profile.autoFailover &&
                                            n.id == profile.selectedNode?.id) ||
                                        (manualOverride &&
                                            conn.proxySelectedTag == n.tag);
                                    final delayColor = _delayColor(n.latencyMs);
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      decoration: BoxDecoration(
                                        color: isNodeSelected
                                            ? AppTheme.primaryEmerald
                                                .withValues(alpha: 0.1)
                                            : cs.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: isNodeSelected
                                              ? AppTheme.primaryEmerald
                                              : cs.outlineVariant
                                                  .withValues(alpha: 0.35),
                                          width: isNodeSelected ? 1.4 : 1,
                                        ),
                                      ),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () async {
                                          await ref
                                              .read(connectionProvider.notifier)
                                              .switchNode(
                                                profile,
                                                n,
                                                activateGroup: !isActive,
                                              );
                                          if (context.mounted && conn.isConnected) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                duration:
                                                    const Duration(seconds: 2),
                                                content: Text(
                                                  '${s.switchNodeSuccess}: ${n.tag}',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                isNodeSelected
                                                    ? Icons.check_circle_rounded
                                                    : Icons
                                                        .radio_button_unchecked_rounded,
                                                size: 16,
                                                color: isNodeSelected
                                                    ? AppTheme.primaryEmerald
                                                    : cs.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      n.tag,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                    Text(
                                                      '${n.protocolBadge} · ${n.server}:${n.serverPort}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontFamily:
                                                            AppTheme.monoFont,
                                                        color: cs.onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (isAutoNode)
                                                Container(
                                                  margin: const EdgeInsets.only(
                                                      right: 6),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 5,
                                                    vertical: 1,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: AppTheme.primaryEmerald
                                                        .withValues(alpha: 0.16),
                                                    borderRadius:
                                                        BorderRadius.circular(4),
                                                  ),
                                                  child: const Text(
                                                    'AUTO',
                                                    style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight: FontWeight.w800,
                                                      color:
                                                          AppTheme.primaryEmerald,
                                                    ),
                                                  ),
                                                ),
                                              Text(
                                                n.latencyMs != null
                                                    ? '${n.latencyMs} ms'
                                                    : '--',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  fontFamily: AppTheme.monoFont,
                                                  color: delayColor,
                                                ),
                                              ),
                                              if (profile.nodes.length > 1)
                                                IconButton(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  padding: EdgeInsets.zero,
                                                  constraints:
                                                      const BoxConstraints(
                                                    minWidth: 26,
                                                    minHeight: 26,
                                                  ),
                                                  icon: const Icon(
                                                    Icons.close_rounded,
                                                    size: 14,
                                                  ),
                                                  onPressed: () async {
                                                    await ref
                                                        .read(profilesProvider
                                                            .notifier)
                                                        .removeNodeFromGroup(
                                                            profile.id, n.id);
                                                    if (ref
                                                        .read(connectionProvider)
                                                        .isConnected) {
                                                      ref
                                                          .read(configDirtyProvider
                                                              .notifier)
                                                          .state = true;
                                                    }
                                                  },
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    TextButton.icon(
                                      icon: const Icon(Icons.add_circle_outline,
                                          size: 16),
                                      label: Text(s.addNodeToGroup),
                                      onPressed: () => _showAddNodeDialog(
                                          context, ref, profile, s),
                                    ),
                                    if (profile.isSubscription)
                                      TextButton.icon(
                                        icon: const Icon(Icons.sync_rounded,
                                            size: 16),
                                        label: Text(s.refresh),
                                        onPressed: () async {
                                          try {
                                            await ref
                                                .read(profilesProvider.notifier)
                                                .refreshSubscription(profile.id);
                                          } catch (e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text('$e'),
                                                  backgroundColor:
                                                      AppTheme.accentRed,
                                                ),
                                              );
                                            }
                                          }
                                        },
                                      ),
                                    TextButton.icon(
                                      icon: const Icon(Icons.qr_code_2_rounded,
                                          size: 16),
                                      label: Text(s.shareQr),
                                      onPressed: () =>
                                          _showQrDialog(context, profile, s),
                                    ),
                                    TextButton.icon(
                                      icon: const Icon(
                                          Icons.data_object_rounded,
                                          size: 16),
                                      label: Text(s.viewConfig),
                                      onPressed: () => _showConfigDialog(
                                          context, ref, profile, s),
                                    ),
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppTheme.accentRed,
                                      ),
                                      icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 16),
                                      label: Text(s.delete),
                                      onPressed: () => ref
                                          .read(profilesProvider.notifier)
                                          .deleteProfile(profile.id),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
