enum DnsServerType {
  https,
  udp,
  tcp,
  tls,
  quic,
  h3,
  local;

  static DnsServerType fromString(String? value) {
    return DnsServerType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DnsServerType.udp,
    );
  }

  String label() {
    return switch (this) {
      DnsServerType.https => 'DoH (https)',
      DnsServerType.udp => 'UDP',
      DnsServerType.tcp => 'TCP',
      DnsServerType.tls => 'DoT (tls)',
      DnsServerType.quic => 'DoQ (quic)',
      DnsServerType.h3 => 'DoH3 (h3)',
      DnsServerType.local => 'Local (OS)',
    };
  }
}

enum DnsStrategy {
  preferIpv4,
  ipv4Only,
  preferIpv6,
  ipv6Only;

  String get singBoxValue {
    return switch (this) {
      DnsStrategy.preferIpv4 => 'prefer_ipv4',
      DnsStrategy.ipv4Only => 'ipv4_only',
      DnsStrategy.preferIpv6 => 'prefer_ipv6',
      DnsStrategy.ipv6Only => 'ipv6_only',
    };
  }

  String label({required bool isZh}) {
    return switch (this) {
      DnsStrategy.preferIpv4 => isZh ? '优先 IPv4' : 'Prefer IPv4',
      DnsStrategy.ipv4Only => isZh ? '仅 IPv4' : 'IPv4 Only',
      DnsStrategy.preferIpv6 => isZh ? '优先 IPv6' : 'Prefer IPv6',
      DnsStrategy.ipv6Only => isZh ? '仅 IPv6' : 'IPv6 Only',
    };
  }

  static DnsStrategy fromString(String? value) {
    return switch (value) {
      'prefer_ipv4' || 'preferIpv4' => DnsStrategy.preferIpv4,
      'ipv4_only' || 'ipv4Only' => DnsStrategy.ipv4Only,
      'prefer_ipv6' || 'preferIpv6' => DnsStrategy.preferIpv6,
      'ipv6_only' || 'ipv6Only' => DnsStrategy.ipv6Only,
      _ => DnsStrategy.ipv4Only,
    };
  }
}

class DnsServerConfig {
  const DnsServerConfig({
    required this.tag,
    required this.type,
    this.server = '',
    this.serverPort,
    this.path,
    this.detour,
    this.domainResolver,
  });

  final String tag;
  final DnsServerType type;
  final String server;
  final int? serverPort;
  final String? path;
  final String? detour; // 'proxy' | 'direct' | null
  final String? domainResolver;

  static List<DnsServerConfig> defaults({
    String remoteDns = '1.1.1.1',
    String directDns = '223.5.5.5',
  }) =>
      [
        DnsServerConfig(
          tag: 'dns_remote',
          type: DnsServerType.https,
          server: remoteDns.trim().isEmpty ? '1.1.1.1' : remoteDns.trim(),
          path: '/dns-query',
          detour: 'proxy',
        ),
        DnsServerConfig(
          tag: 'dns_direct',
          type: DnsServerType.udp,
          server: directDns.trim().isEmpty ? '223.5.5.5' : directDns.trim(),
        ),
        const DnsServerConfig(
          tag: 'dns_local',
          type: DnsServerType.local,
        ),
      ];

  String summary() {
    if (type == DnsServerType.local) return 'local (system resolver)';
    final portPart = serverPort != null ? ':$serverPort' : '';
    final pathPart = (path != null && path!.isNotEmpty) ? path! : '';
    final detourPart =
        (detour != null && detour!.isNotEmpty) ? ' via $detour' : '';
    return '${type.name}://$server$portPart$pathPart$detourPart';
  }

  DnsServerConfig copyWith({
    String? tag,
    DnsServerType? type,
    String? server,
    int? serverPort,
    bool clearServerPort = false,
    String? path,
    bool clearPath = false,
    String? detour,
    bool clearDetour = false,
    String? domainResolver,
    bool clearDomainResolver = false,
  }) {
    return DnsServerConfig(
      tag: tag ?? this.tag,
      type: type ?? this.type,
      server: server ?? this.server,
      serverPort: clearServerPort ? null : (serverPort ?? this.serverPort),
      path: clearPath ? null : (path ?? this.path),
      detour: clearDetour ? null : (detour ?? this.detour),
      domainResolver: clearDomainResolver
          ? null
          : (domainResolver ?? this.domainResolver),
    );
  }

  Map<String, dynamic> toJson() => {
        'tag': tag,
        'type': type.name,
        'server': server,
        if (serverPort != null) 'serverPort': serverPort,
        if (path != null) 'path': path,
        if (detour != null) 'detour': detour,
        if (domainResolver != null) 'domainResolver': domainResolver,
      };

  factory DnsServerConfig.fromJson(Map<String, dynamic> json) =>
      DnsServerConfig(
        tag: (json['tag'] as String? ?? 'dns_server').trim(),
        type: DnsServerType.fromString(json['type'] as String?),
        server: (json['server'] as String? ?? '').trim(),
        serverPort: (json['serverPort'] as num?)?.toInt(),
        path: json['path'] as String?,
        detour: json['detour'] as String?,
        domainResolver: json['domainResolver'] as String?,
      );
}

enum DnsRuleMatchType {
  domainSuffix,
  domain,
  domainKeyword,
  domainRegex,
  ruleSet,
  queryType,
  clashMode,
  ipIsPrivate;

  static DnsRuleMatchType fromString(String? value) {
    return DnsRuleMatchType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DnsRuleMatchType.domainSuffix,
    );
  }

  String label({required bool isZh}) {
    return switch (this) {
      DnsRuleMatchType.domainSuffix => isZh ? '域名后缀' : 'Domain Suffix',
      DnsRuleMatchType.domain => isZh ? '完整域名' : 'Domain',
      DnsRuleMatchType.domainKeyword => isZh ? '域名关键词' : 'Domain Keyword',
      DnsRuleMatchType.domainRegex => isZh ? '域名正则' : 'Domain Regex',
      DnsRuleMatchType.ruleSet => isZh ? '规则集 (rule_set)' : 'Rule-Set',
      DnsRuleMatchType.queryType => isZh ? '查询类型 (A/AAAA)' : 'Query Type',
      DnsRuleMatchType.clashMode => isZh ? '路由模式 (clash_mode)' : 'Clash Mode',
      DnsRuleMatchType.ipIsPrivate => isZh ? '私有/局域网 IP' : 'Private IP',
    };
  }
}

enum DnsRuleAction {
  route,
  reject,
  predefined;

  static DnsRuleAction fromString(String? value) {
    return DnsRuleAction.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DnsRuleAction.route,
    );
  }

  String label({required bool isZh}) {
    return switch (this) {
      DnsRuleAction.route => isZh ? '指定 DNS' : 'Route DNS',
      DnsRuleAction.reject => isZh ? '拒绝 (reject)' : 'REJECT',
      DnsRuleAction.predefined => isZh ? '预定义响应' : 'Predefined',
    };
  }
}

class DnsRule {
  const DnsRule({
    required this.id,
    required this.name,
    required this.matchType,
    required this.action,
    this.enabled = true,
    this.values = const [],
    this.ruleSetTags = const [],
    this.serverTag,
    this.rcode,
    this.invert = false,
    this.disableCache = false,
    this.remark,
  });

  final String id;
  final String name;
  final bool enabled;
  final DnsRuleMatchType matchType;
  final List<String> values;
  final List<String> ruleSetTags;
  final DnsRuleAction action;
  final String? serverTag;
  final String? rcode; // 'NOERROR' | 'NXDOMAIN' | 'REFUSED'
  final bool invert;
  final bool disableCache;
  final String? remark;

  String summary() {
    if (matchType == DnsRuleMatchType.ipIsPrivate) {
      return invert ? 'NOT ip_is_private' : 'ip_is_private = true';
    }
    if (matchType == DnsRuleMatchType.ruleSet) {
      final joined = ruleSetTags.join(', ');
      return invert ? 'NOT [$joined]' : joined;
    }
    final joined = values.join(', ');
    return invert ? 'NOT ($joined)' : joined;
  }

  DnsRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    DnsRuleMatchType? matchType,
    List<String>? values,
    List<String>? ruleSetTags,
    DnsRuleAction? action,
    String? serverTag,
    bool clearServerTag = false,
    String? rcode,
    bool clearRcode = false,
    bool? invert,
    bool? disableCache,
    String? remark,
  }) {
    return DnsRule(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      matchType: matchType ?? this.matchType,
      values: values ?? this.values,
      ruleSetTags: ruleSetTags ?? this.ruleSetTags,
      action: action ?? this.action,
      serverTag: clearServerTag ? null : (serverTag ?? this.serverTag),
      rcode: clearRcode ? null : (rcode ?? this.rcode),
      invert: invert ?? this.invert,
      disableCache: disableCache ?? this.disableCache,
      remark: remark ?? this.remark,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'matchType': matchType.name,
        'values': values,
        'ruleSetTags': ruleSetTags,
        'action': action.name,
        if (serverTag != null) 'serverTag': serverTag,
        if (rcode != null) 'rcode': rcode,
        'invert': invert,
        'disableCache': disableCache,
        if (remark != null) 'remark': remark,
      };

  factory DnsRule.fromJson(Map<String, dynamic> json) => DnsRule(
        id: json['id'] as String? ??
            'dns_rule_${DateTime.now().microsecondsSinceEpoch}',
        name: json['name'] as String? ?? 'DNS Rule',
        enabled: json['enabled'] as bool? ?? true,
        matchType: DnsRuleMatchType.fromString(json['matchType'] as String?),
        values: (json['values'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        ruleSetTags: (json['ruleSetTags'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        action: DnsRuleAction.fromString(json['action'] as String?),
        serverTag: json['serverTag'] as String?,
        rcode: json['rcode'] as String?,
        invert: json['invert'] as bool? ?? false,
        disableCache: json['disableCache'] as bool? ?? false,
        remark: json['remark'] as String?,
      );
}

class DnsRulePresets {
  const DnsRulePresets._();

  static List<DnsRule> defaultRules() => const [
        DnsRule(
          id: 'dns_preset_clash_direct',
          name: 'Direct mode → Direct DNS',
          matchType: DnsRuleMatchType.clashMode,
          values: ['direct'],
          action: DnsRuleAction.route,
          serverTag: 'dns_direct',
        ),
        DnsRule(
          id: 'dns_preset_clash_global',
          name: 'Global mode → Remote DNS',
          matchType: DnsRuleMatchType.clashMode,
          values: ['global'],
          action: DnsRuleAction.route,
          serverTag: 'dns_remote',
        ),
        DnsRule(
          id: 'dns_preset_cn_common',
          name: 'CN Domains → Direct DNS',
          matchType: DnsRuleMatchType.domainSuffix,
          values: [
            'cn',
            'baidu.com',
            'qq.com',
            'taobao.com',
            'jd.com',
            'bilibili.com',
            'aliyun.com',
            '163.com',
          ],
          action: DnsRuleAction.route,
          serverTag: 'dns_direct',
          remark: 'Prevent CN domains from resolving to overseas CDN IPs',
        ),
      ];

  static List<DnsRule> catalog({required bool isZh}) => [
        DnsRule(
          id: 'dns_tpl_cn_common',
          name: isZh
              ? '国内域名走国内 DNS（防返回海外 IP）'
              : 'CN Common Domains → Direct DNS',
          matchType: DnsRuleMatchType.domainSuffix,
          values: const [
            'cn',
            'baidu.com',
            'qq.com',
            'taobao.com',
            'jd.com',
            'bilibili.com',
            'aliyun.com',
            'zhihu.com',
            'weixin.qq.com',
          ],
          action: DnsRuleAction.route,
          serverTag: 'dns_direct',
          remark: isZh ? '避免大陆服务解析到海外节点导致不可用' : 'Prevent overseas CDN mismatch',
        ),
        DnsRule(
          id: 'dns_tpl_geosite_cn',
          name: isZh
              ? 'Rule-Set: geosite-cn → 直连 DNS'
              : 'Rule-Set: geosite-cn → Direct DNS',
          matchType: DnsRuleMatchType.ruleSet,
          ruleSetTags: const ['geosite-cn'],
          action: DnsRuleAction.route,
          serverTag: 'dns_direct',
        ),
        DnsRule(
          id: 'dns_tpl_ads_reject',
          name: isZh
              ? 'Rule-Set: 广告域名 → 拒绝解析'
              : 'Rule-Set: Ads → Reject DNS',
          matchType: DnsRuleMatchType.ruleSet,
          ruleSetTags: const ['geosite-category-ads-all'],
          action: DnsRuleAction.reject,
        ),
        DnsRule(
          id: 'dns_tpl_block_aaaa',
          name: isZh ? '屏蔽 AAAA (IPv6) 查询防黑洞' : 'Block AAAA (IPv6) Queries',
          matchType: DnsRuleMatchType.queryType,
          values: const ['AAAA'],
          action: DnsRuleAction.reject,
          remark: isZh ? '无稳定 IPv6 出口时减少超时等待' : 'Avoid IPv6 blackhole timeouts',
        ),
        DnsRule(
          id: 'dns_tpl_block_https_svcb',
          name: isZh
              ? '屏蔽 HTTPS/SVCB 查询 (降级 HTTP/2)'
              : 'Suppress HTTPS/SVCB Records',
          matchType: DnsRuleMatchType.queryType,
          values: const ['HTTPS', 'SVCB'],
          action: DnsRuleAction.predefined,
          rcode: 'NOERROR',
        ),
        DnsRule(
          id: 'dns_tpl_ai_remote',
          name: isZh ? 'AI 与开发域名 → 远程 DNS' : 'AI & Dev → Remote DNS',
          matchType: DnsRuleMatchType.domainSuffix,
          values: const [
            'openai.com',
            'chatgpt.com',
            'claude.ai',
            'anthropic.com',
            'github.com',
            'googleapis.com',
          ],
          action: DnsRuleAction.route,
          serverTag: 'dns_remote',
        ),
      ];
}

class RuleSetConfig {
  const RuleSetConfig({
    required this.tag,
    required this.url,
    this.format = 'binary',
    this.downloadDetour = 'proxy',
    this.updateInterval = '1d',
  });

  final String tag;
  final String url;
  final String format; // 'binary' | 'source'
  final String downloadDetour; // 'proxy' | 'direct'
  final String updateInterval;

  RuleSetConfig copyWith({
    String? tag,
    String? url,
    String? format,
    String? downloadDetour,
    String? updateInterval,
  }) {
    return RuleSetConfig(
      tag: tag ?? this.tag,
      url: url ?? this.url,
      format: format ?? this.format,
      downloadDetour: downloadDetour ?? this.downloadDetour,
      updateInterval: updateInterval ?? this.updateInterval,
    );
  }

  Map<String, dynamic> toJson() => {
        'tag': tag,
        'url': url,
        'format': format,
        'downloadDetour': downloadDetour,
        'updateInterval': updateInterval,
      };

  factory RuleSetConfig.fromJson(Map<String, dynamic> json) => RuleSetConfig(
        tag: (json['tag'] as String? ?? 'rs').trim(),
        url: (json['url'] as String? ?? '').trim(),
        format: (json['format'] as String? ?? 'binary').trim(),
        downloadDetour: (json['downloadDetour'] as String? ?? 'proxy').trim(),
        updateInterval: (json['updateInterval'] as String? ?? '1d').trim(),
      );
}

class RuleSetPresets {
  const RuleSetPresets._();

  /// Default shared remote rule-sets required by the built-in route groups
  /// (especially the default "绕过大陆 (Bypass CN)" group).
  static List<RuleSetConfig> defaultRuleSets() => const [
        RuleSetConfig(
          tag: 'geosite-cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geoip-cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-geolocation-!cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-category-ads-all',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
          downloadDetour: 'proxy',
        ),
      ];

  static List<RuleSetConfig> catalog({required bool isZh}) => const [
        RuleSetConfig(
          tag: 'geosite-cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geoip-cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-geolocation-!cn',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-category-ads-all',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-private',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs',
          downloadDetour: 'proxy',
        ),
        RuleSetConfig(
          tag: 'geosite-openai',
          url:
              'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-openai.srs',
          downloadDetour: 'proxy',
        ),
      ];
}
