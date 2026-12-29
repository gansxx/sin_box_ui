import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../state/app_providers.dart';
import 'models/ip_check_models.dart';
import 'services/ip_check_service.dart';

class IpCheckScreen extends ConsumerStatefulWidget {
  const IpCheckScreen({super.key});

  @override
  ConsumerState<IpCheckScreen> createState() => _IpCheckScreenState();
}

class _IpCheckScreenState extends ConsumerState<IpCheckScreen> {
  final TextEditingController _customIpCtrl = TextEditingController();

  @override
  void dispose() {
    _customIpCtrl.dispose();
    super.dispose();
  }

  Color _riskColor(IpRiskLevel level) {
    return switch (level) {
      IpRiskLevel.low => AppTheme.primaryEmerald,
      IpRiskLevel.medium => AppTheme.accentAmber,
      IpRiskLevel.high => AppTheme.accentRed,
    };
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final checkState = ref.watch(ipCheckProvider);
    final notifier = ref.read(ipCheckProvider.notifier);
    final conn = ref.watch(connectionProvider);
    final cs = Theme.of(context).colorScheme;
    final report = checkState.report;

    return Scaffold(
      appBar: AppBar(
        title: Text(s.ipCheckTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: checkState.loading
                  ? null
                  : () => notifier.runCheck(customIp: _customIpCtrl.text),
              icon: checkState.loading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.radar_rounded, size: 18),
              label: Text(checkState.loading ? s.checking : s.startCheck),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Mode bar
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<IpCheckMode>(
                    segments: [
                      ButtonSegment(
                        value: IpCheckMode.proxy,
                        icon: const Icon(Icons.vpn_lock_rounded, size: 16),
                        label: Text(s.ipModeProxy),
                      ),
                      ButtonSegment(
                        value: IpCheckMode.direct,
                        icon: const Icon(Icons.computer_rounded, size: 16),
                        label: Text(s.ipModeDirect),
                      ),
                      ButtonSegment(
                        value: IpCheckMode.custom,
                        icon: const Icon(Icons.search_rounded, size: 16),
                        label: Text(s.ipModeCustom),
                      ),
                    ],
                    selected: {checkState.mode},
                    onSelectionChanged: (sel) => notifier.setMode(sel.first),
                  ),
                  if (checkState.mode == IpCheckMode.proxy && !conn.isConnected)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        s.isZh
                            ? '提示：当前未连接代理，将自动回退为直连检测。'
                            : 'Note: Proxy is disconnected; check will fall back to direct egress.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.accentAmber,
                        ),
                      ),
                    ),
                  if (checkState.mode == IpCheckMode.custom) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _customIpCtrl,
                      decoration: InputDecoration(
                        hintText: s.customIpHint,
                        prefixIcon: const Icon(Icons.language_rounded),
                      ),
                      style: const TextStyle(fontFamily: AppTheme.monoFont),
                      onSubmitted: (_) =>
                          notifier.runCheck(customIp: _customIpCtrl.text),
                    ),
                  ],
                ],
              ),
            ),
          ),

          if (checkState.error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: AppTheme.accentRed.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  checkState.error!,
                  style: const TextStyle(color: AppTheme.accentRed, fontSize: 13),
                ),
              ),
            ),
          ],

          if (report == null && !checkState.loading) ...[
            const SizedBox(height: 36),
            Center(
              child: Column(
                children: [
                  Icon(
                    Icons.travel_explore_rounded,
                    size: 56,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      s.ipCheckIdle,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        notifier.runCheck(customIp: _customIpCtrl.text),
                    icon: const Icon(Icons.radar_rounded),
                    label: Text(s.startCheck),
                  ),
                ],
              ),
            ),
          ],

          if (report != null) ...[
            const SizedBox(height: 14),
            _HeroSummaryCard(
              report: report,
              s: s,
              riskColor: _riskColor(report.riskLevel),
            ),
            if (report.reachability.isNotEmpty) ...[
              const SizedBox(height: 18),
              _SectionHeader(s.reachabilityTitle),
              _ReachabilityGrid(items: report.reachability),
            ],
            const SizedBox(height: 18),
            _SectionHeader(
              '${s.dataSourcesTitle} (${report.successSourceCount}/${report.sources.length})',
            ),
            ...report.sources.map(
              (src) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SourceDetailCard(src: src, s: s),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HeroSummaryCard extends StatelessWidget {
  const _HeroSummaryCard({
    required this.report,
    required this.s,
    required this.riskColor,
  });

  final IpCheckReport report;
  final AppStrings s;
  final Color riskColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final primaryIp = report.ipv4 ?? report.ipv6 ?? 'unknown';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SelectableText(
                            primaryIp,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              fontFamily: AppTheme.monoFont,
                            ),
                          ),
                          IconButton(
                            tooltip: s.copy,
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: primaryIp));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(s.copied)),
                              );
                            },
                          ),
                        ],
                      ),
                      if (report.ipv6 != null && report.ipv6 != report.ipv4)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            'IPv6: ${report.ipv6}',
                            style: TextStyle(
                              fontSize: 12,
                              fontFamily: AppTheme.monoFont,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      Text(
                        '${report.flagEmoji ?? ''} ${report.displayLocation}'
                        '${report.cloudflareColo != null ? ' · CF ${report.cloudflareColo}' : ''}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (report.asn != null) report.asn!,
                          if (report.org != null) report.org!,
                          if (report.cidr != null) report.cidr!,
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                          fontFamily: AppTheme.monoFont,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Composite Risk Gauge
                SizedBox(
                  width: 86,
                  height: 86,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 78,
                        height: 78,
                        child: CircularProgressIndicator(
                          value: report.compositeRiskScore / 100.0,
                          strokeWidth: 7,
                          backgroundColor: cs.surfaceContainerHighest,
                          color: riskColor,
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${report.compositeRiskScore}',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: riskColor,
                              fontFamily: AppTheme.monoFont,
                            ),
                          ),
                          Text(
                            '/100',
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _BadgeChip(
                  label: report.riskLevel.label(isZh: s.isZh),
                  color: riskColor,
                ),
                _BadgeChip(
                  label: report.ipType.label(isZh: s.isZh),
                  color: report.ipType == IpKind.residential
                      ? AppTheme.primaryEmerald
                      : AppTheme.accentAmber,
                ),
                if (report.isNativeIp != null)
                  _BadgeChip(
                    label: report.isNativeIp! ? s.nativeIp : s.broadcastIp,
                    color: report.isNativeIp!
                        ? AppTheme.primaryEmerald
                        : AppTheme.primaryIndigo,
                  ),
                if (report.isVpn) _BadgeChip(label: 'VPN', color: AppTheme.accentRed),
                if (report.isProxy)
                  _BadgeChip(label: 'PROXY', color: AppTheme.accentRed),
                if (report.isTor) _BadgeChip(label: 'TOR', color: AppTheme.accentRed),
                if (report.cloudflareWarp != null && report.cloudflareWarp != 'off')
                  _BadgeChip(
                    label: 'WARP: ${report.cloudflareWarp}',
                    color: AppTheme.primaryIndigo,
                  ),
              ],
            ),
            if (report.viaProxy && report.directIpv4 != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${s.directVsProxy}: ${report.directIpv4}  →  $primaryIp',
                  style: const TextStyle(
                    fontSize: 12,
                    fontFamily: AppTheme.monoFont,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReachabilityGrid extends StatelessWidget {
  const _ReachabilityGrid({required this.items});

  final List<ServiceReachabilityResult> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 680 ? 3 : 2;
        final w = (constraints.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: items.map((item) {
            final color = item.reachable
                ? AppTheme.primaryEmerald
                : AppTheme.accentRed;
            return SizedBox(
              width: w,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              item.reachable
                                  ? '${item.latencyMs} ms'
                                      '${item.detail != null ? ' · ${item.detail}' : ''}'
                                  : 'Unreachable',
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
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _SourceDetailCard extends StatelessWidget {
  const _SourceDetailCard({required this.src, required this.s});

  final IpSourceResult src;
  final AppStrings s;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final flags = <String>[
      if (src.ipType != IpKind.unknown) src.ipType.label(isZh: s.isZh),
      if (src.isProxy == true) 'proxy',
      if (src.isVpn == true) 'vpn',
      if (src.isTor == true) 'tor',
      if (src.isHosting == true) 'hosting',
      if (src.isBroadcast == true) 'broadcast',
      if (src.isBroadcast == false) 'native',
      ?src.extraNote,
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  src.success
                      ? Icons.check_circle_rounded
                      : Icons.error_outline_rounded,
                  size: 18,
                  color: src.success
                      ? AppTheme.primaryEmerald
                      : AppTheme.accentRed,
                ),
                const SizedBox(width: 8),
                Text(
                  src.sourceName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                if (src.riskScore != null) ...[
                  _BadgeChip(
                    label: 'Risk ${src.riskScore}',
                    color: src.riskScore! < 30
                        ? AppTheme.primaryEmerald
                        : (src.riskScore! < 65
                            ? AppTheme.accentAmber
                            : AppTheme.accentRed),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  '${src.latencyMs} ms',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: AppTheme.monoFont,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (!src.success)
              Text(
                src.error ?? 'Request failed',
                style: const TextStyle(color: AppTheme.accentRed, fontSize: 12),
              )
            else ...[
              Text(
                [
                  ?src.country,
                  ?src.city,
                  ?src.asn,
                  ?(src.isp ?? src.org),
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (flags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: flags
                      .map((f) => _BadgeChip(label: f, color: cs.primary))
                      .toList(),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _BadgeChip extends StatelessWidget {
  const _BadgeChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
