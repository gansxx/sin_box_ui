import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../settings/models/app_settings.dart';
import '../state/app_providers.dart';
import 'models/dns_config.dart';
import 'models/route_rule.dart';

class RouteRulesScreen extends ConsumerStatefulWidget {
  const RouteRulesScreen({super.key});

  @override
  ConsumerState<RouteRulesScreen> createState() => _RouteRulesScreenState();
}

class _RouteRulesScreenState extends ConsumerState<RouteRulesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _markDirtyIfConnected() {
    if (ref.read(connectionProvider).isConnected) {
      ref.read(configDirtyProvider.notifier).state = true;
    }
  }

  Color _routeActionColor(RouteRuleAction action) {
    return switch (action) {
      RouteRuleAction.proxy => AppTheme.primaryIndigo,
      RouteRuleAction.direct => AppTheme.primaryEmerald,
      RouteRuleAction.reject => AppTheme.accentRed,
      RouteRuleAction.group => AppTheme.accentAmber,
      RouteRuleAction.hijackDns => Colors.cyan,
      RouteRuleAction.sniff => Colors.teal,
      RouteRuleAction.resolve => Colors.purpleAccent,
    };
  }

  Color _dnsActionColor(DnsRuleAction action) {
    return switch (action) {
      DnsRuleAction.route => AppTheme.primaryIndigo,
      DnsRuleAction.reject => AppTheme.accentRed,
      DnsRuleAction.predefined => AppTheme.accentAmber,
    };
  }

  // ---------------------------------------------------------------------------
  // Route Strategy Group Dialogs
  // ---------------------------------------------------------------------------
  Future<void> _showRouteGroupDialog(
    AppStrings s, {
    RouteRuleGroup? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    var routeFinal = existing?.routeFinal ?? 'proxy';
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? s.addRouteGroup : s.editRouteGroup),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: s.isZh ? '策略组名称' : 'Group Name',
                    hintText: s.isZh ? '例如：办公分流 / 绕过大陆' : 'e.g. Office / Bypass CN',
                    errorText: error,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: InputDecoration(
                    labelText: s.isZh ? '描述（可选）' : 'Description (optional)',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: const ['proxy', 'direct'].contains(routeFinal)
                      ? routeFinal
                      : 'proxy',
                  decoration: InputDecoration(labelText: s.routeFinal),
                  items: const [
                    DropdownMenuItem(value: 'proxy', child: Text('proxy')),
                    DropdownMenuItem(value: 'direct', child: Text('direct')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlgState(() => routeFinal = v);
                  },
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
                final name = nameCtrl.text.trim();
                if (name.isEmpty) {
                  setDlgState(() => error = s.isZh ? '请输入名称' : 'Name is required');
                  return;
                }
                final notifier = ref.read(settingsProvider.notifier);
                if (existing == null) {
                  await notifier.addRouteGroup(
                    RouteRuleGroup(
                      id: 'rgrp_${DateTime.now().microsecondsSinceEpoch}',
                      name: name,
                      description: descCtrl.text.trim().isEmpty
                          ? null
                          : descCtrl.text.trim(),
                      routeFinal: routeFinal,
                      rules: RouteRulePresets.defaultRules(),
                    ),
                    select: true,
                  );
                } else {
                  await notifier.updateRouteGroupMeta(
                    existing.id,
                    name: name,
                    description: descCtrl.text.trim(),
                    routeFinal: routeFinal,
                  );
                }
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  Widget _buildRouteGroupMenu(
    BuildContext context,
    RouteRuleGroup g,
    AppStrings s,
    int totalGroups,
  ) {
    final notifier = ref.read(settingsProvider.notifier);
    return PopupMenuButton<String>(
      iconSize: 18,
      padding: EdgeInsets.zero,
      tooltip: s.editRouteGroup,
      onSelected: (action) async {
        switch (action) {
          case 'edit':
            await _showRouteGroupDialog(s, existing: g);
          case 'duplicate':
            await notifier.duplicateRouteGroup(g.id);
            _markDirtyIfConnected();
          case 'reset_bypass_cn':
            await notifier.resetBypassCnGroup();
            _markDirtyIfConnected();
          case 'delete':
            await notifier.deleteRouteGroup(g.id);
            _markDirtyIfConnected();
        }
      },
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: 'edit',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_outlined, size: 18),
            title: Text(s.editRouteGroup),
          ),
        ),
        PopupMenuItem(
          value: 'duplicate',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.copy_rounded, size: 18),
            title: Text(s.duplicateRouteGroup),
          ),
        ),
        if (g.id == RouteRulePresets.bypassCnGroupId)
          PopupMenuItem(
            value: 'reset_bypass_cn',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restore_rounded, size: 18),
              title: Text(s.resetBypassCn),
            ),
          ),
        if (totalGroups > 1)
          PopupMenuItem(
            value: 'delete',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: AppTheme.accentRed,
              ),
              title: Text(
                s.delete,
                style: const TextStyle(color: AppTheme.accentRed),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRouteRulesTab({
    required BuildContext context,
    required AppSettings settings,
    required AppStrings s,
    required ColorScheme cs,
    required String Function(RouteRule) routeActionLabel,
  }) {
    final notifier = ref.read(settingsProvider.notifier);
    final groups = settings.routeRuleGroups;
    final activeGroup = settings.activeRouteGroup;
    final activeRules = settings.effectiveRouteRules;
    final activeFinal = settings.effectiveRouteFinal;
    final dnsServers = settings.effectiveDnsServers;

    final rulesPane = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (activeGroup != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.folder_special_rounded,
                            size: 18,
                            color: AppTheme.primaryEmerald,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  activeGroup.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                if (activeGroup.description != null &&
                                    activeGroup.description!.isNotEmpty)
                                  Text(
                                    activeGroup.description!,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          _buildRouteGroupMenu(
                            context,
                            activeGroup,
                            s,
                            groups.length,
                          ),
                        ],
                      ),
                    ),
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${s.routeFinal}: ',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          DropdownButton<String>(
                            value: const ['proxy', 'direct'].contains(activeFinal)
                                ? activeFinal
                                : 'proxy',
                            isDense: true,
                            underline: const SizedBox.shrink(),
                            items: const [
                              DropdownMenuItem(value: 'proxy', child: Text('proxy')),
                              DropdownMenuItem(value: 'direct', child: Text('direct')),
                            ],
                            onChanged: (v) async {
                              if (v == null) return;
                              if (activeGroup != null) {
                                await notifier.updateRouteGroupMeta(
                                  activeGroup.id,
                                  name: activeGroup.name,
                                  routeFinal: v,
                                );
                              } else {
                                await notifier.update(
                                  settings.copyWith(routeFinal: v),
                                );
                              }
                              _markDirtyIfConnected();
                            },
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${s.defaultDomainResolver}: ',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          DropdownButton<String>(
                            value: dnsServers.any(
                              (srv) => srv.tag == settings.defaultDomainResolver,
                            )
                                ? settings.defaultDomainResolver
                                : dnsServers.first.tag,
                            isDense: true,
                            underline: const SizedBox.shrink(),
                            items: dnsServers
                                .map((srv) => DropdownMenuItem(
                                      value: srv.tag,
                                      child: Text(
                                        srv.tag,
                                        style: const TextStyle(
                                          fontFamily: AppTheme.monoFont,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                notifier.update(
                                  settings.copyWith(defaultDomainResolver: v),
                                );
                                _markDirtyIfConnected();
                              }
                            },
                          ),
                        ],
                      ),
                      if (!Platform.isAndroid)
                        FilterChip(
                          label: Text(
                            s.autoDetectInterface,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected: settings.autoDetectInterface,
                          onSelected: (v) {
                            notifier.update(
                              settings.copyWith(autoDetectInterface: v),
                            );
                            _markDirtyIfConnected();
                          },
                        ),
                      TextButton.icon(
                        onPressed: () => _showRoutePresetsSheet(s),
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                        label: Text(s.presets),
                      ),
                      FilledButton.icon(
                        onPressed: () => _showRouteRuleDialog(s),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: Text(s.addRule),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              s.reorderHint,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        ),
        Expanded(
          child: activeRules.isEmpty
              ? Center(
                  child: Text(
                    s.emptyRules,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                  buildDefaultDragHandles: false,
                  itemCount: activeRules.length,
                  onReorder: (oldIdx, newIdx) async {
                    await notifier.reorderRouteRules(oldIdx, newIdx);
                    _markDirtyIfConnected();
                  },
                  itemBuilder: (context, idx) {
                    final rule = activeRules[idx];
                    final color = _routeActionColor(rule.action);
                    return Card(
                      key: ValueKey(rule.id),
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: idx,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Icon(
                                  Icons.drag_indicator_rounded,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Switch(
                              value: rule.enabled,
                              onChanged: (v) async {
                                await notifier.toggleRouteRule(rule.id, v);
                                _markDirtyIfConnected();
                              },
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Opacity(
                                opacity: rule.enabled ? 1 : 0.45,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      rule.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                    Text(
                                      '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontFamily: AppTheme.monoFont,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                routeActionLabel(rule),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: color,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () =>
                                  _showRouteRuleDialog(s, existing: rule),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                                color: AppTheme.accentRed,
                              ),
                              onPressed: () async {
                                await notifier.deleteRouteRule(rule.id);
                                _markDirtyIfConnected();
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );

    if (groups.isEmpty) return rulesPane;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 760) {
          return Row(
            children: [
              Container(
                width: 256,
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(
                    right: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 8, 6),
                      child: Row(
                        children: [
                          Text(
                            s.routeGroupsTitle,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: s.addRouteGroup,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.create_new_folder_outlined,
                                size: 18),
                            onPressed: () => _showRouteGroupDialog(s),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.all(8),
                        itemCount: groups.length,
                        itemBuilder: (ctx, i) {
                          final g = groups[i];
                          final selected = g.id == activeGroup?.id;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppTheme.primaryEmerald
                                      .withValues(alpha: 0.14)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? AppTheme.primaryEmerald
                                    : cs.outlineVariant.withValues(alpha: 0.35),
                                width: selected ? 1.4 : 1,
                              ),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () async {
                                await notifier.selectRouteGroup(g.id);
                                _markDirtyIfConnected();
                              },
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected
                                          ? Icons.check_circle_rounded
                                          : Icons.folder_outlined,
                                      size: 18,
                                      color: selected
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
                                            g.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            '${g.rules.length} ${s.isZh ? "条规则" : "rules"} · ${g.routeFinal}',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontFamily: AppTheme.monoFont,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    _buildRouteGroupMenu(
                                      context,
                                      g,
                                      s,
                                      groups.length,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await notifier.resetBypassCnGroup();
                          _markDirtyIfConnected();
                        },
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: Text(
                          s.resetBypassCn,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: rulesPane),
            ],
          );
        }

        // Compact layout: horizontal scrollable route group chips
        return Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
              child: Row(
                children: [
                  for (final g in groups) ...[
                    ChoiceChip(
                      selected: g.id == activeGroup?.id,
                      label: Text('${g.name} (${g.rules.length})'),
                      onSelected: (_) async {
                        await notifier.selectRouteGroup(g.id);
                        _markDirtyIfConnected();
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 16),
                    label: Text(s.addRouteGroup),
                    onPressed: () => _showRouteGroupDialog(s),
                  ),
                ],
              ),
            ),
            Expanded(child: rulesPane),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Route Rule Dialogs & Presets
  // ---------------------------------------------------------------------------
  Future<void> _showRoutePresetsSheet(AppStrings s) async {
    final presets = [
      ...RouteRulePresets.catalog(isZh: s.isZh),
      RouteRule(
        id: 'preset_rs_geoip_cn',
        name: s.isZh ? '规则集: geoip-cn → 直连' : 'Rule-Set: geoip-cn → Direct',
        matchType: RouteMatchType.ruleSet,
        ruleSetTags: const ['geoip-cn'],
        ruleSetUrl:
            'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
        action: RouteRuleAction.direct,
      ),
      RouteRule(
        id: 'preset_rs_non_cn',
        name: s.isZh
            ? '规则集: geolocation-!cn → 代理'
            : 'Rule-Set: geolocation-!cn → Proxy',
        matchType: RouteMatchType.ruleSet,
        ruleSetTags: const ['geosite-geolocation-!cn'],
        ruleSetUrl:
            'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs',
        action: RouteRuleAction.proxy,
      ),
    ];

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        shrinkWrap: true,
        itemCount: presets.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (ctx, i) {
          final rule = presets[i];
          final color = _routeActionColor(rule.action);
          return Card(
            child: ListTile(
              title: Text(rule.name,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 12, fontFamily: AppTheme.monoFont),
              ),
              trailing: Chip(
                label: Text(
                  rule.action.label(isZh: s.isZh),
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700, color: color),
                ),
                backgroundColor: color.withValues(alpha: 0.14),
                side: BorderSide.none,
              ),
              onTap: () async {
                final settings = ref.read(settingsProvider);
                // Auto-register matching shared Rule-Set if rule uses one
                if (rule.matchType == RouteMatchType.ruleSet &&
                    rule.ruleSetTags.isNotEmpty &&
                    rule.ruleSetUrl != null) {
                  for (final tag in rule.ruleSetTags) {
                    if (!settings.ruleSets.any((e) => e.tag == tag)) {
                      await ref.read(settingsProvider.notifier).addRuleSet(
                            RuleSetConfig(tag: tag, url: rule.ruleSetUrl!),
                          );
                    }
                  }
                }
                final copy = rule.copyWith(
                  id: 'rule_${DateTime.now().microsecondsSinceEpoch}_$i',
                );
                await ref.read(settingsProvider.notifier).addRouteRule(copy);
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _showRouteRuleDialog(AppStrings s, {RouteRule? existing}) async {
    final groups = ref.read(profilesProvider).profiles;
    final sharedRuleSets = ref.read(settingsProvider).ruleSets;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final valuesCtrl =
        TextEditingController(text: existing?.values.join('\n') ?? '');
    final urlCtrl = TextEditingController(text: existing?.ruleSetUrl ?? '');
    final tagsCtrl =
        TextEditingController(text: existing?.ruleSetTags.join(', ') ?? '');
    final remarkCtrl = TextEditingController(text: existing?.remark ?? '');
    var matchType = existing?.matchType ?? RouteMatchType.domainSuffix;
    var action = existing?.action ?? RouteRuleAction.direct;
    var invert = existing?.invert ?? false;
    var rejectMethod = existing?.rejectMethod ?? 'default';
    var resolveStrategy = existing?.resolveStrategy ?? 'prefer_ipv4';
    String? targetGroupId = existing?.targetGroupId ??
        (groups.isNotEmpty ? groups.first.id : null);
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? s.addRule : s.editRule),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(labelText: s.ruleName),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RouteMatchType>(
                    initialValue: matchType,
                    decoration: InputDecoration(labelText: s.matchType),
                    items: RouteMatchType.values
                        .map((t) => DropdownMenuItem(
                              value: t,
                              child: Text(t.label(isZh: s.isZh)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => matchType = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (matchType == RouteMatchType.ruleSet) ...[
                    if (sharedRuleSets.isNotEmpty) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: sharedRuleSets.map((rs) {
                          final currentTags = tagsCtrl.text
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toSet();
                          final selected = currentTags.contains(rs.tag);
                          return FilterChip(
                            label: Text(rs.tag,
                                style: const TextStyle(
                                    fontSize: 11, fontFamily: AppTheme.monoFont)),
                            selected: selected,
                            onSelected: (on) {
                              if (on) {
                                currentTags.add(rs.tag);
                              } else {
                                currentTags.remove(rs.tag);
                              }
                              setDlgState(() {
                                tagsCtrl.text = currentTags.join(', ');
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: tagsCtrl,
                      decoration: InputDecoration(
                        labelText: s.isZh
                            ? '引用 Rule-Set Tag（逗号分隔）'
                            : 'Rule-Set Tags (comma-separated)',
                        hintText: 'geosite-cn, geoip-cn',
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: urlCtrl,
                      decoration: InputDecoration(
                        labelText: s.isZh
                            ? '或直接填远程 .srs URL（可选）'
                            : 'Or Remote .srs URL (optional)',
                        hintText:
                            'https://raw.githubusercontent.com/.../geosite-cn.srs',
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  ] else if (matchType != RouteMatchType.ipIsPrivate)
                    TextField(
                      controller: valuesCtrl,
                      maxLines: 4,
                      minLines: 2,
                      decoration: InputDecoration(
                        labelText: s.matchValues,
                        hintText: switch (matchType) {
                          RouteMatchType.port => '443\n8080',
                          RouteMatchType.portRange => '1000:2000\n443:443',
                          RouteMatchType.network => 'udp\ntcp',
                          RouteMatchType.clashMode => 'direct',
                          RouteMatchType.ipCidr ||
                          RouteMatchType.sourceIpCidr =>
                            '10.0.0.0/8\n192.168.0.0/16',
                          RouteMatchType.protocol => 'quic\nbittorrent',
                          RouteMatchType.domainRegex => r'^ad\..*',
                          RouteMatchType.processName => 'chrome.exe\ncode.exe',
                          RouteMatchType.processPath =>
                            r'C:\Program Files\App\app.exe',
                          _ => 'example.com\ngoogle.com',
                        },
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.invertMatch,
                        style: const TextStyle(fontSize: 13)),
                    value: invert,
                    onChanged: (v) => setDlgState(() => invert = v),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<RouteRuleAction>(
                    initialValue: action,
                    decoration: InputDecoration(labelText: s.ruleAction),
                    items: RouteRuleAction.values
                        .map((a) => DropdownMenuItem(
                              value: a,
                              child: Text(a.label(isZh: s.isZh)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => action = v);
                    },
                  ),
                  if (action == RouteRuleAction.reject) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: rejectMethod,
                      decoration: InputDecoration(
                        labelText: s.isZh ? '拒绝方式 (method)' : 'Reject Method',
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'default', child: Text('default (RST/ICMP)')),
                        DropdownMenuItem(value: 'drop', child: Text('drop')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => rejectMethod = v);
                      },
                    ),
                  ],
                  if (action == RouteRuleAction.resolve) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: resolveStrategy,
                      decoration: InputDecoration(
                        labelText:
                            s.isZh ? '解析策略 (strategy)' : 'Resolve Strategy',
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'prefer_ipv4', child: Text('prefer_ipv4')),
                        DropdownMenuItem(
                            value: 'ipv4_only', child: Text('ipv4_only')),
                        DropdownMenuItem(
                            value: 'prefer_ipv6', child: Text('prefer_ipv6')),
                        DropdownMenuItem(
                            value: 'ipv6_only', child: Text('ipv6_only')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => resolveStrategy = v);
                      },
                    ),
                  ],
                  if (action == RouteRuleAction.group) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: groups.any((g) => g.id == targetGroupId)
                          ? targetGroupId
                          : (groups.isNotEmpty ? groups.first.id : null),
                      decoration: InputDecoration(labelText: s.targetGroup),
                      items: groups
                          .map((g) => DropdownMenuItem(
                                value: g.id,
                                child: Text('${g.name} (${g.nodes.length})'),
                              ))
                          .toList(),
                      onChanged: (v) => setDlgState(() => targetGroupId = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarkCtrl,
                    decoration: InputDecoration(labelText: s.ruleRemark),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!,
                        style: const TextStyle(
                            color: AppTheme.accentRed, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim().isEmpty
                    ? matchType.label(isZh: s.isZh)
                    : nameCtrl.text.trim();
                final values = valuesCtrl.text
                    .split(RegExp(r'[\r\n,;]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                final rsTags = tagsCtrl.text
                    .split(RegExp(r'[\r\n,;]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                final rsUrl = urlCtrl.text.trim();

                if (matchType == RouteMatchType.ruleSet &&
                    rsTags.isEmpty &&
                    rsUrl.isEmpty) {
                  setDlgState(() => error = 'Provide Rule-Set tag or URL');
                  return;
                }
                if (matchType != RouteMatchType.ipIsPrivate &&
                    matchType != RouteMatchType.ruleSet &&
                    values.isEmpty) {
                  setDlgState(() => error = 'At least one value is required');
                  return;
                }
                if (action == RouteRuleAction.group && groups.isEmpty) {
                  setDlgState(
                      () => error = 'Create a subscription group first');
                  return;
                }

                final rule = RouteRule(
                  id: existing?.id ??
                      'rule_${DateTime.now().microsecondsSinceEpoch}',
                  name: name,
                  enabled: existing?.enabled ?? true,
                  matchType: matchType,
                  values: matchType == RouteMatchType.ipIsPrivate ||
                          matchType == RouteMatchType.ruleSet
                      ? const []
                      : values,
                  action: action,
                  targetGroupId:
                      action == RouteRuleAction.group ? targetGroupId : null,
                  ruleSetTags:
                      matchType == RouteMatchType.ruleSet ? rsTags : const [],
                  ruleSetUrl: matchType == RouteMatchType.ruleSet &&
                          rsUrl.isNotEmpty
                      ? rsUrl
                      : null,
                  invert: invert,
                  rejectMethod:
                      action == RouteRuleAction.reject && rejectMethod == 'drop'
                          ? 'drop'
                          : null,
                  resolveStrategy: action == RouteRuleAction.resolve
                      ? resolveStrategy
                      : null,
                  remark: remarkCtrl.text.trim().isEmpty
                      ? null
                      : remarkCtrl.text.trim(),
                );

                final notifier = ref.read(settingsProvider.notifier);
                if (existing == null) {
                  await notifier.addRouteRule(rule);
                } else {
                  await notifier.updateRouteRule(rule);
                }
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    valuesCtrl.dispose();
    urlCtrl.dispose();
    tagsCtrl.dispose();
    remarkCtrl.dispose();
  }

  // ---------------------------------------------------------------------------
  // DNS Server & DNS Rule Dialogs
  // ---------------------------------------------------------------------------
  Future<void> _showDnsServerDialog(
    AppStrings s, {
    DnsServerConfig? existing,
  }) async {
    final servers = ref.read(settingsProvider).effectiveDnsServers;
    final tagCtrl = TextEditingController(text: existing?.tag ?? '');
    final hostCtrl = TextEditingController(text: existing?.server ?? '');
    final portCtrl =
        TextEditingController(text: existing?.serverPort?.toString() ?? '');
    final pathCtrl = TextEditingController(text: existing?.path ?? '');
    final resolverCtrl =
        TextEditingController(text: existing?.domainResolver ?? '');
    var type = existing?.type ?? DnsServerType.https;
    var detour = existing?.detour ?? '';
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? s.addDnsServer : s.editDnsServer),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: tagCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tag',
                      hintText: 'dns_cn_doh',
                    ),
                    style: const TextStyle(
                        fontFamily: AppTheme.monoFont, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<DnsServerType>(
                    initialValue: type,
                    decoration: InputDecoration(
                        labelText: s.isZh ? '协议类型' : 'Protocol'),
                    items: DnsServerType.values
                        .map((t) => DropdownMenuItem(
                              value: t,
                              child: Text(t.label()),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => type = v);
                    },
                  ),
                  if (type != DnsServerType.local) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: hostCtrl,
                      decoration: InputDecoration(
                        labelText: s.isZh ? '服务器地址' : 'Server Host / IP',
                        hintText: type == DnsServerType.https
                            ? '1.1.1.1 or dns.alidns.com'
                            : '223.5.5.5',
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: s.isZh ? '端口（可选）' : 'Port (optional)',
                        hintText: type == DnsServerType.udp ? '53' : '443',
                      ),
                    ),
                    if (type == DnsServerType.https ||
                        type == DnsServerType.h3) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: pathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Path',
                          hintText: '/dns-query',
                        ),
                        style: const TextStyle(
                            fontFamily: AppTheme.monoFont, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: const ['', 'proxy', 'direct'].contains(detour)
                          ? detour
                          : '',
                      decoration: InputDecoration(
                        labelText: s.isZh ? '出站通道 (detour)' : 'Detour',
                      ),
                      items: [
                        DropdownMenuItem(
                            value: '',
                            child: Text(s.isZh ? '默认直连 (无 detour)' : 'None (direct)')),
                        const DropdownMenuItem(
                            value: 'proxy', child: Text('proxy')),
                        const DropdownMenuItem(
                            value: 'direct', child: Text('direct')),
                      ],
                      onChanged: (v) => setDlgState(() => detour = v ?? ''),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: resolverCtrl,
                      decoration: InputDecoration(
                        labelText: s.isZh
                            ? '域名 bootstrap 解析器（若地址为域名）'
                            : 'Bootstrap domain_resolver (optional)',
                        hintText: servers.map((e) => e.tag).join(' / '),
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!,
                        style: const TextStyle(
                            color: AppTheme.accentRed, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final tag = tagCtrl.text.trim();
                if (tag.isEmpty) {
                  setDlgState(() => error = 'Tag is required');
                  return;
                }
                if (type != DnsServerType.local &&
                    hostCtrl.text.trim().isEmpty) {
                  setDlgState(() => error = 'Server host is required');
                  return;
                }
                if (existing == null && servers.any((e) => e.tag == tag)) {
                  setDlgState(() => error = 'Duplicate tag');
                  return;
                }
                final port = int.tryParse(portCtrl.text.trim());
                final cfg = DnsServerConfig(
                  tag: tag,
                  type: type,
                  server: type == DnsServerType.local ? '' : hostCtrl.text.trim(),
                  serverPort: (port != null && port > 0 && port <= 65535)
                      ? port
                      : null,
                  path: pathCtrl.text.trim().isEmpty
                      ? null
                      : pathCtrl.text.trim(),
                  detour: detour.isEmpty ? null : detour,
                  domainResolver: resolverCtrl.text.trim().isEmpty
                      ? null
                      : resolverCtrl.text.trim(),
                );
                final notifier = ref.read(settingsProvider.notifier);
                if (existing == null) {
                  await notifier.addDnsServer(cfg);
                } else {
                  await notifier.updateDnsServer(existing.tag, cfg);
                }
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    tagCtrl.dispose();
    hostCtrl.dispose();
    portCtrl.dispose();
    pathCtrl.dispose();
    resolverCtrl.dispose();
  }

  Future<void> _showDnsPresetsSheet(AppStrings s) async {
    final presets = DnsRulePresets.catalog(isZh: s.isZh);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        shrinkWrap: true,
        itemCount: presets.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (ctx, i) {
          final rule = presets[i];
          final color = _dnsActionColor(rule.action);
          return Card(
            child: ListTile(
              title: Text(rule.name,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 12, fontFamily: AppTheme.monoFont),
              ),
              trailing: Chip(
                label: Text(
                  rule.action == DnsRuleAction.route
                      ? (rule.serverTag ?? 'DNS')
                      : rule.action.label(isZh: s.isZh),
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700, color: color),
                ),
                backgroundColor: color.withValues(alpha: 0.14),
                side: BorderSide.none,
              ),
              onTap: () async {
                final settings = ref.read(settingsProvider);
                // Auto-register matching shared Rule-Set if needed
                if (rule.matchType == DnsRuleMatchType.ruleSet &&
                    rule.ruleSetTags.isNotEmpty) {
                  final catalog = RuleSetPresets.catalog(isZh: s.isZh);
                  for (final tag in rule.ruleSetTags) {
                    if (!settings.ruleSets.any((e) => e.tag == tag)) {
                      final match =
                          catalog.where((c) => c.tag == tag).firstOrNull;
                      if (match != null) {
                        await ref.read(settingsProvider.notifier).addRuleSet(match);
                      }
                    }
                  }
                }
                await ref.read(settingsProvider.notifier).addDnsRule(
                      rule.copyWith(
                        id: 'dns_rule_${DateTime.now().microsecondsSinceEpoch}_$i',
                      ),
                    );
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _showDnsRuleDialog(AppStrings s, {DnsRule? existing}) async {
    final servers = ref.read(settingsProvider).effectiveDnsServers;
    final sharedRuleSets = ref.read(settingsProvider).ruleSets;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final valuesCtrl =
        TextEditingController(text: existing?.values.join('\n') ?? '');
    final tagsCtrl =
        TextEditingController(text: existing?.ruleSetTags.join(', ') ?? '');
    final remarkCtrl = TextEditingController(text: existing?.remark ?? '');
    var matchType = existing?.matchType ?? DnsRuleMatchType.domainSuffix;
    var action = existing?.action ?? DnsRuleAction.route;
    var serverTag = existing?.serverTag ??
        (servers.isNotEmpty ? servers.first.tag : 'dns_direct');
    var rcode = existing?.rcode ?? 'NOERROR';
    var invert = existing?.invert ?? false;
    var disableCache = existing?.disableCache ?? false;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? s.addDnsRule : s.editDnsRule),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(labelText: s.ruleName),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<DnsRuleMatchType>(
                    initialValue: matchType,
                    decoration: InputDecoration(labelText: s.matchType),
                    items: DnsRuleMatchType.values
                        .map((t) => DropdownMenuItem(
                              value: t,
                              child: Text(t.label(isZh: s.isZh)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => matchType = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (matchType == DnsRuleMatchType.ruleSet) ...[
                    if (sharedRuleSets.isNotEmpty) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: sharedRuleSets.map((rs) {
                          final currentTags = tagsCtrl.text
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toSet();
                          final selected = currentTags.contains(rs.tag);
                          return FilterChip(
                            label: Text(rs.tag,
                                style: const TextStyle(
                                    fontSize: 11, fontFamily: AppTheme.monoFont)),
                            selected: selected,
                            onSelected: (on) {
                              if (on) {
                                currentTags.add(rs.tag);
                              } else {
                                currentTags.remove(rs.tag);
                              }
                              setDlgState(() {
                                tagsCtrl.text = currentTags.join(', ');
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: tagsCtrl,
                      decoration: InputDecoration(
                        labelText: s.isZh
                            ? '引用 Rule-Set Tag（逗号分隔）'
                            : 'Rule-Set Tags (comma-separated)',
                        hintText: 'geosite-cn',
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  ] else if (matchType != DnsRuleMatchType.ipIsPrivate)
                    TextField(
                      controller: valuesCtrl,
                      maxLines: 3,
                      minLines: 2,
                      decoration: InputDecoration(
                        labelText: s.matchValues,
                        hintText: switch (matchType) {
                          DnsRuleMatchType.queryType => 'AAAA\nHTTPS\nSVCB',
                          DnsRuleMatchType.clashMode => 'direct',
                          DnsRuleMatchType.domainRegex => r'^ad\..*',
                          _ => 'cn\nbaidu.com\nqq.com',
                        },
                      ),
                      style: const TextStyle(
                          fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(s.invertMatch,
                              style: const TextStyle(fontSize: 12)),
                          value: invert,
                          onChanged: (v) => setDlgState(() => invert = v),
                        ),
                      ),
                      Expanded(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(s.dnsDisableCache,
                              style: const TextStyle(fontSize: 12)),
                          value: disableCache,
                          onChanged: (v) => setDlgState(() => disableCache = v),
                        ),
                      ),
                    ],
                  ),
                  DropdownButtonFormField<DnsRuleAction>(
                    initialValue: action,
                    decoration: InputDecoration(labelText: s.ruleAction),
                    items: DnsRuleAction.values
                        .map((a) => DropdownMenuItem(
                              value: a,
                              child: Text(a.label(isZh: s.isZh)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => action = v);
                    },
                  ),
                  if (action == DnsRuleAction.route) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: servers.any((srv) => srv.tag == serverTag)
                          ? serverTag
                          : servers.first.tag,
                      decoration: InputDecoration(labelText: s.dnsServers),
                      items: servers
                          .map((srv) => DropdownMenuItem(
                                value: srv.tag,
                                child: Text('${srv.tag} (${srv.type.name})'),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDlgState(() => serverTag = v);
                      },
                    ),
                  ],
                  if (action == DnsRuleAction.predefined) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: rcode,
                      decoration: const InputDecoration(labelText: 'rcode'),
                      items: const [
                        DropdownMenuItem(value: 'NOERROR', child: Text('NOERROR')),
                        DropdownMenuItem(value: 'NXDOMAIN', child: Text('NXDOMAIN')),
                        DropdownMenuItem(value: 'REFUSED', child: Text('REFUSED')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => rcode = v);
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarkCtrl,
                    decoration: InputDecoration(labelText: s.ruleRemark),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!,
                        style: const TextStyle(
                            color: AppTheme.accentRed, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim().isEmpty
                    ? matchType.label(isZh: s.isZh)
                    : nameCtrl.text.trim();
                final values = valuesCtrl.text
                    .split(RegExp(r'[\r\n,;]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                final tags = tagsCtrl.text
                    .split(RegExp(r'[\r\n,;]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                if (matchType == DnsRuleMatchType.ruleSet && tags.isEmpty) {
                  setDlgState(() => error = 'Rule-Set tag is required');
                  return;
                }
                if (matchType != DnsRuleMatchType.ipIsPrivate &&
                    matchType != DnsRuleMatchType.ruleSet &&
                    values.isEmpty) {
                  setDlgState(() => error = 'At least one value is required');
                  return;
                }
                final rule = DnsRule(
                  id: existing?.id ??
                      'dns_rule_${DateTime.now().microsecondsSinceEpoch}',
                  name: name,
                  enabled: existing?.enabled ?? true,
                  matchType: matchType,
                  values: matchType == DnsRuleMatchType.ipIsPrivate ||
                          matchType == DnsRuleMatchType.ruleSet
                      ? const []
                      : values,
                  ruleSetTags:
                      matchType == DnsRuleMatchType.ruleSet ? tags : const [],
                  action: action,
                  serverTag: action == DnsRuleAction.route ? serverTag : null,
                  rcode: action == DnsRuleAction.predefined ? rcode : null,
                  invert: invert,
                  disableCache: disableCache,
                  remark: remarkCtrl.text.trim().isEmpty
                      ? null
                      : remarkCtrl.text.trim(),
                );
                final notifier = ref.read(settingsProvider.notifier);
                if (existing == null) {
                  await notifier.addDnsRule(rule);
                } else {
                  await notifier.updateDnsRule(rule);
                }
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    valuesCtrl.dispose();
    tagsCtrl.dispose();
    remarkCtrl.dispose();
  }

  // ---------------------------------------------------------------------------
  // Shared Rule-Set Dialogs
  // ---------------------------------------------------------------------------
  Future<void> _showRuleSetDialog(
    AppStrings s, {
    RuleSetConfig? existing,
  }) async {
    final tagCtrl = TextEditingController(text: existing?.tag ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    final intervalCtrl =
        TextEditingController(text: existing?.updateInterval ?? '1d');
    var format = existing?.format ?? 'binary';
    var detour = existing?.downloadDetour ?? 'proxy';
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(existing == null ? s.addRuleSet : s.editRuleSet),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: tagCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tag',
                    hintText: 'geosite-cn',
                  ),
                  style: const TextStyle(
                      fontFamily: AppTheme.monoFont, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Remote URL',
                    hintText:
                        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
                  ),
                  style: const TextStyle(
                      fontFamily: AppTheme.monoFont, fontSize: 12),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: format,
                        decoration: const InputDecoration(labelText: 'Format'),
                        items: const [
                          DropdownMenuItem(
                              value: 'binary', child: Text('binary (.srs)')),
                          DropdownMenuItem(
                              value: 'source', child: Text('source (.json)')),
                        ],
                        onChanged: (v) {
                          if (v != null) setDlgState(() => format = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: detour,
                        decoration:
                            const InputDecoration(labelText: 'download_detour'),
                        items: const [
                          DropdownMenuItem(value: 'proxy', child: Text('proxy')),
                          DropdownMenuItem(
                              value: 'direct', child: Text('direct')),
                        ],
                        onChanged: (v) {
                          if (v != null) setDlgState(() => detour = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: intervalCtrl,
                  decoration: const InputDecoration(
                    labelText: 'update_interval',
                    hintText: '1d',
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!,
                      style: const TextStyle(
                          color: AppTheme.accentRed, fontSize: 12)),
                ],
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
                final tag = tagCtrl.text.trim();
                final url = urlCtrl.text.trim();
                if (tag.isEmpty || url.isEmpty) {
                  setDlgState(() => error = 'Tag and URL are required');
                  return;
                }
                final cfg = RuleSetConfig(
                  tag: tag,
                  url: url,
                  format: format,
                  downloadDetour: detour,
                  updateInterval: intervalCtrl.text.trim().isEmpty
                      ? '1d'
                      : intervalCtrl.text.trim(),
                );
                final notifier = ref.read(settingsProvider.notifier);
                if (existing == null) {
                  await notifier.addRuleSet(cfg);
                } else {
                  await notifier.updateRuleSet(existing.tag, cfg);
                }
                _markDirtyIfConnected();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    tagCtrl.dispose();
    urlCtrl.dispose();
    intervalCtrl.dispose();
  }

  Future<void> _showRuleSetCatalogSheet(AppStrings s) async {
    final catalog = RuleSetPresets.catalog(isZh: s.isZh);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        shrinkWrap: true,
        itemCount: catalog.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (ctx, i) {
          final rs = catalog[i];
          return Card(
            child: ListTile(
              leading: const Icon(Icons.cloud_download_outlined,
                  color: AppTheme.primaryIndigo),
              title: Text(rs.tag,
                  style: const TextStyle(
                      fontFamily: AppTheme.monoFont,
                      fontWeight: FontWeight.w700,
                      fontSize: 13)),
              subtitle: Text(
                rs.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 11, fontFamily: AppTheme.monoFont),
              ),
              trailing: FilledButton.tonal(
                onPressed: () async {
                  await ref.read(settingsProvider.notifier).addRuleSet(rs);
                  _markDirtyIfConnected();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(s.addRuleSet.split(' ').first),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = AppStrings.of(settings.locale);
    final groups = ref.watch(profilesProvider).profiles;
    final conn = ref.watch(connectionProvider);
    final dirty = ref.watch(configDirtyProvider);
    final cs = Theme.of(context).colorScheme;
    final dnsServers = settings.effectiveDnsServers;

    String routeActionLabel(RouteRule rule) {
      if (rule.action == RouteRuleAction.group) {
        final grp =
            groups.where((g) => g.id == rule.targetGroupId).firstOrNull;
        return grp != null ? grp.name : s.targetGroup;
      }
      return rule.action.label(isZh: s.isZh);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(s.routingTitle),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(icon: const Icon(Icons.alt_route_rounded, size: 18), text: s.tabRouteRules),
            Tab(icon: const Icon(Icons.dns_rounded, size: 18), text: s.tabDnsRules),
            Tab(icon: const Icon(Icons.inventory_2_outlined, size: 18), text: s.tabRuleSets),
          ],
        ),
      ),
      body: Column(
        children: [
          if (dirty && conn.isConnected)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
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
                    child: Text(s.ruleAppliedBanner,
                        style: const TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: () => ref
                        .read(connectionProvider.notifier)
                        .applyConfigChanges(),
                    child: Text(s.applyReload),
                  ),
                ],
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // =============================================================
                // TAB 1: ROUTE STRATEGY GROUPS & RULES (sing-box route.*)
                // =============================================================
                _buildRouteRulesTab(
                  context: context,
                  settings: settings,
                  s: s,
                  cs: cs,
                  routeActionLabel: routeActionLabel,
                ),

                // =============================================================
                // TAB 2: DNS SERVERS & DNS RULES (sing-box dns.*)
                // =============================================================
                ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        child: Wrap(
                          spacing: 16,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${s.dnsFinal}: ',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                                DropdownButton<String>(
                                  value: dnsServers
                                          .any((e) => e.tag == settings.dnsFinal)
                                      ? settings.dnsFinal
                                      : dnsServers.first.tag,
                                  isDense: true,
                                  underline: const SizedBox.shrink(),
                                  items: dnsServers
                                      .map((e) => DropdownMenuItem(
                                            value: e.tag,
                                            child: Text(e.tag,
                                                style: const TextStyle(
                                                    fontFamily:
                                                        AppTheme.monoFont,
                                                    fontSize: 12)),
                                          ))
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) {
                                      notifier.update(
                                          settings.copyWith(dnsFinal: v));
                                      _markDirtyIfConnected();
                                    }
                                  },
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${s.dnsStrategyLabel}: ',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                                DropdownButton<DnsStrategy>(
                                  value: settings.dnsStrategy,
                                  isDense: true,
                                  underline: const SizedBox.shrink(),
                                  items: DnsStrategy.values
                                      .map((st) => DropdownMenuItem(
                                            value: st,
                                            child: Text(st.singBoxValue,
                                                style: const TextStyle(
                                                    fontFamily:
                                                        AppTheme.monoFont,
                                                    fontSize: 12)),
                                          ))
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) {
                                      notifier.update(
                                          settings.copyWith(dnsStrategy: v));
                                      _markDirtyIfConnected();
                                    }
                                  },
                                ),
                              ],
                            ),
                            FilterChip(
                              label: Text(s.dnsDisableCache,
                                  style: const TextStyle(fontSize: 11)),
                              selected: settings.dnsDisableCache,
                              onSelected: (v) {
                                notifier.update(
                                    settings.copyWith(dnsDisableCache: v));
                                _markDirtyIfConnected();
                              },
                            ),
                            FilterChip(
                              label: Text(s.dnsReverseMapping,
                                  style: const TextStyle(fontSize: 11)),
                              selected: settings.dnsReverseMapping,
                              onSelected: (v) {
                                notifier.update(
                                    settings.copyWith(dnsReverseMapping: v));
                                _markDirtyIfConnected();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(s.dnsServers,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 14)),
                        const Spacer(),
                        FilledButton.tonalIcon(
                          onPressed: () => _showDnsServerDialog(s),
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: Text(s.addDnsServer),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...dnsServers.map(
                      (srv) => Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              srv.type.name.toUpperCase(),
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: cs.primary),
                            ),
                          ),
                          title: Text(srv.tag,
                              style: const TextStyle(
                                  fontFamily: AppTheme.monoFont,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13)),
                          subtitle: Text(
                            srv.summary(),
                            style: const TextStyle(
                                fontFamily: AppTheme.monoFont, fontSize: 11),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () =>
                                    _showDnsServerDialog(s, existing: srv),
                              ),
                              if (dnsServers.length > 1)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 18, color: AppTheme.accentRed),
                                  onPressed: () async {
                                    await notifier.deleteDnsServer(srv.tag);
                                    _markDirtyIfConnected();
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(s.dnsRulesLabel,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 14)),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => _showDnsPresetsSheet(s),
                          icon:
                              const Icon(Icons.auto_fix_high_rounded, size: 16),
                          label: Text(s.presets),
                        ),
                        FilledButton.icon(
                          onPressed: () => _showDnsRuleDialog(s),
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: Text(s.addDnsRule),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (settings.dnsRules.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            s.isZh
                                ? '暂无 DNS 分流规则，全部查询将走默认 DNS'
                                : 'No DNS rules — all queries use default DNS.',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        ),
                      )
                    else
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: settings.dnsRules.length,
                        onReorder: (oldIdx, newIdx) async {
                          await notifier.reorderDnsRules(oldIdx, newIdx);
                          _markDirtyIfConnected();
                        },
                        itemBuilder: (context, idx) {
                          final rule = settings.dnsRules[idx];
                          final color = _dnsActionColor(rule.action);
                          final badge = rule.action == DnsRuleAction.route
                              ? (rule.serverTag ?? 'DNS')
                              : rule.action == DnsRuleAction.predefined
                                  ? (rule.rcode ?? 'NOERROR')
                                  : 'REJECT';
                          return Card(
                            key: ValueKey(rule.id),
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              child: Row(
                                children: [
                                  ReorderableDragStartListener(
                                    index: idx,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Icon(Icons.drag_indicator_rounded,
                                          color: cs.onSurfaceVariant),
                                    ),
                                  ),
                                  Switch(
                                    value: rule.enabled,
                                    onChanged: (v) async {
                                      await notifier.toggleDnsRule(rule.id, v);
                                      _markDirtyIfConnected();
                                    },
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Opacity(
                                      opacity: rule.enabled ? 1 : 0.45,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rule.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13),
                                          ),
                                          Text(
                                            '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontFamily: AppTheme.monoFont,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      badge,
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          fontFamily: AppTheme.monoFont,
                                          color: color),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 18),
                                    onPressed: () =>
                                        _showDnsRuleDialog(s, existing: rule),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: AppTheme.accentRed),
                                    onPressed: () async {
                                      await notifier.deleteDnsRule(rule.id);
                                      _markDirtyIfConnected();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),

                // =============================================================
                // TAB 3: SHARED RULE-SETS (route.rule_set)
                // =============================================================
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.isZh
                                  ? '共享规则集可同时被 Route 与 DNS 规则引用，避免重复下载 .srs'
                                  : 'Shared rule-sets can be referenced by both Route and DNS rules.',
                              style: TextStyle(
                                  fontSize: 12, color: cs.onSurfaceVariant),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _showRuleSetCatalogSheet(s),
                            icon: const Icon(Icons.auto_fix_high_rounded,
                                size: 16),
                            label: Text(s.presets),
                          ),
                          const SizedBox(width: 4),
                          FilledButton.icon(
                            onPressed: () => _showRuleSetDialog(s),
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: Text(s.addRuleSet),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: settings.ruleSets.isEmpty
                          ? Center(
                              child: Text(
                                s.isZh
                                    ? '暂无共享规则集，点击右上角从官方预设添加'
                                    : 'No shared rule-sets yet. Add one from Presets.',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              itemCount: settings.ruleSets.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final rs = settings.ruleSets[idx];
                                return Card(
                                  child: ListTile(
                                    leading: const Icon(
                                        Icons.inventory_2_outlined,
                                        color: AppTheme.primaryEmerald),
                                    title: Text(rs.tag,
                                        style: const TextStyle(
                                            fontFamily: AppTheme.monoFont,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13)),
                                    subtitle: Text(
                                      '${rs.format} · detour=${rs.downloadDetour} · ${rs.updateInterval}\n${rs.url}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontFamily: AppTheme.monoFont,
                                          fontSize: 11),
                                    ),
                                    isThreeLine: true,
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.edit_outlined,
                                              size: 18),
                                          onPressed: () => _showRuleSetDialog(
                                              s,
                                              existing: rs),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                              color: AppTheme.accentRed),
                                          onPressed: () async {
                                            await notifier
                                                .deleteRuleSet(rs.tag);
                                            _markDirtyIfConnected();
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
