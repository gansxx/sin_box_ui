enum RouteMatchType {
  domainSuffix,
  domain,
  domainKeyword,
  domainRegex,
  ipCidr,
  sourceIpCidr,
  port,
  portRange,
  network,
  protocol,
  processName,
  processPath,
  clashMode,
  ipIsPrivate,
  ruleSet;

  static RouteMatchType fromString(String? value) {
    return RouteMatchType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RouteMatchType.domainSuffix,
    );
  }

  String label({required bool isZh}) {
    return switch (this) {
      RouteMatchType.domainSuffix => isZh ? '域名后缀' : 'Domain Suffix',
      RouteMatchType.domain => isZh ? '完整域名' : 'Domain',
      RouteMatchType.domainKeyword => isZh ? '域名关键词' : 'Domain Keyword',
      RouteMatchType.domainRegex => isZh ? '域名正则' : 'Domain Regex',
      RouteMatchType.ipCidr => 'IP CIDR',
      RouteMatchType.sourceIpCidr => isZh ? '源 IP CIDR' : 'Source IP CIDR',
      RouteMatchType.port => isZh ? '目标端口' : 'Port',
      RouteMatchType.portRange => isZh ? '端口范围' : 'Port Range',
      RouteMatchType.network => isZh ? '网络 (tcp/udp)' : 'Network (tcp/udp)',
      RouteMatchType.protocol => isZh ? '协议' : 'Protocol',
      RouteMatchType.processName => isZh ? '进程名 (Win)' : 'Process (Win)',
      RouteMatchType.processPath => isZh ? '进程路径 (Win)' : 'Process Path',
      RouteMatchType.clashMode => isZh ? '模式 (clash_mode)' : 'Clash Mode',
      RouteMatchType.ipIsPrivate => isZh ? '私有/局域网 IP' : 'Private / LAN IP',
      RouteMatchType.ruleSet => isZh ? '规则集 (rule_set)' : 'Rule-Set',
    };
  }
}

enum RouteRuleAction {
  proxy,
  direct,
  reject,
  group,
  hijackDns,
  sniff,
  resolve;

  static RouteRuleAction fromString(String? value) {
    return RouteRuleAction.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RouteRuleAction.proxy,
    );
  }

  String label({required bool isZh}) {
    return switch (this) {
      RouteRuleAction.proxy => isZh ? '代理' : 'PROXY',
      RouteRuleAction.direct => isZh ? '直连' : 'DIRECT',
      RouteRuleAction.reject => isZh ? '拦截' : 'REJECT',
      RouteRuleAction.group => isZh ? '订阅组' : 'GROUP',
      RouteRuleAction.hijackDns => 'HIJACK DNS',
      RouteRuleAction.sniff => 'SNIFF',
      RouteRuleAction.resolve => 'RESOLVE',
    };
  }
}

class RouteRule {
  const RouteRule({
    required this.id,
    required this.name,
    required this.matchType,
    required this.action,
    this.enabled = true,
    this.values = const [],
    this.targetGroupId,
    this.ruleSetUrl,
    this.ruleSetTags = const [],
    this.invert = false,
    this.rejectMethod,
    this.resolveStrategy,
    this.remark,
  });

  final String id;
  final String name;
  final bool enabled;
  final RouteMatchType matchType;
  final List<String> values;
  final RouteRuleAction action;
  final String? targetGroupId;
  final String? ruleSetUrl;
  final List<String> ruleSetTags;
  final bool invert;
  final String? rejectMethod; // 'default' | 'drop'
  final String? resolveStrategy; // 'prefer_ipv4' | 'ipv4_only' | ...
  final String? remark;

  String summary() {
    String base;
    if (matchType == RouteMatchType.ipIsPrivate) {
      base = 'ip_is_private = true';
    } else if (matchType == RouteMatchType.ruleSet) {
      if (ruleSetTags.isNotEmpty) {
        base = ruleSetTags.join(', ');
      } else {
        final url = ruleSetUrl?.trim() ?? '';
        base = url.isEmpty ? 'rule-set' : url;
      }
    } else {
      base = values.join(', ');
    }
    return invert ? 'NOT ($base)' : base;
  }

  RouteRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    RouteMatchType? matchType,
    List<String>? values,
    RouteRuleAction? action,
    String? targetGroupId,
    bool clearTargetGroupId = false,
    String? ruleSetUrl,
    bool clearRuleSetUrl = false,
    List<String>? ruleSetTags,
    bool? invert,
    String? rejectMethod,
    bool clearRejectMethod = false,
    String? resolveStrategy,
    bool clearResolveStrategy = false,
    String? remark,
  }) {
    return RouteRule(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      matchType: matchType ?? this.matchType,
      values: values ?? this.values,
      action: action ?? this.action,
      targetGroupId:
          clearTargetGroupId ? null : (targetGroupId ?? this.targetGroupId),
      ruleSetUrl: clearRuleSetUrl ? null : (ruleSetUrl ?? this.ruleSetUrl),
      ruleSetTags: ruleSetTags ?? this.ruleSetTags,
      invert: invert ?? this.invert,
      rejectMethod:
          clearRejectMethod ? null : (rejectMethod ?? this.rejectMethod),
      resolveStrategy: clearResolveStrategy
          ? null
          : (resolveStrategy ?? this.resolveStrategy),
      remark: remark ?? this.remark,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'matchType': matchType.name,
        'values': values,
        'action': action.name,
        'targetGroupId': targetGroupId,
        'ruleSetUrl': ruleSetUrl,
        'ruleSetTags': ruleSetTags,
        'invert': invert,
        if (rejectMethod != null) 'rejectMethod': rejectMethod,
        if (resolveStrategy != null) 'resolveStrategy': resolveStrategy,
        'remark': remark,
      };

  factory RouteRule.fromJson(Map<String, dynamic> json) => RouteRule(
        id: json['id'] as String? ??
            'rule_${DateTime.now().microsecondsSinceEpoch}',
        name: json['name'] as String? ?? 'Rule',
        enabled: json['enabled'] as bool? ?? true,
        matchType: RouteMatchType.fromString(json['matchType'] as String?),
        values: (json['values'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        action: RouteRuleAction.fromString(json['action'] as String?),
        targetGroupId: json['targetGroupId'] as String?,
        ruleSetUrl: json['ruleSetUrl'] as String?,
        ruleSetTags: (json['ruleSetTags'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        invert: json['invert'] as bool? ?? false,
        rejectMethod: json['rejectMethod'] as String?,
        resolveStrategy: json['resolveStrategy'] as String?,
        remark: json['remark'] as String?,
      );
}

class RouteRulePresets {
  const RouteRulePresets._();

  static const String bypassLanId = 'preset_bypass_lan';

  static List<RouteRule> defaultRules() => const [
        RouteRule(
          id: bypassLanId,
          name: 'Bypass LAN / Private IPs',
          enabled: true,
          matchType: RouteMatchType.ipIsPrivate,
          action: RouteRuleAction.direct,
          remark: 'Keep RFC1918 / local traffic direct',
        ),
      ];

  static List<RouteRule> catalog({required bool isZh}) => [
        RouteRule(
          id: bypassLanId,
          name: isZh ? '绕过局域网与私有 IP' : 'Bypass Private / LAN IPs',
          enabled: true,
          matchType: RouteMatchType.ipIsPrivate,
          action: RouteRuleAction.direct,
          remark: isZh ? '局域网地址直连' : 'Keep private ranges direct',
        ),
        RouteRule(
          id: 'preset_block_quic',
          name: isZh ? '拦截 QUIC (UDP 443)' : 'Block QUIC / UDP 443',
          enabled: true,
          matchType: RouteMatchType.protocol,
          values: const ['quic'],
          action: RouteRuleAction.reject,
          remark: isZh ? '强制回退 HTTP/2 提升稳定性' : 'Fallback to TCP/HTTP2',
        ),
        RouteRule(
          id: 'preset_direct_cn',
          name: isZh ? '常用国内域名直连' : 'Direct China Common Domains',
          enabled: true,
          matchType: RouteMatchType.domainSuffix,
          values: const [
            'cn',
            'baidu.com',
            'qq.com',
            'taobao.com',
            'jd.com',
            'bilibili.com',
            'aliyun.com',
          ],
          action: RouteRuleAction.direct,
        ),
        RouteRule(
          id: 'preset_proxy_ai_dev',
          name: isZh ? 'AI 与开发服务走代理' : 'Proxy AI & Dev Services',
          enabled: true,
          matchType: RouteMatchType.domainSuffix,
          values: const [
            'openai.com',
            'chatgpt.com',
            'claude.ai',
            'anthropic.com',
            'gemini.google.com',
            'github.com',
            'googleapis.com',
          ],
          action: RouteRuleAction.proxy,
        ),
        RouteRule(
          id: 'preset_block_ads',
          name: isZh ? '拦截常见广告关键词' : 'Block Common Ads',
          enabled: true,
          matchType: RouteMatchType.domainKeyword,
          values: const ['doubleclick', 'googlesyndication', 'adservice'],
          action: RouteRuleAction.reject,
        ),
        RouteRule(
          id: 'preset_rs_geosite_cn',
          name: isZh ? '远程规则集：GeoSite CN' : 'Remote Rule-Set: GeoSite CN',
          enabled: true,
          matchType: RouteMatchType.ruleSet,
          ruleSetUrl:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
          action: RouteRuleAction.direct,
          remark: isZh ? '每日自动更新 .srs' : 'Auto-updates daily (.srs)',
        ),
        RouteRule(
          id: 'preset_rs_geosite_ads',
          name: isZh
              ? '远程规则集：GeoSite 广告'
              : 'Remote Rule-Set: GeoSite Ads',
          enabled: true,
          matchType: RouteMatchType.ruleSet,
          ruleSetUrl:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
          action: RouteRuleAction.reject,
          remark: isZh ? '每日自动更新 .srs' : 'Auto-updates daily (.srs)',
        ),
      ];
}
