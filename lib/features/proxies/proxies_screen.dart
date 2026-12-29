import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../state/app_providers.dart';

class ProxiesScreen extends ConsumerStatefulWidget {
  const ProxiesScreen({super.key});

  @override
  ConsumerState<ProxiesScreen> createState() => _ProxiesScreenState();
}

class _ProxiesScreenState extends ConsumerState<ProxiesScreen> {
  bool _sortByDelay = false;

  Color _delayColor(int? ms) {
    if (ms == null) return Colors.grey;
    if (ms < 250) return AppTheme.primaryEmerald;
    if (ms < 600) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final profile = ref.watch(profilesProvider).activeProfile;
    final conn = ref.watch(connectionProvider);
    final cs = Theme.of(context).colorScheme;

    if (profile == null || profile.nodes.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(s.proxiesTitle)),
        body: Center(
          child: Text(
            s.noProfileSelected,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }

    final nodes = [...profile.nodes];
    if (_sortByDelay) {
      nodes.sort((a, b) {
        final da = a.latencyMs ?? 999999;
        final db = b.latencyMs ?? 999999;
        return da.compareTo(db);
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(s.proxiesTitle),
        actions: [
          IconButton(
            tooltip: s.sortByLatency,
            isSelected: _sortByDelay,
            icon: const Icon(Icons.sort_rounded),
            onPressed: () => setState(() => _sortByDelay = !_sortByDelay),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: (!conn.isConnected || conn.testingDelay)
                  ? null
                  : () => ref.read(connectionProvider.notifier).testAllNodes(),
              icon: conn.testingDelay
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.speed_rounded, size: 18),
              label: Text(s.testAll),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final crossAxisCount = constraints.maxWidth >= 900
              ? 3
              : constraints.maxWidth >= 580
                  ? 2
                  : 1;
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 96,
            ),
            itemCount: nodes.length,
            itemBuilder: (context, idx) {
              final node = nodes[idx];
              final isSelected = node.id == profile.selectedNode?.id;
              final dColor = _delayColor(node.latencyMs);

              return Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: isSelected
                        ? AppTheme.primaryEmerald
                        : cs.outlineVariant.withValues(alpha: 0.4),
                    width: isSelected ? 1.8 : 1,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => ref
                      .read(connectionProvider.notifier)
                      .switchNode(profile, node),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                node.tag,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (isSelected)
                              const Icon(
                                Icons.check_circle_rounded,
                                size: 18,
                                color: AppTheme.primaryEmerald,
                              ),
                          ],
                        ),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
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
                              child: Text(
                                '${node.server}:${node.serverPort}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: AppTheme.monoFont,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              node.latencyMs != null
                                  ? '${node.latencyMs} ms'
                                  : '--',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                fontFamily: AppTheme.monoFont,
                                color: dColor,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
