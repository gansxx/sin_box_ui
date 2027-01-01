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

  static const List<RouteMatchType> editableTypes = [
    RouteMatchType.domainSuffix,
    RouteMatchType.ipCidr,
    RouteMatchType.processName,
  ];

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
      RouteMatchType.ipCidr => isZh ? 'CIDR IP 段' : 'CIDR IP',
      RouteMatchType.sourceIpCidr => isZh ? '源 IP CIDR' : 'Source IP CIDR',
      RouteMatchType.port => isZh ? '目标端口' : 'Port',
      RouteMatchType.portRange => isZh ? '端口范围' : 'Port Range',
      RouteMatchType.network => isZh ? '网络 (tcp/udp)' : 'Network (tcp/udp)',
      RouteMatchType.protocol => isZh ? '协议' : 'Protocol',
      RouteMatchType.processName =>
        isZh ? '进程名（仅 TUN 模式）' : 'Process Name (TUN Only)',
      RouteMatchType.processPath => isZh ? '进程路径 (Win)' : 'Process Path',
      RouteMatchType.clashMode => isZh ? '模式 (clash_mode)' : 'Clash Mode',
      RouteMatchType.ipIsPrivate => isZh ? '私有/局域网 IP' : 'Private / LAN IP',
      RouteMatchType.ruleSet => isZh ? '规则集 (rule_set)' : 'Rule-Set',
    };
  }

  String exampleHint({required bool isZh}) {
    return switch (this) {
      RouteMatchType.domainSuffix => isZh
          ? '每行一个域名后缀（无需开头点号）\n示例：cn\nbaidu.com\nopenai.com'
          : 'One domain suffix per line\nExample: cn\nbaidu.com\nopenai.com',
      RouteMatchType.ipCidr => isZh
          ? '每行一个 IPv4/IPv6 CIDR 网段\n示例：192.168.0.0/16\n10.0.0.0/8\n1.1.1.0/24'
          : 'One CIDR block per line\nExample: 192.168.0.0/16\n10.0.0.0/8',
      RouteMatchType.processName => isZh
          ? '每行一个程序可执行文件名（仅 Windows TUN 模式生效）\n示例：chrome.exe\ncode.exe\ncurl.exe'
          : 'One executable name per line (Windows TUN mode only)\nExample: chrome.exe\ncode.exe',
      _ => isZh ? '每行一个匹配值' : 'One value per line',
    };
  }

  String helperText({required bool isZh}) {
    return switch (this) {
      RouteMatchType.domainSuffix => isZh
          ? '匹配该域名及所有子域名（如填 google.com 会同时匹配 www.google.com）。'
          : 'Matches the domain and all its subdomains (e.g. google.com matches www.google.com).',
      RouteMatchType.ipCidr => isZh
          ? '匹配指定网段内的目标 IP，支持 IPv4 与 IPv6（如 192.168.0.0/16 或 2001:db8::/32）。'
          : 'Matches destination IPs inside IPv4/IPv6 CIDR blocks.',
      RouteMatchType.processName => isZh
          ? '仅在 Windows TUN 模式下识别发起连接的程序名（如 chrome.exe），系统代理模式不支持进程识别。'
          : 'Matches app executable names in Windows TUN mode only.',
      _ => '',
    };
  }

  List<String> get exampleChips => switch (this) {
        RouteMatchType.domainSuffix => const [
            'cn',
            'baidu.com',
            'openai.com',
            'github.com',
          ],
        RouteMatchType.ipCidr => const [
            '192.168.0.0/16',
            '10.0.0.0/8',
            '172.16.0.0/12',
            '1.1.1.0/24',
          ],
        RouteMatchType.processName => const [
            'chrome.exe',
            'code.exe',
            'msedge.exe',
            'curl.exe',
          ],
        _ => const [],
      };
}

enum RouteRuleAction {
  proxy,
  direct,
  reject,
  group,
  hijackDns,
  sniff,
  resolve;

  static const List<RouteRuleAction> editableActions = [
    RouteRuleAction.proxy,
    RouteRuleAction.direct,
    RouteRuleAction.reject,
  ];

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

class RouteRuleGroup {
  const RouteRuleGroup({
    required this.id,
    required this.name,
    required this.rules,
    this.routeFinal = 'proxy',
    this.description,
    this.isBuiltin = false,
  });

  final String id;
  final String name;
  final List<RouteRule> rules;
  final String routeFinal; // 'proxy' | 'direct'
  final String? description;
  final bool isBuiltin;

  RouteRuleGroup copyWith({
    String? id,
    String? name,
    List<RouteRule>? rules,
    String? routeFinal,
    String? description,
    bool clearDescription = false,
    bool? isBuiltin,
  }) {
    return RouteRuleGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      rules: rules ?? this.rules,
      routeFinal: routeFinal ?? this.routeFinal,
      description: clearDescription ? null : (description ?? this.description),
      isBuiltin: isBuiltin ?? this.isBuiltin,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'rules': rules.map((e) => e.toJson()).toList(),
        'routeFinal': routeFinal,
        if (description != null) 'description': description,
        'isBuiltin': isBuiltin,
      };

  factory RouteRuleGroup.fromJson(Map<String, dynamic> json) => RouteRuleGroup(
        id: json['id'] as String? ??
            'rgrp_${DateTime.now().microsecondsSinceEpoch}',
        name: (json['name'] as String? ?? 'Route Group').trim(),
        rules: (json['rules'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => RouteRule.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        routeFinal: (json['routeFinal'] as String?)?.trim() == 'direct'
            ? 'direct'
            : 'proxy',
        description: json['description'] as String?,
        isBuiltin: json['isBuiltin'] as bool? ?? false,
      );
}

class RouteRulePresets {
  const RouteRulePresets._();

  static const String bypassLanId = 'preset_bypass_lan';
  static const String bypassCnGroupId = 'route_group_bypass_cn';
  static const String globalProxyGroupId = 'route_group_global_proxy';
  static const String whitelistOverseasGroupId = 'route_group_overseas_whitelist';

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

  /// Default "绕过大陆 (Bypass CN)" route group combining LAN bypass, common CN
  /// domains (immediate effect even before remote .srs finishes downloading),
  /// and official SagerNet geosite-cn / geoip-cn rule-sets.
  static RouteRuleGroup defaultBypassCnGroup() => const RouteRuleGroup(
        id: bypassCnGroupId,
        name: '绕过大陆 (Bypass CN)',
        routeFinal: 'proxy',
        isBuiltin: true,
        description: '局域网与中国大陆域名/IP直连，其余流量走代理',
        rules: [
          RouteRule(
            id: bypassLanId,
            name: 'Bypass LAN / Private IPs',
            enabled: true,
            matchType: RouteMatchType.ipIsPrivate,
            action: RouteRuleAction.direct,
            remark: '局域网与私有地址直连',
          ),
          RouteRule(
            id: 'preset_cn_domains_direct',
            name: '常用国内域名直连 (立即生效)',
            enabled: true,
            matchType: RouteMatchType.domainSuffix,
            values: [
              'cn',
              'baidu.com',
              'qq.com',
              'taobao.com',
              'jd.com',
              'bilibili.com',
              'aliyun.com',
              '163.com',
              'zhihu.com',
              'weixin.qq.com',
              'mi.com',
              'douyin.com',
            ],
            action: RouteRuleAction.direct,
            remark: '避免首次启动规则集尚未下载前国内站点绕远路',
          ),
          RouteRule(
            id: 'preset_bypass_cn_geosite',
            name: '规则集：中国大陆域名 (geosite-cn)',
            enabled: true,
            matchType: RouteMatchType.ruleSet,
            ruleSetTags: ['geosite-cn'],
            action: RouteRuleAction.direct,
            remark: 'SagerNet 官方大陆域名规则集 (.srs)',
          ),
          RouteRule(
            id: 'preset_bypass_cn_geoip',
            name: '规则集：中国大陆 IP (geoip-cn)',
            enabled: true,
            matchType: RouteMatchType.ruleSet,
            ruleSetTags: ['geoip-cn'],
            action: RouteRuleAction.direct,
            remark: 'SagerNet 官方大陆 IP 段规则集 (.srs)',
          ),
          RouteRule(
            id: 'preset_bypass_cn_ads',
            name: '规则集：广告域名拦截 (可选)',
            enabled: false,
            matchType: RouteMatchType.ruleSet,
            ruleSetTags: ['geosite-category-ads-all'],
            action: RouteRuleAction.reject,
            remark: '按需开启广告域名拦截',
          ),
        ],
      );

  static List<RouteRuleGroup> defaultGroups() => [
        defaultBypassCnGroup(),
        RouteRuleGroup(
          id: globalProxyGroupId,
          name: '全局代理 (仅绕过局域网)',
          routeFinal: 'proxy',
          isBuiltin: true,
          description: '仅私有/局域网 IP 直连，其余全部走代理',
          rules: defaultRules(),
        ),
        const RouteRuleGroup(
          id: whitelistOverseasGroupId,
          name: '海外与 AI 白名单',
          routeFinal: 'direct',
          isBuiltin: true,
          description: '默认直连，仅非大陆站点与 AI/开发服务走代理',
          rules: [
            RouteRule(
              id: bypassLanId,
              name: 'Bypass LAN / Private IPs',
              enabled: true,
              matchType: RouteMatchType.ipIsPrivate,
              action: RouteRuleAction.direct,
              remark: '局域网与私有地址直连',
            ),
            RouteRule(
              id: 'preset_wl_ai_dev',
              name: 'AI 与开发服务走代理',
              enabled: true,
              matchType: RouteMatchType.domainSuffix,
              values: [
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
              id: 'preset_wl_non_cn',
              name: '规则集：非大陆域名 (geolocation-!cn)',
              enabled: true,
              matchType: RouteMatchType.ruleSet,
              ruleSetTags: ['geosite-geolocation-!cn'],
              action: RouteRuleAction.proxy,
              remark: 'SagerNet 非大陆域名规则集 (.srs)',
            ),
          ],
        ),
      ];

  static List<RouteRule> catalog({required bool isZh}) => [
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
          remark: isZh ? '域名后缀直连示例' : 'Domain suffix direct example',
        ),
        RouteRule(
          id: 'preset_proxy_ai_dev',
          name: isZh ? 'AI 与开发域名走代理' : 'Proxy AI & Dev Domains',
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
          remark: isZh ? '域名后缀代理示例' : 'Domain suffix proxy example',
        ),
        RouteRule(
          id: 'preset_block_ads',
          name: isZh ? '常见广告域名拦截' : 'Block Common Ad Domains',
          enabled: true,
          matchType: RouteMatchType.domainSuffix,
          values: const [
            'doubleclick.net',
            'googlesyndication.com',
            'googleadservices.com',
          ],
          action: RouteRuleAction.reject,
          remark: isZh ? '域名后缀拦截示例' : 'Domain suffix reject example',
        ),
        RouteRule(
          id: 'preset_lan_cidr_direct',
          name: isZh ? '局域网 / 内网 CIDR 直连' : 'Direct LAN / Private CIDRs',
          enabled: true,
          matchType: RouteMatchType.ipCidr,
          values: const [
            '10.0.0.0/8',
            '172.16.0.0/12',
            '192.168.0.0/16',
          ],
          action: RouteRuleAction.direct,
          remark: isZh ? 'CIDR IP 段直连示例' : 'CIDR IP direct example',
        ),
        RouteRule(
          id: 'preset_tun_browsers_proxy',
          name: isZh
              ? 'TUN 进程示例：浏览器与 IDE 走代理'
              : 'TUN Process: Browsers & IDE via Proxy',
          enabled: true,
          matchType: RouteMatchType.processName,
          values: const [
            'chrome.exe',
            'msedge.exe',
            'code.exe',
          ],
          action: RouteRuleAction.proxy,
          remark: isZh
              ? '仅 Windows TUN 模式生效'
              : 'Windows TUN mode only',
        ),
        RouteRule(
          id: 'preset_tun_local_direct',
          name: isZh
              ? 'TUN 进程示例：本地/命令行程序直连'
              : 'TUN Process: Local Apps Direct',
          enabled: true,
          matchType: RouteMatchType.processName,
          values: const [
            'curl.exe',
            'wechat.exe',
          ],
          action: RouteRuleAction.direct,
          remark: isZh
              ? '仅 Windows TUN 模式生效'
              : 'Windows TUN mode only',
        ),
      ];
}
