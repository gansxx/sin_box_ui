import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../core/services/clash_api_client.dart';
import '../../state/app_providers.dart';
import '../models/domain_detail.dart';
import '../services/domain_inspector_service.dart';

/// Opens a modal sheet displaying Domain Owner/Region, Resolved IP Geolocation
/// with CDN/GeoDNS analysis, and Mainland China ICP filing info (with a
/// one-click shortcut to add ICP-registered proxied domains to active direct rules).
Future<void> showDomainDetailSheet(
  BuildContext context,
  WidgetRef ref, {
  ActiveConnection? connection,
  String? host,
  bool? isProxied,
  String? destinationIp,
  List<String> chains = const [],
  String? rule,
  String? rulePayload,
  String? process,
}) {
  final effectiveHost =
      (connection != null ? connection.rawHost : (host ?? '')).trim();
  final effectiveDestIp = (connection?.destinationIp.isNotEmpty ?? false)
      ? connection!.destinationIp
      : (destinationIp?.trim() ?? '');
  final effectiveIsProxied = connection?.isProxied ?? isProxied ?? false;
  final effectiveIsDirect = connection?.isDirect ??
      (!effectiveIsProxied &&
          chains.any((c) => c.trim().toLowerCase() == 'direct'));
  final effectiveChains = connection?.chains ?? chains;
  final effectiveRule = connection?.rule ?? rule ?? '';
  final effectiveRulePayload = connection?.rulePayload ?? rulePayload ?? '';
  final effectiveProcess = connection?.process ?? process ?? '';

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DomainDetailSheet(
      host: effectiveHost.isEmpty ? (effectiveDestIp) : effectiveHost,
      destinationIp: effectiveDestIp,
      isProxied: effectiveIsProxied,
      isDirect: effectiveIsDirect,
      chains: effectiveChains,
      rule: effectiveRule,
      rulePayload: effectiveRulePayload,
      process: effectiveProcess,
      port: connection?.destinationPort ?? '',
    ),
  );
}

class _DomainDetailSheet extends ConsumerStatefulWidget {
  const _DomainDetailSheet({
    required this.host,
    required this.destinationIp,
    required this.isProxied,
    required this.isDirect,
    required this.chains,
    required this.rule,
    required this.rulePayload,
    required this.process,
    required this.port,
  });

  final String host;
  final String destinationIp;
  final bool isProxied;
  final bool isDirect;
  final List<String> chains;
  final String rule;
  final String rulePayload;
  final String process;
  final String port;

  @override
  ConsumerState<_DomainDetailSheet> createState() => _DomainDetailSheetState();
}

class _DomainDetailSheetState extends ConsumerState<_DomainDetailSheet> {
  bool _loading = true;
  DomainDetail? _detail;
  String? _error;
  bool _addingRule = false;

  @override
  void initState() {
    super.initState();
    _load(forceRefresh: false);
  }

  Future<void> _load({required bool forceRefresh}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final isConnected = ref.read(connectionProvider).isConnected;
      final mixedPort =
          isConnected ? ref.read(settingsProvider).mixedPort : null;
      final detail = await ref.read(domainInspectorProvider).inspectDomain(
            host: widget.host,
            connectionDestinationIp: widget.destinationIp.isNotEmpty
                ? widget.destinationIp
                : null,
            mixedPort: mixedPort,
            forceRefresh: forceRefresh,
          );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _addToDirect(String domain, bool isZh) async {
    if (_addingRule) return;
    setState(() => _addingRule = true);
    try {
      final res = await ref
          .read(settingsProvider.notifier)
          .addDirectDomainToActiveGroup(domain);
      if (!mounted) return;
      final isConnected = ref.read(connectionProvider).isConnected;
      if (res.added && isConnected) {
        ref.read(configDirtyProvider.notifier).state = true;
      }
      final msg = res.added
          ? (isZh
              ? '已将 ${res.normalizedDomain} 加入「${res.groupName}」直连规则'
              : 'Added ${res.normalizedDomain} to direct rules in "${res.groupName}"')
          : res.alreadyCovered
              ? (isZh
                  ? '${res.normalizedDomain} 已在当前规则集直连规则中'
                  : '${res.normalizedDomain} is already in direct rules')
              : (isZh ? '域名无效，无法添加' : 'Invalid domain');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          action: (res.added && isConnected)
              ? SnackBarAction(
                  label: isZh ? '立即重载' : 'Reload',
                  onPressed: () {
                    ref.read(connectionProvider.notifier).applyConfigChanges();
                  },
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => _addingRule = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final isConnected =
        ref.watch(connectionProvider.select((c) => c.isConnected));
    final configDirty = ref.watch(configDirtyProvider);
    final s = AppStrings.of(settings.locale);
    final cs = Theme.of(context).colorScheme;
    final detail = _detail;
    final rootDomain = detail?.rootDomain ??
        DomainInspectorService.extractRegistrableDomain(widget.host);
    final routeColor = widget.isProxied
        ? AppTheme.primaryIndigo
        : (widget.isDirect ? AppTheme.primaryEmerald : AppTheme.accentRed);
    final routeLabel = widget.isProxied
        ? 'PROXY'
        : (widget.isDirect ? 'DIRECT' : 'OTHER');
    final groupName =
        settings.activeRouteGroup?.name ?? (s.isZh ? '当前规则集' : 'Active Group');

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: routeColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: routeColor.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        routeLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                          fontWeight: FontWeight.w800,
                          color: routeColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            widget.host,
                            style: const TextStyle(
                              fontSize: 16,
                              fontFamily: AppTheme.monoFont,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              if (rootDomain != null &&
                                  rootDomain != widget.host.toLowerCase())
                                Text(
                                  '${s.isZh ? '主域名' : 'Root'}: $rootDomain',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                    fontFamily: AppTheme.monoFont,
                                  ),
                                ),
                              if (widget.process.isNotEmpty)
                                Text(
                                  '${s.isZh ? '进程' : 'Process'}: ${widget.process}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              if (widget.chains.isNotEmpty)
                                Text(
                                  widget.chains.join(' → '),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              if (widget.rule.isNotEmpty)
                                Text(
                                  widget.rulePayload.isNotEmpty
                                      ? '${widget.rule}: ${widget.rulePayload}'
                                      : widget.rule,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: s.isZh ? '复制域名' : 'Copy host',
                      icon: const Icon(Icons.copy_rounded, size: 19),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.host));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 1),
                            content: Text(s.copied),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: s.isZh ? '刷新查询' : 'Refresh lookup',
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      onPressed: _loading
                          ? null
                          : () => _load(forceRefresh: true),
                    ),
                    IconButton(
                      tooltip: s.isZh ? '关闭' : 'Close',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading && detail == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 14),
                            Text(
                              s.isZh
                                  ? '正在查询 ICP 备案、WHOIS/RDAP 与双线 DNS/CDN 解析...'
                                  : 'Querying ICP filing, WHOIS/RDAP, and DNS/CDN info...',
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    : _error != null && detail == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: AppTheme.accentRed,
                                    size: 40,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(_error!, textAlign: TextAlign.center),
                                  const SizedBox(height: 12),
                                  FilledButton.icon(
                                    onPressed: () => _load(forceRefresh: true),
                                    icon: const Icon(Icons.refresh_rounded,
                                        size: 16),
                                    label: Text(s.isZh ? '重试' : 'Retry'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView(
                            controller: scrollCtrl,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                            children: [
                              if (_loading) ...[
                                const LinearProgressIndicator(minHeight: 2),
                                const SizedBox(height: 12),
                              ],
                              if (configDirty && isConnected) ...[
                                _buildDirtyBanner(s.isZh, cs),
                                const SizedBox(height: 12),
                              ],
                              if (detail != null) ...[
                                _buildIcpCard(
                                  detail,
                                  rootDomain,
                                  groupName,
                                  settingsNotifier,
                                  s.isZh,
                                  cs,
                                ),
                                const SizedBox(height: 12),
                                _buildOwnerCard(detail, s.isZh, cs),
                                const SizedBox(height: 12),
                                _buildIpAndCdnCard(
                                  detail,
                                  isConnected,
                                  s.isZh,
                                  cs,
                                ),
                              ],
                            ],
                          ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDirtyBanner(bool isZh, ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
            Icons.bolt_rounded,
            size: 18,
            color: AppTheme.accentAmber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isZh
                  ? '直连规则已更新，重载连接后对新请求生效'
                  : 'Direct rules updated. Reload connection to apply.',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          FilledButton.tonal(
            onPressed: () =>
                ref.read(connectionProvider.notifier).applyConfigChanges(),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            child: Text(isZh ? '立即重载' : 'Reload'),
          ),
        ],
      ),
    );
  }

  Widget _buildIcpCard(
    DomainDetail detail,
    String? rootDomain,
    String groupName,
    SettingsNotifier settingsNotifier,
    bool isZh,
    ColorScheme cs,
  ) {
    final icp = detail.icp;
    final hasIcp = icp?.hasIcp ?? false;
    final targetRoot = rootDomain ?? detail.host;
    final rootCovered =
        targetRoot.isNotEmpty && settingsNotifier.isDomainCoveredByActiveDirectRules(targetRoot);
    final exactHost = detail.host.toLowerCase();
    final exactDifferent = rootDomain != null && exactHost != rootDomain;
    final exactCovered =
        exactDifferent && settingsNotifier.isDomainCoveredByActiveDirectRules(exactHost);

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: (hasIcp && widget.isProxied && !rootCovered)
              ? AppTheme.accentAmber.withValues(alpha: 0.5)
              : cs.outlineVariant.withValues(alpha: 0.35),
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
                  Icons.verified_user_rounded,
                  size: 18,
                  color: hasIcp
                      ? AppTheme.primaryEmerald
                      : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isZh ? '中国大陆 ICP 备案信息' : 'Mainland China ICP Filing',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (rootDomain != null && icp != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: (hasIcp
                              ? AppTheme.primaryEmerald
                              : cs.onSurfaceVariant)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      icp.error != null
                          ? (isZh ? '查询失败' : 'Error')
                          : (hasIcp
                              ? (isZh ? '已备案' : 'Registered')
                              : (isZh ? '未查到备案' : 'Not Found')),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: hasIcp
                            ? AppTheme.primaryEmerald
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (rootDomain == null)
              Text(
                isZh
                    ? '当前连接目标为纯 IP 地址，无域名可供 ICP 备案查询。'
                    : 'Raw IP connection — no domain available for ICP lookup.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              )
            else if (icp?.error != null)
              Text(
                icp!.error!,
                style: const TextStyle(fontSize: 13, color: AppTheme.accentRed),
              )
            else if (hasIcp) ...[
              _kvRow(isZh ? '查询域名' : 'Domain', icp!.domain, mono: true),
              if (icp.licence != null)
                _kvRow(isZh ? '备案号' : 'Licence', icp.licence!, mono: true),
              if (icp.unitName != null)
                _kvRow(isZh ? '主办单位' : 'Organization', icp.unitName!),
              if (icp.natureName != null)
                _kvRow(isZh ? '单位性质' : 'Nature', icp.natureName!),
              if (icp.province != null)
                _kvRow(isZh ? '备案地区' : 'Filing Region', icp.province!),
              if (widget.isProxied) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (rootCovered
                            ? AppTheme.primaryEmerald
                            : AppTheme.accentAmber)
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (rootCovered
                              ? AppTheme.primaryEmerald
                              : AppTheme.accentAmber)
                          .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            rootCovered
                                ? Icons.check_circle_rounded
                                : Icons.alt_route_rounded,
                            size: 16,
                            color: rootCovered
                                ? AppTheme.primaryEmerald
                                : AppTheme.accentAmber,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              rootCovered
                                  ? (isZh
                                      ? '$targetRoot 已在规则集「$groupName」直连规则中'
                                      : '$targetRoot is already in "$groupName" direct rules')
                                  : (isZh
                                      ? '该域名已通过大陆 ICP 备案，但当前连接走了代理'
                                      : 'ICP-registered domain is currently routed via proxy'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: rootCovered
                                    ? AppTheme.primaryEmerald
                                    : AppTheme.accentAmber,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (!rootCovered)
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.primaryEmerald,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _addingRule
                                  ? null
                                  : () => _addToDirect(targetRoot, isZh),
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: Text(
                                isZh
                                    ? '将 $targetRoot 加入当前规则集直连'
                                    : 'Add $targetRoot to direct rules',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          if (exactDifferent && !exactCovered && !rootCovered)
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _addingRule
                                  ? null
                                  : () => _addToDirect(exactHost, isZh),
                              child: Text(
                                isZh
                                    ? '仅添加 $exactHost'
                                    : 'Add exact $exactHost',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ] else
              Text(
                isZh
                    ? '未在中国大陆工信部公开备案库中查到 ${icp?.domain ?? rootDomain} 的备案信息（常见于海外网站或未备案域名）。'
                    : 'No Mainland China ICP record found for ${icp?.domain ?? rootDomain}.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOwnerCard(DomainDetail detail, bool isZh, ColorScheme cs) {
    final owner = detail.owner;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.badge_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isZh ? '域名所有者与注册地区' : 'Domain Owner & Region',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (owner != null)
                  Text(
                    owner.source,
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (detail.rootDomain == null)
              Text(
                isZh
                    ? '纯 IP 连接无域名 WHOIS/RDAP 所有者记录。'
                    : 'Raw IP connection has no domain WHOIS/RDAP record.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              )
            else if (owner == null)
              Text(
                isZh ? '暂未获取到所有者信息' : 'Owner information unavailable',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              )
            else ...[
              if (owner.displayRegion != null)
                _kvRow(
                  isZh ? '所有者地区' : 'Owner Region',
                  owner.inferredFromIcp
                      ? '${owner.displayRegion} (${isZh ? 'ICP 推算' : 'via ICP'})'
                      : owner.displayRegion!,
                )
              else
                _kvRow(
                  isZh ? '所有者地区' : 'Owner Region',
                  isZh
                      ? '未公开 / 已开启 WHOIS 隐私保护'
                      : 'Hidden / Privacy redacted',
                ),
              if (owner.organization != null)
                _kvRow(isZh ? '注册主体' : 'Organization', owner.organization!),
              if (owner.registrar != null)
                _kvRow(isZh ? '注册商' : 'Registrar', owner.registrar!),
              if (owner.registrarCountry != null)
                _kvRow(
                  isZh ? '注册商地区' : 'Registrar Region',
                  owner.registrarCountry!,
                ),
              if (owner.privacyRedacted && owner.inferredFromIcp) ...[
                const SizedBox(height: 6),
                Text(
                  isZh
                      ? '注：WHOIS/RDAP 注册人信息已开启隐私保护，当前地区与主体由大陆 ICP 备案库补充推算。'
                      : 'Note: WHOIS/RDAP registrant is privacy-redacted; supplemented from ICP filing.',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ] else if (owner.privacyRedacted && !owner.hasAnyOwnerData) ...[
                const SizedBox(height: 6),
                Text(
                  isZh
                      ? '注：根据 GDPR/ICANN 隐私策略，该域名注册人所在地区已被注册商隐藏。'
                      : 'Note: Registrant region is redacted by registrar privacy policy.',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIpAndCdnCard(
    DomainDetail detail,
    bool isConnected,
    bool isZh,
    ColorScheme cs,
  ) {
    final allCnames = <String>{
      ...(detail.directDns?.cnames ?? const []),
      ...(detail.globalDns?.cnames ?? const []),
    }.toList();

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.public_rounded,
                  size: 18,
                  color: detail.isCdn ? AppTheme.accentAmber : cs.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isZh
                        ? '解析 IP 地理位置与 CDN 分析'
                        : 'Resolved IP Geolocation & CDN',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (detail.isCdn
                            ? AppTheme.accentAmber
                            : AppTheme.primaryEmerald)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    detail.isCdn
                        ? (isZh ? '检测到 CDN' : 'CDN Detected')
                        : (isZh ? '无明显 CDN' : 'No CDN Signal'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: detail.isCdn
                          ? AppTheme.accentAmber
                          : AppTheme.primaryEmerald,
                    ),
                  ),
                ),
              ],
            ),
            if (detail.cdnProviders.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in detail.cdnProviders)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accentAmber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTheme.accentAmber.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        p,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.accentAmber,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (detail.cdnAnalysisNote != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  detail.cdnAnalysisNote!,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
            if (allCnames.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                isZh ? 'CNAME 解析链' : 'CNAME Chain',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _monoChip(detail.host, cs),
                  for (final cname in allCnames) ...[
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    _monoChip(cname, cs),
                  ],
                ],
              ),
            ],
            if (detail.connectionIpGeo != null &&
                detail.connectionIpGeo!.ip.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                isZh
                    ? '当前连接目标 IP'
                    : 'Active Connection Destination IP',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              _ipRow(detail.connectionIpGeo!, cs),
            ],
            if (detail.directDns != null) ...[
              const SizedBox(height: 12),
              _buildDnsViewSection(detail.directDns!, isZh, cs),
            ],
            if (detail.globalDns != null) ...[
              const SizedBox(height: 12),
              _buildDnsViewSection(detail.globalDns!, isZh, cs),
            ] else if (detail.rootDomain != null && !isConnected) ...[
              const SizedBox(height: 10),
              Text(
                isZh
                    ? '提示：连接代理后将同时对比 Cloudflare DoH 海外解析结果，以识别 GeoDNS 分区调度。'
                    : 'Tip: Connect proxy to also compare global Cloudflare DoH resolution for GeoDNS detection.',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDnsViewSection(
    DnsViewResult view,
    bool isZh,
    ColorScheme cs,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          view.sourceLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        if (view.error != null)
          Text(
            view.error!,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          )
        else if (view.ips.isEmpty)
          Text(
            isZh ? '未返回 A/AAAA 记录' : 'No A/AAAA records returned',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          )
        else
          Column(
            children: [
              for (final ip in view.ips) ...[
                _ipRow(ip, cs),
                const SizedBox(height: 6),
              ],
            ],
          ),
      ],
    );
  }

  Widget _ipRow(DomainIpGeoInfo info, ColorScheme cs) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            info.ip,
            style: const TextStyle(
              fontSize: 12,
              fontFamily: AppTheme.monoFont,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (info.displaySummary.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              info.displaySummary,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
          if (info.note != null && info.displaySummary != info.note) ...[
            const SizedBox(height: 2),
            Text(
              info.note!,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _monoChip(String text, ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, fontFamily: AppTheme.monoFont),
      ),
    );
  }

  Widget _kvRow(String label, String value, {bool mono = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFamily: mono ? AppTheme.monoFont : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
