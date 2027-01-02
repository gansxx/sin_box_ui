import 'dart:io';

import '../../routing/models/dns_config.dart';
import '../../routing/models/route_rule.dart';

enum ServiceMode {
  systemProxy,
  vpn,
  proxyOnly;

  static ServiceMode defaultForPlatform() {
    if (Platform.isAndroid) return ServiceMode.vpn;
    return ServiceMode.systemProxy;
  }

  static ServiceMode fromString(String? value) {
    return ServiceMode.values.firstWhere(
      (e) => e.name == value,
      orElse: defaultForPlatform,
    );
  }
}

enum RoutingMode {
  rule,
  global,
  direct;

  static RoutingMode fromString(String? value) {
    return RoutingMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RoutingMode.rule,
    );
  }
}

enum AppThemeMode {
  system,
  light,
  dark;

  static AppThemeMode fromString(String? value) {
    return AppThemeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppThemeMode.dark,
    );
  }
}

enum AppLocale {
  zh,
  en;

  static AppLocale fromString(String? value) {
    return AppLocale.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppLocale.zh,
    );
  }
}

enum TunStack {
  mixed,
  system,
  gvisor;

  static TunStack fromString(String? value) {
    return TunStack.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TunStack.mixed,
    );
  }
}

class AppSettings {
  const AppSettings({
    required this.serviceMode,
    this.routingMode = RoutingMode.rule,
    this.themeMode = AppThemeMode.dark,
    this.locale = AppLocale.zh,
    this.mixedPort = 10808,
    this.clashApiPort = 9090,
    this.bypassLan = true,
    this.enableIpv6 = false,
    this.strictRoute = true,
    this.mtu = 8500,
    this.tunStack = TunStack.mixed,
    this.tunInterfaceName = 'singbox-tun',
    this.tunAutoRoute = true,
    this.remoteDns = '1.1.1.1',
    this.directDns = '223.5.5.5',
    this.logLevel = 'info',
    this.saveLogsToFile = false,
    this.maxLogEntries = 500,
    this.customDirectDomains = const [],
    this.customBlockDomains = const [],
    this.routeRules = const [],
    this.routeRuleGroups = const [],
    this.activeRouteGroupId = '',
    this.dnsServers = const [],
    this.dnsRules = const [],
    this.dnsFinal = 'dns_remote',
    this.dnsStrategy = DnsStrategy.ipv4Only,
    this.dnsDisableCache = false,
    this.dnsReverseMapping = true,
    this.ruleSets = const [],
    this.routeFinal = 'proxy',
    this.defaultDomainResolver = 'dns_direct',
    this.autoDetectInterface = true,
    this.autoConnect = false,
    this.analyticsEnabled = true,
    this.minimizeToTray = true,
    this.launchAtStartup = false,
  });

  factory AppSettings.defaults() {
    final groups = RouteRulePresets.defaultGroups();
    final bypassCn = groups.first;
    return AppSettings(
      serviceMode: ServiceMode.defaultForPlatform(),
      routeRules: bypassCn.rules,
      routeRuleGroups: groups,
      activeRouteGroupId: bypassCn.id,
      ruleSets: RuleSetPresets.defaultRuleSets(),
      dnsServers: DnsServerConfig.defaults(),
      dnsRules: DnsRulePresets.defaultRules(),
      routeFinal: bypassCn.routeFinal,
    );
  }

  final ServiceMode serviceMode;
  final RoutingMode routingMode;
  final AppThemeMode themeMode;
  final AppLocale locale;
  final int mixedPort;
  final int clashApiPort;
  final bool bypassLan;
  final bool enableIpv6;
  final bool strictRoute;
  final int mtu;
  final TunStack tunStack;
  final String tunInterfaceName;
  final bool tunAutoRoute;
  final String remoteDns;
  final String directDns;
  final String logLevel;
  final bool saveLogsToFile;
  final int maxLogEntries;
  final List<String> customDirectDomains;
  final List<String> customBlockDomains;
  final List<RouteRule> routeRules;
  final List<RouteRuleGroup> routeRuleGroups;
  final String activeRouteGroupId;
  final List<DnsServerConfig> dnsServers;
  final List<DnsRule> dnsRules;
  final String dnsFinal;
  final DnsStrategy dnsStrategy;
  final bool dnsDisableCache;
  final bool dnsReverseMapping;
  final List<RuleSetConfig> ruleSets;
  final String routeFinal;
  final String defaultDomainResolver;
  final bool autoDetectInterface;
  final bool autoConnect;
  final bool analyticsEnabled;
  final bool minimizeToTray;
  final bool launchAtStartup;

  RouteRuleGroup? get activeRouteGroup {
    if (routeRuleGroups.isEmpty) return null;
    if (activeRouteGroupId.isNotEmpty) {
      for (final g in routeRuleGroups) {
        if (g.id == activeRouteGroupId) return g;
      }
    }
    return routeRuleGroups.first;
  }

  List<RouteRule> get effectiveRouteRules =>
      activeRouteGroup?.rules ?? routeRules;

  String get effectiveRouteFinal =>
      activeRouteGroup?.routeFinal ?? routeFinal;

  /// Effective DNS server list (falls back cleanly to `remoteDns`/`directDns`
  /// when constructed via const `AppSettings()` without explicit `dnsServers`).
  List<DnsServerConfig> get effectiveDnsServers => dnsServers.isNotEmpty
      ? dnsServers
      : DnsServerConfig.defaults(
          remoteDns: remoteDns,
          directDns: directDns,
        );

  AppSettings copyWith({
    ServiceMode? serviceMode,
    RoutingMode? routingMode,
    AppThemeMode? themeMode,
    AppLocale? locale,
    int? mixedPort,
    int? clashApiPort,
    bool? bypassLan,
    bool? enableIpv6,
    bool? strictRoute,
    int? mtu,
    TunStack? tunStack,
    String? tunInterfaceName,
    bool? tunAutoRoute,
    String? remoteDns,
    String? directDns,
    String? logLevel,
    bool? saveLogsToFile,
    int? maxLogEntries,
    List<String>? customDirectDomains,
    List<String>? customBlockDomains,
    List<RouteRule>? routeRules,
    List<RouteRuleGroup>? routeRuleGroups,
    String? activeRouteGroupId,
    List<DnsServerConfig>? dnsServers,
    List<DnsRule>? dnsRules,
    String? dnsFinal,
    DnsStrategy? dnsStrategy,
    bool? dnsDisableCache,
    bool? dnsReverseMapping,
    List<RuleSetConfig>? ruleSets,
    String? routeFinal,
    String? defaultDomainResolver,
    bool? autoDetectInterface,
    bool? autoConnect,
    bool? analyticsEnabled,
    bool? minimizeToTray,
    bool? launchAtStartup,
  }) {
    return AppSettings(
      serviceMode: serviceMode ?? this.serviceMode,
      routingMode: routingMode ?? this.routingMode,
      themeMode: themeMode ?? this.themeMode,
      locale: locale ?? this.locale,
      mixedPort: mixedPort ?? this.mixedPort,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      bypassLan: bypassLan ?? this.bypassLan,
      enableIpv6: enableIpv6 ?? this.enableIpv6,
      strictRoute: strictRoute ?? this.strictRoute,
      mtu: mtu ?? this.mtu,
      tunStack: tunStack ?? this.tunStack,
      tunInterfaceName: tunInterfaceName ?? this.tunInterfaceName,
      tunAutoRoute: tunAutoRoute ?? this.tunAutoRoute,
      remoteDns: remoteDns ?? this.remoteDns,
      directDns: directDns ?? this.directDns,
      logLevel: logLevel ?? this.logLevel,
      saveLogsToFile: saveLogsToFile ?? this.saveLogsToFile,
      maxLogEntries: (maxLogEntries ?? this.maxLogEntries).clamp(100, 2000),
      customDirectDomains: customDirectDomains ?? this.customDirectDomains,
      customBlockDomains: customBlockDomains ?? this.customBlockDomains,
      routeRules: routeRules ?? this.routeRules,
      routeRuleGroups: routeRuleGroups ?? this.routeRuleGroups,
      activeRouteGroupId: activeRouteGroupId ?? this.activeRouteGroupId,
      dnsServers: dnsServers ?? this.dnsServers,
      dnsRules: dnsRules ?? this.dnsRules,
      dnsFinal: dnsFinal ?? this.dnsFinal,
      dnsStrategy: dnsStrategy ?? this.dnsStrategy,
      dnsDisableCache: dnsDisableCache ?? this.dnsDisableCache,
      dnsReverseMapping: dnsReverseMapping ?? this.dnsReverseMapping,
      ruleSets: ruleSets ?? this.ruleSets,
      routeFinal: routeFinal ?? this.routeFinal,
      defaultDomainResolver:
          defaultDomainResolver ?? this.defaultDomainResolver,
      autoDetectInterface: autoDetectInterface ?? this.autoDetectInterface,
      autoConnect: autoConnect ?? this.autoConnect,
      analyticsEnabled: analyticsEnabled ?? this.analyticsEnabled,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
    );
  }

  Map<String, dynamic> toJson() => {
        'serviceMode': serviceMode.name,
        'routingMode': routingMode.name,
        'themeMode': themeMode.name,
        'locale': locale.name,
        'mixedPort': mixedPort,
        'clashApiPort': clashApiPort,
        'bypassLan': bypassLan,
        'enableIpv6': enableIpv6,
        'strictRoute': strictRoute,
        'mtu': mtu,
        'tunStack': tunStack.name,
        'tunInterfaceName': tunInterfaceName,
        'tunAutoRoute': tunAutoRoute,
        'remoteDns': remoteDns,
        'directDns': directDns,
        'logLevel': logLevel,
        'saveLogsToFile': saveLogsToFile,
        'maxLogEntries': maxLogEntries,
        'customDirectDomains': customDirectDomains,
        'customBlockDomains': customBlockDomains,
        'routeRules': effectiveRouteRules.map((e) => e.toJson()).toList(),
        'routeRuleGroups': routeRuleGroups.map((e) => e.toJson()).toList(),
        'activeRouteGroupId': activeRouteGroupId,
        'dnsServers': effectiveDnsServers.map((e) => e.toJson()).toList(),
        'dnsRules': dnsRules.map((e) => e.toJson()).toList(),
        'dnsFinal': dnsFinal,
        'dnsStrategy': dnsStrategy.singBoxValue,
        'dnsDisableCache': dnsDisableCache,
        'dnsReverseMapping': dnsReverseMapping,
        'ruleSets': ruleSets.map((e) => e.toJson()).toList(),
        'routeFinal': effectiveRouteFinal,
        'defaultDomainResolver': defaultDomainResolver,
        'autoDetectInterface': autoDetectInterface,
        'autoConnect': autoConnect,
        'analyticsEnabled': analyticsEnabled,
        'minimizeToTray': minimizeToTray,
        'launchAtStartup': launchAtStartup,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final bypassLan = json['bypassLan'] as bool? ?? true;
    final enableIpv6 = json['enableIpv6'] as bool? ?? false;
    final remoteDns = json['remoteDns'] as String? ?? '1.1.1.1';
    final directDns = json['directDns'] as String? ?? '223.5.5.5';
    final directDomains = (json['customDirectDomains'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final blockDomains = (json['customBlockDomains'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();

    List<RouteRule> parsedRules;
    if (json['routeRules'] is List) {
      parsedRules = (json['routeRules'] as List)
          .whereType<Map>()
          .map((e) => RouteRule.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } else {
      // Backward-compatible migration from legacy fields
      parsedRules = [
        if (bypassLan) ...RouteRulePresets.defaultRules(),
        if (directDomains.isNotEmpty)
          RouteRule(
            id: 'migrated_direct',
            name: 'Migrated Direct Domains',
            matchType: RouteMatchType.domainSuffix,
            values: directDomains,
            action: RouteRuleAction.direct,
          ),
        if (blockDomains.isNotEmpty)
          RouteRule(
            id: 'migrated_block',
            name: 'Migrated Block Domains',
            matchType: RouteMatchType.domainSuffix,
            values: blockDomains,
            action: RouteRuleAction.reject,
          ),
      ];
    }

    final parsedDnsServers = json['dnsServers'] is List
        ? (json['dnsServers'] as List)
            .whereType<Map>()
            .map((e) => DnsServerConfig.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : DnsServerConfig.defaults(
            remoteDns: remoteDns,
            directDns: directDns,
          );

    final parsedDnsRules = json['dnsRules'] is List
        ? (json['dnsRules'] as List)
            .whereType<Map>()
            .map((e) => DnsRule.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : DnsRulePresets.defaultRules();

    final parsedRuleSets = json['ruleSets'] is List
        ? (json['ruleSets'] as List)
            .whereType<Map>()
            .map((e) => RuleSetConfig.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <RuleSetConfig>[];

    final parsedRouteFinal =
        (json['routeFinal'] as String?)?.trim().isNotEmpty == true
            ? (json['routeFinal'] as String).trim()
            : 'proxy';

    List<RouteRuleGroup> parsedGroups;
    String activeGroupId;
    if (json['routeRuleGroups'] is List &&
        (json['routeRuleGroups'] as List).isNotEmpty) {
      parsedGroups = (json['routeRuleGroups'] as List)
          .whereType<Map>()
          .map((e) => RouteRuleGroup.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final requestedId = (json['activeRouteGroupId'] as String? ?? '').trim();
      activeGroupId = parsedGroups.any((g) => g.id == requestedId)
          ? requestedId
          : (parsedGroups.isNotEmpty ? parsedGroups.first.id : '');
    } else {
      parsedGroups = RouteRulePresets.defaultGroups();
      final hasCustomLegacy = parsedRules.any(
        (r) => r.id != RouteRulePresets.bypassLanId,
      );
      if (hasCustomLegacy) {
        final migrated = RouteRuleGroup(
          id: 'custom_migrated',
          name: '自定义迁移规则',
          routeFinal: parsedRouteFinal,
          description: '从旧版路由规则自动迁移',
          rules: parsedRules,
        );
        parsedGroups = [...parsedGroups, migrated];
        activeGroupId = migrated.id;
      } else {
        activeGroupId = RouteRulePresets.bypassCnGroupId;
      }
      // Ensure default rule-sets required by built-in Bypass CN & whitelist groups exist.
      final existingTags = parsedRuleSets.map((e) => e.tag).toSet();
      for (final defRs in RuleSetPresets.defaultRuleSets()) {
        if (!existingTags.contains(defRs.tag)) {
          parsedRuleSets.add(defRs);
          existingTags.add(defRs.tag);
        }
      }
    }

    final activeGrp = parsedGroups
        .where((g) => g.id == activeGroupId)
        .firstOrNull;

    final dnsStrategy = json['dnsStrategy'] is String
        ? DnsStrategy.fromString(json['dnsStrategy'] as String)
        : (enableIpv6 ? DnsStrategy.preferIpv4 : DnsStrategy.ipv4Only);

    return AppSettings(
      serviceMode: ServiceMode.fromString(json['serviceMode'] as String?),
      routingMode: RoutingMode.fromString(json['routingMode'] as String?),
      themeMode: AppThemeMode.fromString(json['themeMode'] as String?),
      locale: AppLocale.fromString(json['locale'] as String?),
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 10808,
      clashApiPort: (json['clashApiPort'] as num?)?.toInt() ?? 9090,
      bypassLan: bypassLan,
      enableIpv6: enableIpv6,
      strictRoute: json['strictRoute'] as bool? ?? true,
      mtu: (json['mtu'] as num?)?.toInt() ?? 8500,
      tunStack: TunStack.fromString(json['tunStack'] as String?),
      tunInterfaceName: (json['tunInterfaceName'] as String?)?.trim().isNotEmpty == true
          ? (json['tunInterfaceName'] as String).trim()
          : 'singbox-tun',
      tunAutoRoute: json['tunAutoRoute'] as bool? ?? true,
      remoteDns: remoteDns,
      directDns: directDns,
      logLevel: json['logLevel'] as String? ?? 'info',
      saveLogsToFile: json['saveLogsToFile'] as bool? ?? false,
      maxLogEntries:
          ((json['maxLogEntries'] as num?)?.toInt() ?? 500).clamp(100, 2000),
      customDirectDomains: directDomains,
      customBlockDomains: blockDomains,
      routeRules: activeGrp?.rules ?? parsedRules,
      routeRuleGroups: parsedGroups,
      activeRouteGroupId: activeGroupId,
      dnsServers: parsedDnsServers.isNotEmpty
          ? parsedDnsServers
          : DnsServerConfig.defaults(
              remoteDns: remoteDns,
              directDns: directDns,
            ),
      dnsRules: parsedDnsRules,
      dnsFinal: (json['dnsFinal'] as String?)?.trim().isNotEmpty == true
          ? (json['dnsFinal'] as String).trim()
          : 'dns_remote',
      dnsStrategy: dnsStrategy,
      dnsDisableCache: json['dnsDisableCache'] as bool? ?? false,
      dnsReverseMapping: json['dnsReverseMapping'] as bool? ?? true,
      ruleSets: parsedRuleSets,
      routeFinal: activeGrp?.routeFinal ?? parsedRouteFinal,
      defaultDomainResolver:
          (json['defaultDomainResolver'] as String?)?.trim().isNotEmpty == true
              ? (json['defaultDomainResolver'] as String).trim()
              : 'dns_direct',
      autoDetectInterface: json['autoDetectInterface'] as bool? ?? true,
      autoConnect: json['autoConnect'] as bool? ?? false,
      analyticsEnabled: json['analyticsEnabled'] as bool? ?? true,
      minimizeToTray: json['minimizeToTray'] as bool? ?? true,
      launchAtStartup: json['launchAtStartup'] as bool? ?? false,
    );
  }
}
