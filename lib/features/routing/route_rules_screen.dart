import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../state/app_providers.dart';
import 'models/route_rule.dart';

class RouteRulesScreen extends ConsumerWidget {
  const RouteRulesScreen({super.key});

  Color _actionColor(RouteRuleAction action) {
    return switch (action) {
      RouteRuleAction.proxy => AppTheme.primaryIndigo,
      RouteRuleAction.direct => AppTheme.primaryEmerald,
      RouteRuleAction.reject => AppTheme.accentRed,
      RouteRuleAction.group => AppTheme.accentAmber,
    };
  }

  Future<void> _showPresetsSheet(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    final presets = RouteRulePresets.catalog(isZh: s.isZh);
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
          final color = _actionColor(rule.action);
          return Card(
            child: ListTile(
              title: Text(rule.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontFamily: AppTheme.monoFont),
              ),
              trailing: Chip(
                label: Text(
                  rule.action.label(isZh: s.isZh),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
                ),
                backgroundColor: color.withValues(alpha: 0.14),
                side: BorderSide.none,
              ),
              onTap: () async {
                final copy = rule.copyWith(
                  id: 'rule_${DateTime.now().microsecondsSinceEpoch}_$i',
                );
                await ref.read(settingsProvider.notifier).addRouteRule(copy);
                if (ref.read(connectionProvider).isConnected) {
                  ref.read(configDirtyProvider.notifier).state = true;
                }
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _showRuleDialog(
    BuildContext context,
    WidgetRef ref,
    AppStrings s, {
    RouteRule? existing,
  }) async {
    final groups = ref.read(profilesProvider).profiles;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final valuesCtrl = TextEditingController(
      text: existing?.values.join('\n') ?? '',
    );
    final urlCtrl = TextEditingController(text: existing?.ruleSetUrl ?? '');
    final remarkCtrl = TextEditingController(text: existing?.remark ?? '');
    var matchType = existing?.matchType ?? RouteMatchType.domainSuffix;
    var action = existing?.action ?? RouteRuleAction.direct;
    String? targetGroupId = existing?.targetGroupId ??
        (groups.isNotEmpty ? groups.first.id : null);
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? s.addRule : s.editRule),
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
                  DropdownButtonFormField<RouteMatchType>(
                    initialValue: matchType,
                    decoration: InputDecoration(labelText: s.matchType),
                    items: RouteMatchType.values
                        .map(
                          (t) => DropdownMenuItem(
                            value: t,
                            child: Text(t.label(isZh: s.isZh)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => matchType = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (matchType == RouteMatchType.ruleSet)
                    TextField(
                      controller: urlCtrl,
                      decoration: InputDecoration(
                        labelText: s.ruleSetUrl,
                        hintText: 'https://raw.githubusercontent.com/.../geosite-cn.srs',
                      ),
                      style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                    )
                  else if (matchType != RouteMatchType.ipIsPrivate)
                    TextField(
                      controller: valuesCtrl,
                      maxLines: 4,
                      minLines: 2,
                      decoration: InputDecoration(
                        labelText: s.matchValues,
                        hintText: matchType == RouteMatchType.port
                            ? '443\n8080'
                            : matchType == RouteMatchType.ipCidr
                                ? '10.0.0.0/8\n192.168.0.0/16'
                                : matchType == RouteMatchType.protocol
                                    ? 'quic\nbittorrent'
                                    : matchType == RouteMatchType.processName
                                        ? 'chrome.exe\ncode.exe'
                                        : 'example.com\ngoogle.com',
                      ),
                      style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<RouteRuleAction>(
                    initialValue: action,
                    decoration: InputDecoration(labelText: s.ruleAction),
                    items: RouteRuleAction.values
                        .map(
                          (a) => DropdownMenuItem(
                            value: a,
                            child: Text(a.label(isZh: s.isZh)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => action = v);
                    },
                  ),
                  if (action == RouteRuleAction.group) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: groups.any((g) => g.id == targetGroupId)
                          ? targetGroupId
                          : (groups.isNotEmpty ? groups.first.id : null),
                      decoration: InputDecoration(labelText: s.targetGroup),
                      items: groups
                          .map(
                            (g) => DropdownMenuItem(
                              value: g.id,
                              child: Text('${g.name} (${g.nodes.length})'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => targetGroupId = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarkCtrl,
                    decoration: InputDecoration(labelText: s.ruleRemark),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: AppTheme.accentRed, fontSize: 12)),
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
                final rsUrl = urlCtrl.text.trim();

                if (matchType == RouteMatchType.ruleSet && rsUrl.isEmpty) {
                  setState(() => error = 'Rule-set URL is required');
                  return;
                }
                if (matchType != RouteMatchType.ipIsPrivate &&
                    matchType != RouteMatchType.ruleSet &&
                    values.isEmpty) {
                  setState(() => error = 'At least one match value is required');
                  return;
                }
                if (action == RouteRuleAction.group && groups.isEmpty) {
                  setState(() => error = 'Create a subscription group first');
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
                  ruleSetUrl:
                      matchType == RouteMatchType.ruleSet ? rsUrl : null,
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
    nameCtrl.dispose();
    valuesCtrl.dispose();
    urlCtrl.dispose();
    remarkCtrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final rules = settings.routeRules;
    final groups = ref.watch(profilesProvider).profiles;
    final conn = ref.watch(connectionProvider);
    final dirty = ref.watch(configDirtyProvider);
    final cs = Theme.of(context).colorScheme;

    String actionLabel(RouteRule rule) {
      if (rule.action == RouteRuleAction.group) {
        final grp = groups.where((g) => g.id == rule.targetGroupId).firstOrNull;
        return grp != null ? grp.name : s.targetGroup;
      }
      return rule.action.label(isZh: s.isZh);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(s.routingTitle),
        actions: [
          TextButton.icon(
            onPressed: () => _showPresetsSheet(context, ref, s),
            icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
            label: Text(s.presets),
          ),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: () => _showRuleDialog(context, ref, s),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.addRule),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              s.reorderHint,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
          if (dirty && conn.isConnected)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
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
                  const Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.accentAmber),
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
            child: rules.isEmpty
                ? Center(
                    child: Text(
                      s.emptyRules,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    buildDefaultDragHandles: false,
                    itemCount: rules.length,
                    onReorder: (oldIdx, newIdx) async {
                      await ref
                          .read(settingsProvider.notifier)
                          .reorderRouteRules(oldIdx, newIdx);
                      if (ref.read(connectionProvider).isConnected) {
                        ref.read(configDirtyProvider.notifier).state = true;
                      }
                    },
                    itemBuilder: (context, idx) {
                      final rule = rules[idx];
                      final color = _actionColor(rule.action);

                      return Card(
                        key: ValueKey(rule.id),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              ReorderableDragStartListener(
                                index: idx,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              Switch(
                                value: rule.enabled,
                                onChanged: (v) async {
                                  await ref
                                      .read(settingsProvider.notifier)
                                      .toggleRouteRule(rule.id, v);
                                  if (ref.read(connectionProvider).isConnected) {
                                    ref.read(configDirtyProvider.notifier).state = true;
                                  }
                                },
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Opacity(
                                  opacity: rule.enabled ? 1.0 : 0.45,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        rule.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${rule.matchType.label(isZh: s.isZh)} · ${rule.summary()}',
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
                              ),
                              const SizedBox(width: 8),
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
                                  actionLabel(rule),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: color,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: s.edit,
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () => _showRuleDialog(
                                  context,
                                  ref,
                                  s,
                                  existing: rule,
                                ),
                              ),
                              IconButton(
                                tooltip: s.delete,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: AppTheme.accentRed,
                                ),
                                onPressed: () async {
                                  await ref
                                      .read(settingsProvider.notifier)
                                      .deleteRouteRule(rule.id);
                                  if (ref.read(connectionProvider).isConnected) {
                                    ref.read(configDirtyProvider.notifier).state = true;
                                  }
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
    );
  }
}
