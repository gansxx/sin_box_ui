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
import 'widgets/node_editor_dialog.dart';

/// v2rayN-inspired tree-directory subscription & node management panel.
class ProfilesScreen extends ConsumerStatefulWidget {
  const ProfilesScreen({super.key});

  @override
  ConsumerState<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends ConsumerState<ProfilesScreen> {
  final Set<String> _expandedGroupIds = {};
  final TextEditingController _searchCtrl = TextEditingController();
  String? _focusedGroupId;
  bool _initializedExpansion = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Color _delayColor(int? ms) {
    if (ms == null) return Colors.grey;
    if (ms < 250) return AppTheme.primaryEmerald;
    if (ms < 600) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  void _markDirtyIfConnected() {
    if (ref.read(connectionProvider).isConnected) {
      ref.read(configDirtyProvider.notifier).state = true;
    }
  }

  Future<void> _importFromClipboard(AppStrings s) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.profileInputHint)),
        );
      }
      return;
    }
    try {
      final profile =
          await ref.read(profilesProvider.notifier).importInput(text);
      if (mounted) {
        setState(() {
          _expandedGroupIds.add(profile.id);
          _focusedGroupId = profile.id;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${profile.name} (${profile.nodes.length} ${s.nodesCount})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: AppTheme.accentRed),
        );
      }
    }
  }

  Future<void> _showAddGroupDialog(AppStrings s) async {
    final nameCtrl = TextEditingController();
    final inputCtrl = TextEditingController();
    var autoFailover = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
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
                  style: const TextStyle(
                    fontFamily: AppTheme.monoFont,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    s.autoFailoverTitle,
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    s.autoFailoverSubtitle,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: autoFailover,
                  onChanged: (v) => setDlgState(() => autoFailover = v),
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
                  final created = await ref
                      .read(profilesProvider.notifier)
                      .importInput(
                        inputCtrl.text,
                        customName: nameCtrl.text,
                        autoFailover: autoFailover,
                      );
                  if (mounted) {
                    setState(() {
                      _expandedGroupIds.add(created.id);
                      _focusedGroupId = created.id;
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  setDlgState(() => errorText = e.toString());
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

  Future<void> _showEditGroupDialog(ProxyProfile profile, AppStrings s) async {
    final nameCtrl = TextEditingController(text: profile.name);
    final urlCtrl = TextEditingController(text: profile.subscriptionUrl ?? '');
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(s.editGroup),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: s.profileName,
                    errorText: error,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: s.isZh
                        ? '订阅 URL（留空为本地分组）'
                        : 'Subscription URL (optional)',
                  ),
                  style: const TextStyle(
                    fontFamily: AppTheme.monoFont,
                    fontSize: 12,
                  ),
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
                  setDlgState(() => error = s.isZh ? '请输入分组名' : 'Name required');
                  return;
                }
                await ref.read(profilesProvider.notifier).updateProfileMeta(
                      profile.id,
                      name: name,
                      subscriptionUrl: urlCtrl.text.trim(),
                    );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<void> _showAddNodeUriDialog(ProxyProfile profile, AppStrings s) async {
    final inputCtrl = TextEditingController();
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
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
              style: const TextStyle(
                fontFamily: AppTheme.monoFont,
                fontSize: 12,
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
                try {
                  await ref
                      .read(profilesProvider.notifier)
                      .addNodesToGroup(profile.id, inputCtrl.text);
                  _markDirtyIfConnected();
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  setDlgState(() => errorText = e.toString());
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

  Future<void> _editNode(ProxyProfile profile, ProxyNode node, AppStrings s) async {
    final updated = await showNodeEditorDialog(
      context,
      node: node,
      isZh: s.isZh,
    );
    if (updated == null) return;
    await ref
        .read(profilesProvider.notifier)
        .updateNodeInGroup(profile.id, updated);
    _markDirtyIfConnected();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('${s.nodeUpdated}: ${updated.tag}'),
        ),
      );
    }
  }

  Future<void> _createManualNode(ProxyProfile profile, AppStrings s) async {
    final created = await showCreateManualNodeDialog(context, isZh: s.isZh);
    if (created == null) return;
    await ref
        .read(profilesProvider.notifier)
        .addSingleNodeToGroup(profile.id, created);
    _markDirtyIfConnected();
  }

  Future<void> _showMoveNodeDialog(
    ProxyProfile fromGroup,
    ProxyNode node,
    List<ProxyProfile> allGroups,
    AppStrings s,
  ) async {
    final targets = allGroups.where((g) => g.id != fromGroup.id).toList();
    if (targets.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.moveToGroup} · ${node.tag}'),
        content: SizedBox(
          width: 360,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: targets.length,
            itemBuilder: (ctx, i) {
              final target = targets[i];
              return ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(target.name),
                subtitle: Text('${target.nodes.length} ${s.nodesCount}'),
                onTap: () async {
                  await ref.read(profilesProvider.notifier).moveNodeToGroup(
                        fromGroup.id,
                        node.id,
                        target.id,
                      );
                  _markDirtyIfConnected();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              );
            },
          ),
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

  Future<void> _showFailoverConfigDialog(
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
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text('${s.failoverSettings} · ${profile.name}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(labelText: s.failoverUrl),
                  style: const TextStyle(
                    fontFamily: AppTheme.monoFont,
                    fontSize: 12,
                  ),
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
                  title: Text(
                    s.interruptConnections,
                    style: const TextStyle(fontSize: 13),
                  ),
                  value: interrupt,
                  onChanged: (v) => setDlgState(() => interrupt = v),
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
                _markDirtyIfConnected();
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

  void _showQrDialog(ProxyProfile profile, AppStrings s) {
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

  void _showConfigDialog(ProxyProfile profile, AppStrings s) {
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

  bool _isNodeActive(
    ProxyProfile profile,
    ProxyNode node,
    bool isActiveGroup,
    ConnectionStateData conn,
  ) {
    final manualOverride = isActiveGroup &&
        profile.autoFailover &&
        conn.isConnected &&
        conn.proxySelectedTag != null &&
        conn.proxySelectedTag != 'auto';
    final isAutoNode = isActiveGroup &&
        profile.autoFailover &&
        conn.isConnected &&
        !manualOverride &&
        conn.autoSelectedNodeTag == node.tag;
    return isAutoNode ||
        (!profile.autoFailover && node.id == profile.selectedNode?.id) ||
        (manualOverride && conn.proxySelectedTag == node.tag);
  }

  bool _isAutoNode(
    ProxyProfile profile,
    ProxyNode node,
    bool isActiveGroup,
    ConnectionStateData conn,
  ) {
    final manualOverride = isActiveGroup &&
        profile.autoFailover &&
        conn.isConnected &&
        conn.proxySelectedTag != null &&
        conn.proxySelectedTag != 'auto';
    return isActiveGroup &&
        profile.autoFailover &&
        conn.isConnected &&
        !manualOverride &&
        conn.autoSelectedNodeTag == node.tag;
  }

  Widget _buildTreeChildNode({
    required ProxyProfile profile,
    required ProxyNode node,
    required bool isActiveGroup,
    required bool isLast,
    required ConnectionStateData conn,
    required List<ProxyProfile> allGroups,
    required AppStrings s,
    required ColorScheme cs,
  }) {
    final selected = _isNodeActive(profile, node, isActiveGroup, conn);
    final delayColor = _delayColor(node.latencyMs);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Tree connector lines (├─ or └─)
        SizedBox(
          width: 24,
          height: 36,
          child: CustomPaint(
            painter: _TreeLinePainter(
              color: cs.outlineVariant.withValues(alpha: 0.7),
              isLast: isLast,
            ),
          ),
        ),
        Expanded(
          child: Material(
            color: selected
                ? AppTheme.primaryEmerald.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () async {
                setState(() => _focusedGroupId = profile.id);
                await ref.read(connectionProvider.notifier).switchNode(
                      profile,
                      node,
                      activateGroup: !isActiveGroup,
                    );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.circle_outlined,
                      size: 13,
                      color: selected
                          ? AppTheme.primaryEmerald
                          : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        node.tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      node.latencyMs != null ? '${node.latencyMs}ms' : '--',
                      style: TextStyle(
                        fontSize: 10,
                        fontFamily: AppTheme.monoFont,
                        fontWeight: FontWeight.w700,
                        color: delayColor,
                      ),
                    ),
                    IconButton(
                      tooltip: s.editNode,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 24,
                        minHeight: 24,
                      ),
                      icon: const Icon(Icons.edit_outlined, size: 13),
                      onPressed: () => _editNode(profile, node, s),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNodeDetailRow({
    required ProxyProfile profile,
    required ProxyNode node,
    required bool isActiveGroup,
    required ConnectionStateData conn,
    required List<ProxyProfile> allGroups,
    required AppStrings s,
    required ColorScheme cs,
  }) {
    final selected = _isNodeActive(profile, node, isActiveGroup, conn);
    final isAuto = _isAutoNode(profile, node, isActiveGroup, conn);
    final delayColor = _delayColor(node.latencyMs);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? AppTheme.primaryEmerald.withValues(alpha: 0.1)
            : cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected
              ? AppTheme.primaryEmerald
              : cs.outlineVariant.withValues(alpha: 0.35),
          width: selected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () async {
          await ref.read(connectionProvider.notifier).switchNode(
                profile,
                node,
                activateGroup: !isActiveGroup,
              );
          if (mounted && conn.isConnected) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                content: Text('${s.switchNodeSuccess}: ${node.tag}'),
              ),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 16,
                color: selected ? AppTheme.primaryEmerald : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  node.protocolBadge,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            node.tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isAuto)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryEmerald
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'AUTO',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryEmerald,
                              ),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      '${node.server}:${node.serverPort}',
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
              const SizedBox(width: 8),
              Text(
                node.latencyMs != null ? '${node.latencyMs} ms' : '--',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  fontFamily: AppTheme.monoFont,
                  color: delayColor,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: s.editNode,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 17),
                onPressed: () => _editNode(profile, node, s),
              ),
              PopupMenuButton<String>(
                iconSize: 17,
                padding: EdgeInsets.zero,
                onSelected: (action) async {
                  switch (action) {
                    case 'duplicate':
                      await ref
                          .read(profilesProvider.notifier)
                          .duplicateNodeInGroup(profile.id, node.id);
                      _markDirtyIfConnected();
                    case 'move':
                      await _showMoveNodeDialog(profile, node, allGroups, s);
                    case 'delete':
                      await ref
                          .read(profilesProvider.notifier)
                          .removeNodeFromGroup(profile.id, node.id);
                      _markDirtyIfConnected();
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(
                    value: 'duplicate',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.copy_rounded, size: 16),
                      title: Text(s.duplicateNode),
                    ),
                  ),
                  if (allGroups.length > 1 && profile.nodes.length > 1)
                    PopupMenuItem(
                      value: 'move',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading:
                            const Icon(Icons.drive_file_move_outlined, size: 16),
                        title: Text(s.moveToGroup),
                      ),
                    ),
                  if (profile.nodes.length > 1)
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                          color: AppTheme.accentRed,
                        ),
                        title: Text(
                          s.delete,
                          style: const TextStyle(color: AppTheme.accentRed),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroupDetailPane({
    required ProxyProfile profile,
    required bool isActive,
    required ConnectionStateData conn,
    required List<ProxyProfile> allGroups,
    required AppStrings s,
    required ColorScheme cs,
    required String query,
  }) {
    final used = (profile.uploadBytes ?? 0) + (profile.downloadBytes ?? 0);
    final total = profile.totalBytes ?? 0;
    final ratio = total > 0 ? (used / total).clamp(0.0, 1.0) : null;

    final filteredNodes = query.isEmpty
        ? profile.nodes
        : profile.nodes
            .where((n) =>
                n.tag.toLowerCase().contains(query) ||
                n.server.toLowerCase().contains(query) ||
                n.protocolBadge.toLowerCase().contains(query))
            .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isActive
                  ? AppTheme.primaryEmerald
                  : cs.outlineVariant.withValues(alpha: 0.45),
              width: isActive ? 1.5 : 1,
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
                      isActive ? Icons.folder_open_rounded : Icons.folder_rounded,
                      color: isActive ? AppTheme.primaryEmerald : cs.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${profile.nodes.length} ${s.nodesCount}'
                            '${profile.isSubscription ? ' · ${profile.subscriptionUrl}' : ''}',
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
                    if (!isActive)
                      FilledButton.tonal(
                        onPressed: () async {
                          await ref
                              .read(profilesProvider.notifier)
                              .selectProfile(profile.id);
                          _markDirtyIfConnected();
                        },
                        child: Text(s.activateGroup),
                      )
                    else
                      Chip(
                        avatar: const Icon(
                          Icons.check_circle_rounded,
                          size: 16,
                          color: AppTheme.primaryEmerald,
                        ),
                        label: Text(
                          s.activeNode,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                if (ratio != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 5,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: ratio > 0.85
                          ? AppTheme.accentRed
                          : AppTheme.primaryEmerald,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${formatBytes(used)} / ${formatBytes(total)}',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.sync_alt_rounded,
                        size: 16,
                        color: profile.autoFailover
                            ? AppTheme.primaryEmerald
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          profile.autoFailover
                              ? '${s.autoFailoverTitle} · ${profile.failoverIntervalSec}s · ±${profile.failoverToleranceMs}ms'
                              : s.autoFailoverTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: s.failoverSettings,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.tune_rounded, size: 17),
                        onPressed: () => _showFailoverConfigDialog(profile, s),
                      ),
                      Switch(
                        value: profile.autoFailover,
                        onChanged: (v) async {
                          await ref
                              .read(profilesProvider.notifier)
                              .toggleAutoFailover(profile.id, v);
                          _markDirtyIfConnected();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: Text(s.editGroup),
                      onPressed: () => _showEditGroupDialog(profile, s),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.add_link_rounded, size: 16),
                      label: Text(s.addNodeToGroup),
                      onPressed: () => _showAddNodeUriDialog(profile, s),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.note_add_outlined, size: 16),
                      label: Text(s.addManualNode),
                      onPressed: () => _createManualNode(profile, s),
                    ),
                    if (isActive && conn.isConnected)
                      TextButton.icon(
                        icon: conn.testingGroupId == profile.id
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.speed_rounded, size: 16),
                        label: Text(s.testAll),
                        onPressed: conn.testingGroupId == profile.id
                            ? null
                            : () => ref
                                .read(connectionProvider.notifier)
                                .testGroupNodes(profile),
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.sort_rounded, size: 16),
                      label: Text(s.sortByLatency),
                      onPressed: () => ref
                          .read(profilesProvider.notifier)
                          .sortGroupNodes(profile.id, byLatency: true),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.sort_by_alpha_rounded, size: 16),
                      label: Text(s.sortNodesByName),
                      onPressed: () => ref
                          .read(profilesProvider.notifier)
                          .sortGroupNodes(profile.id, byLatency: false),
                    ),
                    if (profile.isSubscription)
                      TextButton.icon(
                        icon: const Icon(Icons.sync_rounded, size: 16),
                        label: Text(s.refresh),
                        onPressed: () async {
                          try {
                            await ref
                                .read(profilesProvider.notifier)
                                .refreshSubscription(profile.id);
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('$e'),
                                  backgroundColor: AppTheme.accentRed,
                                ),
                              );
                            }
                          }
                        },
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                      label: Text(s.shareQr),
                      onPressed: () => _showQrDialog(profile, s),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.data_object_rounded, size: 16),
                      label: Text(s.viewConfig),
                      onPressed: () => _showConfigDialog(profile, s),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.accentRed,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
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
        if (isActive &&
            profile.autoFailover &&
            conn.isConnected &&
            conn.proxySelectedTag != null &&
            conn.proxySelectedTag != 'auto')
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            child: Row(
              children: [
                const Icon(
                  Icons.push_pin_rounded,
                  size: 14,
                  color: AppTheme.accentAmber,
                ),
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
                  onPressed: () =>
                      ref.read(connectionProvider.notifier).switchBackToAuto(),
                  child: Text(s.switchBackAuto, style: const TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),
        Expanded(
          child: filteredNodes.isEmpty
              ? Center(
                  child: Text(
                    s.isZh ? '未找到匹配节点' : 'No matching nodes',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: filteredNodes.length,
                  itemBuilder: (ctx, i) => _buildNodeDetailRow(
                    profile: profile,
                    node: filteredNodes[i],
                    isActiveGroup: isActive,
                    conn: conn,
                    allGroups: allGroups,
                    s: s,
                    cs: cs,
                  ),
                ),
        ),
      ],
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
    final query = _searchCtrl.text.trim().toLowerCase();

    if (!_initializedExpansion && state.activeProfile != null) {
      _expandedGroupIds.add(state.activeProfile!.id);
      _focusedGroupId = state.activeProfile!.id;
      _initializedExpansion = true;
    }

    final focusedGroup = state.profiles
            .where((p) => p.id == _focusedGroupId)
            .firstOrNull ??
        state.activeProfile;

    final filteredGroups = query.isEmpty
        ? state.profiles
        : state.profiles.where((g) {
            if (g.name.toLowerCase().contains(query)) return true;
            return g.nodes.any((n) =>
                n.tag.toLowerCase().contains(query) ||
                n.server.toLowerCase().contains(query));
          }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(s.profilesTitle),
        actions: [
          TextButton.icon(
            onPressed: state.busy ? null : () => _importFromClipboard(s),
            icon: const Icon(Icons.content_paste_rounded, size: 18),
            label: Text(s.importFromClipboard),
          ),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: state.busy ? null : () => _showAddGroupDialog(s),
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
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: AppTheme.accentAmber,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.ruleAppliedBanner,
                      style: const TextStyle(fontSize: 12),
                    ),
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
          if (state.profiles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    height: 36,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: s.searchHint,
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        if (_expandedGroupIds.length == state.profiles.length) {
                          _expandedGroupIds.clear();
                        } else {
                          _expandedGroupIds
                            ..clear()
                            ..addAll(state.profiles.map((p) => p.id));
                        }
                      });
                    },
                    icon: Icon(
                      _expandedGroupIds.length == state.profiles.length
                          ? Icons.unfold_less_rounded
                          : Icons.unfold_more_rounded,
                      size: 16,
                    ),
                    label: Text(
                      _expandedGroupIds.length == state.profiles.length
                          ? s.collapseAll
                          : s.expandAll,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (state.profiles.any((p) => p.isSubscription))
                    OutlinedButton.icon(
                      onPressed: state.busy
                          ? null
                          : () async {
                              final count = await ref
                                  .read(profilesProvider.notifier)
                                  .refreshAllSubscriptions();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      s.isZh
                                          ? '已更新 $count 个订阅组'
                                          : 'Updated $count subscriptions',
                                    ),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.sync_rounded, size: 16),
                      label: Text(
                        s.refreshAllSubs,
                        style: const TextStyle(fontSize: 12),
                      ),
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
                          Icons.account_tree_outlined,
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
                          onPressed: () => _showAddGroupDialog(s),
                          icon: const Icon(Icons.add_link_rounded),
                          label: Text(s.addProfile),
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth >= 760) {
                        // Wide v2rayN-style Split Tree Directory + Node Table
                        return Row(
                          children: [
                            Container(
                              width: 300,
                              decoration: BoxDecoration(
                                color: cs.surface,
                                border: Border(
                                  right: BorderSide(
                                    color: cs.outlineVariant
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                              ),
                              child: ListView.builder(
                                padding: const EdgeInsets.all(10),
                                itemCount: filteredGroups.length,
                                itemBuilder: (ctx, i) {
                                  final g = filteredGroups[i];
                                  final isActive =
                                      g.id == state.activeProfile?.id;
                                  final isFocused = g.id == focusedGroup?.id;
                                  final expanded =
                                      _expandedGroupIds.contains(g.id) ||
                                          query.isNotEmpty;
                                  final childNodes = query.isEmpty
                                      ? g.nodes
                                      : g.nodes
                                          .where((n) =>
                                              n.tag
                                                  .toLowerCase()
                                                  .contains(query) ||
                                              n.server
                                                  .toLowerCase()
                                                  .contains(query))
                                          .toList();

                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Material(
                                        color: isFocused
                                            ? cs.primary.withValues(alpha: 0.12)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          onTap: () {
                                            setState(() {
                                              _focusedGroupId = g.id;
                                            });
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 6,
                                            ),
                                            child: Row(
                                              children: [
                                                InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  onTap: () {
                                                    setState(() {
                                                      if (_expandedGroupIds
                                                          .contains(g.id)) {
                                                        _expandedGroupIds
                                                            .remove(g.id);
                                                      } else {
                                                        _expandedGroupIds
                                                            .add(g.id);
                                                      }
                                                    });
                                                  },
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(2),
                                                    child: Icon(
                                                      expanded
                                                          ? Icons
                                                              .keyboard_arrow_down_rounded
                                                          : Icons
                                                              .keyboard_arrow_right_rounded,
                                                      size: 18,
                                                    ),
                                                  ),
                                                ),
                                                Icon(
                                                  expanded
                                                      ? Icons.folder_open_rounded
                                                      : Icons.folder_rounded,
                                                  size: 18,
                                                  color: isActive
                                                      ? AppTheme.primaryEmerald
                                                      : cs.primary,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    g.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight: isActive ||
                                                              isFocused
                                                          ? FontWeight.w700
                                                          : FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                                if (g.autoFailover)
                                                  Container(
                                                    margin:
                                                        const EdgeInsets.only(
                                                            right: 4),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 4,
                                                      vertical: 1,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: AppTheme
                                                          .primaryEmerald
                                                          .withValues(
                                                              alpha: 0.16),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              4),
                                                    ),
                                                    child: const Text(
                                                      'A',
                                                      style: TextStyle(
                                                        fontSize: 9,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: AppTheme
                                                            .primaryEmerald,
                                                      ),
                                                    ),
                                                  ),
                                                Text(
                                                  '(${g.nodes.length})',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontFamily:
                                                        AppTheme.monoFont,
                                                    color: cs.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (expanded)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(left: 16),
                                          child: Column(
                                            children: [
                                              for (var j = 0;
                                                  j < childNodes.length;
                                                  j++)
                                                _buildTreeChildNode(
                                                  profile: g,
                                                  node: childNodes[j],
                                                  isActiveGroup: isActive,
                                                  isLast: j ==
                                                      childNodes.length - 1,
                                                  conn: conn,
                                                  allGroups: state.profiles,
                                                  s: s,
                                                  cs: cs,
                                                ),
                                            ],
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                    ],
                                  );
                                },
                              ),
                            ),
                            Expanded(
                              child: focusedGroup == null
                                  ? Center(
                                      child: Text(
                                        s.noProfileSelected,
                                        style: TextStyle(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    )
                                  : _buildGroupDetailPane(
                                      profile: focusedGroup,
                                      isActive: focusedGroup.id ==
                                          state.activeProfile?.id,
                                      conn: conn,
                                      allGroups: state.profiles,
                                      s: s,
                                      cs: cs,
                                      query: query,
                                    ),
                            ),
                          ],
                        );
                      }

                      // Compact tree view for mobile / narrow windows
                      return ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: filteredGroups.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final g = filteredGroups[i];
                          final isActive = g.id == state.activeProfile?.id;
                          final expanded =
                              _expandedGroupIds.contains(g.id) ||
                                  query.isNotEmpty;
                          final childNodes = query.isEmpty
                              ? g.nodes
                              : g.nodes
                                  .where((n) =>
                                      n.tag.toLowerCase().contains(query) ||
                                      n.server.toLowerCase().contains(query))
                                  .toList();

                          return Card(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(
                                color: isActive
                                    ? AppTheme.primaryEmerald
                                    : cs.outlineVariant.withValues(alpha: 0.4),
                                width: isActive ? 1.6 : 1,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  InkWell(
                                    onTap: () {
                                      setState(() {
                                        if (_expandedGroupIds.contains(g.id)) {
                                          _expandedGroupIds.remove(g.id);
                                        } else {
                                          _expandedGroupIds.add(g.id);
                                        }
                                      });
                                    },
                                    child: Row(
                                      children: [
                                        Icon(
                                          expanded
                                              ? Icons.folder_open_rounded
                                              : Icons.folder_rounded,
                                          color: isActive
                                              ? AppTheme.primaryEmerald
                                              : cs.primary,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${g.name} (${g.nodes.length})',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: s.editGroup,
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          onPressed: () =>
                                              _showEditGroupDialog(g, s),
                                        ),
                                        Icon(
                                          expanded
                                              ? Icons.expand_less_rounded
                                              : Icons.expand_more_rounded,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (expanded) ...[
                                    const Divider(height: 14),
                                    for (var j = 0;
                                        j < childNodes.length;
                                        j++)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(left: 6),
                                        child: _buildNodeDetailRow(
                                          profile: g,
                                          node: childNodes[j],
                                          isActiveGroup: isActive,
                                          conn: conn,
                                          allGroups: state.profiles,
                                          s: s,
                                          cs: cs,
                                        ),
                                      ),
                                    Wrap(
                                      spacing: 4,
                                      children: [
                                        TextButton.icon(
                                          icon: const Icon(
                                            Icons.add_link_rounded,
                                            size: 15,
                                          ),
                                          label: Text(s.addNodeToGroup),
                                          onPressed: () =>
                                              _showAddNodeUriDialog(g, s),
                                        ),
                                        TextButton.icon(
                                          icon: const Icon(
                                            Icons.note_add_outlined,
                                            size: 15,
                                          ),
                                          label: Text(s.addManualNode),
                                          onPressed: () =>
                                              _createManualNode(g, s),
                                        ),
                                        if (!isActive)
                                          TextButton(
                                            onPressed: () => ref
                                                .read(profilesProvider.notifier)
                                                .selectProfile(g.id),
                                            child: Text(s.activateGroup),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _TreeLinePainter extends CustomPainter {
  const _TreeLinePainter({required this.color, required this.isLast});

  final Color color;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final midX = size.width * 0.45;
    final midY = size.height * 0.5;
    canvas.drawLine(
      Offset(midX, 0),
      Offset(midX, isLast ? midY : size.height),
      paint,
    );
    canvas.drawLine(Offset(midX, midY), Offset(size.width, midY), paint);
  }

  @override
  bool shouldRepaint(covariant _TreeLinePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.isLast != isLast;
}
